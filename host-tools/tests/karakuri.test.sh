#!/usr/bin/env bash
#
# Tests for karakuri.sh.
#
# docker daemon なしで走る（dev container に docker socket は無い）。
# `docker` と `ssh` を PATH 先頭のフェイクスクリプトへ、karakuri.sh が呼ぶ
# prod-run.sh / dev-inject.sh / broker もフェイクへ差し替えるので、実際の
# docker compose / ssh / prod-run.sh の挙動はここでは見ない。
#
# フェイクの置き方: karakuri.sh は「自分自身が置かれているディレクトリ」から
# 隣のスクリプトを探すので、フェイクを詰めたディレクトリへ karakuri.sh の
# symlink を張り、そこから source する。karakuri.sh の実物をそのまま
# 読ませつつ、呼び先だけを差し替えられる。
#
# 同じ検査を bash と zsh の両方で回す（source される関数ファイルなので、
# 利用者のログインシェルがどちらでも同じに動く必要がある）。zsh がこの環境に
# 無ければ zsh 側は skip する。
#
set -uo pipefail

PASS=0
FAIL=0
SKIP=0

ok() {
	PASS=$((PASS + 1))
	printf '  ok   %s\n' "$1"
}

ng() {
	FAIL=$((FAIL + 1))
	printf '  FAIL %s\n' "$1" >&2
}

skip() {
	SKIP=$((SKIP + 1))
	printf '  skip %s\n' "$1"
}

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
KARAKURI_SH_REAL="$TEST_DIR/../karakuri.sh"

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

FAKE_BIN_DIR="$WORKDIR/bin"
mkdir -p "$FAKE_BIN_DIR"

ln -s "$KARAKURI_SH_REAL" "$FAKE_BIN_DIR/karakuri.sh"

# --- フェイク prod-run.sh / dev-inject.sh ---------------------------------------
# 受け取った引数を 1 行 1 引数で、環境をまるごと別ファイルへ記録する
# （printf '%s\n' "$@" は各引数をそのまま 1 行にするので、空白を含む引数が
# 誤って分割されていないかを行の内容そのもので確認できる）。
cat >"$FAKE_BIN_DIR/prod-run.sh" <<'FAKE_PROD_RUN'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"
exit "${FAKE_PROD_RUN_EXIT_CODE:-0}"
FAKE_PROD_RUN
chmod +x "$FAKE_BIN_DIR/prod-run.sh"

cat >"$FAKE_BIN_DIR/dev-inject.sh" <<'FAKE_DEV_INJECT'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"
[ -z "${FAKE_SEQUENCE_LOG:-}" ] || printf 'dev-inject\n' >>"$FAKE_SEQUENCE_LOG"
exit "${FAKE_DEV_INJECT_EXIT_CODE:-0}"
FAKE_DEV_INJECT
chmod +x "$FAKE_BIN_DIR/dev-inject.sh"

cat >"$FAKE_BIN_DIR/host-run.sh" <<'FAKE_HOST_RUN'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"
exit "${FAKE_HOST_RUN_EXIT_CODE:-0}"
FAKE_HOST_RUN
chmod +x "$FAKE_BIN_DIR/host-run.sh"

# broker は「実行可能な何かがそこにある」ことだけが要る（karakuri.sh は
# パスを組み立てて prod-run.sh / dev-inject.sh / host-run.sh へ渡すだけで、
# 自分では呼ばない）。
cat >"$FAKE_BIN_DIR/broker-bitwarden.sh" <<'FAKE_BROKER'
#!/usr/bin/env bash
echo "fake broker should not be executed by karakuri.sh" >&2
exit 70
FAKE_BROKER
chmod +x "$FAKE_BIN_DIR/broker-bitwarden.sh"

# --- フェイク docker -----------------------------------------------------------
# コンテナ特定は `docker compose ps` ではなく素の `docker ps` のラベル絞り
# （理由は karakuri.sh の kt-prod-shell の直上）。サブコマンドで分岐して、
# それぞれ引数を記録する。
cat >"$FAKE_BIN_DIR/docker" <<'FAKE_DOCKER'
#!/usr/bin/env bash
case "${1:-}" in
ps)
	printf '%s\n' "$@" >"${FAKE_PS_ARGV_FILE:?}"
	if [ -n "${FAKE_PS_STDOUT:-}" ]; then
		printf '%s\n' "$FAKE_PS_STDOUT"
	fi
	exit "${FAKE_PS_EXIT_CODE:-0}"
	;;
exec)
	printf '%s\n' "$@" >"${FAKE_EXEC_ARGV_FILE:?}"
	printf 'MSYS_NO_PATHCONV=%s\n' "${MSYS_NO_PATHCONV:-<unset>}" >"${FAKE_EXEC_ENV_FILE:?}"
	exit "${FAKE_EXEC_EXIT_CODE:-0}"
	;;
*)
	echo "fake docker: unexpected subcommand: ${1:-}" >&2
	exit 63
	;;
esac
FAKE_DOCKER
chmod +x "$FAKE_BIN_DIR/docker"

# --- フェイク ssh ---------------------------------------------------------------
# 呼ばれた引数を追記していく（port forwarding は「落としてから張る」ので
# 1 回の操作で複数回呼ばれる。順序も見たい）。
#
# `ssh -G` だけは別のファイルへ記録する。あれは接続も転送もせず設定を解決
# するだけの呼び出しで、kt-port-forward が「張る／落とす」ために呼ぶ ssh とは
# 役目が違う。同じログに混ぜると、「1 本目は -O exit である」「-fN が出た」
# という検査が崩れ、逆に「検査そのものが走っていない」ことを見たい側は
# -G の行を数え直す羽目になる。
#
# FAKE_SSH_STDERR は `ssh -fN` が背面へ回った後に吐く転送エラーの代役。
cat >"$FAKE_BIN_DIR/ssh" <<'FAKE_SSH'
#!/usr/bin/env bash
if [ "${1:-}" = "-G" ]; then
	printf '%s\n' "$*" >>"${FAKE_SSH_G_LOG:?}"
	[ -z "${FAKE_SEQUENCE_LOG:-}" ] || printf 'ssh:-G %s\n' "$*" >>"$FAKE_SEQUENCE_LOG"
	if [ -n "${FAKE_SSH_G_STDOUT:-}" ]; then
		printf '%s\n' "$FAKE_SSH_G_STDOUT"
	fi
	exit "${FAKE_SSH_G_EXIT_CODE:-0}"
fi
printf '%s\n' "$*" >>"${FAKE_SSH_LOG:?}"
[ -z "${FAKE_SEQUENCE_LOG:-}" ] || printf 'ssh:%s\n' "$*" >>"$FAKE_SEQUENCE_LOG"
if [ -n "${FAKE_SSH_STDERR:-}" ]; then
	printf '%s\n' "$FAKE_SSH_STDERR" >&2
fi
exit "${FAKE_SSH_EXIT_CODE:-0}"
FAKE_SSH
chmod +x "$FAKE_BIN_DIR/ssh"

# --- フェイク uname / ifconfig ----------------------------------------------------
# loopback alias の事前検査が働くのは macOS だけである（Linux は 127.0.0.0/8 の
# 全体が最初から bind でき、alias を足す作業自体が無い）。テストが走るのは
# Linux の dev container なので、uname を差し替えないと検査の中身は 1 行も
# 通らない。ifconfig も同じ理由で差し替える（ここに lo0 は無い）。
#
# karakuri.sh は uname も ifconfig も絶対パスでは呼ばないので、PATH 先頭への
# 差し替えがそのまま効く。
cat >"$FAKE_BIN_DIR/uname" <<'FAKE_UNAME'
#!/usr/bin/env bash
printf '%s\n' "${FAKE_UNAME_S:-Linux}"
FAKE_UNAME
chmod +x "$FAKE_BIN_DIR/uname"

cat >"$FAKE_BIN_DIR/ifconfig" <<'FAKE_IFCONFIG'
#!/usr/bin/env bash
if [ -n "${FAKE_IFCONFIG_STDOUT:-}" ]; then
	printf '%s\n' "$FAKE_IFCONFIG_STDOUT"
fi
exit "${FAKE_IFCONFIG_EXIT_CODE:-0}"
FAKE_IFCONFIG
chmod +x "$FAKE_BIN_DIR/ifconfig"

# --- フェイク dev-container.sh / loopback-setup.sh -------------------------------------------
# 記録の仕方は dev-inject.sh のフェイクと同じ。
#
# dev-container.sh はモード（サブコマンド）ごとに挙動と終了コードを分ける。呼ばれるたびに
# FAKE_SEQUENCE_LOG へ `dock:<mode>` を追記する。dev-inject.sh・ssh のフェイク
# も同じログへ追記するので、kt-dev-up の呼び出し順を突き合わせて確認できる。
cat >"$FAKE_BIN_DIR/dev-container.sh" <<'FAKE_DOCK'
#!/usr/bin/env bash
mode="${1:-}"

[ -z "${FAKE_SEQUENCE_LOG:-}" ] || printf 'dock:%s %s\n' "$mode" "$*" >>"$FAKE_SEQUENCE_LOG"

printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"

case "$mode" in
up) exit "${FAKE_DOCK_ENSURE_EXIT_CODE:-0}" ;;
check) exit "${FAKE_DOCK_SECRETS_OK_EXIT_CODE:-0}" ;;
*) exit "${FAKE_DOCK_EXIT_CODE:-0}" ;;
esac
FAKE_DOCK
chmod +x "$FAKE_BIN_DIR/dev-container.sh"

cat >"$FAKE_BIN_DIR/loopback-setup.sh" <<'FAKE_LOOPBACK_SETUP'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"
exit "${FAKE_LOOPBACK_SETUP_EXIT_CODE:-0}"
FAKE_LOOPBACK_SETUP
chmod +x "$FAKE_BIN_DIR/loopback-setup.sh"

cat >"$FAKE_BIN_DIR/dev-rebuild.sh" <<'FAKE_DEV_REBUILD'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${FAKE_ARGV_FILE:?}"
env >"${FAKE_ENV_FILE:?}"
exit "${FAKE_DEV_REBUILD_EXIT_CODE:-0}"
FAKE_DEV_REBUILD
chmod +x "$FAKE_BIN_DIR/dev-rebuild.sh"

# --- 検査対象の compose ファイル -------------------------------------------------
BASE_DIGEST="sha256:1111111111111111111111111111111111111111111111111111111111111111"
BASE_IMAGE="ghcr.io/acme/runtime-base"

COMPOSE_PINNED="$WORKDIR/compose.pinned.yaml"
cat >"$COMPOSE_PINNED" <<EOF
services:
  prod:
    image: ${BASE_IMAGE}@${BASE_DIGEST}
EOF

# --- 検査対象の compose ディレクトリ ------------------------------------------------
# プロジェクトごとに 1 枚の compose ファイルを持つ運用の fixture。ファイル名が
# repo 名になる（karakuri.sh はそれ以外の手掛かりでファイルを選ばない）ので、
# ここのファイル名はそのままテストで打つ repo 名でもある。
#
# ディレクトリを 2 つに分けてあるのは、正常系（.yaml と .yml が 1 つずつ）と
# 曖昧系（同じ repo に両方ある）を同じディレクトリに同居させると、片方の
# 検査がもう片方のファイルの存在に混ざるため。

# write_compose <path> <image ref> — 1 サービスだけの compose ファイルを書く。
write_compose() {
	mkdir -p "$(dirname "$1")"
	cat >"$1" <<EOF
services:
  prod:
    image: $2
EOF
}

# 正常系。.yaml と .yml が 1 つずつあり、どちらも同じイメージを pin している。
COMPOSE_DIR_OK="$WORKDIR/compose-dir"
write_compose "$COMPOSE_DIR_OK/app.yaml" "${BASE_IMAGE}@${BASE_DIGEST}"
write_compose "$COMPOSE_DIR_OK/legacy.yml" "${BASE_IMAGE}@${BASE_DIGEST}"

# 同じ repo に .yaml と .yml が両方ある。どちらを使うかは推測しない。
COMPOSE_DIR_BOTH="$WORKDIR/compose-dir-both"
write_compose "$COMPOSE_DIR_BOTH/dup.yaml" "${BASE_IMAGE}@${BASE_DIGEST}"
write_compose "$COMPOSE_DIR_BOTH/dup.yml" "${BASE_IMAGE}@${BASE_DIGEST}"

BASE_SHA="1234567890abcdef1234567890abcdef12345678"
BASE_CID="cafe0123deadbeef"

FAKE_HOME="$WORKDIR/home"
# ログの置き場所。XDG_STATE_HOME をここへ向けて、実際の ~/.local/state を
# 汚さない（reset_env が FAKE_HOME ごと作り直すので、テストの間で残らない）。
FAKE_STATE_HOME="$FAKE_HOME/state"

# --- 検査対象の ifconfig lo0 の出力 -------------------------------------------------
# macOS の `ifconfig lo0` の形をそのまま写したもの。karakuri.sh は「inet <addr>
# の後ろに空白がある」で照合するので、行の前後の空白まで含めて実物に寄せる。
LO0_BASE_LINE='lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384'

# 127.0.0.1 だけ。alias を 1 本も足していない素の状態。
LO0_BARE="$(printf '%s\n\tinet 127.0.0.1 netmask 0xff000000' "$LO0_BASE_LINE")"

# 転送が bind したい 127.0.1.1 が alias として載っている状態。
LO0_WITH_ALIAS="$(printf '%s\n\tinet 127.0.0.1 netmask 0xff000000\n\tinet 127.0.1.1 netmask 0xff000000' "$LO0_BASE_LINE")"

# 前方一致で誤って通さないことを見るための fixture。127.0.1.10 は載っているが
# 127.0.1.1 は載っていない（文字列としては前者が後者を含む）。
LO0_NEAR_MISS="$(printf '%s\n\tinet 127.0.0.1 netmask 0xff000000\n\tinet 127.0.1.10 netmask 0xff000000' "$LO0_BASE_LINE")"

# --- 走らせる --------------------------------------------------------------------

SHELL_UNDER_TEST=bash

# 正常系の環境をまとめて張る。個々のテストで一部だけ上書き/unset する。
reset_env() {
	# 一時ファイル名は $$（実行間）と単調増加のカウンタ（実行内）で分離する。
	# $RANDOM を使わない理由は dev-container.test.sh の reset_env。
	_case_seq=$((${_case_seq:-0} + 1))
	export KARAKURI_SH="$FAKE_BIN_DIR/karakuri.sh"
	export KARAKURI_PROD_COMPOSE="$COMPOSE_PINNED"
	unset KARAKURI_ORG KARAKURI_PROD_INSTALL KARAKURI_PROD_RUN KARAKURI_BW_BIN KARAKURI_TOOL_DIR
	# 既定は単一ファイル運用。ディレクトリ運用を見るテストが個別に張る。
	unset KARAKURI_PROD_COMPOSE_DIR

	export FAKE_ARGV_FILE="$WORKDIR/argv.$$.$_case_seq"
	export FAKE_ENV_FILE="$WORKDIR/env.$$.$_case_seq"
	export FAKE_PS_ARGV_FILE="$WORKDIR/ps-argv.$$.$_case_seq"
	export FAKE_EXEC_ARGV_FILE="$WORKDIR/exec-argv.$$.$_case_seq"
	export FAKE_EXEC_ENV_FILE="$WORKDIR/exec-env.$$.$_case_seq"
	export FAKE_SSH_LOG="$WORKDIR/ssh-log.$$.$_case_seq"
	export FAKE_SSH_G_LOG="$WORKDIR/ssh-g-log.$$.$_case_seq"
	export FAKE_SEQUENCE_LOG="$WORKDIR/sequence.$$.$_case_seq"

	export FAKE_PS_STDOUT="$BASE_CID"
	export FAKE_PS_EXIT_CODE=0
	export FAKE_EXEC_EXIT_CODE=0

	# dev-container.sh フェイクの既定はどのモードも成功（secrets は注入済み扱いで
	# dev-inject を呼ばない）。
	unset FAKE_DOCK_EXIT_CODE FAKE_DOCK_ENSURE_EXIT_CODE FAKE_DOCK_SECRETS_OK_EXIT_CODE

	# 既定は「Linux・ssh は全部成功・端末へ何も吐かない」。loopback alias の
	# 検査とログ分離を見るテストが、必要なものだけを個別に張る。
	export FAKE_UNAME_S=Linux
	unset FAKE_SSH_EXIT_CODE FAKE_SSH_STDERR
	unset FAKE_SSH_G_STDOUT FAKE_SSH_G_EXIT_CODE
	unset FAKE_IFCONFIG_STDOUT FAKE_IFCONFIG_EXIT_CODE

	rm -rf "$FAKE_HOME"
	mkdir -p "$FAKE_HOME/.ssh"

	# 未設定時の既定を見るテストだけがこれを unset する。
	export XDG_STATE_HOME="$FAKE_STATE_HOME"
}

# run_case <function> [args...] — karakuri.sh を source して、渡した関数を
# 1 回呼ぶ。HOME はフェイクへ差し替える（XDG_STATE_HOME 未設定時の既定
# `$HOME/.local/state` を実際の場所にしないため、また zsh の起動ファイルの
# 影響を受けないため）。
# 結果は CASE_RC / CASE_STDOUT / CASE_STDERR に残す。
CASE_RC=0
CASE_STDOUT=""
CASE_STDERR=""
run_case() {
	local out err
	out="$(mktemp)"
	err="$(mktemp)"
	# 単一引用符は意図的。この文字列を展開するのは検査対象のシェルであって、
	# ここではない（$KARAKURI_SH も "$@" も向こうで解決される）。
	# shellcheck disable=SC2016
	if PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
		"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; "$@"' \
		karakuri-test "$@" >"$out" 2>"$err"; then
		CASE_RC=0
	else
		CASE_RC=$?
	fi
	CASE_STDOUT="$(cat "$out")"
	CASE_STDERR="$(cat "$err")"
	rm -f "$out" "$err"
}

# run_case_redefined <definitions> <function> [args...] — karakuri.sh を
# source した後に <definitions>（関数の再定義を書いたシェルの文字列）を評価
# してから、渡した関数を 1 回呼ぶ。結果は run_case と同じく CASE_* に残す。
run_case_redefined() {
	local out err
	out="$(mktemp)"
	err="$(mktemp)"
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	if PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
		"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; eval "$1"; shift; "$@"' \
		karakuri-test "$@" >"$out" 2>"$err"; then
		CASE_RC=0
	else
		CASE_RC=$?
	fi
	CASE_STDOUT="$(cat "$out")"
	CASE_STDERR="$(cat "$err")"
	rm -f "$out" "$err"
}

# run_case_without_script <script> <function> [args...] — $FAKE_BIN_DIR の
# <script> を退避した状態で run_case を回し、戻してから返る。復元は呼び出し
# 側のアサーションより前に済むので、アサーションが落ちても後続のケースは
# script のある状態で走る。
run_case_without_script() {
	local script="$1"
	shift
	mv "$FAKE_BIN_DIR/$script" "$WORKDIR/$script.hidden"
	run_case "$@"
	mv "$WORKDIR/$script.hidden" "$FAKE_BIN_DIR/$script"
}

# --- アサーション ----------------------------------------------------------------

# `--` は grep への必須引数。"-p" や "-c" のように先頭が "-" の期待値を
# パターンではなくオプションとして誤解釈させないため。
has_line() { [ -f "$1" ] && grep -qxF -- "$2" "$1"; }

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
		ng "$1 (rc=0, stdout: $CASE_STDOUT)"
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

assert_stdout_has() {
	case "$CASE_STDOUT" in
	*"$1"*) ok "$2" ;;
	*) ng "$2 (stdout: $CASE_STDOUT)" ;;
	esac
}

assert_stdout_lacks() {
	case "$CASE_STDOUT" in
	*"$1"*) ng "$2 (stdout: $CASE_STDOUT)" ;;
	*) ok "$2" ;;
	esac
}

assert_stdout_is() {
	if [ "$CASE_STDOUT" = "$1" ]; then
		ok "$2"
	else
		ng "$2 (stdout: $CASE_STDOUT)"
	fi
}

assert_argv_has() {
	if has_line "$FAKE_ARGV_FILE" "$1"; then
		ok "$2"
	else
		ng "$2 (argv: $(cat "$FAKE_ARGV_FILE" 2>/dev/null))"
	fi
}

assert_argv_lacks() {
	if has_line "$FAKE_ARGV_FILE" "$1"; then
		ng "$2 (argv: $(cat "$FAKE_ARGV_FILE" 2>/dev/null))"
	else
		ok "$2"
	fi
}

assert_env_has() {
	if has_line "$FAKE_ENV_FILE" "$1"; then
		ok "$2"
	else
		ng "$2 (env had: $(grep -E '^(GIT_|PROD_|COMPOSE_|DEV_|BROKER_)' "$FAKE_ENV_FILE" 2>/dev/null | tr '\n' ' '))"
	fi
}

assert_not_invoked() {
	if [ -f "$1" ]; then
		ng "$2"
	else
		ok "$2"
	fi
}

assert_sequence_has() {
	if grep -qF -- "$1" "$FAKE_SEQUENCE_LOG" 2>/dev/null; then
		ok "$2"
	else
		ng "$2 (sequence: $(tr '\n' '/' <"$FAKE_SEQUENCE_LOG" 2>/dev/null))"
	fi
}

assert_sequence_lacks() {
	if grep -qF -- "$1" "$FAKE_SEQUENCE_LOG" 2>/dev/null; then
		ng "$2 (sequence: $(tr '\n' '/' <"$FAKE_SEQUENCE_LOG" 2>/dev/null))"
	else
		ok "$2"
	fi
}

# assert_sequence_order <first> <second> <description> — FAKE_SEQUENCE_LOG の
# 中で <first> を含む行が <second> を含む行より前にあることを見る。
assert_sequence_order() {
	local first="$1" second="$2" desc="$3" l1 l2
	l1="$(grep -nF -- "$first" "$FAKE_SEQUENCE_LOG" 2>/dev/null | head -1 | cut -d: -f1)"
	l2="$(grep -nF -- "$second" "$FAKE_SEQUENCE_LOG" 2>/dev/null | head -1 | cut -d: -f1)"
	if [ -n "$l1" ] && [ -n "$l2" ] && [ "$l1" -lt "$l2" ]; then
		ok "$desc"
	else
		ng "$desc (sequence: $(tr '\n' '/' <"$FAKE_SEQUENCE_LOG" 2>/dev/null))"
	fi
}

# --- 検査本体（bash と zsh で 2 回回す） ------------------------------------------

run_suite() {
	local s="$SHELL_UNDER_TEST"

	# --- <org/repo> の解決 -------------------------------------------------------
	echo "[$s] repository spec is resolved from one argument"
	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_rc_zero "[$s] <org>/<repo> form succeeds"
	assert_env_has "GIT_REPO=https://github.com/acme/app.git" "[$s] <org>/<repo> becomes the clone URL"
	assert_env_has "GIT_REF=$BASE_SHA" "[$s] the sha is passed through as GIT_REF"

	reset_env
	export KARAKURI_ORG=acme
	run_case kt-prod-run app "$BASE_SHA" deploy

	assert_rc_zero "[$s] bare <repo> succeeds when KARAKURI_ORG is set"
	assert_env_has "GIT_REPO=https://github.com/acme/app.git" "[$s] KARAKURI_ORG fills in the missing org"

	reset_env
	run_case kt-prod-run app "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] bare <repo> without KARAKURI_ORG fails"
	assert_stderr_has "KARAKURI_ORG" "[$s] the error names KARAKURI_ORG"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] prod-run.sh is not invoked when the org cannot be resolved"

	reset_env
	run_case kt-prod-run acme/team/app "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] more than one '/' in the spec fails"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] prod-run.sh is not invoked for a malformed spec"

	# --- compose project 名 ------------------------------------------------------
	echo "[$s] COMPOSE_PROJECT_NAME is per repository"
	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA" deploy
	assert_env_has "COMPOSE_PROJECT_NAME=prod-app" "[$s] prod-run sets COMPOSE_PROJECT_NAME=prod-<repo>"

	reset_env
	run_case kt-prod-up acme/app "$BASE_SHA"
	assert_env_has "COMPOSE_PROJECT_NAME=prod-app" "[$s] prod-up sets COMPOSE_PROJECT_NAME=prod-<repo>"
	assert_argv_has "sleep" "[$s] prod-up runs sleep as the base command"

	# --- prod-run: install 段と sh -c ---------------------------------------------
	echo "[$s] the install stage decides whether sh -c is used"
	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_argv_has "sh" "[$s] the default install stage goes through sh -c"
	assert_argv_has "-c" "[$s] sh is given -c"
	assert_argv_has "pnpm install --frozen-lockfile && pnpm 'deploy'" "[$s] install and task are joined with &&"

	reset_env
	export KARAKURI_PROD_INSTALL=""
	run_case kt-prod-run acme/app "$BASE_SHA" deploy "a b"

	assert_rc_zero "[$s] an empty KARAKURI_PROD_INSTALL still runs"
	assert_argv_lacks "-c" "[$s] an empty KARAKURI_PROD_INSTALL does not go through sh -c"
	assert_argv_has "pnpm" "[$s] the runner is passed as its own argument"
	assert_argv_has "deploy" "[$s] the task is passed as its own argument"
	assert_argv_has "a b" "[$s] an argument containing a space stays one argument"

	reset_env
	export KARAKURI_PROD_INSTALL=""
	export KARAKURI_PROD_RUN="npm run"
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_argv_has "npm" "[$s] a two-word KARAKURI_PROD_RUN becomes two arguments (first)"
	assert_argv_has "run" "[$s] a two-word KARAKURI_PROD_RUN becomes two arguments (second)"

	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA" deploy "a b"
	assert_argv_has "pnpm install --frozen-lockfile && pnpm 'deploy' 'a b'" \
		"[$s] arguments are quoted before being concatenated for sh -c"

	# --- broker 依存部 ------------------------------------------------------------
	echo "[$s] broker-specific environment is built in one place"
	reset_env
	export KARAKURI_BW_BIN="/opt/bw"
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_env_has "BROKER_BW_ITEM=env/app/shared/prod,env/app/prod" "[$s] prod broker items follow the naming convention"
	assert_env_has "BROKER_BW_BIN=/opt/bw" "[$s] KARAKURI_BW_BIN reaches the broker"
	assert_env_has "PROD_BROKER=$FAKE_BIN_DIR/broker-bitwarden.sh" "[$s] the broker next to karakuri.sh is used"

	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA" deploy
	if grep -q '^BROKER_BW_BIN=' "$FAKE_ENV_FILE" 2>/dev/null; then
		ng "[$s] BROKER_BW_BIN is left unset when KARAKURI_BW_BIN is unset"
	else
		ok "[$s] BROKER_BW_BIN is left unset when KARAKURI_BW_BIN is unset"
	fi

	# 差し替え点であることの確認: 同名の関数を後から定義すると、そちらが使われる。
	reset_env
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	run_case_redefined 'kt-broker-env() { printf "OTHER_BROKER_REF=%s/%s\n" "$1" "$2"; }
kt-broker-command() { printf "/opt/other-broker\n"; }' \
		kt-prod-run acme/app "$BASE_SHA" deploy
	assert_rc_zero "[$s] a replaced broker implementation still runs"

	assert_env_has "OTHER_BROKER_REF=prod/app" "[$s] the replaced kt-broker-env decides the broker environment"
	assert_env_has "PROD_BROKER=/opt/other-broker" "[$s] the replaced kt-broker-command decides the broker path"
	if grep -qE '^BROKER_BW_(OPTIONAL_)?ITEM=' "$FAKE_ENV_FILE" 2>/dev/null; then
		ng "[$s] the Bitwarden-specific variables are gone once the broker is replaced"
	else
		ok "[$s] the Bitwarden-specific variables are gone once the broker is replaced"
	fi

	# --- dev-inject ---------------------------------------------------------------
	echo "[$s] dev-inject builds the item list, and -p reaches DEV_COMPOSE_PROJECT verbatim"
	reset_env
	run_case _karakuri_dev_inject -p dotfiles-dev -b dotfiles

	assert_rc_zero "[$s] dev-inject succeeds"
	assert_env_has "DEV_COMPOSE_PROJECT=dotfiles-dev" \
		"[$s] dev-inject passes -p through to DEV_COMPOSE_PROJECT verbatim"
	assert_env_has "BROKER_BW_ITEM=env/dotfiles/shared/dev,env/_common/dev,env/dotfiles/dev" \
		"[$s] dev broker items are ordered shared, common, personal, keyed by -b"
	if [ -n "$(cat "$FAKE_ARGV_FILE" 2>/dev/null)" ]; then
		ng "[$s] dev-inject.sh is called without arguments"
	else
		ok "[$s] dev-inject.sh is called without arguments"
	fi

	echo "[$s] dev-inject defaults the broker key to the -p value"
	reset_env
	run_case _karakuri_dev_inject -p dotfiles

	assert_rc_zero "[$s] dev-inject succeeds without -b"
	assert_env_has "DEV_COMPOSE_PROJECT=dotfiles" \
		"[$s] DEV_COMPOSE_PROJECT is the bare -p value when it has no '-dev' suffix"
	assert_env_has "BROKER_BW_ITEM=env/dotfiles/shared/dev,env/_common/dev,env/dotfiles/dev" \
		"[$s] dev-inject defaults the broker key to the -p value"

	echo "[$s] dev-inject -s sets DEV_SERVICE; omitting -s leaves it unset"
	reset_env
	run_case _karakuri_dev_inject -p dotfiles -s worker
	assert_env_has "DEV_SERVICE=worker" "[$s] -s reaches DEV_SERVICE"

	reset_env
	run_case _karakuri_dev_inject -p dotfiles
	if grep -q '^DEV_SERVICE=' "$FAKE_ENV_FILE" 2>/dev/null; then
		ng "[$s] DEV_SERVICE is left unset when -s is omitted"
	else
		ok "[$s] DEV_SERVICE is left unset when -s is omitted"
	fi

	echo "[$s] dev-inject rejects a -p or -b value containing '/'"
	reset_env
	run_case _karakuri_dev_inject -p acme/dotfiles
	assert_rc_nonzero "[$s] dev-inject rejects a -p value containing '/'"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] dev-inject.sh is not invoked for a malformed -p value"

	reset_env
	run_case _karakuri_dev_inject -p dotfiles -b acme/dotfiles
	assert_rc_nonzero "[$s] dev-inject rejects a -b value containing '/'"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] dev-inject.sh is not invoked for a malformed -b value"

	echo "[$s] dev-inject rejects _common as the broker key"
	reset_env
	run_case _karakuri_dev_inject -p dotfiles -b _common
	assert_rc_nonzero "[$s] -b _common fails"
	assert_stderr_has "_common" "[$s] the error names _common"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] dev-inject.sh is not invoked when -b is _common"

	reset_env
	run_case _karakuri_dev_inject -p _common
	assert_rc_nonzero "[$s] -p _common fails when -b is omitted, since the broker key then defaults to _common"
	assert_stderr_has "_common" "[$s] the error names _common"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] dev-inject.sh is not invoked when the broker key defaults to _common"

	echo "[$s] dev-inject rejects the old single positional-argument form"
	reset_env
	run_case _karakuri_dev_inject dotfiles
	assert_rc_nonzero "[$s] a bare positional argument fails"
	assert_stderr_has "Usage:" "[$s] a bare positional argument prints usage"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] dev-inject.sh is not invoked for a positional argument"

	echo "[$s] dev-inject requires -p"
	reset_env
	run_case _karakuri_dev_inject
	assert_rc_nonzero "[$s] dev-inject with no arguments fails"
	assert_stderr_has "Usage:" "[$s] dev-inject with no arguments prints usage"

	reset_env
	run_case _karakuri_dev_inject -b dotfiles
	assert_rc_nonzero "[$s] dev-inject fails when -p is omitted even if -b is given"
	assert_stderr_has "Usage:" "[$s] omitting -p prints usage"

	echo "[$s] dev-inject argument errors: missing values and unknown options"
	reset_env
	run_case _karakuri_dev_inject -p
	assert_rc_nonzero "[$s] -p without a value fails"
	assert_stderr_has "-p requires a value" "[$s] the error names -p"

	reset_env
	run_case _karakuri_dev_inject -p dotfiles -b
	assert_rc_nonzero "[$s] -b without a value fails"
	assert_stderr_has "-b requires a value" "[$s] the error names -b"

	reset_env
	run_case _karakuri_dev_inject -p dotfiles -s
	assert_rc_nonzero "[$s] -s without a value fails"
	assert_stderr_has "-s requires a value" "[$s] the error names -s"

	reset_env
	run_case _karakuri_dev_inject -p dotfiles --bogus
	assert_rc_nonzero "[$s] an unknown argument fails"
	assert_stderr_has "Usage:" "[$s] an unknown argument prints usage"

	# --- kt-run ---------------------------------------------------------------
	echo "[$s] kt-run requires -b, passed before starting host-run.sh"
	reset_env
	run_case kt-run -- echo hi
	assert_rc_nonzero "[$s] 否定対照: 項目キーの省略は供給層を起動する前に拒否される (rc)"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] 否定対照: 項目キーの省略は供給層を起動する前に拒否される (host-run.sh not invoked)"

	echo "[$s] kt-run rejects a -b value containing '/'"
	reset_env
	run_case kt-run -b acme/app -- echo hi
	assert_rc_nonzero "[$s] a -b value with '/' fails"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] host-run.sh is not invoked for a malformed -b value"

	echo "[$s] kt-run rejects _common as the broker key regardless of -e"
	reset_env
	run_case kt-run -b _common -- echo hi
	assert_rc_nonzero "[$s] -b _common fails under the default -e (dev)"
	assert_stderr_has "_common" "[$s] the error names _common (dev)"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] host-run.sh is not invoked when -b is _common (dev)"

	reset_env
	run_case kt-run -e prod -b _common -- echo hi
	assert_rc_nonzero "[$s] -b _common fails under -e prod too"
	assert_stderr_has "_common" "[$s] the error names _common (prod)"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] host-run.sh is not invoked when -b is _common (prod)"

	echo "[$s] kt-run rejects a positional argument before '--'"
	reset_env
	run_case kt-run bogus -b acme -- echo hi
	assert_rc_nonzero "[$s] a positional argument before '--' fails"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] host-run.sh is not invoked for a positional argument before '--'"

	echo "[$s] 否定対照: 未知の -e は broker を起動する前に拒否される"
	reset_env
	run_case kt-run -b acme -e staging -- echo hi
	assert_rc_nonzero "[$s] 否定対照: 未知の -e は broker を起動する前に拒否される (rc)"
	assert_stderr_has "kt-run: unknown -e" "[$s] the error is kt-run's own -e validation, not the broker's"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] 否定対照: 未知の -e は broker を起動する前に拒否される (host-run.sh not invoked)"

	echo "[$s] kt-run passes the command after '--' verbatim, unshifted and unshelled"
	reset_env
	run_case kt-run -b acme -- echo "hello world" --looks-like-an-option

	assert_rc_zero "[$s] kt-run succeeds on the happy path"
	assert_argv_has "echo" "[$s] the command name reaches host-run.sh"
	assert_argv_has "hello world" "[$s] an argument with embedded spaces stays a single argument"
	assert_argv_has "--looks-like-an-option" "[$s] an argument that looks like an option after '--' is not interpreted by kt-run"

	echo "[$s] kt-run defaults to -e dev: shared -> common -> personal (3 items)"
	reset_env
	run_case kt-run -b acme -- echo hi
	assert_env_has "BROKER_BW_ITEM=env/acme/shared/dev,env/_common/dev,env/acme/dev" \
		"[$s] the default (-e dev) item order matches the existing dev-inject convention"
	assert_env_has "HOST_BROKER=$FAKE_BIN_DIR/broker-bitwarden.sh" \
		"[$s] the broker next to karakuri.sh is passed as HOST_BROKER"

	echo "[$s] kt-run -e prod: shared -> project (2 items, no common item)"
	reset_env
	run_case kt-run -e prod -b acme -- echo hi
	assert_env_has "BROKER_BW_ITEM=env/acme/shared/prod,env/acme/prod" \
		"[$s] the -e prod item order matches the existing prod-launch convention"

	echo "[$s] only the shared item is optional"
	reset_env
	run_case kt-run -b acme -- echo hi
	assert_env_has "BROKER_BW_OPTIONAL_ITEM=env/acme/shared/dev" \
		"[$s] only the dev shared item is optional"

	reset_env
	run_case kt-run -e prod -b acme -- echo hi
	assert_env_has "BROKER_BW_OPTIONAL_ITEM=env/acme/shared/prod" \
		"[$s] only the prod shared item is optional"

	echo "[$s] kt-run's broker resolution is replaceable, same as the other functions"
	reset_env
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	run_case_redefined 'kt-broker-env() { printf "OTHER_BROKER_REF=%s/%s\n" "$1" "$2"; }
kt-broker-command() { printf "/opt/other-broker\n"; }' \
		kt-run -b acme -- echo hi
	assert_rc_zero "[$s] a replaced broker implementation still runs under kt-run"

	assert_env_has "OTHER_BROKER_REF=dev/acme" "[$s] the replaced kt-broker-env decides kt-run's broker environment"
	assert_env_has "HOST_BROKER=/opt/other-broker" "[$s] the replaced kt-broker-command decides kt-run's broker path"

	# --- shims ディレクトリの PATH 追加 ----------------------------------------------
	echo "[$s] sourcing karakuri.sh appends the shims directory to PATH, without duplicating it"
	reset_env
	local shims_dir="$FAKE_BIN_DIR/shims"
	local path_out
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	path_out="$(PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
		"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; printf "%s" "$PATH"')"

	case ":${path_out}:" in
	*":${shims_dir}:"*) ok "[$s] the shims directory is on PATH after sourcing" ;;
	*) ng "[$s] the shims directory is not on PATH after sourcing (PATH: $path_out)" ;;
	esac

	case "$path_out" in
	"$FAKE_BIN_DIR:"*) ok "[$s] the existing PATH prefix is unchanged (the shims directory is appended, not prepended)" ;;
	*) ng "[$s] the existing PATH prefix changed (PATH: $path_out)" ;;
	esac

	local dedup_path shims_count
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	dedup_path="$(PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
		"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; . "$KARAKURI_SH" || exit 90; printf "%s" "$PATH"')"
	shims_count="$(printf '%s' "$dedup_path" | tr ':' '\n' | grep -cxF "$shims_dir")"
	if [ "$shims_count" -eq 1 ]; then
		ok "[$s] 何度 source しても shim のディレクトリが PATH に重複しない"
	else
		ng "[$s] 何度 source しても shim のディレクトリが PATH に重複しない (count: $shims_count, PATH: $dedup_path)"
	fi

	# --- kt-dev-up: オーケストレーション ------------------------------------------
	echo "[$s] kt-dev-up calls dev-container.sh with -p/-s verbatim, never assembling names"
	reset_env
	run_case kt-dev-up -p myproj-dev -s worker

	assert_rc_zero "[$s] kt-dev-up succeeds on the happy path"
	assert_sequence_has "dock:up up -p myproj-dev -s worker" \
		"[$s] dev-container.sh up receives -p/-s verbatim"
	assert_sequence_has "dock:check check -p myproj-dev -s worker" \
		"[$s] dev-container.sh check receives -p/-s verbatim"

	echo "[$s] kt-dev-up stops after port forwarding"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	run_case kt-dev-up -p myproj

	assert_rc_zero "[$s] the happy path with port forwarding succeeds"
	assert_sequence_order "dock:up" "dock:check" \
		"[$s] up runs before check"
	assert_sequence_order "dock:check" "dev-inject" \
		"[$s] dev-inject runs only after check"
	assert_sequence_order "dev-inject" "ssh:-G" \
		"[$s] the port-forward check runs only after dev-inject finishes"
	assert_sequence_order "ssh:-G" "ssh:-fN" \
		"[$s] the forward is started after the check"
	assert_sequence_lacks "dock:shell" \
		"[$s] kt-dev-up does not open an interactive shell"

	# ここがずれると PORT-FORWARDING.md / example/README.md が案内する ssh
	# Host と食い違い、`LocalForward` を書いていても「転送を持たないホスト」
	# と誤診断される。
	if has_line "$FAKE_SSH_G_LOG" "-G myproj"; then
		ok "[$s] the port-forward check queries 'ssh -G' with the -p value verbatim when -H is omitted"
	else
		ng "[$s] the port-forward check queries 'ssh -G' with the -p value verbatim when -H is omitted (log: $(cat "$FAKE_SSH_G_LOG" 2>/dev/null))"
	fi
	if has_line "$FAKE_SSH_LOG" "-fN myproj"; then
		ok "[$s] 'ssh -fN' is started against the -p value verbatim when -H is omitted"
	else
		ng "[$s] 'ssh -fN' is started against the -p value verbatim when -H is omitted (log: $(cat "$FAKE_SSH_LOG" 2>/dev/null))"
	fi

	reset_env
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	export FAKE_SSH_EXIT_CODE=1
	run_case kt-dev-up -p myproj

	assert_rc_nonzero "[$s] kt-dev-up fails when port forwarding fails"

	reset_env
	run_case kt-dev-up -p myproj

	assert_rc_zero "[$s] no LocalForward is not a failure"
	assert_stderr_has "has no LocalForward" \
		"[$s] the message names the missing LocalForward"
	assert_stderr_has "skipping port forwarding" \
		"[$s] the message says port forwarding was skipped"
	assert_sequence_lacks "ssh:-fN" \
		"[$s] 'ssh -fN' is never invoked for a host with no LocalForward"
	assert_sequence_lacks "dev-inject" \
		"[$s] check succeeding means dev-inject is never called"
	assert_sequence_lacks "dock:shell" \
		"[$s] skipping port forwarding does not open an interactive shell either"

	reset_env
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	run_case kt-dev-up -p myproj-dev

	assert_rc_zero "[$s] the happy path succeeds when -p already carries the compose '-dev' suffix"
	if has_line "$FAKE_SSH_G_LOG" "-G myproj-dev"; then
		ok "[$s] the ssh host keeps the full -p value ('myproj-dev'), not a stripped 'myproj'"
	else
		ng "[$s] the ssh host keeps the full -p value ('myproj-dev'), not a stripped 'myproj' (log: $(cat "$FAKE_SSH_G_LOG" 2>/dev/null))"
	fi
	if has_line "$FAKE_SSH_LOG" "-fN myproj-dev"; then
		ok "[$s] 'ssh -fN' targets 'myproj-dev', matching the -p value exactly"
	else
		ng "[$s] 'ssh -fN' targets 'myproj-dev', matching the -p value exactly (log: $(cat "$FAKE_SSH_LOG" 2>/dev/null))"
	fi

	echo "[$s] kt-dev-up -H uses the given name verbatim"
	reset_env
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	run_case kt-dev-up -p myproj-dev -H otherhost

	assert_rc_zero "[$s] the happy path succeeds with -H set"
	if has_line "$FAKE_SSH_G_LOG" "-G otherhost"; then
		ok "[$s] kt-dev-up -H uses the given name verbatim (ssh -G)"
	else
		ng "[$s] kt-dev-up -H uses the given name verbatim (ssh -G) (log: $(cat "$FAKE_SSH_G_LOG" 2>/dev/null))"
	fi
	if has_line "$FAKE_SSH_LOG" "-fN otherhost"; then
		ok "[$s] kt-dev-up -H uses the given name verbatim (kt-port-forward)"
	else
		ng "[$s] kt-dev-up -H uses the given name verbatim (kt-port-forward) (log: $(cat "$FAKE_SSH_LOG" 2>/dev/null))"
	fi
	if has_line "$FAKE_SSH_G_LOG" "-G myproj-dev"; then
		ng "[$s] the -p value is not used as the ssh host when -H is set"
	else
		ok "[$s] the -p value is not used as the ssh host when -H is set"
	fi

	echo "[$s] kt-dev-up -H without a value fails"
	reset_env
	run_case kt-dev-up -p myproj -H
	assert_rc_nonzero "[$s] -H without a value fails"
	assert_stderr_has "-H requires a value" "[$s] the error names -H"

	echo "[$s] kt-dev-up injects using -p verbatim (no <project>-dev assembly)"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	run_case kt-dev-up -p myproj-dev

	assert_rc_zero "[$s] kt-dev-up succeeds after injecting"
	assert_env_has "DEV_COMPOSE_PROJECT=myproj-dev" \
		"[$s] DEV_COMPOSE_PROJECT is the -p value verbatim, not '<value>-dev'"
	assert_env_has "BROKER_BW_ITEM=env/myproj-dev/shared/dev,env/_common/dev,env/myproj-dev/dev" \
		"[$s] the broker item names are built from the -p value, not a bare project name"

	echo "[$s] kt-dev-up -b sets the broker item key independently of -p"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	run_case kt-dev-up -p myproj-dev -b myproj

	assert_rc_zero "[$s] kt-dev-up succeeds after injecting with -b set"
	assert_env_has "DEV_COMPOSE_PROJECT=myproj-dev" \
		"[$s] DEV_COMPOSE_PROJECT stays the -p value when -b is set"
	assert_env_has "BROKER_BW_ITEM=env/myproj/shared/dev,env/_common/dev,env/myproj/dev" \
		"[$s] the broker item names are built from -b, not -p"
	assert_sequence_lacks "-b myproj" "[$s] -b never reaches dev-container.sh"

	echo "[$s] kt-dev-up passes -s through to dev-inject as DEV_SERVICE"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	run_case kt-dev-up -p myproj-dev -s worker

	assert_rc_zero "[$s] kt-dev-up succeeds after injecting with -s set"
	assert_env_has "DEV_SERVICE=worker" "[$s] kt-dev-up passes -s through to dev-inject"

	echo "[$s] kt-dev-up passes the broker key to a redefined kt-broker-env"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
	run_case_redefined 'kt-broker-env() { printf "OTHER_BROKER_REF=%s/%s\n" "$1" "$2"; }
kt-broker-command() { printf "/opt/other-broker-%s\n" "$2"; }' \
		kt-dev-up -p myproj-dev -b myproj
	assert_rc_zero "[$s] kt-dev-up succeeds with a redefined kt-broker-env"

	assert_env_has "OTHER_BROKER_REF=dev/myproj" \
		"[$s] the redefined kt-broker-env receives -b, not the -p value"
	assert_env_has "DEV_BROKER=/opt/other-broker-myproj" \
		"[$s] the redefined kt-broker-command receives -b, not the -p value"

	echo "[$s] kt-dev-up argument errors print usage and stop before touching dev-container.sh"
	reset_env
	run_case kt-dev-up

	assert_rc_nonzero "[$s] kt-dev-up with no arguments fails"
	assert_stderr_has "Usage:" "[$s] kt-dev-up with no arguments prints usage"
	assert_not_invoked "$FAKE_SEQUENCE_LOG" "[$s] dev-container.sh is never invoked without -p"

	reset_env
	run_case kt-dev-up -p
	assert_rc_nonzero "[$s] -p without a value fails"
	assert_stderr_has "-p requires a value" "[$s] the error names -p"

	reset_env
	run_case kt-dev-up -p myproj -b
	assert_rc_nonzero "[$s] -b without a value fails"
	assert_stderr_has "-b requires a value" "[$s] the error names -b"

	reset_env
	run_case kt-dev-up -p myproj --bogus
	assert_rc_nonzero "[$s] an unknown argument fails"
	assert_stderr_has "Usage:" "[$s] an unknown argument prints usage"

	# --- kt-dev-shell ---------------------------------------------------------------
	echo "[$s] kt-dev-shell opens a shell on a running, injected container"
	reset_env
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	run_case kt-dev-shell -p myproj-dev -s worker -w /workspaces/myproj

	assert_rc_zero "[$s] kt-dev-shell succeeds on the happy path"
	assert_sequence_has "dock:check check -p myproj-dev -s worker" \
		"[$s] kt-dev-shell checks the container with -p/-s verbatim"
	assert_sequence_lacks "dock:check check -p myproj-dev -s worker -w" \
		"[$s] kt-dev-shell does not pass -w to check"
	assert_sequence_order "dock:check" "dock:shell shell -p myproj-dev -s worker -w /workspaces/myproj" \
		"[$s] the interactive shell is opened after the check"
	assert_sequence_lacks "ssh:" "[$s] kt-dev-shell does not touch port forwarding"

	echo "[$s] kt-dev-shell does not start or inject"
	reset_env
	export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
	run_case kt-dev-shell -p myproj

	assert_rc_nonzero "[$s] kt-dev-shell fails on a stopped or uninjected container"
	assert_stderr_has "kt-dev-up -p myproj" "[$s] the error points to kt-dev-up"
	assert_sequence_lacks "dock:up" "[$s] kt-dev-shell does not start the container"
	assert_sequence_lacks "dev-inject" "[$s] kt-dev-shell does not inject"
	assert_sequence_lacks "dock:shell" "[$s] no interactive shell is opened"

	echo "[$s] kt-dev-shell argument errors stop before touching dev-container.sh"
	local bad
	for bad in "" "-p" "-p acme/app" "-p myproj -b myproj" "-p myproj up"; do
		reset_env
		# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
		run_case eval "kt-dev-shell $bad"
		assert_rc_nonzero "[$s] 'kt-dev-shell $bad' fails"
		assert_not_invoked "$FAKE_SEQUENCE_LOG" "[$s] 'kt-dev-shell $bad' never invokes dev-container.sh"
	done

	# -p の '/' 検査は、secret が注入済みで check が素通りする経路
	# （_karakuri_dev_inject を経由しない）でも掛かることを固定する。
	reset_env
	run_case kt-dev-up -p acme/app
	assert_rc_nonzero "[$s] -p containing '/' fails even when secrets are already ok"
	assert_not_invoked "$FAKE_SEQUENCE_LOG" "[$s] dev-container.sh is never invoked for a malformed -p value"

	# スクリプトが無いときは _karakuri_tool のエラーで止まる。実行ビットを
	# 落とすだけでは足りない（PATH を引く側は、シェルによっては実行ビットの
	# 無いファイルも見つけてくる）ので、ファイルごと退避する。これで
	# KARAKURI_TOOL_DIR 側と PATH 側の両方から同時に外れる。
	reset_env
	run_case_without_script dev-container.sh kt-dev-up -p myproj

	assert_rc_nonzero "[$s] kt-dev-up fails when dev-container.sh cannot be found"
	assert_stderr_has "cannot find 'dev-container.sh'" "[$s] the error names dev-container.sh as the missing script"

	# 置いてあるが実行ビットが落ちている場合。ファイル自体は探索で見つかるので、
	# 置き場所ではなく mode を名指しする分岐に入る必要がある。
	reset_env
	chmod -x "$FAKE_BIN_DIR/host-run.sh"
	run_case kt-run -b acme -- echo hi
	chmod +x "$FAKE_BIN_DIR/host-run.sh"

	assert_rc_nonzero "[$s] kt-run fails when host-run.sh is present but not executable"
	assert_stderr_has "host-run.sh" "[$s] the error names host-run.sh"
	assert_stderr_has "not executable" \
		"[$s] the error says the file is not executable"
	assert_stderr_has "chmod +x" "[$s] the error shows the command that restores the mode"
	assert_stderr_lacks "cannot find" \
		"[$s] the error does not blame the placement when the file was found"
	assert_not_invoked "$FAKE_ARGV_FILE" \
		"[$s] nothing is executed when host-run.sh is not executable"

	# --- 薄いラッパー（loopback） ---------------------------------------------------
	# 引数の検査も usage もスクリプト側の仕事なので、ここで見るのは素通しで
	# あることと、余計な環境変数を足していないことだけ。
	echo "[$s] loopback passes its arguments straight through"
	reset_env
	run_case kt-loopback add 127.0.1.1 foo.test

	assert_rc_zero "[$s] loopback succeeds"
	assert_argv_has "add" "[$s] loopback-setup.sh receives the subcommand"
	assert_argv_has "127.0.1.1" "[$s] loopback-setup.sh receives the address"
	assert_argv_has "foo.test" "[$s] loopback-setup.sh receives the host name"
	if [ "$(wc -l <"$FAKE_ARGV_FILE" 2>/dev/null)" = "3" ]; then
		ok "[$s] loopback-setup.sh receives exactly three arguments"
	else
		ng "[$s] loopback-setup.sh receives exactly three arguments (argv: $(cat "$FAKE_ARGV_FILE" 2>/dev/null))"
	fi
	if grep -qE '^(BROKER_|DEV_|PROD_)' "$FAKE_ENV_FILE" 2>/dev/null; then
		ng "[$s] loopback-setup.sh is called without any broker or compose environment"
	else
		ok "[$s] loopback-setup.sh is called without any broker or compose environment"
	fi

	# 引数 0 個でも止めずに渡す。usage を出すのはスクリプト側で、同じ規則を
	# 関数にも持たせると片方だけが古くなる。
	reset_env
	run_case kt-loopback

	assert_rc_zero "[$s] loopback with no arguments still reaches the script"
	if [ -n "$(cat "$FAKE_ARGV_FILE" 2>/dev/null)" ]; then
		ng "[$s] loopback-setup.sh is called without arguments, leaving usage to the script"
	else
		ok "[$s] loopback-setup.sh is called without arguments, leaving usage to the script"
	fi

	# ファイルごと退避する理由は、上の kt-dev-up の dev-container.sh 欠落の検査の直上。
	reset_env
	run_case_without_script loopback-setup.sh kt-loopback list

	assert_rc_nonzero "[$s] loopback fails when loopback-setup.sh cannot be found"
	assert_stderr_has "cannot find 'loopback-setup.sh'" "[$s] the error names loopback-setup.sh as the missing script"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] nothing is executed when loopback-setup.sh cannot be found"

	# --- 薄いラッパー（dev-rebuild） ------------------------------------------------
	echo "[$s] dev-rebuild passes its arguments straight through"
	reset_env
	run_case kt-dev-rebuild --no-cache "/tmp/work space"

	assert_rc_zero "[$s] dev-rebuild succeeds"
	assert_argv_has "--no-cache" "[$s] dev-rebuild.sh receives the option"
	assert_argv_has "/tmp/work space" "[$s] dev-rebuild.sh receives a path containing a space as one argument"

	reset_env
	export FAKE_DEV_REBUILD_EXIT_CODE=1
	run_case kt-dev-rebuild
	unset FAKE_DEV_REBUILD_EXIT_CODE

	assert_rc_nonzero "[$s] dev-rebuild fails when dev-rebuild.sh fails"

	# --- prod-shell: コンテナ特定を推測でやらない -------------------------------------
	echo "[$s] prod-shell refuses to guess which container to enter"
	reset_env
	run_case kt-prod-shell app

	assert_rc_zero "[$s] prod-shell succeeds when exactly one container matches"
	if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.project=prod-app"; then
		ok "[$s] the container is looked up through the compose project label 'prod-<repo>'"
	else
		ng "[$s] the container is looked up through the compose project label 'prod-<repo>' (argv: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
	fi
	if has_line "$FAKE_PS_ARGV_FILE" "label=com.docker.compose.service=prod"; then
		ok "[$s] the container is looked up through the compose service label 'prod'"
	else
		ng "[$s] the container is looked up through the compose service label 'prod' (argv: $(cat "$FAKE_PS_ARGV_FILE" 2>/dev/null))"
	fi
	for expected in exec -it -w /src "$BASE_CID" bash; do
		if has_line "$FAKE_EXEC_ARGV_FILE" "$expected"; then
			ok "[$s] docker exec argv contains '$expected'"
		else
			ng "[$s] docker exec argv is missing '$expected'"
		fi
	done
	# 理由は kt-prod-shell の MSYS_NO_PATHCONV の直上。
	if [ -f "$FAKE_EXEC_ENV_FILE" ] && [ "$(cat "$FAKE_EXEC_ENV_FILE")" = "MSYS_NO_PATHCONV=1" ]; then
		ok "[$s] docker exec receives MSYS_NO_PATHCONV=1"
	else
		ng "[$s] docker exec did not receive MSYS_NO_PATHCONV=1 (got: $(cat "$FAKE_EXEC_ENV_FILE" 2>/dev/null))"
	fi

	reset_env
	export FAKE_PS_STDOUT=""
	run_case kt-prod-shell app

	assert_rc_nonzero "[$s] prod-shell fails when no container matches"
	assert_stderr_has "not up" "[$s] the error says the base is not up"
	assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "[$s] docker exec is not invoked when no container matches"

	reset_env
	FAKE_PS_STDOUT="$(printf 'cid-one\ncid-two')"
	export FAKE_PS_STDOUT
	run_case kt-prod-shell app

	assert_rc_nonzero "[$s] prod-shell fails when more than one container matches"
	assert_stderr_has "multiple containers" "[$s] the error identifies the ambiguity"
	assert_not_invoked "$FAKE_EXEC_ARGV_FILE" "[$s] docker exec is not invoked when the target is ambiguous"

	reset_env
	run_case kt-prod-shell acme/app
	assert_rc_nonzero "[$s] prod-shell rejects a repo name containing '/'"

	# 別の端末から prod-shell だけを叩くとき、土台を起動した端末で渡した
	# GIT_REPO / GIT_REF はそこには無い。理由は kt-prod-shell の直上。
	echo "[$s] prod-shell does not need GIT_REPO/GIT_REF, unlike the compose-based lookup it replaced"
	reset_env
	unset GIT_REPO GIT_REF
	run_case kt-prod-shell app
	assert_rc_zero "[$s] prod-shell succeeds with GIT_REPO/GIT_REF unset"

	# --- KARAKURI_PROD_COMPOSE の欠落 ------------------------------------------------
	echo "[$s] KARAKURI_PROD_COMPOSE is required by the prod functions that actually run compose"
	reset_env
	unset KARAKURI_PROD_COMPOSE
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] prod-run fails without KARAKURI_PROD_COMPOSE"
	assert_stderr_has "KARAKURI_PROD_COMPOSE" "[$s] the error names KARAKURI_PROD_COMPOSE"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] prod-run.sh is not invoked without a compose file"

	reset_env
	unset KARAKURI_PROD_COMPOSE
	run_case kt-prod-shell app
	assert_rc_zero "[$s] prod-shell succeeds without KARAKURI_PROD_COMPOSE"

	# --- 引数の個数 ------------------------------------------------------------------
	echo "[$s] usage is printed when the argument count is wrong"
	reset_env
	run_case kt-prod-run acme/app "$BASE_SHA"
	assert_rc_nonzero "[$s] prod-run without a task fails"
	assert_stderr_has "Usage:" "[$s] prod-run without a task prints usage"

	reset_env
	run_case kt-prod-up acme/app
	assert_rc_nonzero "[$s] prod-up without a sha fails"
	assert_stderr_has "Usage:" "[$s] prod-up without a sha prints usage"

	# --- プロジェクトごとの compose ファイル -------------------------------------------
	# compose ファイルはプロジェクトごとに 1 枚持ち、どの dev container にも
	# mount しないホスト上の git repo に置く。
	echo "[$s] the compose file is resolved from the repository name"
	reset_env
	unset KARAKURI_PROD_COMPOSE
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_OK"
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_rc_zero "[$s] prod-run succeeds with KARAKURI_PROD_COMPOSE_DIR"
	assert_env_has "PROD_COMPOSE_FILE=$COMPOSE_DIR_OK/app.yaml" \
		"[$s] <repo>.yaml under the directory is the compose file"

	reset_env
	unset KARAKURI_PROD_COMPOSE
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_OK"
	run_case kt-prod-run acme/legacy "$BASE_SHA" deploy
	assert_env_has "PROD_COMPOSE_FILE=$COMPOSE_DIR_OK/legacy.yml" "[$s] <repo>.yml is used when <repo>.yaml is absent"

	# 両方設定された状態を意図して張り、優先順位を固定する。
	reset_env
	export KARAKURI_PROD_COMPOSE="$COMPOSE_PINNED"
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_OK"
	run_case kt-prod-up acme/app "$BASE_SHA"

	assert_rc_zero "[$s] prod-up succeeds when both settings are present"
	assert_env_has "PROD_COMPOSE_FILE=$COMPOSE_DIR_OK/app.yaml" \
		"[$s] the directory wins over the single shared file when both are set"

	echo "[$s] an ambiguous or missing compose file stops the run"
	reset_env
	unset KARAKURI_PROD_COMPOSE
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_BOTH"
	run_case kt-prod-run acme/dup "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] a repository with both .yaml and .yml fails"
	assert_stderr_has "$COMPOSE_DIR_BOTH/dup.yaml" "[$s] the ambiguity error names the .yaml candidate"
	assert_stderr_has "$COMPOSE_DIR_BOTH/dup.yml" "[$s] the ambiguity error names the .yml candidate"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] prod-run.sh is not invoked when two candidates exist"

	reset_env
	unset KARAKURI_PROD_COMPOSE
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_OK"
	run_case kt-prod-run acme/absent "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] a repository with no compose file in the directory fails"
	assert_stderr_has "$COMPOSE_DIR_OK/absent.yaml" "[$s] the error names the .yaml path it looked for"
	assert_stderr_has "$COMPOSE_DIR_OK/absent.yml" "[$s] the error names the .yml path it looked for"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] prod-run.sh is not invoked when neither candidate exists"

	reset_env
	unset KARAKURI_PROD_COMPOSE
	run_case kt-prod-run acme/app "$BASE_SHA" deploy

	assert_rc_nonzero "[$s] prod-run fails when neither the directory nor the single file is set"
	assert_stderr_has "KARAKURI_PROD_COMPOSE_DIR" "[$s] the error names KARAKURI_PROD_COMPOSE_DIR as one of the two ways out"

	# --- port forwarding -------------------------------------------------------------
	echo "[$s] kt-port-forward uses the given name verbatim"
	reset_env
	run_case kt-port-forward otherhost

	assert_rc_zero "[$s] pf succeeds"
	if has_line "$FAKE_SSH_LOG" "-fN otherhost"; then
		ok "[$s] kt-port-forward uses the given name verbatim"
	else
		ng "[$s] kt-port-forward uses the given name verbatim (log: $(cat "$FAKE_SSH_LOG" 2>/dev/null))"
	fi
	if has_line "$FAKE_SSH_LOG" "-fN devc-otherhost"; then
		ng "[$s] kt-port-forward does not add a devc- prefix to a name that lacks one"
	else
		ok "[$s] kt-port-forward does not add a devc- prefix to a name that lacks one"
	fi

	echo "[$s] port forwarding is torn down before it is set up"
	reset_env
	: >"$FAKE_HOME/.ssh/cm-devc-app"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] pf succeeds"
	if [ -f "$FAKE_SSH_LOG" ] && [ "$(head -1 "$FAKE_SSH_LOG")" = "-n -O exit devc-app" ]; then
		ok "[$s] pf closes the existing master first"
	else
		ng "[$s] pf closes the existing master first (log: $(tr '\n' '/' <"$FAKE_SSH_LOG" 2>/dev/null))"
	fi
	if [ -f "$FAKE_SSH_LOG" ] && grep -qxF -- "-fN devc-app" "$FAKE_SSH_LOG"; then
		ok "[$s] pf then starts a new forwarding session"
	else
		ng "[$s] pf then starts a new forwarding session"
	fi

	echo "[$s] kt-port-forward leaves the control socket alone"
	reset_env
	: >"$FAKE_HOME/.ssh/cm-devc-app"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] pf succeeds"
	if [ -e "$FAKE_HOME/.ssh/cm-devc-app" ]; then
		ok "[$s] kt-port-forward leaves the control socket alone"
	else
		ng "[$s] kt-port-forward leaves the control socket alone"
	fi

	# --- 転送エラーをログへ逃がす --------------------------------------------------
	# 理由は kt-port-forward の `ssh -fN` の直上。
	echo "[$s] pf keeps the ssh -fN stderr in a per-host log file"
	local pf_log
	pf_log="$FAKE_STATE_HOME/karakuri/port-forward-devc-app.log"

	# 成功側でも ssh に stderr を吐かせて、端末が黙ることを見る。
	reset_env
	export FAKE_SSH_STDERR="connect_to localhost port 4301: failed."
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] pf succeeds when ssh -fN succeeds"
	assert_stdout_is "" "[$s] a successful pf prints nothing on stdout"
	if [ -z "$CASE_STDERR" ]; then
		ok "[$s] a successful pf prints nothing on stderr"
	else
		ng "[$s] a successful pf prints nothing on stderr (stderr: $CASE_STDERR)"
	fi
	if has_line "$pf_log" "$FAKE_SSH_STDERR"; then
		ok "[$s] the stderr of a successful forward is kept in the log instead"
	else
		ng "[$s] the stderr of a successful forward is kept in the log instead (log: $(cat "$pf_log" 2>/dev/null))"
	fi

	reset_env
	export FAKE_SSH_EXIT_CODE=1
	export FAKE_SSH_STDERR="connect_to localhost port 4301: failed."
	run_case kt-port-forward devc-app

	assert_rc_nonzero "[$s] pf fails when ssh -fN fails"
	if has_line "$pf_log" "$FAKE_SSH_STDERR"; then
		ok "[$s] the ssh -fN stderr lands in the per-host log file"
	else
		ng "[$s] the ssh -fN stderr lands in the per-host log file (log: $(cat "$pf_log" 2>/dev/null))"
	fi
	assert_stderr_has "connect_to localhost port 4301: failed." \
		"[$s] the tail of the log is shown to the caller on failure"
	assert_stderr_has "kt-port-forward: 'ssh -fN devc-app' failed." \
		"[$s] the general error message is printed after the log tail"

	# 上書きだと失敗の経緯（どのポートが何回失敗したか）が消える。reset_env は
	# FAKE_HOME ごと作り直すので、ここでは意図的に挟まない。
	run_case kt-port-forward devc-app
	if [ "$(grep -cF -- "$FAKE_SSH_STDERR" "$pf_log" 2>/dev/null)" = "2" ]; then
		ok "[$s] a second failure is appended to the log, not written over it"
	else
		ng "[$s] a second failure is appended to the log, not written over it (log: $(cat "$pf_log" 2>/dev/null))"
	fi

	reset_env
	unset XDG_STATE_HOME
	export FAKE_SSH_EXIT_CODE=1
	export FAKE_SSH_STDERR="bind: Can't assign requested address"
	run_case kt-port-forward devc-app

	if has_line "$FAKE_HOME/.local/state/karakuri/port-forward-devc-app.log" "$FAKE_SSH_STDERR"; then
		ok "[$s] the log falls back to \$HOME/.local/state when XDG_STATE_HOME is unset"
	else
		ng "[$s] the log falls back to \$HOME/.local/state when XDG_STATE_HOME is unset"
	fi

	# --- loopback alias の事前検査 ---------------------------------------------------
	# macOS は 127.0.0.1 以外の loopback アドレスを alias で明示的に足さないと
	# bind できず、その状態で出る ssh のメッセージからは何を直せばよいかが
	# 分からない。足りない alias を名指しするのがこの検査で、外し方（fail
	# open）まで含めて見る。
	echo "[$s] pf checks the loopback aliases before it tears anything down"
	reset_env
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] pf succeeds on a non-Darwin host"
	assert_not_invoked "$FAKE_SSH_G_LOG" "[$s] the loopback check does not even run 'ssh -G' outside Darwin"
	if has_line "$FAKE_SSH_LOG" "-fN devc-app"; then
		ok "[$s] the forward is started on a non-Darwin host"
	else
		ng "[$s] the forward is started on a non-Darwin host"
	fi

	reset_env
	export FAKE_UNAME_S=Darwin
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	export FAKE_IFCONFIG_STDOUT="$LO0_WITH_ALIAS"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] pf succeeds on Darwin when the alias is on lo0"
	if has_line "$FAKE_SSH_LOG" "-fN devc-app"; then
		ok "[$s] the forward is started once every bind address is present"
	else
		ng "[$s] the forward is started once every bind address is present"
	fi

	reset_env
	: >"$FAKE_HOME/.ssh/cm-devc-app"
	export FAKE_UNAME_S=Darwin
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	export FAKE_IFCONFIG_STDOUT="$LO0_BARE"
	run_case kt-port-forward devc-app

	assert_rc_nonzero "[$s] pf fails on Darwin when the bind address is missing from lo0"
	assert_stderr_has "127.0.1.1" "[$s] the error names the address that is missing"
	assert_stderr_has "kt-loopback add 127.0.1.1" "[$s] the error says how to add it"
	# FAKE_SSH_LOG は -G を含まない（フェイク ssh の節）ので、これが -fN と
	# -O exit の両方が走っていないことを同時に押さえる。
	assert_not_invoked "$FAKE_SSH_LOG" "[$s] neither 'ssh -fN' nor 'ssh -O exit' runs when the check fails"
	if [ -e "$FAKE_HOME/.ssh/cm-devc-app" ]; then
		ok "[$s] the existing control socket is left in place when the check fails"
	else
		ng "[$s] the existing control socket is left in place when the check fails"
	fi

	reset_env
	export FAKE_UNAME_S=Darwin
	export FAKE_SSH_G_STDOUT="localforward [127.0.1.1]:4519 [localhost]:4519"
	export FAKE_IFCONFIG_STDOUT="$LO0_NEAR_MISS"
	run_case kt-port-forward devc-app

	assert_rc_nonzero "[$s] an address that is only a prefix of one on lo0 counts as missing"
	assert_stderr_has "127.0.1.1 is not on lo0" "[$s] the near-miss error still names the address that is missing"

	# ssh -G の出力の綴りは OpenSSH の版に依存しうるので、読み取れないことを
	# 転送の可否に繋げない（fail open）。
	reset_env
	export FAKE_UNAME_S=Darwin
	export FAKE_SSH_G_EXIT_CODE=1
	export FAKE_IFCONFIG_STDOUT="$LO0_BARE"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] a failing 'ssh -G' lets the forward through"
	if [ -z "$CASE_STDERR" ]; then
		ok "[$s] a failing 'ssh -G' says nothing"
	else
		ng "[$s] a failing 'ssh -G' says nothing (stderr: $CASE_STDERR)"
	fi

	reset_env
	export FAKE_UNAME_S=Darwin
	FAKE_SSH_G_STDOUT="$(printf 'user someone\nport 22')"
	export FAKE_SSH_G_STDOUT
	export FAKE_IFCONFIG_STDOUT="$LO0_BARE"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] a config with no localforward lets the forward through"
	if has_line "$FAKE_SSH_LOG" "-fN devc-app"; then
		ok "[$s] the forward is started when there is nothing to check"
	else
		ng "[$s] the forward is started when there is nothing to check"
	fi

	# bind 側が 127. で始まらないものは検査対象にならない。lo0 には 127.0.0.1
	# しか載せていないので、もしこれらを拾っていれば「載っていない」と言って
	# 失敗する（fail open で素通りしたのではないことが、これで分かる）。
	reset_env
	export FAKE_UNAME_S=Darwin
	FAKE_SSH_G_STDOUT="$(printf 'localforward localhost:4519 localhost:4519\nlocalforward [::1]:4520 localhost:4520')"
	export FAKE_SSH_G_STDOUT
	export FAKE_IFCONFIG_STDOUT="$LO0_BARE"
	run_case kt-port-forward devc-app

	assert_rc_zero "[$s] a bind address that is not 127.x is not checked against lo0"
	if [ -z "$CASE_STDERR" ]; then
		ok "[$s] neither 'localhost' nor an IPv6 bind address is reported as missing"
	else
		ng "[$s] neither 'localhost' nor an IPv6 bind address is reported as missing (stderr: $CASE_STDERR)"
	fi

	# --- kt-help ---------------------------------------------------------------
	echo "[$s] kt-help lists functions and env vars, and reflects current values"
	reset_env
	export KARAKURI_ORG=acme
	export KARAKURI_BW_BIN=/opt/bw
	run_case kt-help

	assert_rc_zero "[$s] kt-help succeeds"
	assert_not_invoked "$FAKE_ARGV_FILE" "[$s] kt-help does not call prod-run.sh / dev-inject.sh / broker"

	for fn in kt-port-forward kt-loopback \
		kt-dev-up kt-dev-shell kt-run kt-prod-run \
		kt-prod-up kt-prod-shell kt-dev-rebuild kt-help; do
		assert_stdout_has "$fn" "[$s] kt-help output mentions $fn"
	done

	assert_stdout_has "KARAKURI_ORG" "[$s] kt-help lists KARAKURI_ORG"
	assert_stdout_has "acme" "[$s] kt-help shows the current value of KARAKURI_ORG"
	assert_stdout_has "/opt/bw" "[$s] kt-help shows the current value of KARAKURI_BW_BIN"

	# KARAKURI_PROD_INSTALL / KARAKURI_PROD_RUN は reset_env が unset している。
	assert_stdout_has "KARAKURI_PROD_INSTALL (任意): (unset" \
		"[$s] kt-help marks unset KARAKURI_PROD_INSTALL as unset, not just its default"
	assert_stdout_has "KARAKURI_PROD_RUN (任意): (unset" \
		"[$s] kt-help marks unset KARAKURI_PROD_RUN as unset, not just its default"

	assert_stdout_lacks "BROKER_BW_ITEM" \
		"[$s] kt-help never prints BROKER_BW_ITEM (that is the broker's business, not this function's)"

	reset_env
	export KARAKURI_PROD_INSTALL=""
	export KARAKURI_PROD_RUN="npm run"
	run_case kt-help

	assert_stdout_has "KARAKURI_PROD_INSTALL (任意): (empty" \
		"[$s] kt-help distinguishes an empty KARAKURI_PROD_INSTALL from unset"
	assert_stdout_has "KARAKURI_PROD_RUN (任意): npm run" \
		"[$s] kt-help shows a multi-word KARAKURI_PROD_RUN as set"

	reset_env
	export KARAKURI_PROD_COMPOSE_DIR="$COMPOSE_DIR_OK"
	run_case kt-help

	assert_stdout_has "KARAKURI_PROD_COMPOSE_DIR" "[$s] kt-help lists KARAKURI_PROD_COMPOSE_DIR"
	assert_stdout_has "$COMPOSE_DIR_OK" "[$s] kt-help shows the current value of KARAKURI_PROD_COMPOSE_DIR"
	assert_stdout_has "$COMPOSE_PINNED" "[$s] kt-help still shows KARAKURI_PROD_COMPOSE alongside it"

	reset_env
	unset KARAKURI_PROD_COMPOSE
	run_case kt-help

	assert_stdout_has "KARAKURI_PROD_COMPOSE_DIR" "[$s] kt-help lists KARAKURI_PROD_COMPOSE_DIR even when it is unset"
	assert_stdout_has "(unset)" "[$s] kt-help marks the unset compose settings as unset"

	# --- 関数が全部定義されていること --------------------------------------------------
	echo "[$s] every documented function is defined"
	reset_env
	for fn in kt-port-forward kt-loopback \
		kt-dev-up kt-dev-shell kt-run kt-prod-run \
		kt-prod-up kt-prod-shell kt-dev-rebuild \
		kt-broker-command kt-broker-env kt-help; do
		# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
		if PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
			"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; command -v "$1" >/dev/null' \
			karakuri-test "$fn" 2>/dev/null; then
			ok "[$s] $fn is defined"
		else
			ng "[$s] $fn is not defined"
		fi
	done

	echo "[$s] old names point to the new names and fail"
	local pair old new
	for pair in \
		"karakuri-dock kt-dev-up" \
		"karakuri-dock kt-dev-shell" \
		"karakuri-prod-base kt-prod-up" \
		"karakuri-prod-run kt-prod-run" \
		"karakuri-prod-shell kt-prod-shell" \
		"karakuri-run kt-run" \
		"karakuri-port-forward kt-port-forward" \
		"karakuri-loopback kt-loopback" \
		"karakuri-help kt-help"; do
		old="${pair% *}"
		new="${pair#* }"
		reset_env
		run_case "$old" -p myproj
		assert_rc_nonzero "[$s] $old fails"
		assert_stderr_has "'$new'" "[$s] $old names $new on stderr"
		assert_stdout_is "" "[$s] $old prints nothing on stdout"
		assert_not_invoked "$FAKE_ARGV_FILE" "[$s] $old does not invoke a helper script"
		assert_not_invoked "$FAKE_PS_ARGV_FILE" "[$s] $old does not query docker"
		assert_not_invoked "$FAKE_SSH_LOG" "[$s] $old does not run ssh"
	done

	echo "[$s] an old broker override is refused, not ignored"
	local name
	for name in command env; do
		reset_env
		run_case_redefined "karakuri-broker-$name() { :; }" kt-run -b acme -- echo hi
		assert_rc_nonzero "[$s] kt-run refuses an old karakuri-broker-$name"
		assert_stderr_has "kt-broker-$name" "[$s] kt-run names kt-broker-$name"
		assert_not_invoked "$FAKE_ARGV_FILE" "[$s] kt-run does not start host-run.sh with an old karakuri-broker-$name"

		reset_env
		run_case_redefined "karakuri-broker-$name() { :; }" kt-prod-run acme/app "$BASE_SHA" deploy
		assert_rc_nonzero "[$s] kt-prod-run refuses an old karakuri-broker-$name"
		assert_stderr_has "kt-broker-$name" "[$s] kt-prod-run names kt-broker-$name"
		assert_not_invoked "$FAKE_ARGV_FILE" "[$s] kt-prod-run does not start prod-run.sh with an old karakuri-broker-$name"

		reset_env
		run_case_redefined "karakuri-broker-$name() { :; }" kt-prod-up acme/app "$BASE_SHA"
		assert_rc_nonzero "[$s] kt-prod-up refuses an old karakuri-broker-$name"
		assert_not_invoked "$FAKE_ARGV_FILE" "[$s] kt-prod-up does not start prod-run.sh with an old karakuri-broker-$name"

		reset_env
		export FAKE_DOCK_SECRETS_OK_EXIT_CODE=1
		run_case_redefined "karakuri-broker-$name() { :; }" kt-dev-up -p myproj
		assert_rc_nonzero "[$s] kt-dev-up refuses an old karakuri-broker-$name"
		assert_stderr_has "kt-broker-$name" "[$s] kt-dev-up names kt-broker-$name"
		assert_sequence_lacks "dev-inject" "[$s] kt-dev-up does not inject with an old karakuri-broker-$name"
	done

	echo "[$s] the old pf / clean-pf names are gone"
	reset_env
	for fn in karakuri-pf karakuri-clean-pf karakuri-clean-port-forward; do
		# shellcheck disable=SC2016 # 展開するのは検査対象のシェル側
		if PATH="$FAKE_BIN_DIR:$PATH" HOME="$FAKE_HOME" \
			"$SHELL_UNDER_TEST" -c '. "$KARAKURI_SH" || exit 90; command -v "$1" >/dev/null' \
			karakuri-test "$fn" 2>/dev/null; then
			ng "[$s] $fn no longer exists"
		else
			ok "[$s] $fn no longer exists"
		fi
	done
}

SHELL_UNDER_TEST=bash
run_suite

if command -v zsh >/dev/null 2>&1; then
	SHELL_UNDER_TEST=zsh
	run_suite
else
	skip "zsh is not installed here — the zsh half of the suite did not run"
fi

# --- 結果 -----------------------------------------------------------------------

printf '\n%s passed, %s failed, %s skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
