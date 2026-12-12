#!/usr/bin/env bash
#
# base イメージ（runtime-base / devcontainer-base）のリリースタグが、土台の
# 変更に見合ってイメージの major を上げているかを判定する。
# .github/workflows/runtime-base.yml と devcontainer-base.yml から呼ばれる。
#
# Dockerfile の本文・タグ一覧は呼び出し側が git から取得して渡す。ここでは
# 取得しない（pin-lag.sh と同じ分担）。
#
# サブコマンド:
#   base     <runtime-base|devcontainer-base>   -> stdin の Dockerfile から土台の文字列
#   previous <prefix> <this_tag>                -> stdin のタグ一覧から前のリリース
#   judge    <this_tag> <prev_tag> <this_base> <prev_base> -> 通す(0) / 止める(1)
set -eu

usage() {
	cat >&2 <<'EOF2'
usage:
  base-major-check.sh base <runtime-base|devcontainer-base> < Dockerfile
  base-major-check.sh previous <prefix> <this_tag> < tag-list
  base-major-check.sh judge <this_tag> <prev_tag> <this_base> <prev_base>
EOF2
	exit 64
}

# ver_gt <a> <b>: MAJOR.MINOR.PATCH の数値比較。
ver_gt() {
	local IFS=.
	local -a a b
	read -r -a a <<<"$1"
	read -r -a b <<<"$2"
	local i
	for i in 0 1 2; do
		if [ "${a[$i]}" -ne "${b[$i]}" ]; then
			[ "${a[$i]}" -gt "${b[$i]}" ]
			return
		fi
	done
	return 1
}

cmd_base() {
	local image="${1-}" out
	case "$image" in
		runtime-base)
			out="$(sed -n -E 's/^FROM[[:space:]]+node:([^[:space:]]+).*/\1/p' | head -n 1)"
			;;
		devcontainer-base)
			out="$(sed -n -E 's/^ARG[[:space:]]+RUNTIME_BASE_VERSION=([^[:space:]]+).*/\1/p' | head -n 1)"
			;;
		*) usage ;;
	esac
	if [ -z "$out" ]; then
		printf 'base-unreadable\n' >&2
		return 1
	fi
	printf '%s\n' "$out"
}

cmd_previous() {
	local prefix="${1-}" this="${2-}"
	if [ -z "$prefix" ] || [ -z "$this" ]; then
		usage
	fi
	local this_ver="${this#"$prefix"}" best="" tag v
	while IFS= read -r tag; do
		case "$tag" in "$prefix"*) : ;; *) continue ;; esac
		v="${tag#"$prefix"}"
		printf '%s' "$v" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || continue
		ver_gt "$this_ver" "$v" || continue
		if [ -z "$best" ] || ver_gt "$v" "$best"; then
			best="$v"
		fi
	done
	if [ -n "$best" ]; then
		printf '%s%s\n' "$prefix" "$best"
	fi
}

# tag_major <tag>: 接頭辞は `<name>-v` なので最後の `-v` 以降の先頭要素。
tag_major() {
	local v="${1##*-v}"
	printf '%s' "${v%%.*}"
}

cmd_judge() {
	local this_tag="${1-}" prev_tag="${2-}" this_base="${3-}" prev_base="${4-}"
	[ -n "$this_tag" ] || usage

	if [ -z "$prev_tag" ]; then
		return 0
	fi
	if [ -z "$this_base" ] || [ -z "$prev_base" ]; then
		printf 'ERROR: %s の土台を %s と比べられません（Dockerfile から土台を読み出せません）\n' \
			"$this_tag" "$prev_tag" >&2
		printf '  今回: "%s" / 前のリリース: "%s"\n' "$this_base" "$prev_base" >&2
		return 1
	fi
	if [ "$this_base" = "$prev_base" ]; then
		return 0
	fi

	local this_major prev_major
	this_major="$(tag_major "$this_tag")"
	prev_major="$(tag_major "$prev_tag")"
	if [ "$this_major" -gt "$prev_major" ]; then
		return 0
	fi
	printf 'ERROR: 土台が変わったのにイメージの major が上がっていません\n' >&2
	printf '  %s: %s\n  %s: %s\n' "$prev_tag" "$prev_base" "$this_tag" "$this_base" >&2
	printf '  major を上げてタグを打ち直してください（このタグは消してかまいません）\n' >&2
	return 1
}

main() {
	[ $# -ge 1 ] || usage
	local sub="$1"
	shift
	case "$sub" in
		base) cmd_base "$@" ;;
		previous) cmd_previous "$@" ;;
		judge) cmd_judge "$@" ;;
		*) usage ;;
	esac
}

main "$@"
