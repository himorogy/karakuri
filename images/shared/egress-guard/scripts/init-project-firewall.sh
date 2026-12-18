#!/usr/bin/env bash
#
# Design and usage: the egress-guard README (動作の概要, セットアップ, 再適用).
#
# Easy to get wrong when editing this file:
#
#   * The base profile is embedded here on purpose: a bundled JSON inside
#     node_modules would be writable by the unprivileged user and would become a
#     privilege escalation path.
#   * Each filter table is installed with iptables-restore in a single
#     transaction that carries the chain policies with it, so the chains are
#     never empty while the policy is ACCEPT. IPv4 and IPv6 cannot share one
#     transaction, which is why IPv6 is closed first and never reopened.
#   * The nat table is deliberately left alone. The Docker DNS DNAT rules live
#     there, and the unprivileged user cannot write to it, so flushing and
#     replaying those rules would add a fragile step with nothing to gain.
#
set -euo pipefail
IFS=$'\n\t'

readonly SCRIPT_NAME="init-project-firewall.sh"
readonly SET_V4="egress-allow-v4"
readonly SET_V4_STAGING="egress-allow-v4-stg"

# `-j LOG` cannot serve as the record: the container has no CAP_SYSLOG to read
# the kernel ring buffer, and the kernel suppresses it for non-initial network
# namespaces anyway (net.netfilter.nf_log_all_netns defaults to 0). See README
# "audit".
readonly SET_V4_AUDIT="egress-audit-v4"
readonly AUDIT_TIMEOUT=604800 # 7 days; entries age out on their own
readonly DOCKER_EMBEDDED_RESOLVER="127.0.0.11"
readonly DEFAULT_RESOLV_CONF="/etc/resolv.conf"

readonly -a DNS_PROBES=("8.8.8.8" "1.1.1.1" "9.9.9.9")

# Probes for the "unlisted host is blocked" self check. The first one that is
# not in the allowlist is used, so a project that allows one of these still
# passes verification.
readonly -a EGRESS_PROBES=("example.com" "example.net" "example.org")
readonly -a SUPPORTED_SCHEMA_VERSIONS=(1 2)
readonly LOG_LIMIT="5/min"
readonly LOG_BURST="10"
readonly MAX_CONFIG_BYTES=65536

# The one file the apply path reads: root owned, and not derived from the
# environment (env vars are not trustworthy under sudo). Why it is the only file
# and is never searched for: README "セットアップ", "再適用".
readonly PROD_CONFIG="/etc/egress-guard/firewall.json"

# --- base profile (package owned, common to every project) -------------------
#
# PROFILE_BUNDLE_NAMES is the canonical order. It decides which domain the
# liveness check anchors on (see anchor_domain).
readonly -a PROFILE_BUNDLE_NAMES=(
	"anthropic"
	"anthropic-updates"
	"openai"
	"npm"
	"vscode"
	"github"
)

# The minimum Claude Code needs to talk to the service at all, plus the host
# its OAuth login and token refresh actually use.
#
# Established by scanning the strings of the claude binary (v2.1.274):
# platform.claude.com appears 31 times, and the /oauth/authorize,
# /oauth/code/callback and /v1/oauth/token endpoints are all under it.
#
# Confirmed against the proxy access log: token refresh CONNECTs to
# platform.claude.com:443 on roughly an 8 hour cycle (2026-09-15 17:42,
# 09-16 01:40 and 09-16 09:37 all passed). Once enforce started denying it
# (09-16 17:34, 09-17 14:19) the access token expired, and the re-login code
# exchange that followed (09-17 14:49-15:03, 15 attempts) was denied under
# the same name.
#
# Left out, with reasons:
#   - releases.claude.com: 10 occurrences in the binary, never seen in the
#     access log.
#   - ab.chatgpt.com, sdmntprsouthcentralus.oaiusercontent.com: one
#     occurrence each while measuring codex 0.154.0's `codex login` and
#     `codex exec` under audit mode, but enforce has not been shown to break
#     codex without them. oaiusercontent.com's A record (172.64.144.52) is
#     the same destination excluded earlier as unable to name the service;
#     it is now observed as a CONNECT target name, but the need is still
#     unshown.
readonly -a BUNDLE_ANTHROPIC=(
	"api.anthropic.com"
	"platform.claude.com"
)

# Where Claude Code fetches its own updates from. Found by running in audit mode
# and reading back the blocked destinations: 35.190.46.17 turned up in the audit
# set, and the SANs on the certificate it presents are these two names.
#
# The .com name does not appear in the binary either, and is kept anyway: it
# resolves to the same address as the .ai one, so it costs the allowlist
# nothing, and it is what the policy will need if the name ever moves.
readonly -a BUNDLE_ANTHROPIC_UPDATES=(
	"downloads.claude.ai"
	"downloads.claude.com"
)

# What the codex CLI (v0.146.0) was measured to need. Found the same way as the
# update channel: audit mode, then the difference in egress-audit-v4 either side
# of a command. `codex login` produced 172.64.146.15, `codex exec` produced
# 172.64.155.209, and those are the A records of these two names.
#
# 172.64.144.52 turned up in the same window and is deliberately left out. It
# matches the A record of web-sandbox.oaiusercontent.com, but Cloudflare anycast
# addresses front many zones at once, so an address match is not evidence that
# the connection went to that host.
readonly -a BUNDLE_OPENAI=(
	"auth.openai.com"
	"chatgpt.com"
)

readonly -a BUNDLE_NPM=(
	"registry.npmjs.org"
)

readonly -a BUNDLE_VSCODE=(
	"marketplace.visualstudio.com"
	"vscode.blob.core.windows.net"
	"update.code.visualstudio.com"
)

readonly -a BUNDLE_GITHUB=(
	"github.com"
	"api.github.com"
	"codeload.github.com"
	"objects.githubusercontent.com"
	"raw.githubusercontent.com"
)

# bundle_domains <name> -> prints the bundle's domains, one per line
#
# A case statement rather than an associative array or a nameref: the bundle
# name comes out of attacker controlled JSON, and `local -n ref="BUNDLE_$name"`
# would turn that string into a variable name to dereference.
bundle_domains() {
	case "$1" in
	anthropic) printf '%s\n' "${BUNDLE_ANTHROPIC[@]}" ;;
	anthropic-updates) printf '%s\n' "${BUNDLE_ANTHROPIC_UPDATES[@]}" ;;
	openai) printf '%s\n' "${BUNDLE_OPENAI[@]}" ;;
	npm) printf '%s\n' "${BUNDLE_NPM[@]}" ;;
	vscode) printf '%s\n' "${BUNDLE_VSCODE[@]}" ;;
	github) printf '%s\n' "${BUNDLE_GITHUB[@]}" ;;
	*) return 1 ;;
	esac
	return 0
}

readonly HOST_INTERNAL_NAME="host.docker.internal"

# The L7 sidecar's Compose service name and the port squid.conf binds. Only
# resolvable through the Docker embedded resolver, like HOST_INTERNAL_NAME.
readonly PROXY_HOST="egress-proxy"
readonly PROXY_PORT=3128
# compose depends_on waits for the container, not for squid to listen. Each
# attempt takes at least a second, so the attempt count is capped at the same
# value; that keeps the limit effective when sleep is stubbed in tests.
readonly ANCHOR_WAIT_MAX_SECONDS=30

readonly -a HOST_TARGET_RANGES=(
	"10.0.0.0/8"
	"100.64.0.0/10"
	"169.254.0.0/16"
	"172.16.0.0/12"
	"192.168.0.0/16"
)

# Ranges that must never appear in allowCidrs. 100.64.0.0/10 (Tailscale CGNAT)
# is the lateral movement risk on the host side.
readonly -a FORBIDDEN_CIDRS=(
	"0.0.0.0/8"
	"10.0.0.0/8"
	"100.64.0.0/10"
	"127.0.0.0/8"
	"169.254.0.0/16"
	"172.16.0.0/12"
	"192.168.0.0/16"
	"224.0.0.0/4"
	"240.0.0.0/4"
)

# --- output helpers ----------------------------------------------------------

info() {
	local IFS=' '
	printf '%s\n' "[firewall] $*"
}
warn() {
	local IFS=' '
	printf '%s\n' "[firewall] WARNING: $*" >&2
}
err() {
	local IFS=' '
	printf '%s\n' "[firewall] ERROR: $*" >&2
}

# Renders an array for a human readable message. The global IFS is $'\n\t', so
# "${arr[*]}" at a call site would join the elements with newlines.
join_sp() {
	local IFS=' '
	printf '%s' "$*"
}

# Same, with ", " between the items.
#
# Joined by hand rather than through IFS: "${arr[*]}" uses only the FIRST
# character of IFS, so an IFS of ", " would separate with a bare comma.
join_comma() {
	local out="" item
	for item in "$@"; do
		[ -z "$out" ] || out="$out, "
		out="$out$item"
	done
	printf '%s' "$out"
}

# First line of a multi-line string.
#
# Deliberately not `... | head -n1`: head closes the pipe after one line, the
# writer upstream dies of SIGPIPE, and under `set -o pipefail` that takes the
# whole command substitution - and with `set -e`, the script - down with it.
first_line() {
	printf '%s' "${1%%$'\n'*}"
}

die() {
	err "$*"
	exit 1
}

# --- state -------------------------------------------------------------------

CONFIG_FILE=""
RESOLV_CONF="$DEFAULT_RESOLV_CONF"
MODE="enforce"
# Initial value for a run with no config file; it has to agree with what an
# omitted `layer` means in a version 2 config.
LAYER="l7"
APPLY_PHASE=0
IPV6_CONTROL=0
AUDIT_RECORDER=1
declare -a RESOLVERS=()

# The `profile` field as written, before bundle names are expanded.
declare -a PROFILE_INPUT=()

# Filled in by resolve_profile: the selected bundles and their domains, both in
# PROFILE_BUNDLE_NAMES order with duplicates removed.
declare -a PROFILE_BUNDLES=()
declare -a PROFILE_DOMAINS=()

declare -a CFG_DOMAINS=()
# allowDomains values that carry a port or are an IPv4 address (version 2, l7
# only), kept apart from CFG_DOMAINS so no name-only consumer sees them.
declare -a CFG_PORT_RAW=()
declare -a CFG_PORT_PAIRS=()
declare -a CFG_CIDRS=()
declare -a CFG_HOST_PORTS=()
# Inbound is closed unless this is set: README "inbound は既定で閉じています（`sshdPort`）".
SSHD_PORT=""
HOST_GATEWAY=""
declare -a HOST_TARGETS=()

# The resolved address of PROXY_HOST. Empty when the layer is l3, or when l7
# resolution has not run yet.
PROXY_TARGET=""

# --- fail closed -------------------------------------------------------------

emit_panic_filter() {
	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT DROP [0:0]"
	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"
	if [ -n "$SSHD_PORT" ]; then
		printf '%s\n' "-A INPUT -p tcp --dport $SSHD_PORT -j ACCEPT"
		printf '%s\n' "-A OUTPUT -p tcp --sport $SSHD_PORT -m conntrack --ctstate ESTABLISHED -j ACCEPT"
	fi
	printf '%s\n' "COMMIT"
}

emit_panic_filter6() {
	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT DROP [0:0]"
	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"
	printf '%s\n' "COMMIT"
}

on_exit() {
	local rc=$?
	trap - EXIT
	if [ "$rc" -eq 0 ]; then
		exit 0
	fi
	set +e
	if [ "$APPLY_PHASE" = "1" ]; then
		err "applying panic policy (egress DROP) after failure"
		emit_panic_filter | iptables-restore 2>/dev/null
		# Unconditional: a failure before the IPv6 check runs would otherwise leave IPv6
		# untouched. A missing ip6tables makes this a no-op.
		emit_panic_filter6 | ip6tables-restore 2>/dev/null
		ipset destroy "$SET_V4_STAGING" 2>/dev/null
	fi
	exit "$rc"
}

# --- generic validation helpers ---------------------------------------------

ipv4_to_int() {
	local IFS=.
	# shellcheck disable=SC2086 # deliberate split of a validated dotted quad
	set -- $1
	printf '%s\n' "$((($1 << 24) + ($2 << 16) + ($3 << 8) + $4))"
}

# Leading zeros are rejected: bash arithmetic would read "010" as octal, which
# turns a validation check into a silently different value.
is_ipv4() {
	local ip="$1" octet
	local quad='(0|[1-9][0-9]{0,2})'
	[[ "$ip" =~ ^$quad\.$quad\.$quad\.$quad$ ]] || return 1
	local IFS=.
	for octet in $ip; do
		[ "$octet" -le 255 ] || return 1
	done
	return 0
}

is_forbidden_ipv4() {
	local ip="$1" forbidden f_net f_len
	for forbidden in "${FORBIDDEN_CIDRS[@]}"; do
		f_net="${forbidden%/*}"
		f_len="${forbidden#*/}"
		if ranges_overlap "$ip" 32 "$f_net" "$f_len"; then
			return 0
		fi
	done
	return 1
}

is_plausible_host_address() {
	local ip="$1" range r_net r_len
	for range in "${HOST_TARGET_RANGES[@]}"; do
		r_net="${range%/*}"
		r_len="${range#*/}"
		if ranges_overlap "$ip" 32 "$r_net" "$r_len"; then
			return 0
		fi
	done
	return 1
}

# ranges_overlap <net_a> <len_a> <net_b> <len_b>
ranges_overlap() {
	local a_start a_end b_start b_end
	a_start="$(ipv4_to_int "$1")"
	b_start="$(ipv4_to_int "$3")"
	a_end=$((a_start + (1 << (32 - $2)) - 1))
	b_end=$((b_start + (1 << (32 - $4)) - 1))
	[ "$a_start" -le "$b_end" ] && [ "$b_start" -le "$a_end" ]
}

# A domain must be plain ASCII host syntax. Wildcards are rejected outright:
# `*.example.com` is conventionally read as excluding the apex, so giving it an
# apex-including meaning would reach further than what was written. See README
# "ワイルドカードドメインは使えません".
validate_domain() {
	local d="$1"
	[ -n "$d" ] || return 1
	[ "${#d}" -le 253 ] || return 1
	[[ "$d" == *"*"* ]] && return 1
	[[ "$d" =~ ^[a-zA-Z0-9.-]+$ ]] || return 1
	[[ "$d" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]] || return 1
	return 0
}

validate_domain_v2() {
	local d="$1"
	if [ "${d:0:1}" = "." ]; then
		validate_domain "${d:1}"
		return $?
	fi
	validate_domain "$d"
}

validate_cidr() {
	local cidr="$1" net len forbidden f_net f_len
	[[ "$cidr" =~ ^[0-9.]+/[1-9][0-9]?$ ]] || return 1
	net="${cidr%/*}"
	len="${cidr#*/}"
	is_ipv4 "$net" || return 1
	[ "$len" -ge 8 ] && [ "$len" -le 32 ] || return 1
	for forbidden in "${FORBIDDEN_CIDRS[@]}"; do
		f_net="${forbidden%/*}"
		f_len="${forbidden#*/}"
		if ranges_overlap "$net" "$len" "$f_net" "$f_len"; then
			return 1
		fi
	done
	return 0
}

validate_port() {
	[[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] || return 1
	[ "$1" -le 65535 ]
}

# validate_port refuses a leading zero on purpose: bash arithmetic would read
# 05432 as octal, so the check and everything after it could disagree on the
# number.
parse_port_entry() {
	local entry="$1" host port lo hi kind spec
	local colons="${entry//[^:]/}"
	[ "${#colons}" -le 1 ] ||
		die "rejected allowDomains entry: $entry - IPv6 addresses are not supported"
	if [ "${#colons}" -eq 1 ]; then
		host="${entry%%:*}"
		port="${entry#*:}"
		if [[ "$port" == *-* ]]; then
			lo="${port%%-*}"
			hi="${port#*-}"
			{ validate_port "$lo" && validate_port "$hi" && [ "$lo" -le "$hi" ]; } ||
				die "rejected allowDomains entry: $entry - the port range must be low-high, each 1-65535 without a leading zero, low not above high"
		else
			validate_port "$port" ||
				die "rejected allowDomains entry: $entry - the port must be 1-65535 without a leading zero"
		fi
		spec="$port"
	else
		host="$entry"
		spec="default"
	fi
	if is_ipv4 "$host"; then
		is_forbidden_ipv4 "$host" &&
			die "rejected allowDomains entry: $entry - a private, loopback, link-local or reserved address cannot be allowed; the proxy refuses it regardless"
		kind="ip"
	else
		validate_domain_v2 "$host" || die "rejected allowDomains entry: $entry"
		kind="name"
	fi
	CFG_PORT_RAW+=("$entry")
	CFG_PORT_PAIRS+=("$kind $host $spec")
}

# --- base profile selection --------------------------------------------------

resolve_profile() {
	PROFILE_BUNDLES=()
	PROFILE_DOMAINS=()

	local -a requested=()
	local name
	for name in "${PROFILE_INPUT[@]:-}"; do
		[ -n "$name" ] || continue
		# Its own message: "unknown profile: default" would read as a spelling mistake
		# rather than a concept that is gone.
		[ "$name" != "default" ] ||
			die "profile \"default\" no longer exists; list the bundles this project actually needs, e.g. \"profile\": [\"anthropic\", \"npm\", \"github\"]. Available bundles: $(join_comma "${PROFILE_BUNDLE_NAMES[@]}"). Omitting profile now selects no base profile at all."
		# The lookup is the validator: a name with no bundle behind it would otherwise
		# silently contribute nothing.
		bundle_domains "$name" >/dev/null ||
			die "unknown profile: $name (available bundles: $(join_comma "${PROFILE_BUNDLE_NAMES[@]}"))"
		requested+=("$name")
	done

	local bundle req domain
	for bundle in "${PROFILE_BUNDLE_NAMES[@]}"; do
		for req in "${requested[@]:-}"; do
			[ "$req" = "$bundle" ] || continue
			PROFILE_BUNDLES+=("$bundle")
			while read -r domain; do
				[ -n "$domain" ] || continue
				PROFILE_DOMAINS+=("$domain")
			done < <(bundle_domains "$bundle")
			break
		done
	done

	info "base profile: $(profile_label)"
	return 0
}

profile_label() {
	if [ "${#PROFILE_BUNDLES[@]}" -eq 0 ]; then
		printf '%s' "(none)"
		return 0
	fi
	join_comma "${PROFILE_BUNDLES[@]}"
}

# profile_has_bundle <name>
profile_has_bundle() {
	local want="$1" bundle
	for bundle in "${PROFILE_BUNDLES[@]:-}"; do
		[ "$bundle" = "$want" ] && return 0
	done
	return 1
}

# The one domain whose failure to resolve means the container has no working
# network, rather than that one service is having a bad day.
#
# The anchor is the first domain the selected bundles contribute, falling back to
# the first configured domain when no bundle is selected at all. Both lists are
# in a fixed order, so the anchor is a property of the configuration and not of
# the run.
#
# A leading dot entry is passed over: it spells a zone rather than a DNS name,
# so it can never answer, and anchoring on it would panic a policy that is
# working.
#
# Prints nothing when there is no domain to anchor on. That is a legitimate
# configuration - CIDRs and host ports only, or nothing but leading dot entries
# - so the callers skip the check rather than fail it.
anchor_domain() {
	if [ "${#PROFILE_DOMAINS[@]}" -gt 0 ]; then
		printf '%s' "${PROFILE_DOMAINS[0]}"
		return 0
	fi
	local domain
	for domain in "${CFG_DOMAINS[@]:-}"; do
		[ -n "$domain" ] || continue
		[ "${domain:0:1}" = "." ] && continue
		printf '%s' "$domain"
		return 0
	done
	return 0
}

# --- configuration -----------------------------------------------------------

# assert_config_is_root_owned <path>
#
# Catches the realistic misconfiguration - a workspace file bind mounted over
# /etc/egress-guard/firewall.json - before it becomes policy. The containing
# directory is checked too: a directory the unprivileged user can write to lets
# it unlink the file and put its own there.
#
# This is not a defence against a racing attacker: the file is opened again by
# stat and by every jq invocation, and bash cannot hold an fd across all reads.
assert_config_is_root_owned() {
	local path="$1" dir uid mode
	[ -n "$path" ] || return 0

	# Symlinks are resolved by stat, so a root owned link pointing at a file the
	# user controls would pass every check below.
	[ ! -L "$path" ] ||
		die "$path must not be a symlink"

	dir="$(dirname "$path")"
	uid="$(stat -c %u "$dir")"
	[ "$uid" = "0" ] ||
		die "$dir must be owned by root (found uid $uid); a writable directory lets the file be replaced"
	mode="$(stat -c %a "$dir")"
	[ "$((0${mode} & 022))" -eq 0 ] ||
		die "$dir must not be group or world writable (mode $mode)"

	uid="$(stat -c %u "$path")"
	[ "$uid" = "0" ] ||
		die "$path must be owned by root (found uid $uid). It is the enforced policy; the writable copy belongs in the repo and takes effect on image rebuild."

	mode="$(stat -c %a "$path")"
	[ "$((0${mode} & 022))" -eq 0 ] ||
		die "$path must not be group or world writable (mode $mode)"
	return 0
}

read_config() {
	if [ -z "$CONFIG_FILE" ]; then
		info "no firewall.json found, using base profile only"
		resolve_profile
		return 0
	fi

	local size
	size="$(stat -c %s "$CONFIG_FILE")"
	[ "$size" -le "$MAX_CONFIG_BYTES" ] ||
		die "$CONFIG_FILE is larger than $MAX_CONFIG_BYTES bytes"

	info "reading $CONFIG_FILE"

	jq -e . "$CONFIG_FILE" >/dev/null 2>&1 || die "$CONFIG_FILE is not valid JSON"
	jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null ||
		die "$CONFIG_FILE must contain a JSON object"

	# Control characters have to die here, before any value is read into a shell
	# variable. `jq -r` writes a JSON \u0000 escape out as a real NUL byte, which
	# neither command substitution nor `read` can carry, and a newline or tab splits
	# one entry into two at `read`. The validators would then judge a string the
	# file does not contain, so the value a human reviews in the diff would no longer
	# be the value that ends up in the ipset. Keys are checked too: a NUL in one
	# passes the unknown field gate below and the field is silently absent.
	jq -e '
		([.. | strings] + [paths | .[] | strings])
		| all(explode | all(. > 31 and . != 127))
	' "$CONFIG_FILE" >/dev/null ||
		die "$CONFIG_FILE contains a control character in a string or field name; these are invisible in a diff and are dropped before validation, so what you review would not be what takes effect"

	local key
	while read -r key; do
		case "$key" in
		version | layer | profile | mode | allowDomains | allowCidrs | allowHostPorts | sshdPort) ;;
		*) die "unknown field in $CONFIG_FILE: $key" ;;
		esac
	done < <(jq -r 'keys[]' "$CONFIG_FILE")

	jq -e '
		((.version | type) == "number")
		and ((.version | floor) == .version)
		and ((.layer == null) or ((.layer | type) == "string"))
		and ((.profile // [])
			| if type == "string" then . != ""
				elif type == "array" then all(.[]; (type == "string") and (. != ""))
				else false end)
		and ((.mode // "enforce") | . == "enforce" or . == "audit")
		and ((.allowDomains // []) | (type == "array") and all(.[]; type == "string"))
		and ((.allowCidrs // []) | (type == "array") and all(.[]; type == "string"))
		and ((.allowHostPorts // []) | (type == "array")
			and all(.[]; (type == "number") and (floor == .)))
		and ((.sshdPort == null)
			or (((.sshdPort | type) == "number") and ((.sshdPort | floor) == .sshdPort)))
	' "$CONFIG_FILE" >/dev/null || die "$CONFIG_FILE does not match the schema"

	local version
	version="$(jq -r '.version' "$CONFIG_FILE")"
	case "$version" in
	1 | 2) ;;
	*) die "unsupported schema version: $version (supported: $(join_comma "${SUPPORTED_SCHEMA_VERSIONS[@]}"))" ;;
	esac

	if [ "$(jq 'has("layer")' "$CONFIG_FILE")" = "true" ] && [ "$version" != "2" ]; then
		die "the layer field is only accepted when version is 2 (found version $version)"
	fi
	if [ "$version" = "2" ]; then
		LAYER="$(jq -r '.layer // "l7"' "$CONFIG_FILE")"
		case "$LAYER" in
		l7 | l3) ;;
		*) die "unknown layer: $LAYER (expected l7 or l3)" ;;
		esac
	else
		LAYER="l3"
	fi

	if [ "$LAYER" = "l3" ]; then
		warn "layer l3 cannot express a leading dot domain (matches the domain and every subdomain) or a host whose address changes over time; both need layer l7 (the default)"
	fi

	PROFILE_INPUT=()
	local entry
	while read -r entry; do
		PROFILE_INPUT+=("$entry")
	done < <(jq -r '
		(.profile // [])
		| if type == "array" then .[] else . end
	' "$CONFIG_FILE")

	MODE="$(jq -r '.mode // "enforce"' "$CONFIG_FILE")"

	while read -r entry; do
		# An empty entry is a value the author wrote, unlike an empty CONFIG_FILE path,
		# so skipping it silently would accept an invalid config.
		[ -n "$entry" ] || die "rejected allowDomains entry: an empty string is not a valid host name"
		# Worth its own message: "rejected: *.example.com" on its own reads like a
		# syntax complaint, and the author needs to know what to write instead.
		if [[ "$entry" == *"*"* ]]; then
			# Where to look for the hosts actually needed differs by layer: l3 records
			# blocked destinations in an ipset; under l7 audit is a proxy behaviour and the
			# record is in the proxy's own log.
			if [ "$LAYER" = "l7" ]; then
				die "rejected allowDomains entry: $entry - wildcards are not supported. Write a leading dot instead: .example.com matches the domain and every subdomain beneath it. Run in audit mode and read the proxy sidecar's log to find out which hosts you actually need."
			else
				die "rejected allowDomains entry: $entry - wildcards are not supported. Write a leading dot instead: .example.com matches the domain and every subdomain beneath it. Run in audit mode and read ipset $SET_V4_AUDIT to find out which hosts you actually need."
			fi
		fi
		if [[ "$entry" == *:* ]] || is_ipv4 "$entry"; then
			[ "$version" = "2" ] ||
				die "rejected allowDomains entry: $entry - a port or an IPv4 address is only accepted when version is 2"
			[ "$LAYER" = "l7" ] ||
				die "rejected allowDomains entry: $entry - a port or an IPv4 address cannot be honoured under the l3 layer. Use allowCidrs for an address, or select l7 (the default)."
			parse_port_entry "$entry"
			continue
		fi
		if [ "$version" = "2" ]; then
			validate_domain_v2 "$entry" || die "rejected allowDomains entry: $entry"
			if [ "${entry:0:1}" = "." ] && [ "$LAYER" = "l3" ]; then
				die "rejected allowDomains entry: $entry - a leading dot cannot be honoured under the l3 layer, which has no way to enumerate a zone's subdomains. List the subdomains individually, or select l7 (the default)."
			fi
		else
			validate_domain "$entry" || die "rejected allowDomains entry: $entry"
		fi
		CFG_DOMAINS+=("$entry")
	done < <(jq -r '(.allowDomains // [])[]' "$CONFIG_FILE")

	while read -r entry; do
		[ -n "$entry" ] || die "rejected allowCidrs entry: an empty string is not a valid CIDR"
		validate_cidr "$entry" ||
			die "rejected allowCidrs entry: $entry (too broad, private, or malformed)"
		CFG_CIDRS+=("$entry")
	done < <(jq -r '(.allowCidrs // [])[]' "$CONFIG_FILE")

	while read -r entry; do
		[ -n "$entry" ] || continue
		validate_port "$entry" || die "rejected allowHostPorts entry: $entry"
		CFG_HOST_PORTS+=("$entry")
	done < <(jq -r '(.allowHostPorts // [])[]' "$CONFIG_FILE")

	SSHD_PORT="$(jq -r '.sshdPort // empty' "$CONFIG_FILE")"
	if [ -n "$SSHD_PORT" ]; then
		validate_port "$SSHD_PORT" || die "rejected sshdPort: $SSHD_PORT"
	fi

	# Last, so that a bundle name nobody recognises is reported after the fields
	# that can be checked without knowing what a bundle is.
	resolve_profile

	info "config ok: mode=$MODE domains=${#CFG_DOMAINS[@]} cidrs=${#CFG_CIDRS[@]} hostPorts=${#CFG_HOST_PORTS[@]}"
	return 0
}

# --- environment checks ------------------------------------------------------

have_ip6tables() {
	command -v ip6tables >/dev/null 2>&1 &&
		command -v ip6tables-restore >/dev/null 2>&1 &&
		ip6tables -L -n >/dev/null 2>&1
}

# The kernel exposes /proc/net/if_inet6 only when the IPv6 stack is loaded, and
# an empty file means not even a link local address exists.
ipv6_stack_active() {
	[ -e /proc/net/if_inet6 ] || return 1
	[ -s /proc/net/if_inet6 ]
}

# A missing ip6tables is NOT evidence that IPv6 is unreachable: the binary can
# be absent, or the nft backend broken, while the stack routes traffic happily.
# Skipping is only safe when the stack itself is gone.
require_ipv6_control() {
	if have_ip6tables; then
		IPV6_CONTROL=1
		return 0
	fi
	if ipv6_stack_active; then
		die "IPv6 is active but ip6tables is unusable; refusing to leave IPv6 egress unfiltered"
	fi
	IPV6_CONTROL=0
	warn "IPv6 stack is not present in this container; skipping ip6tables"
}

# Catches the honest misconfiguration - the sudoers entry pointing into a
# directory the unprivileged user can write to, with node_modules the classic
# mistake. Against a deliberately planted script it proves nothing: the planted
# copy would not contain the check.
#
# Only meaningful under sudo. A root shell running the script straight from a
# checkout is a development case, not a deployment.
assert_script_is_root_owned() {
	[ -n "${SUDO_USER:-}${SUDO_UID:-}" ] || return 0

	local path uid mode
	path="${BASH_SOURCE[0]}"
	[ -e "$path" ] || return 0

	uid="$(stat -c %u "$path")"
	[ "$uid" = "0" ] ||
		die "$path must be owned by root (found uid $uid). The sudoers entry points at a file the unprivileged user can write, which is a privilege escalation path: copy the script to /usr/local/bin at image build time."

	mode="$(stat -c %a "$path")"
	[ "$((0${mode} & 022))" -eq 0 ] ||
		die "$path must not be group or world writable (mode $mode)"
	return 0
}

require_root() {
	[ "$(id -u)" -eq 0 ] || die "must run as root (sudo /usr/local/bin/$SCRIPT_NAME)"
}

require_commands() {
	local cmd
	for cmd in iptables iptables-restore ipset jq curl dig ip; do
		command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
	done
	command -v aggregate >/dev/null 2>&1 || warn "aggregate not found, GitHub ranges will not be compacted"
}

# The resolvers come from resolv.conf, not a constant: 127.0.0.11 only appears
# on user defined networks. See README "DNS リゾルバ".
#
# resolv.conf is root owned and written by Docker; the unprivileged user cannot
# point this at a resolver of its choosing. Addresses are validated anyway
# before they reach iptables.
detect_resolvers() {
	local addr declared=0

	while read -r addr; do
		declared=$((declared + 1))
		is_ipv4 "$addr" || continue
		RESOLVERS+=("$addr")
	done < <(awk '$1 == "nameserver" { print $2 }' "$RESOLV_CONF" 2>/dev/null)

	if [ "${#RESOLVERS[@]}" -eq 0 ]; then
		if [ "$declared" -gt 0 ]; then
			die "$RESOLV_CONF declares only non-IPv4 nameservers; IPv6 egress is dropped by design, so name resolution would break"
		fi
		die "no nameserver found in $RESOLV_CONF; refusing to run without a resolver to pin DNS to"
	fi

	local resolver
	for resolver in "${RESOLVERS[@]}"; do
		if [ "$resolver" = "$DOCKER_EMBEDDED_RESOLVER" ]; then
			info "DNS pinned to the Docker embedded resolver ($resolver)"
			return 0
		fi
	done

	# Reachable over the network rather than through the container's own
	# namespace, so it is worth saying out loud.
	warn "DNS pinned to $(join_sp "${RESOLVERS[@]}") (not the Docker embedded resolver)."
	warn "This container is not on a user defined Docker network. See the README for the stronger setup."
}

# --- allowlist construction --------------------------------------------------

# The rules reference the live set only by name; it is rebuilt in a staging set
# and swapped in, so nothing observes a partially populated allowlist and
# repeated runs converge.
prepare_allowset() {
	# On the very first run the live set has to exist before any rule can reference
	# it. Creating it empty is harmless: the rules are not installed until after
	# the swap.
	ipset create -exist "$SET_V4" hash:net family inet maxelem 262144
	ipset destroy "$SET_V4_STAGING" 2>/dev/null || true
	ipset create "$SET_V4_STAGING" hash:net family inet maxelem 262144

	# Under l7 the proxy's own log records blocked names (see squid.conf) and the
	# final table never references this ipset. DNS attempts at unassigned resolvers
	# are still logged via the fw-dns-drop: LOG rule (emit_dns_pinning) but not added
	# to a set: the proxy never sees port 53 traffic.
	if [ "$LAYER" = "l7" ]; then
		AUDIT_RECORDER=0
		return 0
	fi

	if ! ipset create -exist "$SET_V4_AUDIT" hash:ip family inet \
		timeout "$AUDIT_TIMEOUT" maxelem 65536 2>/dev/null; then
		warn "could not create $SET_V4_AUDIT; blocked destinations will not be recorded"
		AUDIT_RECORDER=0
	fi
}

commit_allowset() {
	ipset swap "$SET_V4_STAGING" "$SET_V4"
	ipset destroy "$SET_V4_STAGING"
}

allowset_add() {
	local entry="$1"
	ipset add -exist "$SET_V4_STAGING" "$entry"
}

# resolve_domain <name> -> prints validated IPv4 addresses, one per line
resolve_domain() {
	local name="$1" out=""
	out="$(dig +short +time=2 +tries=1 A "$name" 2>/dev/null || true)"
	if [ -z "$out" ] && command -v getent >/dev/null 2>&1; then
		out="$(getent ahostsv4 "$name" 2>/dev/null | awk '{print $1}' | sort -u || true)"
	fi
	local ip
	while read -r ip; do
		[ -n "$ip" ] || continue
		is_ipv4 "$ip" || continue
		printf '%s\n' "$ip"
	done < <(printf '%s\n' "$out")
}

# add_domain <name> -> 0 when at least one address was added
add_domain() {
	local name="$1" added=0 rejected=0 ip

	# A leading dot spells a zone, not a DNS name, so nothing answers for the
	# string itself. Asking anyway warns on every run that the entry was skipped
	# while the proxy ACL is enforcing it. Nothing is lost by not asking: only l7
	# accepts the form, and l7 keeps no domain addresses in the set.
	if [ "${name:0:1}" = "." ]; then
		info "$name is allowed by the proxy ACL (the domain and every subdomain beneath it); not a DNS name, so it is not resolved"
		return 1
	fi

	# Under l7 the proxy ACL carries name based policy, and dev side resolution of
	# a plain name buys nothing. A dev that cannot resolve external names (an
	# internal only Docker network, for instance) would otherwise warn "failed to
	# resolve" for every such name on every run.
	if [ "$LAYER" = "l7" ]; then
		return 1
	fi

	while read -r ip; do
		if is_forbidden_ipv4 "$ip"; then
			warn "$name resolved to $ip, which is in a forbidden range; that address is not allowed"
			rejected=1
			continue
		fi
		allowset_add "$ip"
		added=1
	done < <(resolve_domain "$name")

	if [ "$added" = "0" ]; then
		if [ "$rejected" = "1" ]; then
			warn "$name resolved only to forbidden addresses, skipping"
		else
			warn "failed to resolve $name, skipping"
		fi
		return 1
	fi
	info "allowed $name"
	return 0
}

add_github_meta_ranges() {
	local meta cidr count=0
	meta="$(curl -fsS --connect-timeout 5 --max-time 15 https://api.github.com/meta 2>/dev/null || true)"

	if [ -z "$meta" ] || ! jq -e '.web and .api and .git' >/dev/null 2>&1 <<<"$meta"; then
		warn "GitHub meta API unavailable; only the DNS resolved GitHub hosts are allowed"
		return 0
	fi

	# The jq filter selects the address family only: `^[0-9]` alone would let
	# 2606:...-style IPv6 prefixes through, and it is not a validator - a string
	# like 999999999999999999.1.1.1/32 passes it too.
	#
	# The extraction is read into a variable first: as a process substitution
	# feeding `while read`, a jq that died halfway just ended the loop, and the run
	# reported the ranges it did get as though that were all of them.
	local raw jq_rc=0
	raw="$(printf '%s' "$meta" |
		jq -r '(.web + .api + .git)[] | select(type == "string") | select(test("^[0-9]+[.]"))')" ||
		jq_rc=$?
	if [ "$jq_rc" -ne 0 ]; then
		warn "the GitHub meta response could not be read to the end; allowing only the ranges that were readable"
	fi

	# validate_cidr runs BEFORE aggregate: aggregate is an external command with
	# build-dependent behaviour, and input it does not understand makes the outcome
	# depend on which one is installed.
	local -a ranges=()
	local rejected=0
	while read -r cidr; do
		[ -n "$cidr" ] || continue
		if validate_cidr "$cidr"; then
			ranges+=("$cidr")
		else
			rejected=$((rejected + 1))
		fi
	done <<<"$raw"

	local compacted
	if [ "${#ranges[@]}" -eq 0 ]; then
		compacted=""
	elif command -v aggregate >/dev/null 2>&1; then
		local agg_rc=0
		compacted="$(printf '%s\n' "${ranges[@]}" | aggregate -q)" || agg_rc=$?
		if [ "$agg_rc" -ne 0 ]; then
			warn "aggregate failed on the GitHub meta ranges; allowing them uncompacted"
			compacted="$(printf '%s\n' "${ranges[@]}")"
		fi
	else
		compacted="$(printf '%s\n' "${ranges[@]}")"
	fi

	while read -r cidr; do
		[ -n "$cidr" ] || continue
		if validate_cidr "$cidr"; then
			ipset add -exist "$SET_V4" "$cidr"
			count=$((count + 1))
		else
			rejected=$((rejected + 1))
		fi
	done <<<"$compacted"

	info "allowed $count GitHub ranges from the meta API"
	if [ "$rejected" -gt 0 ]; then
		warn "$rejected GitHub meta entries did not pass CIDR validation and were not allowed"
	fi
}

# Runs under the bootstrap policy, which permits only the assigned resolvers.
# Under l7 no name is resolved here; only allowCidrs are added.
build_allowlist() {
	local domain anchor resolved_anchor=0
	anchor="$(anchor_domain)"

	for domain in "${PROFILE_DOMAINS[@]:-}"; do
		[ -n "$domain" ] || continue
		if add_domain "$domain"; then
			[ "$domain" = "$anchor" ] && resolved_anchor=1
		fi
	done

	for domain in "${CFG_DOMAINS[@]:-}"; do
		[ -n "$domain" ] || continue
		if add_domain "$domain"; then
			[ "$domain" = "$anchor" ] && resolved_anchor=1
		fi
	done

	# Checked after both lists rather than after the base profile, because with
	# no bundle selected the anchor comes from allowDomains and does not exist
	# yet at the earlier point. Under l7 nothing is resolved here, and liveness is
	# shown by verify_anchor_reachable through the proxy instead.
	if [ "$LAYER" != "l7" ]; then
		if [ -n "$anchor" ]; then
			[ "$resolved_anchor" = "1" ] ||
				die "the anchor domain did not resolve ($anchor); the container has no working network"
		else
			# A policy of nothing but CIDRs, host ports and leading dot entries has no
			# name to resolve, so there is no way to tell a dead network from an empty
			# allowlist. Saying so is better than inventing a domain to probe.
			warn "no domain to anchor on, so DNS liveness could not be checked"
		fi
	elif [ -z "$anchor" ]; then
		warn "no domain to anchor on, so DNS liveness could not be checked"
	fi

	local cidr
	for cidr in "${CFG_CIDRS[@]:-}"; do
		[ -n "$cidr" ] || continue
		allowset_add "$cidr"
		info "allowed $cidr"
	done
}

# --- rule application --------------------------------------------------------

# log_line <chain> <prefix> [match...]
#
# The match has to be repeated from the rule being logged. A LOG rule with no
# match logs every packet on the chain and burns the rate limit on ordinary
# traffic, which hides the very drops it is meant to record.
log_line() {
	local chain="$1" prefix="$2"
	shift 2
	# The global IFS is $'\n\t', so "$*" would join the match with newlines and
	# split one rule across several lines. Join with spaces explicitly.
	local IFS=' '
	local match=""
	[ "$#" -gt 0 ] && match="$* "
	printf '%s\n' "-A $chain ${match}-m limit --limit $LOG_LIMIT --limit-burst $LOG_BURST -j LOG --log-prefix \"$prefix\" --log-level 4"
}

# emit_dns_pinning <with_recorder>
emit_dns_pinning() {
	local with_recorder="$1"

	# Only the assigned resolvers may be queried; port 53 to anywhere else is a
	# tunnelling attempt. A query to the Docker embedded resolver is DNAT'ed in nat
	# OUTPUT before the filter table sees it, so the `lo` rule accepts it and the
	# explicit rule below only matters for a resolver that is not the embedded one.
	local resolver
	for resolver in "${RESOLVERS[@]}"; do
		printf '%s\n' "-A OUTPUT -d $resolver/32 -p udp --dport 53 -j ACCEPT"
		printf '%s\n' "-A OUTPUT -d $resolver/32 -p tcp --dport 53 -j ACCEPT"
	done

	if [ "$with_recorder" = "1" ]; then
		printf '%s\n' "-A OUTPUT -p udp --dport 53 -j SET --add-set $SET_V4_AUDIT dst --exist"
		printf '%s\n' "-A OUTPUT -p tcp --dport 53 -j SET --add-set $SET_V4_AUDIT dst --exist"
	fi

	log_line OUTPUT "fw-dns-drop: " -p udp --dport 53
	printf '%s\n' "-A OUTPUT -p udp --dport 53 -j DROP"
	log_line OUTPUT "fw-dns-drop: " -p tcp --dport 53
	printf '%s\n' "-A OUTPUT -p tcp --dport 53 -j DROP"
}

emit_bootstrap_v4() {
	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT DROP [0:0]"
	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"
	# No recorder here. The SET target depends on an optional kernel module, and
	# a rejected bootstrap transaction is fatal - the final table has a fallback,
	# this one does not.
	emit_dns_pinning 0
	printf '%s\n' "-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
	printf '%s\n' "-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
	if [ -n "$SSHD_PORT" ]; then
		printf '%s\n' "-A INPUT -p tcp --dport $SSHD_PORT -m conntrack --ctstate NEW -j ACCEPT"
	fi
	printf '%s\n' "COMMIT"
}

emit_filter_v4() {
	if [ "$LAYER" = "l7" ]; then
		emit_filter_v4_l7
	else
		emit_filter_v4_l3
	fi
}

emit_filter_v4_l3() {
	local out_policy="DROP"
	[ "$MODE" = "audit" ] && out_policy="ACCEPT"

	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT $out_policy [0:0]"

	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"

	# DNS pinning comes before the generic ESTABLISHED accept on purpose: a
	# conntrack entry created before this script ran would otherwise keep an
	# external DNS tunnel alive across the policy change.
	emit_dns_pinning "$AUDIT_RECORDER"

	printf '%s\n' "-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
	printf '%s\n' "-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"

	if [ -n "$SSHD_PORT" ]; then
		printf '%s\n' "-A INPUT -p tcp --dport $SSHD_PORT -m conntrack --ctstate NEW -j ACCEPT"
	fi

	# Host gateway is closed by default; the host carries the Tailscale network
	# so a blanket allow would be a lateral movement path.
	if [ "${#CFG_HOST_PORTS[@]}" -gt 0 ] && [ "${#HOST_TARGETS[@]}" -gt 0 ]; then
		local target port
		for target in "${HOST_TARGETS[@]}"; do
			for port in "${CFG_HOST_PORTS[@]}"; do
				printf '%s\n' "-A OUTPUT -d $target/32 -p tcp --dport $port -j ACCEPT"
			done
		done
	fi

	printf '%s\n' "-A OUTPUT -m set --match-set $SET_V4 dst -j ACCEPT"

	# Non-terminating: the packet carries on to the LOG/REJECT rules below, so the
	# set ends up holding exactly the destinations that got past the allowlist.
	if [ "$AUDIT_RECORDER" = "1" ]; then
		printf '%s\n' "-A OUTPUT -j SET --add-set $SET_V4_AUDIT dst --exist"
	fi

	if [ "$MODE" = "audit" ]; then
		log_line OUTPUT "fw-audit: "
	else
		log_line OUTPUT "fw-drop: "
		printf '%s\n' "-A OUTPUT -j REJECT --reject-with icmp-admin-prohibited"
	fi

	printf '%s\n' "COMMIT"
}

# `mode` does not reach this function: under l7 audit is a proxy behaviour
# (allow and record by name, see squid.conf), and OUTPUT never becomes ACCEPT
# here, so a connection that skips the proxy is refused in either mode. There is
# no recorder either: prepare_allowset does not create $SET_V4_AUDIT for this
# layer.
emit_filter_v4_l7() {
	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT DROP [0:0]"

	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"

	emit_dns_pinning "$AUDIT_RECORDER"

	printf '%s\n' "-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
	printf '%s\n' "-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"

	if [ -n "$SSHD_PORT" ]; then
		printf '%s\n' "-A INPUT -p tcp --dport $SSHD_PORT -m conntrack --ctstate NEW -j ACCEPT"
	fi

	if [ "${#CFG_HOST_PORTS[@]}" -gt 0 ] && [ "${#HOST_TARGETS[@]}" -gt 0 ]; then
		local target port
		for target in "${HOST_TARGETS[@]}"; do
			for port in "${CFG_HOST_PORTS[@]}"; do
				printf '%s\n' "-A OUTPUT -d $target/32 -p tcp --dport $port -j ACCEPT"
			done
		done
	fi

	# allowCidrs stay a direct iptables accept under l7: the proxy only mediates
	# names.
	printf '%s\n' "-A OUTPUT -m set --match-set $SET_V4 dst -j ACCEPT"

	if [ -n "$PROXY_TARGET" ]; then
		printf '%s\n' "-A OUTPUT -d $PROXY_TARGET/32 -p tcp --dport $PROXY_PORT -j ACCEPT"
	fi

	log_line OUTPUT "fw-drop: "
	printf '%s\n' "-A OUTPUT -j REJECT --reject-with icmp-admin-prohibited"

	printf '%s\n' "COMMIT"
}

emit_filter_v6() {
	printf '%s\n' "*filter"
	printf '%s\n' ":INPUT DROP [0:0]"
	printf '%s\n' ":FORWARD DROP [0:0]"
	printf '%s\n' ":OUTPUT DROP [0:0]"
	printf '%s\n' "-A INPUT -i lo -j ACCEPT"
	printf '%s\n' "-A OUTPUT -o lo -j ACCEPT"
	printf '%s\n' "-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"

	log_line OUTPUT "fw-drop6: "

	# REJECT rather than relying on the DROP policy: a silent DROP makes an allowed
	# host that also has an AAAA record reachable only after a timeout, because
	# address selection (RFC 6724) tries IPv6 first and how long the client waits
	# before falling back to IPv4 depends on whether it implements Happy Eyeballs.
	# The ICMPv6 is generated locally and delivered to the local socket, so nothing
	# reaches the wire. The chain policy stays DROP so that a rejected transaction
	# still fails closed.
	printf '%s\n' "-A OUTPUT -j REJECT --reject-with icmp6-adm-prohibited"
	printf '%s\n' "COMMIT"
}

close_network() {
	if [ "$IPV6_CONTROL" = "1" ]; then
		emit_filter_v6 | ip6tables-restore ||
			die "ip6tables-restore rejected the generated filter table"
	fi

	emit_bootstrap_v4 | iptables-restore ||
		die "iptables-restore rejected the bootstrap filter table"

	info "network closed; building the allowlist under the bootstrap policy"
}

# The swap happens while the bootstrap table is live, and that table does not
# reference the set, so no rule ever sees a half built allowlist.
apply_rules() {
	commit_allowset

	# The SET target is the one part of the table that depends on an optional
	# kernel module. If it is unavailable the whole transaction is rejected, so
	# fall back to a table without the recorder rather than fail the run.
	if ! emit_filter_v4 | iptables-restore 2>/dev/null; then
		if [ "$AUDIT_RECORDER" = "1" ]; then
			warn "the filter table was rejected; retrying without the blocked-destination recorder"
			AUDIT_RECORDER=0
		fi
		emit_filter_v4 | iptables-restore ||
			die "iptables-restore rejected the generated filter table"
	fi

	if [ "${#CFG_HOST_PORTS[@]}" -gt 0 ] && [ "${#HOST_TARGETS[@]}" -gt 0 ]; then
		info "allowed host $(join_sp "${HOST_TARGETS[@]}") on ports: $(join_sp "${CFG_HOST_PORTS[@]}")"
	fi
}

detect_host_gateway() {
	# awk without `exit` and no `head`: both would close the pipe early and kill
	# the writer with SIGPIPE under `set -o pipefail`.
	HOST_GATEWAY="$(first_line "$(ip route show default 2>/dev/null | awk '/^default/ {print $3}')")"
	if [ -n "$HOST_GATEWAY" ] && ! is_ipv4 "$HOST_GATEWAY"; then
		HOST_GATEWAY=""
	fi
	if [ -z "$HOST_GATEWAY" ] && [ "${#CFG_HOST_PORTS[@]}" -gt 0 ]; then
		warn "the default gateway could not be detected; falling back to $HOST_INTERNAL_NAME for allowHostPorts"
	fi
}

# Runs under the bootstrap policy: host.docker.internal comes from /etc/hosts on
# the default bridge and from the embedded resolver on a user defined network,
# and both are available there.
resolve_host_targets() {
	HOST_TARGETS=()
	[ "${#CFG_HOST_PORTS[@]}" -gt 0 ] || return 0

	[ -n "$HOST_GATEWAY" ] && HOST_TARGETS+=("$HOST_GATEWAY")

	local ip known
	while read -r ip; do
		[ -n "$ip" ] || continue
		if ! is_plausible_host_address "$ip"; then
			warn "$HOST_INTERNAL_NAME resolved to $ip, which is not a private address; refusing to open a port there"
			continue
		fi
		for known in "${HOST_TARGETS[@]}"; do
			[ "$known" = "$ip" ] && continue 2
		done
		HOST_TARGETS+=("$ip")
		info "host gateway candidate $ip ($HOST_INTERNAL_NAME)"
	done < <(resolve_domain "$HOST_INTERNAL_NAME")

	[ "${#HOST_TARGETS[@]}" -gt 0 ] ||
		die "allowHostPorts is set but neither the default gateway nor $HOST_INTERNAL_NAME could be resolved"
}

# Runs under the bootstrap policy: PROXY_HOST is a Compose service name and only
# resolves through the Docker embedded resolver. Required under l7, because
# without it the final table would have no way out at all.
resolve_proxy_target() {
	PROXY_TARGET=""
	[ "$LAYER" = "l7" ] || return 0

	local ip
	while read -r ip; do
		[ -n "$ip" ] || continue
		if ! is_plausible_host_address "$ip"; then
			warn "$PROXY_HOST resolved to $ip, which is not a private address; refusing to trust it as the proxy"
			continue
		fi
		PROXY_TARGET="$ip"
		break
	done < <(resolve_domain "$PROXY_HOST")

	[ -n "$PROXY_TARGET" ] ||
		die "layer l7 requires the $PROXY_HOST sidecar to be reachable, and it could not be resolved"
}

# L7's replacement for the anchor liveness check build_allowlist performs under
# l3: under l7 nothing is resolved and the final table accepts only the proxy,
# so a CONNECT tunnel through it is the only way left to show the anchor is
# alive. Runs after apply_rules, because the proxy accept it dials does not
# exist before then.
#
# It reads %{http_connect} rather than curl's exit status: a CA bundle problem
# exits non-zero exactly like a refused CONNECT, and only the tunnel opening is
# being checked.
verify_anchor_reachable() {
	local anchor connect_code attempt=0 started=$SECONDS
	anchor="$(anchor_domain)"
	[ -n "$anchor" ] || return 0

	while :; do
		attempt=$((attempt + 1))
		connect_code="$(curl -s -o /dev/null -w '%{http_connect}' \
			--connect-timeout 5 --max-time 15 \
			-x "$PROXY_TARGET:$PROXY_PORT" "https://$anchor/" 2>/dev/null)" || true
		[ "$connect_code" = "200" ] && break
		if [ "$connect_code" != "000" ] ||
			[ "$attempt" -ge "$ANCHOR_WAIT_MAX_SECONDS" ] ||
			[ $((SECONDS - started)) -ge "$ANCHOR_WAIT_MAX_SECONDS" ]; then
			die "the anchor domain did not answer through the proxy ($anchor); the container has no working egress"
		fi
		if [ "$attempt" = "1" ]; then
			info "the proxy is not accepting connections yet; waiting up to ${ANCHOR_WAIT_MAX_SECONDS}s for it"
		fi
		sleep 1
	done
	info "anchor reachable through the proxy ($anchor)"
}

# --- self verification -------------------------------------------------------

VERIFY_FAILED=0

verify_step() {
	local label="$1" expect="$2" # expect = pass | fail
	shift 2
	local rc=0
	"$@" >/dev/null 2>&1 || rc=$?

	if { [ "$expect" = "pass" ] && [ "$rc" -eq 0 ]; } ||
		{ [ "$expect" = "fail" ] && [ "$rc" -ne 0 ]; }; then
		info "verify OK: $label"
	else
		err "verify FAILED: $label (exit=$rc, expected $expect)"
		VERIFY_FAILED=1
	fi
}

has_global_ipv6() {
	# `grep -q` exits on the first match and would SIGPIPE the writer, so buffer
	# the output first.
	local out
	out="$(ip -6 addr show scope global 2>/dev/null || true)"
	case "$out" in
	*inet6*) return 0 ;;
	*) return 1 ;;
	esac
}

# `dig` exits 0 on NXDOMAIN and SERVFAIL alike, so exit status alone proves
# nothing. Success means an actual address came back.
dns_answers() {
	local server="$1" name="$2" out
	if [ -n "$server" ]; then
		out="$(dig +short +time=2 +tries=1 "@$server" A "$name" 2>/dev/null || true)"
	else
		out="$(dig +short +time=2 +tries=1 A "$name" 2>/dev/null || true)"
	fi
	local line
	while read -r line; do
		is_ipv4 "$line" && return 0
	done < <(printf '%s\n' "$out")
	return 1
}

# Addresses of a name that are eligible for the allowlist, i.e. exactly what
# add_domain would have installed. Self verification has to use this rather than
# resolve_domain: a domain whose answers are all in a forbidden range is a
# warn-and-continue case when the allowlist is built, so treating it as a
# verification failure here would turn the same situation into a panic.
allowlistable_addresses() {
	local name="$1" ip
	while read -r ip; do
		[ -n "$ip" ] || continue
		is_forbidden_ipv4 "$ip" && continue
		printf '%s\n' "$ip"
	done < <(resolve_domain "$name")
}

# Deliberately not "the first address must be in the set". A large CDN behind
# DNS round robin returns a different subset of its addresses on every query, so
# comparing one address picked at build time against one picked at verify time
# fails at random on a correct policy - and a failed verification takes the
# container down with it.
any_in_allowset() {
	local ip
	while read -r ip; do
		[ -n "$ip" ] || continue
		if ipset test "$SET_V4" "$ip" >/dev/null 2>&1; then
			return 0
		fi
	done < <(printf '%s\n' "$1")
	return 1
}

pick_blocked_probe() {
	local candidate ip
	for candidate in "${EGRESS_PROBES[@]}"; do
		local blocked=1 resolved=0
		while read -r ip; do
			[ -n "$ip" ] || continue
			resolved=1
			if ipset test "$SET_V4" "$ip" >/dev/null 2>&1; then
				blocked=0
				break
			fi
		done < <(resolve_domain "$candidate")
		if [ "$resolved" = "1" ] && [ "$blocked" = "1" ]; then
			printf '%s' "$candidate"
			return 0
		fi
	done
	return 0
}

probe_any_resolves() {
	local candidate ip
	for candidate in "${EGRESS_PROBES[@]}"; do
		while read -r ip; do
			[ -n "$ip" ] && return 0
		done < <(resolve_domain "$candidate")
	done
	return 1
}

self_verify() {
	info "running self verification"

	local anchor
	anchor="$(anchor_domain)"

	if [ "$LAYER" = "l7" ]; then
		# Information for whoever reads the apply log, not a check the policy is held to:
		# a dev that still has an external DNS path open can move data out through it
		# without this script's allowlist ever seeing it.
		if dns_answers "" "${EGRESS_PROBES[0]}"; then
			warn "the assigned resolver answered for ${EGRESS_PROBES[0]}; external DNS is still being forwarded, which is a data exfiltration path this firewall cannot see"
		else
			info "the assigned resolver did not answer for ${EGRESS_PROBES[0]} (no DNS based egress path detected)"
		fi
	elif [ -n "$anchor" ]; then
		verify_step "DNS via the assigned resolver returns an answer" pass \
			dns_answers "" "$anchor"
	else
		warn "verify SKIP: DNS resolution (no domain to anchor on)"
	fi

	# Probing a configured resolver would prove nothing, so pick one that is not.
	local probe="" candidate resolver
	for candidate in "${DNS_PROBES[@]}"; do
		for resolver in "${RESOLVERS[@]}"; do
			[ "$candidate" = "$resolver" ] && continue 2
		done
		probe="$candidate"
		break
	done
	if [ -n "$probe" ]; then
		verify_step "external DNS (dig @$probe) returns nothing" fail \
			dns_answers "$probe" "${EGRESS_PROBES[0]}"
	else
		warn "verify SKIP: every DNS probe address is also a configured resolver"
	fi
	if [ "$LAYER" = "l7" ]; then
		info "verify SKIP: allowed host reachability (only reachable through the proxy under layer l7, which this check does not go through)"
	elif [ -n "$anchor" ]; then
		verify_step "allowed host is reachable ($anchor)" pass \
			curl -sS -o /dev/null --connect-timeout 5 --max-time 15 "https://$anchor/"
	else
		warn "verify SKIP: allowed host reachability (no domain to anchor on)"
	fi

	if [ "$LAYER" = "l7" ]; then
		info "verify SKIP: unlisted host reachability (blocked by the proxy ACL under layer l7, which this check does not go through)"
	elif [ "$MODE" = "enforce" ]; then
		# The probe has to be a host that is genuinely outside the allowlist: a
		# hardcoded one would fail a correct configuration that adds it to allowDomains.
		local egress_probe=""
		egress_probe="$(pick_blocked_probe)"
		if [ -n "$egress_probe" ]; then
			verify_step "unlisted host is blocked ($egress_probe)" fail \
				curl -sS -o /dev/null --connect-timeout 5 --max-time 10 "https://$egress_probe"
		elif probe_any_resolves; then
			warn "verify SKIP: every egress probe host that resolved is in the allowlist, so none can prove that unlisted hosts are blocked"
		else
			warn "verify SKIP: no egress probe host resolved, so none can prove that unlisted hosts are blocked"
		fi
	else
		info "verify SKIP: unlisted host reachability (audit mode allows it by design)"
	fi

	# Project specific entries are checked against the ipset rather than by
	# connecting: they are frequently non HTTP services (databases and such).
	if [ "$LAYER" = "l7" ]; then
		if [ "${#CFG_DOMAINS[@]}" -gt 0 ]; then
			info "verify SKIP: firewall.json domains (realised by the proxy ACL under layer l7, not this ipset)"
		fi
	else
		local domain checked=0 configured=0 addrs
		for domain in "${CFG_DOMAINS[@]:-}"; do
			[ -n "$domain" ] || continue
			configured=1
			[ "$checked" = "1" ] && break
			addrs="$(allowlistable_addresses "$domain")"
			[ -n "$addrs" ] || continue
			verify_step "firewall.json domain $domain is in the allowlist" pass \
				any_in_allowset "$addrs"
			checked=1
		done
		if [ "$configured" = "1" ] && [ "$checked" = "0" ]; then
			# Not a failure: a domain that will not resolve is a warn-and-continue case
			# when the allowlist is built, so it is reported rather than silently skipped.
			warn "verify SKIP: none of the ${#CFG_DOMAINS[@]} firewall.json domains resolved, so none could be checked"
		fi
	fi

	local cidr
	for cidr in "${CFG_CIDRS[@]:-}"; do
		[ -n "$cidr" ] || continue
		verify_step "firewall.json cidr $cidr is in the allowlist" pass \
			ipset test "$SET_V4" "${cidr%/*}"
		break
	done

	if has_global_ipv6; then
		verify_step "IPv6 egress is blocked" fail \
			curl -6 -sS -o /dev/null --connect-timeout 5 --max-time 10 https://example.com
	else
		info "verify SKIP: IPv6 egress (no global IPv6 address on this container)"
	fi

	[ "$VERIFY_FAILED" -eq 0 ] || die "self verification failed; the policy is in place but the environment is not as expected"
	info "self verification passed"
}

# --- allowlist listing --------------------------------------------------------

# print_list <label>, entries on stdin one per line
#
# An empty section prints "(none)" so that it cannot be mistaken for truncated
# output. Entries come on stdin because "${arr[@]}" of an empty array under
# `set -u` turns an empty section into a stray blank entry.
print_list() {
	local label="$1" line count=0
	printf '%s:\n' "$label"
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		printf '  %s\n' "$line"
		count=$((count + 1))
	done
	[ "$count" -gt 0 ] || printf '  %s\n' "(none)"
	return 0
}

print_allowlist() {
	printf 'mode: %s\n' "$MODE"
	printf 'profile: %s\n' "$(profile_label)"

	# The two sources are merged, sorted and deduplicated: which of them a domain
	# came from is not something the reader can act on, and a project that also
	# lists a bundle domain should not see it twice.
	printf '%s\n' "${PROFILE_DOMAINS[@]:-}" "${CFG_DOMAINS[@]:-}" "${CFG_PORT_RAW[@]:-}" |
		LC_ALL=C sort -u | print_list "domains"

	# CIDRs and host ports keep the order they were written in. There is no
	# second source to merge them with, and an author looking for the entry they
	# added finds it where they put it.
	printf '%s\n' "${CFG_CIDRS[@]:-}" | print_list "cidrs"
	printf '%s\n' "${CFG_HOST_PORTS[@]:-}" | print_list "hostPorts"

	if [ "$LAYER" != "l7" ] && profile_has_bundle github; then
		printf '\n'
		printf '%s\n' "Note: when the github bundle is selected, CIDR ranges from the GitHub meta API"
		printf '%s\n' "are also allowed at apply time. They are not listed here."
	elif [ "$LAYER" = "l7" ] && profile_has_bundle github; then
		printf '\n'
		printf '%s\n' "Note: layer l7 does not add GitHub meta API ranges; GitHub is reached by name"
		printf '%s\n' "through the proxy instead."
	fi
	return 0
}

# subsume_domains, entries on stdin one per line -> the surviving entries
#
# A leading dot entry (.example.com) and a plain one it already covers
# (example.com, a.example.com) cannot both sit in one Squid dstdomain ACL:
# Squid warns and drops one of the two, so whichever it picks silently stops
# being enforced. Only the leading dot entry is kept in that case, since it is
# the one that still means what the narrower entry meant.
subsume_domains() {
	local -a all=() zones=() plain=()
	local line
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		all+=("$line")
	done

	local d
	for d in "${all[@]:-}"; do
		[ -n "$d" ] || continue
		if [ "${d:0:1}" = "." ]; then
			zones+=("${d:1}")
		else
			plain+=("$d")
		fi
	done

	local zone other covered
	for zone in "${zones[@]:-}"; do
		[ -n "$zone" ] || continue
		covered=0
		for other in "${zones[@]:-}"; do
			if [ -z "$other" ] || [ "$other" = "$zone" ]; then
				continue
			fi
			if [ "$zone" = "$other" ] || [[ "$zone" == *".$other" ]]; then
				covered=1
				break
			fi
		done
		[ "$covered" = "1" ] || printf '.%s\n' "$zone"
	done

	local p
	for p in "${plain[@]:-}"; do
		[ -n "$p" ] || continue
		covered=0
		for zone in "${zones[@]:-}"; do
			[ -n "$zone" ] || continue
			if [ "$p" = "$zone" ] || [[ "$p" == *".$zone" ]]; then
				covered=1
				break
			fi
		done
		[ "$covered" = "1" ] || printf '%s\n' "$p"
	done
}

# Built here rather than at image build time so the transform sits under the
# same tests as the schema it reads.
print_proxy_acl() {
	printf '%s\n' "${PROFILE_DOMAINS[@]:-}" "${CFG_DOMAINS[@]:-}" |
		LC_ALL=C sort -u |
		subsume_domains |
		LC_ALL=C sort -u
}

print_proxy_port_acl() {
	local line
	for line in "${CFG_PORT_PAIRS[@]:-}"; do
		[ -n "$line" ] || continue
		printf '%s\n' "$line"
	done | LC_ALL=C sort -u
}

# --- entry point -------------------------------------------------------------

usage() {
	cat <<EOF
Usage: $SCRIPT_NAME [--check-config] [--print-allowlist] [--print-proxy-acl]
                                [--print-proxy-port-acl]
                                [--config <path>] [--resolv-conf <path>]

  (no arguments)      apply the firewall policy (requires root). The policy is
                      read from $PROD_CONFIG and
                      nowhere else; there is no search.
  --check-config      validate the configuration and exit without touching any
                      rule (safe to run unprivileged)
  --print-allowlist   print the policy that an apply would install and exit.
                      Resolves nothing and fetches nothing, so it works from
                      inside a container whose egress is already closed.
  --print-proxy-acl   print the domain ACL a proxy sidecar would load, one
                      hostname per line, and exit. Resolves and fetches
                      nothing, same as --print-allowlist.
  --print-proxy-port-acl
                      print the allowances for values that carry a port and
                      for IPv4 addresses, one "<name|ip> <value> <port|range|
                      default>" line each, and exit. Resolves and fetches
                      nothing.
  --config <path>     read this file instead of the fixed one. Combined with
                      --check-config this validates the copy in the repo before
                      an image rebuild installs it.
  --resolv-conf <p>   read resolvers from this file instead of $DEFAULT_RESOLV_CONF

These options exist for development and testing, and are refused when the script
is invoked through sudo. In production the configuration is always the root
owned file at the fixed path: a firewall.json the container's own user can write
is not a policy, because the user is the adversary this script defends against.
The copy in the repo is the source for it and takes effect on image rebuild.

The sudoers entry must spell out the empty argument list:

  node ALL=(root) NOPASSWD: /usr/local/bin/$SCRIPT_NAME ""

A Cmnd written without arguments permits ANY arguments in sudoers, which is the
opposite of what this script wants.
EOF
}

main() {
	local check_only=0 print_only=0 print_acl_only=0 print_port_acl_only=0 config_from_option=0

	# Belt and braces for the sudoers rule above: even if it is written without
	# the empty argument list, the options stay out of reach of the unprivileged
	# user, and the configuration keeps coming from the fixed path.
	if [ "$#" -gt 0 ] && [ -n "${SUDO_USER:-}${SUDO_UID:-}" ]; then
		die "options are not accepted through sudo; run $SCRIPT_NAME with no arguments"
	fi

	while [ "$#" -gt 0 ]; do
		case "$1" in
		--check-config)
			check_only=1
			shift
			;;
		--print-allowlist)
			print_only=1
			shift
			;;
		--print-proxy-acl)
			print_acl_only=1
			shift
			;;
		--print-proxy-port-acl)
			print_port_acl_only=1
			shift
			;;
		--config)
			[ "$#" -ge 2 ] || die "--config requires a path"
			CONFIG_FILE="$2"
			config_from_option=1
			shift 2
			;;
		--resolv-conf)
			[ "$#" -ge 2 ] || die "--resolv-conf requires a path"
			RESOLV_CONF="$2"
			shift 2
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			usage >&2
			exit 2
			;;
		esac
	done

	command -v jq >/dev/null 2>&1 || die "required command not found: jq"

	# on_exit only acts once APPLY_PHASE is set, so --check-config and a run by the
	# wrong user still exit without modifying any rule.
	trap on_exit EXIT

	# Without --config both modes read the same fixed file, so --check-config
	# reports on exactly what an apply would use.
	[ -n "$CONFIG_FILE" ] || { [ -f "$PROD_CONFIG" ] && CONFIG_FILE="$PROD_CONFIG"; }

	if [ "$check_only" = "1" ]; then
		[ -z "$CONFIG_FILE" ] || [ -f "$CONFIG_FILE" ] || die "no such file: $CONFIG_FILE"
		read_config
		info "configuration is valid (${CONFIG_FILE:-base profile only})"
		exit 0
	fi

	if [ "$print_only" = "1" ]; then
		[ -z "$CONFIG_FILE" ] || [ -f "$CONFIG_FILE" ] || die "no such file: $CONFIG_FILE"
		# Same validation as an apply, so a listing is never produced from a file that
		# would be refused. Progress lines go to stderr so the listing stays parseable.
		read_config >&2
		print_allowlist
		exit 0
	fi

	if [ "$print_acl_only" = "1" ]; then
		[ -z "$CONFIG_FILE" ] || [ -f "$CONFIG_FILE" ] || die "no such file: $CONFIG_FILE"
		read_config >&2
		print_proxy_acl
		exit 0
	fi

	if [ "$print_port_acl_only" = "1" ]; then
		[ -z "$CONFIG_FILE" ] || [ -f "$CONFIG_FILE" ] || die "no such file: $CONFIG_FILE"
		read_config >&2
		print_proxy_port_acl
		exit 0
	fi

	require_root
	require_commands

	# From here on, any failure ends in the panic policy, including a rejected
	# configuration: on the very first boot the previous policy is ACCEPT everything,
	# so exiting early would leave the container wide open.
	APPLY_PHASE=1

	assert_script_is_root_owned

	# Only the fixed path is verified: --config is a development escape hatch that
	# sudo already refuses, and requiring root ownership there would get in the way
	# of checking a file before it is installed.
	[ "$config_from_option" = "1" ] || assert_config_is_root_owned "$CONFIG_FILE"
	[ -z "$CONFIG_FILE" ] || [ -f "$CONFIG_FILE" ] || die "no such file: $CONFIG_FILE"
	read_config

	detect_resolvers
	require_ipv6_control

	detect_host_gateway
	prepare_allowset

	close_network
	build_allowlist
	resolve_host_targets
	resolve_proxy_target
	apply_rules

	if [ "$LAYER" = "l7" ]; then
		verify_anchor_reachable
	fi

	# Only with the real table live is api.github.com reachable.
	#
	# l3 only: under l7 these ranges would land in $SET_V4, and adding GitHub's
	# public ranges there would open a direct, proxy-bypassing route to all of
	# GitHub on every port. l7 already has GitHub's names in the proxy ACL.
	if [ "$LAYER" != "l7" ] && profile_has_bundle github; then
		add_github_meta_ranges
	fi

	info "policy applied (mode=$MODE, entries=$(ipset list "$SET_V4" | awk '/^Number of entries/ {print $NF}'))"
	if [ "$AUDIT_RECORDER" = "1" ]; then
		info "blocked destinations are recorded in ipset $SET_V4_AUDIT (ipset list $SET_V4_AUDIT)"
	fi

	self_verify

	info "firewall configuration complete"
}

# Sourcing the script exposes the validation helpers to the test suite without
# applying anything.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
