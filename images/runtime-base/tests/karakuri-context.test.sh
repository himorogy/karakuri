#!/usr/bin/env bash
#
# bin/karakuri-context を docker なしで検証する。
# /run/secrets と /run/prod-ref を絶対パスでハードコードしているため、
# entrypoint.test.sh / shim.test.sh と同じく、テストごとに一意な tmpdir へ sed で
# 書き換えたコピーを使う。
#
# 対話シェル相当は `bash -i` / `zsh -i` の子プロセスとして起動して作る (bash は
# `set -i` 自体が invalid option)。`-i` が stderr に出すジョブ制御の警告は
# テストの対象ではないので無視する。起動シェルの rc (この環境では
# /etc/bash.bashrc) が stdout へ出す行を検査が拾うと空振り緑になるため、bash には
# --norc、zsh には --no-rcs を必ず付ける。
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
KARAKURI_CONTEXT_SRC="$SCRIPT_DIR/bin/karakuri-context"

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

make_karakuri_context() {
	local dir="$1"
	mkdir -p "$dir/secrets"
	sed \
		-e "s#/run/secrets#$dir/secrets#g" \
		-e "s#/run/prod-ref#$dir/prod-ref#g" \
		-e "s#/usr/local/bin/git-auth-check#$dir/git-auth-check#g" \
		"$KARAKURI_CONTEXT_SRC" >"$dir/karakuri-context"
	chmod +x "$dir/karakuri-context"
}

HAVE_ZSH=0
if command -v zsh >/dev/null 2>&1; then
	HAVE_ZSH=1
fi

# --- 1. 非対話で source しても何も出力しない ------------------------------------
t="$(mktemp -d)"
make_karakuri_context "$t"
mkdir -p "$t/secrets"
printf 'x\n' >"$t/secrets/FOO"
out="$(bash -c ". $t/karakuri-context" 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
	ok "非対話 (bash) で source しても何も出力しない"
else
	ng "非対話 (bash) で source しても何も出力しない (rc=$rc out=$out)"
fi
rm -rf "$t"

if [ "$HAVE_ZSH" -eq 1 ]; then
	t="$(mktemp -d)"
	make_karakuri_context "$t"
	mkdir -p "$t/secrets"
	printf 'x\n' >"$t/secrets/FOO"
	out="$(zsh -c ". $t/karakuri-context" 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
		ok "非対話 (zsh) で source しても何も出力しない"
	else
		ng "非対話 (zsh) で source しても何も出力しない (rc=$rc out=$out)"
	fi
	rm -rf "$t"
else
	printf '  skip %s\n' "非対話 (zsh) で source しても何も出力しない: zsh 不在のため未検証"
fi

# --- 2. 対話相当で、ファイル名だけが出て値は出ない -------------------------------
t="$(mktemp -d)"
make_karakuri_context "$t"
marker="SUPERSECRETVALUE_MARKER_$$"
printf '%s\n' "$marker" >"$t/secrets/DOTENV_PRIVATE_KEY_LOCAL"
printf 'not-a-secret-value\n' >"$t/secrets/GH_TOKEN"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] &&
	printf '%s\n' "$out" | grep -q "DOTENV_PRIVATE_KEY_LOCAL" &&
	printf '%s\n' "$out" | grep -q "GH_TOKEN"; then
	ok "対話相当 (bash -i) でファイル名が出る"
else
	ng "対話相当 (bash -i) でファイル名が出る (rc=$rc out=$out)"
fi
if ! printf '%s\n' "$out" | grep -q "$marker"; then
	ok "対話相当 (bash -i) で値 (目印文字列) は出ない"
else
	ng "対話相当 (bash -i) で値 (目印文字列) は出ない (out=$out)"
fi
rm -rf "$t"

if [ "$HAVE_ZSH" -eq 1 ]; then
	t="$(mktemp -d)"
	make_karakuri_context "$t"
	marker="SUPERSECRETVALUE_MARKER_ZSH_$$"
	printf '%s\n' "$marker" >"$t/secrets/DOTENV_PRIVATE_KEY_LOCAL"
	out="$(zsh --no-rcs -i -c ". $t/karakuri-context" 2>/dev/null)"
	rc=$?
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "DOTENV_PRIVATE_KEY_LOCAL"; then
		ok "対話相当 (zsh -i) でファイル名が出る"
	else
		ng "対話相当 (zsh -i) でファイル名が出る (rc=$rc out=$out)"
	fi
	if ! printf '%s\n' "$out" | grep -q "$marker"; then
		ok "対話相当 (zsh -i) で値 (目印文字列) は出ない"
	else
		ng "対話相当 (zsh -i) で値 (目印文字列) は出ない (out=$out)"
	fi
	rm -rf "$t"
else
	printf '  skip %s\n' "対話相当 (zsh -i) でファイル名だけが出る: zsh 不在のため未検証"
fi

# --- 3. /run/secrets が空 / 不在のとき専用の1行が出る ----------------------------
t="$(mktemp -d)"
make_karakuri_context "$t"
# 空ディレクトリ
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if printf '%s\n' "$out" | grep -q "karakuri-context:" && printf '%s\n' "$out" | grep -qi "no injected keys"; then
	ok "/run/secrets が空のとき専用の1行が出る"
else
	ng "/run/secrets が空のとき専用の1行が出る (out=$out)"
fi
rm -rf "$t/secrets"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if printf '%s\n' "$out" | grep -q "karakuri-context:" && printf '%s\n' "$out" | grep -qi "no injected keys"; then
	ok "/run/secrets が不在のとき専用の1行が出る"
else
	ng "/run/secrets が不在のとき専用の1行が出る (out=$out)"
fi
rm -rf "$t"

# --- 3b. /run/secrets が「存在して空」でも glob エラーで途中終了しない ------------
#     zsh の既定 (nomatch) は、空ディレクトリへの glob をループ本体へ入る前の単語
#     展開で "no matches found" として落とす。外側の `|| true` で rc は 0 のままだが、
#     stderr にエラーが出て以降の /run/prod-ref 行が失われる。エラーが出ないことと、
#     後続の出力まで到達することの両方を見る。
for sh_bin in bash zsh; do
	if [ "$sh_bin" = zsh ] && [ "$HAVE_ZSH" -eq 0 ]; then
		printf '  skip %s\n' "/run/secrets が存在して空でも glob エラーにならない (zsh): zsh 不在のため未検証"
		continue
	fi
	case "$sh_bin" in
	bash) norc_flag=--norc ;;
	zsh) norc_flag=--no-rcs ;;
	*) ng "未対応のシェル: $sh_bin"; continue ;;
	esac
	t="$(mktemp -d)"
	make_karakuri_context "$t"
	# secrets ディレクトリは作るが中身は置かない (mkdir は make_karakuri_context 済み)
	printf 'GIT_REF=main\nGIT_COMMIT=4f3a9c2b00112233445566778899aabbccddeeff\nMUTABLE_REF=0\n' >"$t/prod-ref"
	err_file="$t/stderr.log"
	out="$("$sh_bin" "$norc_flag" -i -c ". $t/karakuri-context" 2>"$err_file")"
	rc=$?
	err="$(cat "$err_file")"
	if [ "$rc" -eq 0 ] && ! printf '%s\n' "$err" | grep -qi "no matches found"; then
		ok "/run/secrets が存在して空でも glob エラーが出ない ($sh_bin -i)"
	else
		ng "/run/secrets が存在して空でも glob エラーが出ない ($sh_bin -i) (rc=$rc err=$err)"
	fi
	if printf '%s\n' "$out" | grep -qi "no injected keys" && printf '%s\n' "$out" | grep -q "GIT_REF=main"; then
		ok "/run/secrets が存在して空でも後続の /run/prod-ref 行まで到達する ($sh_bin -i)"
	else
		ng "/run/secrets が存在して空でも後続の /run/prod-ref 行まで到達する ($sh_bin -i) (out=$out)"
	fi
	rm -rf "$t"
done

# --- 4. /run/prod-ref があれば内容が出る -----------------------------------------
t="$(mktemp -d)"
make_karakuri_context "$t"
printf 'GIT_REF=main\nGIT_COMMIT=4f3a9c2b00112233445566778899aabbccddeeff\nMUTABLE_REF=1\n' >"$t/prod-ref"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if printf '%s\n' "$out" | grep -q "GIT_REF=main" &&
	printf '%s\n' "$out" | grep -q "4f3a9c2b00112233445566778899aabbccddeeff" &&
	printf '%s\n' "$out" | grep -q "mutable ref"; then
	ok "/run/prod-ref があれば内容が出る (mutable ref の注記込み)"
else
	ng "/run/prod-ref があれば内容が出る (out=$out)"
fi
rm -rf "$t"

# --- 4b. /run/prod-ref が無ければ、その旨の出力もない -----------------------------
t="$(mktemp -d)"
make_karakuri_context "$t"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if ! printf '%s\n' "$out" | grep -qi "GIT_REF"; then
	ok "/run/prod-ref が無ければ GIT_REF 行は出ない"
else
	ng "/run/prod-ref が無ければ GIT_REF 行は出ない (out=$out)"
fi
rm -rf "$t"

# --- 4c. git-auth-check への配線 ---------------------------------------------------
#     検査の中身は git-credential.test.sh が見る。ここで見るのは配線だけ。
t="$(mktemp -d)"
make_karakuri_context "$t"
printf '#!/bin/sh\necho AUTH_CHECK_RAN\n' >"$t/git-auth-check"
chmod +x "$t/git-auth-check"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if printf '%s\n' "$out" | grep -q "AUTH_CHECK_RAN"; then
	ok "対話シェルの起動で git-auth-check が呼ばれる"
else
	ng "対話シェルの起動で git-auth-check が呼ばれる (out=$out)"
fi
rm -rf "$t"

# 否定対照: 置き場が変わったときに上の ok が「たまたま何も出ない」で緑にならない
# ことの裏取り。
t="$(mktemp -d)"
make_karakuri_context "$t"
printf '#!/bin/sh\necho AUTH_CHECK_RAN\n' >"$t/git-auth-check"
chmod -x "$t/git-auth-check"
out="$(bash --norc -i -c ". $t/karakuri-context" 2>/dev/null)"
if ! printf '%s\n' "$out" | grep -q "AUTH_CHECK_RAN"; then
	ok "否定対照: 実行可能でなければ git-auth-check は呼ばれない"
else
	ng "否定対照: 実行可能でなければ git-auth-check は呼ばれない (out=$out)"
fi
rm -rf "$t"

t="$(mktemp -d)"
make_karakuri_context "$t"
printf 'x\n' >"$t/secrets/FOO"
printf '#!/bin/sh\necho boom >&2\nexit 1\n' >"$t/git-auth-check"
chmod +x "$t/git-auth-check"
out="$(bash --norc -i -c "set -e; . $t/karakuri-context; echo AFTER_SOURCE_OK" 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "AFTER_SOURCE_OK" &&
	printf '%s\n' "$out" | grep -q "FOO"; then
	ok "git-auth-check が非ゼロで終わってもシェルと本来の出力を壊さない"
else
	ng "git-auth-check が非ゼロで終わってもシェルと本来の出力を壊さない (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 5. set -e なシェルで source されてもシェルを壊さない -------------------------
#     secrets が存在しない壊れた状態で、set -e 下で source する。
t="$(mktemp -d)"
make_karakuri_context "$t"
rm -rf "$t/secrets"
out="$(bash --norc -i -c "set -e; . $t/karakuri-context; echo AFTER_SOURCE_OK" 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "AFTER_SOURCE_OK"; then
	ok "set -e なシェルで source してもシェルを壊さず後続コマンドまで到達する"
else
	ng "set -e なシェルで source してもシェルを壊さず後続コマンドまで到達する (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- result ------------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
