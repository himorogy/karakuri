#!/usr/bin/env bash
#
# Tests for dev-rebuild.sh.
#
# docker daemon も devcontainer CLI も無しで走る。`devcontainer` と `docker` は
# フェイクへ差し替えるので、実際の挙動はここでは見ない。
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
REBUILD_SH="$TEST_DIR/../dev-rebuild.sh"

WORKDIR="$(cd "$(mktemp -d)" && pwd)"
trap 'rm -rf "$WORKDIR"' EXIT

FAKE_BIN_DIR="$WORKDIR/bin"
FAKE_CLI_DIR="$WORKDIR/cli"
FAKE_CYGPATH_DIR="$WORKDIR/cygpath"
# devcontainer CLI が無い状況を作る PATH 用。テストを走らせる環境の PATH には CLI が
# 入っていることがあるので、必要な道具だけを並べる。
SYS_DIR="$WORKDIR/sys"
mkdir -p "$FAKE_BIN_DIR" "$FAKE_CLI_DIR" "$FAKE_CYGPATH_DIR" "$SYS_DIR"
for tool in bash env cat; do
	ln -s "$(command -v "$tool")" "$SYS_DIR/$tool"
done

WORKSPACE_DIR="$WORKDIR/work space"
mkdir -p "$WORKSPACE_DIR"
: >"$WORKDIR/plain-file"

cat >"$FAKE_BIN_DIR/docker" <<'FAKE_DOCKER'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FAKE_DOCKER_LOG:?}"
FAKE_DOCKER

cat >"$FAKE_CLI_DIR/devcontainer" <<'FAKE_DEVCONTAINER'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"${FAKE_CLI_ARGV_FILE:?}"
exit "${FAKE_CLI_EXIT_CODE:-0}"
FAKE_DEVCONTAINER

cat >"$FAKE_CYGPATH_DIR/cygpath" <<'FAKE_CYGPATH'
#!/usr/bin/env bash
printf 'C:/converted[%s][%s]\n' "$1" "$2"
FAKE_CYGPATH

chmod +x "$FAKE_BIN_DIR/docker" "$FAKE_CLI_DIR/devcontainer" "$FAKE_CYGPATH_DIR/cygpath"

reset_env() {
	_case_seq=$((${_case_seq:-0} + 1))
	export FAKE_CLI_ARGV_FILE="$WORKDIR/cli-argv.$_case_seq"
	export FAKE_DOCKER_LOG="$WORKDIR/docker-log.$_case_seq"
	export FAKE_CLI_EXIT_CODE=0
	CASE_PATH="$FAKE_CLI_DIR:$FAKE_BIN_DIR:$PATH"
	CASE_CWD="$WORKDIR"
}

CASE_RC=0
CASE_STDERR=""
run_case() {
	local err="$WORKDIR/stderr"
	if (cd "$CASE_CWD" && PATH="$CASE_PATH" bash "$REBUILD_SH" "$@") >/dev/null 2>"$err"; then
		CASE_RC=0
	else
		CASE_RC=$?
	fi
	CASE_STDERR="$(cat "$err")"
}

assert_rc_zero() {
	if [ "$CASE_RC" -eq 0 ]; then
		ok "$1"
	else
		ng "$1 (rc=$CASE_RC, stderr: $CASE_STDERR)"
	fi
}

assert_rc_nonzero() {
	if [ "$CASE_RC" -ne 0 ]; then
		ok "$1"
	else
		ng "$1 (rc=0)"
	fi
}

assert_stderr_has() {
	case "$CASE_STDERR" in
	*"$1"*) ok "$2" ;;
	*) ng "$2 (stderr: $CASE_STDERR)" ;;
	esac
}

assert_stderr_lacks() {
	case "$CASE_STDERR" in
	*"$1"*) ng "$2 (stderr: $CASE_STDERR)" ;;
	*) ok "$2" ;;
	esac
}

# assert_cli_argv <label> <arg...> — CLI が 1 回だけ、この引数列で呼ばれたこと。
assert_cli_argv() {
	local label="$1" expected
	shift
	expected="$(printf '%s\n' "$@")"
	if [ -f "$FAKE_CLI_ARGV_FILE" ] && [ "$(cat "$FAKE_CLI_ARGV_FILE")" = "$expected" ]; then
		ok "$label"
	else
		ng "$label (recorded: $(cat "$FAKE_CLI_ARGV_FILE" 2>/dev/null))"
	fi
}

assert_untouched() {
	if [ ! -s "$FAKE_CLI_ARGV_FILE" ] && [ ! -s "$FAKE_DOCKER_LOG" ]; then
		ok "$1"
	else
		ng "$1 (cli: $(cat "$FAKE_CLI_ARGV_FILE" 2>/dev/null), docker: $(cat "$FAKE_DOCKER_LOG" 2>/dev/null))"
	fi
}

echo "dev-rebuild asks the devcontainer CLI to replace the container"
NAME="dev-rebuild asks the devcontainer CLI to replace the container"

reset_env
run_case "$WORKSPACE_DIR"
assert_rc_zero "$NAME"
assert_cli_argv "$NAME" up --remove-existing-container --workspace-folder "$WORKSPACE_DIR"
assert_stderr_has "kt-dev-up" "a successful rebuild points to kt-dev-up"

reset_env
CASE_CWD="$WORKSPACE_DIR"
run_case
assert_rc_zero "$NAME (no argument)"
assert_cli_argv "$NAME (no argument means the current directory)" \
	up --remove-existing-container --workspace-folder "$WORKSPACE_DIR"

reset_env
run_case "work space"
assert_cli_argv "$NAME (a relative path is passed as an absolute one)" \
	up --remove-existing-container --workspace-folder "$WORKSPACE_DIR"

reset_env
run_case --no-cache "$WORKSPACE_DIR"
assert_cli_argv "$NAME (--no-cache)" \
	up --remove-existing-container --workspace-folder "$WORKSPACE_DIR" --build-no-cache

reset_env
run_case "$WORKSPACE_DIR" --no-cache
assert_cli_argv "$NAME (--no-cache after the workspace)" \
	up --remove-existing-container --workspace-folder "$WORKSPACE_DIR" --build-no-cache

reset_env
CASE_PATH="$FAKE_CYGPATH_DIR:$CASE_PATH"
run_case "$WORKSPACE_DIR"
assert_cli_argv "$NAME (with cygpath, the path is converted by 'cygpath -am')" \
	up --remove-existing-container --workspace-folder "C:/converted[-am][$WORKSPACE_DIR]"

reset_env
export FAKE_CLI_EXIT_CODE=1
run_case "$WORKSPACE_DIR"
assert_rc_nonzero "a failing devcontainer CLI makes dev-rebuild fail"
assert_stderr_lacks "kt-dev-up" "a failed rebuild does not point to kt-dev-up"

echo "dev-rebuild rejects bad input before touching docker"
NAME="dev-rebuild rejects bad input before touching docker"

# assert_rejected <detail> <needle> — 直前のケースが、何にも触れずに失敗したこと。
assert_rejected() {
	assert_rc_nonzero "$NAME ($1)"
	assert_stderr_has "$2" "$NAME ($1: says why)"
	assert_untouched "$NAME ($1: nothing is called)"
}

reset_env
CASE_PATH="$FAKE_BIN_DIR:$SYS_DIR"
run_case "$WORKSPACE_DIR"
assert_rejected "no devcontainer CLI" "npm install -g --ignore-scripts @devcontainers/cli@"

reset_env
run_case "$WORKDIR/missing"
assert_rejected "missing workspace" "not found"

reset_env
run_case "$WORKDIR/plain-file"
assert_rejected "workspace is a file" "not found"

reset_env
run_case ""
assert_rejected "empty workspace" "not found"

reset_env
run_case --bogus "$WORKSPACE_DIR"
assert_rejected "unknown option" "unknown option"

reset_env
run_case "$WORKSPACE_DIR" "$WORKSPACE_DIR"
assert_rejected "extra argument" "unexpected argument"

reset_env
run_case --help
assert_rc_zero "--help succeeds"
assert_stderr_has ".devcontainer/" "--help says to read the .devcontainer/ diff"
assert_untouched "--help calls nothing"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
