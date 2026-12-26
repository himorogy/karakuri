#!/usr/bin/env bash
#
# Tests for dev-container.sh and the old-name relay dock.sh.
#
# docker daemon なしで走る（dev container に docker socket は無い）。`docker`
# を PATH 先頭のフェイクスクリプトへ差し替えるので、実際の docker の挙動は
# ここでは見ない。どの docker 呼び出しも $FAKE_INVOKE_LOG へ1行ずつ追記し、
# 呼び出しの順序は assert_order が見る。
#
set -uo pipefail

PASS=0
FAIL=0

ok() {
	PASS=$((PASS + 1))
	printf '  ok   %s\n' "$1"
}

ng() {
	FAIL=$((FAIL + 1))
	printf '  FAIL %s\n' "$1" >&2
}

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
DEV_CONTAINER_SH="$TEST_DIR/../dev-container.sh"
DOCK_SH="$TEST_DIR/../dock.sh"

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

FAKE_BIN_DIR="$WORKDIR/bin"
FAKE_CLI_DIR="$WORKDIR/cli"
mkdir -p "$FAKE_BIN_DIR" "$FAKE_CLI_DIR"

# devcontainer CLI が無い状況を作る PATH 用。テストを走らせる環境の PATH には CLI が
# 入っていることがあるので、必要な道具だけを並べる。
SYS_DIR="$WORKDIR/sys"
mkdir -p "$SYS_DIR"
for tool in bash env wc cat grep; do
	ln -s "$(command -v "$tool")" "$SYS_DIR/$tool"
done

# コンテナのラベルが指す、作成元の workspace。
WORKSPACE_DIR="$WORKDIR/work space"
CONFIG_FILE="$WORKSPACE_DIR/.devcontainer/devcontainer.json"
mkdir -p "$WORKSPACE_DIR/.devcontainer"
: >"$CONFIG_FILE"

# --- フェイク docker -----------------------------------------------------------
# ps と inspect は複数コンテナを一度に扱える（dev-container.sh が project 全体の
# 状態を1回の inspect でまとめて読むため）。ps は渡されたフィルタに
# service ラベルが含まれるかどうかで、対象コンテナだけの一覧
# ($FAKE_PS_STDOUT) か project 全体の一覧 ($FAKE_PS_ALL_STDOUT、未設定なら
# $FAKE_PS_STDOUT にフォールバック) かを出し分ける。inspect はコンテナ ID
# ごとに $FAKE_RUNNING__<cid> を見て、無ければ $FAKE_RUNNING にフォール
# バックする。
cat >"$FAKE_BIN_DIR/docker" <<'FAKE_DOCKER'
#!/usr/bin/env bash
log_invoke() {
	printf '%s\n' "$1" >>"${FAKE_INVOKE_LOG:?}"
}

case "${1:-}" in
ps)
	log_invoke "$*"
	printf '%s\n' "$@" >>"${FAKE_PS_ARGV_FILE:?}"
	case " $* " in
	*"label=com.docker.compose.service="*)
		out="${FAKE_PS_STDOUT:-}"
		;;
	*)
		out="${FAKE_PS_ALL_STDOUT-$FAKE_PS_STDOUT}"
		;;
	esac
	if [ -n "$out" ]; then
		printf '%s\n' "$out"
	fi
	exit "${FAKE_PS_EXIT_CODE:-0}"
	;;
inspect)
	log_invoke "$*"
	printf '%s\n' "$@" >>"${FAKE_INSPECT_ARGV_FILE:?}"
	case "$*" in
	*'"devcontainer.local_folder"'*)
		printf '%s\n' "${FAKE_LABEL_LOCAL_FOLDER-}"
		exit 0
		;;
	*'"devcontainer.config_file"'*)
		printf '%s\n' "${FAKE_LABEL_CONFIG_FILE-}"
		exit 0
		;;
	esac
	shift
	while [ "$#" -gt 0 ]; do
		case "$1" in
		-f)
			shift 2
			;;
		*)
			var="FAKE_RUNNING__$1"
			val="${!var:-}"
			[ -n "$val" ] || val="${FAKE_RUNNING:-true}"
			printf '%s\n' "$val"
			shift
			;;
		esac
	done
	exit "${FAKE_INSPECT_EXIT_CODE:-0}"
	;;
start)
	log_invoke "$*"
	printf '%s\n' "$*" >>"${FAKE_START_ARGV_FILE:?}"
	if [ -n "${FAKE_START_STDOUT:-}" ]; then
		printf '%s\n' "$FAKE_START_STDOUT"
	fi
	exit "${FAKE_START_EXIT_CODE:-0}"
	;;
stop)
	log_invoke "$*"
	printf '%s\n' "$*" >>"${FAKE_STOP_ARGV_FILE:?}"
	exit "${FAKE_STOP_EXIT_CODE:-0}"
	;;
exec)
	log_invoke "$*"
	shift
	case " $* " in
	*" test -f /run/secrets/SSH_AUTHORIZED_KEYS "*)
		printf '%s\n' "$*" >>"${FAKE_SECRETS_CHECK_ARGV_FILE:?}"
		printf 'MSYS_NO_PATHCONV=%s\n' "${MSYS_NO_PATHCONV:-<unset>}" >>"${FAKE_SECRETS_CHECK_ENV_FILE:?}"
		if [ -n "${FAKE_SECRETS_CHECK_STDOUT:-}" ]; then
			printf '%s\n' "$FAKE_SECRETS_CHECK_STDOUT"
		fi
		if [ -n "${FAKE_SECRETS_CHECK_STDERR:-}" ]; then
			printf '%s\n' "$FAKE_SECRETS_CHECK_STDERR" >&2
		fi
		exit "${FAKE_SECRETS_EXIT_CODE:-0}"
		;;
	*" iptables -S INPUT "*)
		printf '%s\n' "${FAKE_IPTABLES_STDOUT--P INPUT DROP}"
		exit "${FAKE_IPTABLES_EXIT_CODE:-0}"
		;;
	*)
		printf '%s\n' "$*" >>"${FAKE_EXEC_ARGV_FILE:?}"
		if [ -n "${FAKE_EXEC_STDIN_FILE:-}" ]; then
			cat >"$FAKE_EXEC_STDIN_FILE"
		fi
		if [ -n "${FAKE_EXEC_STDOUT:-}" ]; then
			printf '%s\n' "$FAKE_EXEC_STDOUT"
		fi
		exit "${FAKE_EXEC_EXIT_CODE:-0}"
		;;
	esac
	;;
*)
	echo "fake docker: unexpected subcommand: ${1:-}" >&2
	exit 63
	;;
esac
FAKE_DOCKER
chmod +x "$FAKE_BIN_DIR/docker"

cat >"$FAKE_CLI_DIR/devcontainer" <<'FAKE_DEVCONTAINER'
#!/usr/bin/env bash
printf 'devcontainer %s\n' "$*" >>"${FAKE_INVOKE_LOG:?}"
printf '%s\n' "$*" >>"${FAKE_CLI_ARGV_FILE:?}"
if [ -n "${FAKE_CLI_STDOUT:-}" ]; then
	printf '%s\n' "$FAKE_CLI_STDOUT"
fi
exit "${FAKE_CLI_EXIT_CODE:-0}"
FAKE_DEVCONTAINER
chmod +x "$FAKE_CLI_DIR/devcontainer"

BASE_CID="cafe0123deadbeef"
SIDECAR_CID="face0123deadbeef"

# --- 走らせる --------------------------------------------------------------------

reset_env() {
	# $$ は実行全体で不変、$RANDOM は 32768 通りしかないため、reset_env が
	# 数十回呼ばれる間に過去の一時ファイル名と衝突し、assert_not_invoked が
	# 偽陽性で落ちることがある。$$ で実行間、単調増加のカウンタで実行内の
	# 分離を構造的に保証する。
	_case_seq=$((${_case_seq:-0} + 1))
	export FAKE_PS_ARGV_FILE="$WORKDIR/ps-argv.$$.$_case_seq"
	export FAKE_INSPECT_ARGV_FILE="$WORKDIR/inspect-argv.$$.$_case_seq"
	export FAKE_START_ARGV_FILE="$WORKDIR/start-argv.$$.$_case_seq"
	export FAKE_STOP_ARGV_FILE="$WORKDIR/stop-argv.$$.$_case_seq"
	export FAKE_EXEC_ARGV_FILE="$WORKDIR/exec-argv.$$.$_case_seq"
	export FAKE_CLI_ARGV_FILE="$WORKDIR/cli-argv.$$.$_case_seq"
	export FAKE_SECRETS_CHECK_ARGV_FILE="$WORKDIR/secrets-check-argv.$$.$_case_seq"
	export FAKE_SECRETS_CHECK_ENV_FILE="$WORKDIR/secrets-check-env.$$.$_case_seq"
	export FAKE_INVOKE_LOG="$WORKDIR/invoke-log.$$.$_case_seq"
	: >"$FAKE_INVOKE_LOG"

	export FAKE_PS_STDOUT="$BASE_CID"
	unset FAKE_PS_ALL_STDOUT
	export FAKE_PS_EXIT_CODE=0
	export FAKE_INSPECT_EXIT_CODE=0
	export FAKE_RUNNING=true
	unset "FAKE_RUNNING__${BASE_CID}" "FAKE_RUNNING__${SIDECAR_CID}"
	export FAKE_START_EXIT_CODE=0
	unset FAKE_START_STDOUT
	export FAKE_STOP_EXIT_CODE=0
	export FAKE_SECRETS_EXIT_CODE=0
	unset FAKE_SECRETS_CHECK_STDOUT FAKE_SECRETS_CHECK_STDERR
	export FAKE_EXEC_EXIT_CODE=0
	unset FAKE_EXEC_STDOUT FAKE_EXEC_STDIN_FILE
	export FAKE_CLI_EXIT_CODE=0
	unset FAKE_CLI_STDOUT
	export FAKE_IPTABLES_EXIT_CODE=0
	unset FAKE_IPTABLES_STDOUT
	export FAKE_LABEL_LOCAL_FOLDER="$WORKSPACE_DIR"
	export FAKE_LABEL_CONFIG_FILE="$CONFIG_FILE"
	CASE_PATH="$FAKE_CLI_DIR:$FAKE_BIN_DIR:$PATH"
}

# run_script <script> <args...> — 結果は CASE_RC / CASE_STDOUT / CASE_STDERR に残す。
# run_case <args...> は dev-container.sh を実行する。
CASE_RC=0
CASE_STDOUT=""
CASE_STDERR=""
run_script() {
	local script="$1"
	shift
	local out err
	out="$(mktemp)"
	err="$(mktemp)"
	if PATH="$CASE_PATH" bash "$script" "$@" >"$out" 2>"$err"; then
		CASE_RC=0
	else
		CASE_RC=$?
	fi
	CASE_STDOUT="$(cat "$out")"
	CASE_STDERR="$(cat "$err")"
	rm -f "$out" "$err"
}

run_case() {
	run_script "$DEV_CONTAINER_SH" "$@"
}

# --- アサーション ----------------------------------------------------------------

has_line() { [ -f "$1" ] && grep -qxF -- "$2" "$1"; }

assert_rc_zero() {
	if [ "$CASE_RC" -eq 0 ]; then
		ok "$1"
	else
		ng "$1 (rc=$CASE_RC, stderr: $CASE_STDERR)"
	fi
}

assert_rc_eq() {
	if [ "$CASE_RC" -eq "$1" ]; then
		ok "$2"
	else
		ng "$2 (rc=$CASE_RC, expected $1, stderr: $CASE_STDERR)"
	fi
}

assert_rc_nonzero() {
	if [ "$CASE_RC" -ne 0 ]; then
		ok "$1"
	else
		ng "$1 (rc=0, stdout: $CASE_STDOUT)"
	fi
}

assert_stdout_empty() {
	if [ -z "$CASE_STDOUT" ]; then
		ok "$1"
	else
		ng "$1 (stdout: $CASE_STDOUT)"
	fi
}

assert_stderr_empty() {
	if [ -z "$CASE_STDERR" ]; then
		ok "$1"
	else
		ng "$1 (stderr: $CASE_STDERR)"
	fi
}

assert_stderr_has() {
	case "$CASE_STDERR" in
	*"$1"*) ok "$2" ;;
	*) ng "$2 (stderr: $CASE_STDERR)" ;;
	esac
}

not_invoked() {
	[ ! -s "$1" ]
}

assert_not_invoked() {
	if not_invoked "$1"; then
		ok "$2"
	else
		ng "$2 (recorded: $(cat "$1" 2>/dev/null))"
	fi
}

# assert_secrets_check_env <label> — 直前の secrets 判定が
# MSYS_NO_PATHCONV=1 を受け取っていたことを見る（理由は dev-container.sh の冒頭）。
assert_secrets_check_env() {
	if [ -f "$FAKE_SECRETS_CHECK_ENV_FILE" ] && [ "$(cat "$FAKE_SECRETS_CHECK_ENV_FILE")" = "MSYS_NO_PATHCONV=1" ]; then
		ok "$1"
	else
		ng "$1 (got: $(cat "$FAKE_SECRETS_CHECK_ENV_FILE" 2>/dev/null))"
	fi
}

# assert_order <description> <needle...> — $FAKE_INVOKE_LOG の中に、渡した
# 各 needle を含む行がこの順番で（間に他の行が挟まってもよい）現れること
# を見る。
assert_order() {
	local desc="$1"
	shift
	local file="$FAKE_INVOKE_LOG"
	local after=0 needle line found=1
	for needle in "$@"; do
		line="$(awk -v after="$after" -v needle="$needle" '
			NR > after && index($0, needle) { print NR; exit }
		' "$file" 2>/dev/null)"
		if [ -z "$line" ]; then
			found=0
			break
		fi
		after="$line"
	done
	if [ "$found" -eq 1 ]; then
		ok "$desc"
	else
		ng "$desc (log: $(cat "$file" 2>/dev/null))"
	fi
}

# --- check ------------------------------------------------------------
echo "check reports whether secrets are injected without side effects"

reset_env
export FAKE_SECRETS_EXIT_CODE=0
run_case check -p proj

assert_rc_zero "check exits 0 when secrets are injected"
assert_stdout_empty "check prints nothing on stdout when secrets are injected"
assert_stderr_empty "check prints nothing on stderr when secrets are injected"
assert_not_invoked "$FAKE_START_ARGV_FILE" "check never starts the container"
assert_secrets_check_env "check's underlying check receives MSYS_NO_PATHCONV=1"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
run_case check -p proj

assert_rc_eq 1 "check exits 1 when secrets are missing"
assert_stdout_empty "check prints nothing on stdout when secrets are missing"
assert_stderr_empty "check prints nothing on stderr when secrets are missing"
assert_not_invoked "$FAKE_START_ARGV_FILE" "check does not start a running container to check it"

reset_env
export FAKE_RUNNING=false
run_case check -p proj

assert_rc_eq 1 "check exits 1 when the container is not running (secrets cannot survive a stop)"
assert_stdout_empty "check prints nothing on stdout when the container is stopped"
assert_stderr_empty "check prints nothing on stderr when the container is stopped"
assert_not_invoked "$FAKE_START_ARGV_FILE" "check does not start a stopped container"
assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "check does not exec into a stopped container"

# 上の「stdout/stderr が空」は、フェイクの secrets 判定がそもそも何も
# 吐かない作りだと、dev-container.sh 側が `>/dev/null 2>&1` を落としても検出できない
# （空振りする検査になる）。判定コマンドに実際に吐かせて、dev-container.sh がそれを
# 握り込んでいることを見る。
reset_env
export FAKE_SECRETS_EXIT_CODE=0
export FAKE_SECRETS_CHECK_STDOUT="unexpected stdout from the secrets check"
export FAKE_SECRETS_CHECK_STDERR="unexpected stderr from the secrets check"
run_case check -p proj

assert_rc_zero "check still exits 0 when the underlying check itself prints something"
assert_stdout_empty "check swallows stdout that the secrets check itself produces"
assert_stderr_empty "check swallows stderr that the secrets check itself produces"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
export FAKE_SECRETS_CHECK_STDOUT="unexpected stdout from the secrets check"
export FAKE_SECRETS_CHECK_STDERR="unexpected stderr from the secrets check"
run_case check -p proj

assert_rc_eq 1 "check still exits 1 when the underlying check itself prints something"
assert_stdout_empty "check swallows stdout even when the check fails and prints"
assert_stderr_empty "check swallows stderr even when the check fails and prints"

# --- up ---------------------------------------------------------
echo "up leaves an already-up, already-injected project untouched"

reset_env
FAKE_PS_ALL_STDOUT="$(printf '%s\n%s' "$BASE_CID" "$SIDECAR_CID")"
export FAKE_PS_ALL_STDOUT
export FAKE_RUNNING=true
export FAKE_RUNNING__${SIDECAR_CID}=true
export FAKE_SECRETS_EXIT_CODE=0
run_case up -p proj

assert_rc_zero "up leaves a ready project untouched"
assert_stdout_empty "up prints nothing on stdout when the project is already ready"
assert_not_invoked "$FAKE_STOP_ARGV_FILE" "up does not stop anything when the project is already ready"
assert_not_invoked "$FAKE_START_ARGV_FILE" "up does not start anything when the project is already ready"
assert_not_invoked "$FAKE_CLI_ARGV_FILE" "up does not run the start commands when the project is already ready"

reset_env
CASE_PATH="$FAKE_BIN_DIR:$SYS_DIR"
run_case up -p proj

assert_rc_zero "up leaves a ready project untouched without the devcontainer CLI"

echo "up restarts the whole project and runs the start commands when anything is missing"

# シナリオ1: sidecar だけが停止している。
#
# FAKE_START_STDOUT と FAKE_CLI_STDOUT を実際に何か出させるのが要点:
# フェイクが何も出さない作りのままだと、dev-container.sh 側が `docker start` /
# CLI のリダイレクトを外しても assert_stdout_empty が素通りしてしまう。
reset_env
FAKE_PS_ALL_STDOUT="$(printf '%s\n%s' "$BASE_CID" "$SIDECAR_CID")"
export FAKE_PS_ALL_STDOUT
export FAKE_RUNNING=true
export FAKE_RUNNING__${SIDECAR_CID}=false
export FAKE_SECRETS_EXIT_CODE=0
export FAKE_START_STDOUT="$BASE_CID"
export FAKE_CLI_STDOUT="cli-result"
run_case up -p proj

assert_rc_zero "up restarts the project when the sidecar is stopped"
assert_stdout_empty "up prints nothing on stdout when restarting because the sidecar is stopped"
assert_stderr_has "cli-result" "up sends the devcontainer CLI's output to stderr"
assert_order "up restarts the project, then runs the start commands" \
	"stop ${BASE_CID}" "stop ${SIDECAR_CID}" "start ${SIDECAR_CID}" "start ${BASE_CID}" \
	"devcontainer run-user-commands" "iptables -S INPUT"
if has_line "$FAKE_CLI_ARGV_FILE" "run-user-commands --container-id ${BASE_CID} --workspace-folder ${WORKSPACE_DIR} --config ${CONFIG_FILE} --skip-post-attach"; then
	ok "up points the CLI at the existing container and its labelled workspace"
else
	ng "up points the CLI at the existing container and its labelled workspace (recorded: $(cat "$FAKE_CLI_ARGV_FILE" 2>/dev/null))"
fi

# シナリオ2: 対象サービス自身が停止している。
reset_env
FAKE_PS_ALL_STDOUT="$(printf '%s\n%s' "$BASE_CID" "$SIDECAR_CID")"
export FAKE_PS_ALL_STDOUT
export FAKE_RUNNING=false
export FAKE_RUNNING__${SIDECAR_CID}=true
export FAKE_SECRETS_EXIT_CODE=0
run_case up -p proj

assert_rc_zero "up restarts the project when the target service is stopped"
assert_order "up restarts the project, then runs the start commands" \
	"stop ${BASE_CID}" "stop ${SIDECAR_CID}" "start ${SIDECAR_CID}" "start ${BASE_CID}" \
	"devcontainer run-user-commands" "iptables -S INPUT"

# シナリオ3: 全コンテナは起動中だが secret が未注入。
reset_env
FAKE_PS_ALL_STDOUT="$(printf '%s\n%s' "$BASE_CID" "$SIDECAR_CID")"
export FAKE_PS_ALL_STDOUT
export FAKE_RUNNING=true
export FAKE_RUNNING__${SIDECAR_CID}=true
export FAKE_SECRETS_EXIT_CODE=1
run_case up -p proj

assert_rc_zero "up restarts the project when secrets are missing even though everything is running"
assert_order "up restarts the project, then runs the start commands" \
	"stop ${BASE_CID}" "stop ${SIDECAR_CID}" "start ${SIDECAR_CID}" "start ${BASE_CID}" \
	"devcontainer run-user-commands" "iptables -S INPUT"

echo "up fails when the start commands fail"

reset_env
export FAKE_RUNNING=false
export FAKE_CLI_EXIT_CODE=1
export FAKE_CLI_STDOUT="cli-result"
run_case up -p proj

assert_rc_nonzero "up fails when the start commands fail"
assert_stdout_empty "up prints nothing on stdout when the start commands fail"

echo "up fails when the firewall is not in place"

reset_env
export FAKE_RUNNING=false
export FAKE_IPTABLES_STDOUT="-P INPUT ACCEPT"
run_case up -p proj

assert_rc_nonzero "up fails when the firewall is not in place"
assert_stdout_empty "up prints nothing on stdout when the firewall is not in place"
assert_stderr_has "postStartCommand" "up tells the caller to add the firewall to postStartCommand"
assert_stderr_has "kt-dev-rebuild" "up points to kt-dev-rebuild when the firewall is not in place"

reset_env
export FAKE_RUNNING=false
export FAKE_IPTABLES_EXIT_CODE=1
run_case up -p proj

assert_rc_nonzero "up fails when the firewall is not in place"
assert_stdout_empty "up prints nothing on stdout when the rules cannot be read"

echo "up stops nothing when it cannot run the start commands"

# assert_stops_nothing <needle> — 直前のケースが、コンテナの起動状態を
# 変えずに失敗し、stderr に <needle> を出したことを見る。
assert_stops_nothing() {
	assert_rc_nonzero "up stops nothing when it cannot run the start commands"
	assert_stdout_empty "up prints nothing on stdout when it cannot run the start commands"
	assert_stderr_has "$1" "up says what to do when it cannot run the start commands"
	assert_not_invoked "$FAKE_STOP_ARGV_FILE" "up stops nothing when it cannot run the start commands"
	assert_not_invoked "$FAKE_START_ARGV_FILE" "up starts nothing when it cannot run the start commands"
}

reset_env
export FAKE_SECRETS_EXIT_CODE=1
CASE_PATH="$FAKE_BIN_DIR:$SYS_DIR"
run_case up -p proj
assert_stops_nothing "npm install -g --ignore-scripts @devcontainers/cli@"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
export FAKE_LABEL_LOCAL_FOLDER=""
run_case up -p proj
assert_stops_nothing "Recreate the dev container"
assert_stderr_has "kt-dev-rebuild" "up points to kt-dev-rebuild when the workspace is not found"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
export FAKE_LABEL_CONFIG_FILE=""
run_case up -p proj
assert_stops_nothing "Recreate the dev container"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
export FAKE_LABEL_LOCAL_FOLDER="$WORKDIR/moved-away"
run_case up -p proj
assert_stops_nothing "Recreate the dev container"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
export FAKE_LABEL_CONFIG_FILE="$WORKDIR/moved-away/devcontainer.json"
run_case up -p proj
assert_stops_nothing "Recreate the dev container"

# --- stdio: stopped container -------------------------------------------------
echo "stdio does not start a stopped container"

reset_env
export FAKE_RUNNING=false
run_case stdio -p proj

assert_rc_nonzero "stdio does not start a stopped container"
assert_stdout_empty "stdio prints nothing on stdout when the container is stopped"
assert_stderr_has "kt-dev-up -p proj" "stdio tells the caller to run kt-dev-up on the host when stopped"
assert_not_invoked "$FAKE_START_ARGV_FILE" "stdio does not call docker start on a stopped container"
assert_not_invoked "$FAKE_SECRETS_CHECK_ARGV_FILE" "stdio does not check secrets on a stopped container"
assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "stdio does not exec into a stopped container"
assert_not_invoked "$FAKE_CLI_ARGV_FILE" "stdio does not call the devcontainer CLI"

# --- stdio: fail closed -------------------------------------------------------
echo "stdio fails closed when secrets are not injected"

reset_env
export FAKE_SECRETS_EXIT_CODE=1
run_case stdio -p proj

assert_rc_eq 1 "stdio exits 1 when secrets are not injected"
assert_stdout_empty "stdio prints nothing on stdout when it fails closed"
assert_stderr_has "kt-dev-up -p proj" "stdio tells the caller to run kt-dev-up on the host when secrets are missing"
assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "stdio does not exec sshd-inetd when secrets are missing"

reset_env
export FAKE_SECRETS_EXIT_CODE=0
run_case stdio -p proj

assert_rc_zero "stdio exits 0 (via the fake sshd-inetd) when secrets are injected"
assert_stdout_empty "stdio prints nothing on stdout when it succeeds"
assert_secrets_check_env "stdio's fail-closed check receives MSYS_NO_PATHCONV=1"
if has_line "$FAKE_EXEC_ARGV_FILE" "-i -u root ${BASE_CID} /usr/local/sbin/sshd-inetd"; then
	ok "stdio execs the sshd-inetd wrapper by absolute path"
else
	ng "stdio execs the sshd-inetd wrapper by absolute path (recorded: $(cat "$FAKE_EXEC_ARGV_FILE" 2>/dev/null))"
fi

# --- サブコマンド -----------------------------------------------------------------
echo "a missing or unknown subcommand prints usage and fails"

for bad in "" "-p proj" "bogus -p proj" "--stdio -p proj"; do
	reset_env
	# shellcheck disable=SC2086 # 単語分割して引数列にする
	run_case $bad
	if [ "$CASE_RC" -ne 0 ] && [ -z "$CASE_STDOUT" ] && [[ "$CASE_STDERR" == *"Usage:"* ]] && not_invoked "$FAKE_INVOKE_LOG"; then
		ok "a missing or unknown subcommand prints usage and fails"
	else
		ng "a missing or unknown subcommand prints usage and fails ('$bad': rc=$CASE_RC, stdout: $CASE_STDOUT, stderr: $CASE_STDERR)"
	fi
done

echo "-w is accepted by shell only"

for sub in up stdio check; do
	reset_env
	run_case "$sub" -p proj -w /workspaces/proj
	assert_rc_nonzero "$sub rejects -w"
	assert_stderr_has "Unknown option: -w" "$sub reports -w as an unknown option"
	assert_not_invoked "$FAKE_INVOKE_LOG" "$sub rejects -w before any container lookup"
done

# --- コンテナ特定 -----------------------------------------------------------------
echo "container lookup fails explicitly on 0 or multiple matches"

reset_env
export FAKE_PS_STDOUT=""
run_case up -p proj

assert_rc_nonzero "no matching container fails"
assert_stderr_has "no container" "the error says no container matched"
assert_stderr_has "kt-dev-rebuild" "the error points to kt-dev-rebuild when no container matched"
assert_not_invoked "$FAKE_INSPECT_ARGV_FILE" "no matching container skips the running-state check"

reset_env
FAKE_PS_STDOUT="$(printf 'cid-one\ncid-two')"
export FAKE_PS_STDOUT
run_case up -p proj

assert_rc_nonzero "more than one matching container fails"
assert_stderr_has "multiple containers" "the error says the match is ambiguous"
assert_not_invoked "$FAKE_INSPECT_ARGV_FILE" "an ambiguous match skips the running-state check"

if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.project=proj"; then
	ok "the container is looked up through the compose project label passed to -p"
else
	ng "the container is looked up through the compose project label passed to -p (recorded: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
fi

reset_env
run_case up -p proj -s worker
if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.service=worker"; then
	ok "-s overrides the default service label"
else
	ng "-s overrides the default service label (recorded: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
fi

reset_env
run_case up -p proj
if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.service=dev"; then
	ok "the service label defaults to 'dev' when -s is omitted"
else
	ng "the service label defaults to 'dev' when -s is omitted (recorded: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
fi

# --- workspace ---------------------------------------------------------------
echo "-w is passed through to docker exec"

reset_env
run_case shell -p proj -w /workspaces/proj
if has_line "$FAKE_EXEC_ARGV_FILE" "-it -w /workspaces/proj ${BASE_CID} zsh"; then
	ok "shell passes -w through to docker exec"
else
	ng "shell passes -w through to docker exec (recorded: $(cat "$FAKE_EXEC_ARGV_FILE" 2>/dev/null))"
fi

reset_env
run_case shell -p proj
if has_line "$FAKE_EXEC_ARGV_FILE" "-it ${BASE_CID} zsh"; then
	ok "omitting -w leaves docker exec without -w (falls back to the container's WORKDIR)"
else
	ng "omitting -w leaves docker exec without -w (recorded: $(cat "$FAKE_EXEC_ARGV_FILE" 2>/dev/null))"
fi

# --- shell: stopped container --------------------------------------------
echo "shell does not start a stopped container"

reset_env
export FAKE_RUNNING=false
run_case shell -p proj

assert_rc_nonzero "shell does not start a stopped container"
assert_stdout_empty "shell prints nothing on stdout when the container is stopped"
assert_stderr_has "kt-dev-up -p proj" "shell tells the caller to run kt-dev-up on the host"
assert_not_invoked "$FAKE_START_ARGV_FILE" "shell does not call docker start on a stopped container"
assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "shell does not exec into a stopped container"

# --- 引数の誤り -------------------------------------------------------------------
echo "argument errors print usage and nothing on stdout"

reset_env
run_case
assert_rc_nonzero "no arguments fails"
assert_stdout_empty "no arguments prints nothing on stdout"
assert_stderr_has "Usage:" "no arguments prints usage"

reset_env
run_case shell -p proj --bogus
assert_rc_nonzero "an unknown option fails"
assert_stdout_empty "an unknown option prints nothing on stdout"
assert_stderr_has "Unknown option" "the error identifies it as an unknown option"
assert_stderr_has "Usage:" "an unknown option prints usage"

# 廃止した位置引数形式（`<project>` を素で渡す）。素の語なので `-*` 分岐ではなく
# 「Unexpected argument」側（`*)` 分岐）を通る。その分岐自体を通すケースを
# 別に持つ。
reset_env
run_case shell -p proj myproj
assert_rc_nonzero "a bare positional argument (the retired '<project>' positional form) fails"
assert_stdout_empty "a bare positional argument prints nothing on stdout"
assert_stderr_has "Unexpected argument" "the error identifies it as an unexpected argument, not an unknown option"
assert_stderr_has "Usage:" "a bare positional argument prints usage"
assert_not_invoked "$FAKE_PS_ARGV_FILE" "a bare positional argument is rejected before any container lookup"

for args in "shell -p proj --help" "--help" "-h" "up -h" "-p proj --help"; do
	reset_env
	# shellcheck disable=SC2086 # 単語分割して引数列にする
	run_case $args
	assert_rc_zero "'$args' succeeds"
	assert_stdout_empty "'$args' prints nothing on stdout (usage goes to stderr)"
	assert_stderr_has "Usage:" "'$args' prints usage on stderr"
	assert_not_invoked "$FAKE_PS_ARGV_FILE" "'$args' does not look up any container"
done

reset_env
run_case check
assert_rc_nonzero "a subcommand without -p fails"
assert_stderr_has "-p" "the error names -p as required"
assert_not_invoked "$FAKE_PS_ARGV_FILE" "a missing -p is caught before any container lookup"

# --- 旧名の dock.sh ---------------------------------------------------------------
SSHD_EXEC="-i -u root ${BASE_CID} /usr/local/sbin/sshd-inetd"

assert_relayed() {
	assert_rc_zero "$1"
	assert_stdout_empty "$1: nothing on stdout"
	assert_stderr_has "dev-container.sh stdio -p %h" "$1: shows the new form"
	if has_line "$FAKE_EXEC_ARGV_FILE" "$SSHD_EXEC"; then
		ok "$1: reaches sshd-inetd"
	else
		ng "$1: reaches sshd-inetd (recorded: $(cat "$FAKE_EXEC_ARGV_FILE" 2>/dev/null))"
	fi
}

echo "dock.sh --stdio hands over to dev-container.sh and keeps stdout clean"

reset_env
run_script "$DOCK_SH" -p proj --stdio
assert_relayed "dock.sh --stdio hands over to dev-container.sh and keeps stdout clean"

reset_env
run_script "$DOCK_SH" --stdio -p proj -s worker
assert_relayed "dock.sh accepts --stdio before the other arguments"
if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.service=worker"; then
	ok "dock.sh passes the remaining arguments on"
else
	ng "dock.sh passes the remaining arguments on (recorded: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
fi

reset_env
export FAKE_EXEC_STDIN_FILE="$WORKDIR/stdin-received"
printf 'SSH-2.0-first\nsecond\n' >"$WORKDIR/stdin-sent"
run_script "$DOCK_SH" -p proj --stdio <"$WORKDIR/stdin-sent"
if cmp -s "$WORKDIR/stdin-sent" "$FAKE_EXEC_STDIN_FILE"; then
	ok "dock.sh leaves stdin for sshd"
else
	ng "dock.sh leaves stdin for sshd (received: $(cat "$FAKE_EXEC_STDIN_FILE" 2>/dev/null))"
fi

reset_env
export FAKE_RUNNING=false
run_script "$DOCK_SH" -p proj --stdio
assert_rc_eq 1 "dock.sh --stdio fails like stdio on a stopped container"
assert_stdout_empty "dock.sh --stdio prints nothing on stdout when the container is stopped"
assert_stderr_has "kt-dev-up -p proj" "dock.sh --stdio passes on the guidance from stdio"
assert_not_invoked "$FAKE_START_ARGV_FILE" "dock.sh --stdio does not start a stopped container"

reset_env
run_script "$DOCK_SH" --stdio
assert_rc_nonzero "dock.sh --stdio without other arguments fails in dev-container.sh"
assert_stderr_has "-p <compose-project> is required" "dock.sh --stdio without other arguments reaches the argument check"

echo "dock.sh --stdio works through a symlink"

# 絶対の symlink を指す相対の symlink。2段とも辿れないと隣が見つからない。
mkdir -p "$WORKDIR/link-a" "$WORKDIR/link-b"
ln -s "$DOCK_SH" "$WORKDIR/link-a/dock.sh"
ln -s ../link-a/dock.sh "$WORKDIR/link-b/dock.sh"

reset_env
run_script "$WORKDIR/link-b/dock.sh" -p proj --stdio
assert_relayed "dock.sh --stdio works through a symlink"

mkdir -p "$WORKDIR/copy"
cp "$DOCK_SH" "$WORKDIR/copy/dock.sh"

reset_env
run_script "$WORKDIR/copy/dock.sh" -p proj --stdio
assert_rc_nonzero "a copied dock.sh fails"
assert_stdout_empty "a copied dock.sh prints nothing on stdout"
assert_stderr_has "dev-container.sh stdio -p %h" "a copied dock.sh says how to change ProxyCommand"
assert_not_invoked "$FAKE_INVOKE_LOG" "a copied dock.sh does not touch containers"

echo "dock.sh without --stdio points to the kt- commands and fails"

for args in "-p proj" "-p proj --ensure-running" "-p proj --secrets-ok" ""; do
	reset_env
	# shellcheck disable=SC2086 # 単語分割して引数列にする
	run_script "$DOCK_SH" $args
	if [ "$CASE_RC" -ne 0 ] && [ -z "$CASE_STDOUT" ] && [[ "$CASE_STDERR" == *"kt-dev-up"* ]] &&
		[[ "$CASE_STDERR" == *"kt-dev-shell"* ]] && not_invoked "$FAKE_INVOKE_LOG"; then
		ok "dock.sh without --stdio points to the kt- commands and fails"
	else
		ng "dock.sh without --stdio points to the kt- commands and fails ('$args': rc=$CASE_RC, stdout: $CASE_STDOUT, stderr: $CASE_STDERR)"
	fi
done

# --- 結果 -----------------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
