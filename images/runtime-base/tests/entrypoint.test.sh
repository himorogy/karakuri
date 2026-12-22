#!/usr/bin/env bash
#
# bin/prod-entrypoint.sh を docker なしで検証する。
# entrypoint は /run/secrets と /src を絶対パスでハードコードしているため、
# shim.test.sh と同じく、テストごとに一意な tmpdir へ sed で書き換えたコピーを
# 使う。git 操作 (fetch/checkout/clean) はローカルの bare repository で検証し、
# git が使えない環境ではその部分だけをスキップして明示する。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENTRYPOINT_SRC="$SCRIPT_DIR/bin/prod-entrypoint.sh"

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

# /run/prod-ref も tmpdir 配下へ差し替える。実 /run/prod-ref (root 所有が普通) へ
# 書きに行かせないための必須の差し替えで、"/run/prod-ref" を含む行 (echo の説明
# 文言も含む) すべてに機械的に効く。
# 取込部は bin/secrets-ingest.sh に切り出されていて、entrypoint は /usr/local/bin
# の絶対パスで呼ぶので、取込スクリプト側も /run/secrets を差し替えたコピーを作り、
# 呼び出しパスをそこへ向ける。
make_entrypoint() {
	local dir="$1"
	mkdir -p "$dir/secrets" "$dir/src"
	sed \
		-e "s#/run/secrets#$dir/secrets#g" \
		"$SCRIPT_DIR/bin/secrets-ingest.sh" >"$dir/secrets-ingest.sh"
	chmod +x "$dir/secrets-ingest.sh"
	sed \
		-e "s#/usr/local/bin/secrets-ingest.sh#$dir/secrets-ingest.sh#g" \
		-e "s#/run/secrets#$dir/secrets#g" \
		-e "s#/run/prod-ref#$dir/prod-ref#g" \
		-e "s#/src#$dir/src#g" \
		"$ENTRYPOINT_SRC" >"$dir/entrypoint.sh"
	chmod +x "$dir/entrypoint.sh"
}

HAVE_GIT=0
if command -v git >/dev/null 2>&1; then
	HAVE_GIT=1
fi

# --- $HOME をテスト用に退避する --------------------------------------------------
# entrypoint は $HOME/.config/pnpm への書き込み可否を自己検査するので、実ユーザーの
# $HOME を触らないようテスト全体で HOME を tmpdir に差し替える。`env` は export した
# HOME をそのまま子プロセスへ引き継ぐ。
TEST_HOME="$(mktemp -d)"
export HOME="$TEST_HOME"

# --- ローカル bare repo の準備 (git 操作を伴うテスト用) -------------------------
# GIT_REPO に file:// URL を渡すと、ネットワークにもトークンにも依存せず fetch/checkout/clean の経路を走らせられる。
BARE_REPO=""
COMMIT_SHA=""
if [ "$HAVE_GIT" -eq 1 ]; then
	BARE_ROOT="$(mktemp -d)"
	BARE_REPO="$BARE_ROOT/upstream.git"
	WORK_ROOT="$(mktemp -d)"
	if git init -q --bare "$BARE_REPO" &&
		git init -q "$WORK_ROOT" &&
		git -C "$WORK_ROOT" config user.email "test@example.com" &&
		git -C "$WORK_ROOT" config user.name "test" &&
		printf 'hello\n' >"$WORK_ROOT/file.txt" &&
		git -C "$WORK_ROOT" add file.txt &&
		git -C "$WORK_ROOT" commit -q -m init &&
		git -C "$WORK_ROOT" remote add origin "$BARE_REPO" &&
		git -C "$WORK_ROOT" push -q origin HEAD:refs/heads/main; then
		COMMIT_SHA="$(git -C "$WORK_ROOT" rev-parse HEAD)"
	else
		ng "ローカル bare repo の準備に失敗した (git 操作テストは実行できない)"
		HAVE_GIT=0
	fi
fi

# --- フェイク pnpm ---------------------------------------------------------------
# entrypoint は pnpm を起動しない (起動すると cwd=/src の packageManager による
# self-switch を踏む。bin/prod-entrypoint.sh のコメント)。このフェイクは「一度も
# 起動していない」ことを検証する tripwire で、呼ばれたら引数が FAKE_PNPM_ARGV_FILE
# に残り、テスト 14 が検出する。
FAKE_PNPM_DIR="$(mktemp -d)"
FAKE_PNPM_ARGV_FILE="$FAKE_PNPM_DIR/pnpm-argv.log"
cat >"$FAKE_PNPM_DIR/pnpm" <<'FAKE_PNPM'
#!/bin/sh
printf '%s\n' "$@" >>"${FAKE_PNPM_ARGV_FILE:?}"
exit 0
FAKE_PNPM
chmod +x "$FAKE_PNPM_DIR/pnpm"
export FAKE_PNPM_ARGV_FILE
export PATH="$FAKE_PNPM_DIR:$PATH"

# --- フェイク $HOME --------------------------------------------------------------
# entrypoint は store-dir 設定を $HOME/.config/pnpm/config.yaml へ直接書く。実 HOME の
# まま走らせると実ユーザーの pnpm グローバル設定が消える tmpdir を指す値で上書きされる
# ので、テスト全体で HOME を専用 tmpdir へ差し替える。上の bare repo 群は per-repo で
# user.email / user.name を明示しており、実 HOME の ~/.gitconfig に依存しない。
FAKE_HOME="$(mktemp -d)"
export HOME="$FAKE_HOME"

# --- 1. stdin 空 -> 非ゼロ終了 --------------------------------------------------
t="$(mktemp -d)"
make_entrypoint "$t"
out="$(printf '' | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "no secrets received on stdin"; then
	ok "stdin 空 -> 非ゼロ終了"
else
	ng "stdin 空 -> 非ゼロ終了 (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 2. KEY="" -> 非ゼロ終了 -----------------------------------------------------
t="$(mktemp -d)"
make_entrypoint "$t"
out="$(printf 'FOO=""\n' | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "empty secret"; then
	ok 'KEY="" -> 非ゼロ終了'
else
	ng "KEY=\"\" -> 非ゼロ終了 (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 3. '=' 無し行 -> 非ゼロ終了 -------------------------------------------------
t="$(mktemp -d)"
make_entrypoint "$t"
out="$(printf 'not-a-kv-line\n' | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "missing '='"; then
	ok "'=' 無し行 -> 非ゼロ終了"
else
	ng "'=' 無し行 -> 非ゼロ終了 (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 4. 不正な鍵名 -> 非ゼロ終了 (パストラバーサル対策込み) ---------------------
for bad_key_line in '../etc/passwd=x' 'A/B=x' '1FOO=x' 'FOO-BAR=x'; do
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf '%s\n' "$bad_key_line" | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "invalid"; then
		ok "不正な鍵名 -> 非ゼロ終了: $bad_key_line"
	else
		ng "不正な鍵名 -> 非ゼロ終了: $bad_key_line (rc=$rc out=$out)"
	fi
	rm -rf "$t"
done

# --- 4b. パース失敗メッセージに入力行が出ない ----------
t="$(mktemp -d)"
make_entrypoint "$t"
marker="SUPERSECRETVALUE_NO_EQUALS_$$"
out="$(printf '%s\n' "$marker" | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -q "$marker"; then
	ok "パース失敗メッセージに入力行 (目印文字列) が出ない"
else
	ng "パース失敗メッセージに入力行 (目印文字列) が出ない (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 4c. 不正な鍵名のメッセージに鍵名が出ない ----------
t="$(mktemp -d)"
make_entrypoint "$t"
marker="SUPERSECRETKEYVALUE_$$"
out="$(printf '1%s=x\n' "$marker" | env GIT_REPO=unused GIT_REF=unused "$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -q "$marker"; then
	ok "不正な鍵名のメッセージに鍵名 (目印文字列) が出ない"
else
	ng "不正な鍵名のメッセージに鍵名 (目印文字列) が出ない (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 4d. GIT_REPO に資格情報を埋めた URL -> 非ゼロ終了、トークンは出力しない ----
#     この拒否は git 操作より前にあるので、git の有無に関わらず検証できる。
t="$(mktemp -d)"
make_entrypoint "$t"
token_marker="ghp_TOKENMARKER_$$"
out="$(printf 'FOO=bar\n' |
	env GIT_REPO="https://user:$token_marker@example.invalid/owner/repo.git" GIT_REF=unused \
		"$t/entrypoint.sh" true 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] &&
	printf '%s\n' "$out" | grep -q "must not embed credentials" &&
	! printf '%s\n' "$out" | grep -q "$token_marker"; then
	ok "GIT_REPO への資格情報埋め込み -> 非ゼロ終了、stderr にトークンが出ない"
else
	ng "GIT_REPO への資格情報埋め込み -> 非ゼロ終了、stderr にトークンが出ない (rc=$rc out=$out)"
fi
rm -rf "$t"

# --- 4e. ssh 形式の GIT_REPO は資格情報チェックに引っかからない -----------------
#     fetch できない URL なので最終的には失敗するが、その失敗が「資格情報が
#     埋まっている」ではないことだけを確認する。GIT_SSH_COMMAND=/bin/false で、
#     実際に ssh (名前解決やホスト鍵の確認) を試みないようにする。
t="$(mktemp -d)"
make_entrypoint "$t"
out="$(printf 'FOO=bar\n' |
	env GIT_REPO="git@example.invalid:owner/repo.git" GIT_REF=unused GIT_SSH_COMMAND=/bin/false \
		"$t/entrypoint.sh" true 2>&1)"
if ! printf '%s\n' "$out" | grep -q "must not embed credentials"; then
	ok "ssh 形式の GIT_REPO は資格情報チェックで拒否されない"
else
	ng "ssh 形式の GIT_REPO は資格情報チェックで拒否されない (out=$out)"
fi
rm -rf "$t"

# --- 5. 引数なし -> 非ゼロ終了 (git 操作を伴わずに検証可能な範囲だけ確認) -------
#     GIT_REPO/GIT_REF が実在しないと git fetch の段で失敗して「引数なし」の
#     検証にならないため、bare repo が使えるときだけ実施する。
if [ "$HAVE_GIT" -eq 1 ]; then
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' | env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "no command given"; then
		ok "引数なし -> 非ゼロ終了 (no command given)"
	else
		ng "引数なし -> 非ゼロ終了 (no command given) (rc=$rc out=$out)"
	fi
	rm -rf "$t"
else
	skip "引数なし -> 非ゼロ終了 (git 不在のため checkout まで到達できず未検証)"
fi

# --- 6〜10: git 操作を伴う一連のテスト -------------------------------------------
if [ "$HAVE_GIT" -eq 1 ]; then
	# 6. 正常系: secret ファイルが mode 600 で書かれ、GH_TOKEN は checkout 後に
	#    削除され、/src が指定 ref へ復元される。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\nGH_TOKEN=dummy-token\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ]; then
		ok "正常系: entrypoint が exit 0 で完走する"
	else
		ng "正常系: entrypoint が exit 0 で完走する (rc=$rc out=$out)"
	fi

	if [ -f "$t/secrets/FOO" ] && [ "$(cat "$t/secrets/FOO")" = "bar" ]; then
		ok "正常系: secret ファイルの中身が保存される"
	else
		ng "正常系: secret ファイルの中身が保存される"
	fi

	if [ -f "$t/secrets/FOO" ]; then
		mode="$(stat -c '%a' "$t/secrets/FOO" 2>/dev/null || stat -f '%Lp' "$t/secrets/FOO" 2>/dev/null)"
		if [ "$mode" = "600" ]; then
			ok "正常系: 生成された secret ファイルが mode 600"
		else
			ng "正常系: 生成された secret ファイルが mode 600 (mode=$mode)"
		fi
	else
		ng "正常系: 生成された secret ファイルが mode 600 (ファイルが無い)"
	fi

	if [ ! -e "$t/secrets/GH_TOKEN" ]; then
		ok "正常系: checkout 後に GH_TOKEN が削除されている"
	else
		ng "正常系: checkout 後に GH_TOKEN が削除されている"
	fi

	if [ -f "$t/src/file.txt" ] && [ "$(cat "$t/src/file.txt")" = "hello" ]; then
		ok "正常系: /src が指定 ref のコミット内容へ復元されている"
	else
		ng "正常系: /src が指定 ref のコミット内容へ復元されている"
	fi
	rm -rf "$t"

	# 7. 値に '=' を含むケースが壊れない
	t="$(mktemp -d)"
	make_entrypoint "$t"
	printf 'DATABASE_URL=postgres://u:p@h/db?a=b\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	if [ -f "$t/secrets/DATABASE_URL" ] &&
		[ "$(cat "$t/secrets/DATABASE_URL")" = "postgres://u:p@h/db?a=b" ]; then
		ok "値に '=' を含む行が壊れない"
	else
		ng "値に '=' を含む行が壊れない (got: $(cat "$t/secrets/DATABASE_URL" 2>/dev/null))"
	fi
	rm -rf "$t"

	# 8. CRLF 行 -> 値末尾に \r が残らない
	t="$(mktemp -d)"
	make_entrypoint "$t"
	printf 'FOO=bar\r\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	if [ -f "$t/secrets/FOO" ]; then
		got="$(cat "$t/secrets/FOO")"
		got_hex="$(printf '%s' "$got" | od -An -tx1 | tr -d ' \n')"
		bar_hex="$(printf 'bar' | od -An -tx1 | tr -d ' \n')"
		if [ "$got_hex" = "$bar_hex" ]; then
			ok "CRLF 行 -> 値末尾に \\r が残らない"
		else
			ng "CRLF 行 -> 値末尾に \\r が残らない (hex got=$got_hex want=$bar_hex)"
		fi
	else
		ng "CRLF 行 -> 値末尾に \\r が残らない (ファイルが無い)"
	fi
	rm -rf "$t"

	# 9. ダブルクォート / シングルクォートの剥がし
	t="$(mktemp -d)"
	make_entrypoint "$t"
	printf 'DQ="double"\nSQ='"'"'single'"'"'\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	if [ "$(cat "$t/secrets/DQ" 2>/dev/null)" = "double" ]; then
		ok "ダブルクォートの値が剥がされる"
	else
		ng "ダブルクォートの値が剥がされる (got: $(cat "$t/secrets/DQ" 2>/dev/null))"
	fi
	if [ "$(cat "$t/secrets/SQ" 2>/dev/null)" = "single" ]; then
		ok "シングルクォートの値が剥がされる"
	else
		ng "シングルクォートの値が剥がされる (got: $(cat "$t/secrets/SQ" 2>/dev/null))"
	fi
	rm -rf "$t"

	# 10〜12 は /src が再利用された状態からの復元を見る。今の構成では /src は tmpfs
	# で毎回空なので実運用の経路ではなく、前提が崩れても壊れないための多重防御
	# (README「復元の三段階は重複ではない」) を拾う。テストの作業ツリーは tmpfs でない
	# ので、tmpfs 自己検査は警告で続行し、復元の段だけが走る。
	# 10. /src が非空・.git 無しの残骸からでも復帰できる (init + fetch にしている理由)
	t="$(mktemp -d)"
	make_entrypoint "$t"
	mkdir -p "$t/src/leftover-dir"
	printf 'leftover\n' >"$t/src/leftover-file"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && [ -f "$t/src/file.txt" ]; then
		ok "/src 非空・.git 無しの残骸からでも復帰できる"
	else
		ng "/src 非空・.git 無しの残骸からでも復帰できる (rc=$rc out=$out)"
	fi
	rm -rf "$t"

	# 11. 二回連続で実行しても成功し、remote origin の URL が指定どおりである (set-url の冪等性)
	t="$(mktemp -d)"
	make_entrypoint "$t"
	printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	url="$(git -C "$t/src" remote get-url origin 2>/dev/null)"
	if [ "$rc" -eq 0 ] && [ "$url" = "$BARE_REPO" ]; then
		ok "volume 再利用 (二回目の実行) でも remote が冪等に設定される"
	else
		ng "volume 再利用 (二回目の実行) でも remote が冪等に設定される (rc=$rc url=$url out=$out)"
	fi
	rm -rf "$t"

	# 12. tracked file の改変が復元される。`checkout --detach` 単体では HEAD が既に
	#     同じ commit だと working tree を復元しないので、`reset --hard` を欠くと落ちる。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	# prod で走ったコードが自分のソースを書き換えたことを模す。
	printf 'tampered-by-prod-code\n' >"$t/src/file.txt"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && [ "$(cat "$t/src/file.txt" 2>/dev/null)" = "hello" ]; then
		ok "named volume 再利用時に tracked file の改変が復元される"
	else
		ng "named volume 再利用時に tracked file の改変が復元される (rc=$rc content=$(cat "$t/src/file.txt" 2>/dev/null) out=$out)"
	fi
	rm -rf "$t"

	# 13. 存在しない ref -> 非ゼロ終了、かつ原因の読み取れるメッセージが出る。
	#     書式検査 (下の 15〜18) とは別の経路 (rev-parse --verify の解決失敗) を
	#     切り分けるため、書式検査は通るが repo に存在しない 40 桁 hex を使う。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="abcdef0123abcdef0123abcdef0123abcdef0123" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] &&
		printf '%s\n' "$out" | grep -q "does not resolve" &&
		! printf '%s\n' "$out" | grep -q -- "--detach does not take a path argument"; then
		ok "存在しない ref -> 'does not resolve' で非ゼロ終了 (--detach のパス引数エラーではない)"
	else
		ng "存在しない ref -> 'does not resolve' で非ゼロ終了 (--detach のパス引数エラーではない) (rc=$rc out=$out)"
	fi
	rm -rf "$t"

	# 14. store が /src (node_modules と同一の tmpfs) の下に向いている。pnpm を起動
	#     せず設定ファイルへ直書きするので、ファイル内容を検証し、あわせて pnpm が
	#     一度も呼ばれないこと (フェイク pnpm が tripwire) を確認する。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	: >"$FAKE_PNPM_ARGV_FILE"
	rm -f "$HOME/.config/pnpm/config.yaml" "$HOME/.config/pnpm/rc"
	printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true >/dev/null 2>&1
	yaml="$(cat "$HOME/.config/pnpm/config.yaml" 2>/dev/null)"
	if [ "$yaml" = "storeDir: $t/src/.pnpm-store" ]; then
		ok "entrypoint が config.yaml 直書きで store を <tmpfs 上の /src> へ向ける"
	else
		ng "entrypoint が config.yaml 直書きで store を <tmpfs 上の /src> へ向ける (got: $yaml)"
	fi
	# self-switch した v10 系の install は config.yaml ではなく rc (ini) を読む。
	rcfile="$(cat "$HOME/.config/pnpm/rc" 2>/dev/null)"
	if [ "$rcfile" = "store-dir=$t/src/.pnpm-store" ]; then
		ok "entrypoint が rc (ini) にも同じ store を書く (v10 系 install 用)"
	else
		ng "entrypoint が rc (ini) にも同じ store を書く (got: $rcfile)"
	fi
	if [ ! -s "$FAKE_PNPM_ARGV_FILE" ]; then
		ok "entrypoint は pnpm を一度も起動しない (self-switch を踏まない)"
	else
		ng "entrypoint は pnpm を一度も起動しない (called with: $(tr '\n' ' ' <"$FAKE_PNPM_ARGV_FILE"))"
	fi
	rm -rf "$t"

	# 15〜16 は "origin/main" を可変 ref の例として使う。ローカル repo には
	# remote-tracking ref (refs/remotes/origin/main) しか無く、単なる "main" は
	# `git rev-parse --verify` で解決できない。16 は警告後に rev-parse まで到達する
	# 経路を見るので、実際に解決できる非 sha ref が要る。

	# 15. 40 桁 hex でない GIT_REF は既定で非ゼロ終了し、
	#     PROD_ALLOW_MUTABLE_REF に言及したメッセージが出る
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="origin/main" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "PROD_ALLOW_MUTABLE_REF"; then
		ok "40 桁 hex でない GIT_REF -> 既定で非ゼロ終了 (PROD_ALLOW_MUTABLE_REF に言及)"
	else
		ng "40 桁 hex でない GIT_REF -> 既定で非ゼロ終了 (PROD_ALLOW_MUTABLE_REF に言及) (rc=$rc out=$out)"
	fi
	# 拒否は fetch の後・checkout の前なので、この時点で /src/.git は既にある。
	# 見ているのは記録が書かれないことで、git 操作が走らないことではない。
	if [ ! -e "$t/prod-ref" ]; then
		ok "40 桁 hex でない GIT_REF が拒否されたとき /run/prod-ref は書かれない (拒否は記録より前)"
	else
		ng "40 桁 hex でない GIT_REF が拒否されたとき /run/prod-ref は書かれない (拒否は記録より前)"
	fi
	rm -rf "$t"

	# 16. PROD_ALLOW_MUTABLE_REF=1 なら、40 桁 hex でない GIT_REF でも
	#     警告付きで続行する。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="origin/main" PROD_ALLOW_MUTABLE_REF=1 \
			"$t/entrypoint.sh" true 2>&1)"
	rc=$?
	# grep 対象を "WARNING: GIT_REF" に限定する: tmpfs 自己検査もテスト環境では
	# (/proc/mounts に該当行が無いため) 必ず WARNING を出す。
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "WARNING: GIT_REF"; then
		ok "PROD_ALLOW_MUTABLE_REF=1 -> 警告付きで続行する (exit 0)"
	else
		ng "PROD_ALLOW_MUTABLE_REF=1 -> 警告付きで続行する (exit 0) (rc=$rc out=$out)"
	fi
	rm -rf "$t"

	# 17. 40 桁 hex の GIT_REF は脱出口 (PROD_ALLOW_MUTABLE_REF) なしで通る。
	#     16 と同様に "WARNING: GIT_REF" に限定して、可変 ref の警告が出ないことを見る。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && ! printf '%s\n' "$out" | grep -q "WARNING: GIT_REF"; then
		ok "40 桁 hex の GIT_REF は脱出口なしで通る (警告なし)"
	else
		ng "40 桁 hex の GIT_REF は脱出口なしで通る (警告なし) (rc=$rc out=$out)"
	fi
	rm -rf "$t"

	# 18. /run/prod-ref (相当のファイル) の内容と mode、stderr の "resolved to <sha>"
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && [ -f "$t/prod-ref" ]; then
		ok "/run/prod-ref 相当のファイルが作られる"
	else
		ng "/run/prod-ref 相当のファイルが作られる (rc=$rc out=$out)"
	fi

	prod_ref_content="$(cat "$t/prod-ref" 2>/dev/null)"
	expected_prod_ref="$(printf 'GIT_REF=%s\nGIT_COMMIT=%s\nMUTABLE_REF=0\n' "$COMMIT_SHA" "$COMMIT_SHA")"
	if [ "$prod_ref_content" = "$expected_prod_ref" ]; then
		ok "/run/prod-ref に GIT_REF= / GIT_COMMIT=<解決済み sha> / MUTABLE_REF=0 の3行が書かれる"
	else
		ng "/run/prod-ref の中身が期待どおり (got: $prod_ref_content)"
	fi

	if [ -f "$t/prod-ref" ]; then
		mode="$(stat -c '%a' "$t/prod-ref" 2>/dev/null || stat -f '%Lp' "$t/prod-ref" 2>/dev/null)"
		if [ "$mode" = "644" ]; then
			ok "/run/prod-ref が mode 644 (umask 077 の影響を受けず chmod で緩めている)"
		else
			ng "/run/prod-ref が mode 644 (mode=$mode)"
		fi
	else
		ng "/run/prod-ref が mode 644 (ファイルが無い)"
	fi

	if printf '%s\n' "$out" | grep -q "resolved to $COMMIT_SHA"; then
		ok "stderr に 'resolved to <sha>' が出る"
	else
		ng "stderr に 'resolved to <sha>' が出る (out=$out)"
	fi
	rm -rf "$t"

	# 19. 40 桁 hex を「名前」とするブランチ/タグがあっても、それが sha として実行
	#     されない。git 2.39 では 40 桁 hex の refname は rev-parse 側が無視する
	#     ("refname ... is ambiguous" の警告付きで解決失敗) ので "does not resolve"
	#     で落ちる。rev-parse の解決失敗と entrypoint 側の一致検査のどちらで落ちるかは
	#     git の版に依存するので、固定するのは「非ゼロ終了し、記録も残らない」ことだけ
	#     にする。
	HEX_ROOT="$(mktemp -d)"
	HEX_REPO="$HEX_ROOT/upstream.git"
	HEX_REF="0123456789abcdef0123456789abcdef01234567"
	if git init -q --bare "$HEX_REPO" &&
		printf 'second\n' >"$WORK_ROOT/file.txt" &&
		git -C "$WORK_ROOT" commit -q -am second &&
		git -C "$WORK_ROOT" push -q "$HEX_REPO" HEAD~1:refs/heads/main &&
		git -C "$WORK_ROOT" push -q "$HEX_REPO" "HEAD:refs/heads/$HEX_REF" &&
		git -C "$WORK_ROOT" push -q "$HEX_REPO" "HEAD:refs/tags/$HEX_REF"; then
		t="$(mktemp -d)"
		make_entrypoint "$t"
		out="$(printf 'FOO=bar\n' |
			env GIT_REPO="$HEX_REPO" GIT_REF="$HEX_REF" "$t/entrypoint.sh" true 2>&1)"
		rc=$?
		if [ "$rc" -ne 0 ] && [ ! -e "$t/prod-ref" ]; then
			ok "40 桁 hex を名前とする ref -> 非ゼロ終了し /run/prod-ref も書かれない"
		else
			ng "40 桁 hex を名前とする ref -> 非ゼロ終了し /run/prod-ref も書かれない (rc=$rc out=$out)"
		fi
		rm -rf "$t"
	else
		ng "40 桁 hex を名前とする ref のテスト用 repo を準備できなかった"
	fi
	rm -rf "$HEX_ROOT"

	# 20. 大文字混じりの完全 commit sha が誤って拒否されない。git が返す sha は常に
	#     小文字なので、一致検査を素朴に書くとここで偽陽性になる。
	UPPER_SHA="$(printf '%s' "$COMMIT_SHA" | tr 'a-f' 'A-F')"
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$UPPER_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] && ! printf '%s\n' "$out" | grep -q "resolved to a different object"; then
		ok "大文字の完全 commit sha でも通る (sha 一致検査が小文字へ畳んで比較している)"
	else
		ng "大文字の完全 commit sha でも通る (rc=$rc out=$out)"
	fi
	rm -rf "$t"

	# 21. tmpfs 自己検査: /proc/mounts に該当行が無い状況 (テスト環境そのもの。
	#     /src を tmpdir 配下へ書き換えてあるので、どんなホストでも一致しない) で、
	#     WARNING を出しつつ続行すること。
	#
	#     secret 側の検査対象が "/run" 直書きでなく secret の置き場の親として導出
	#     されていることも、ここで押さえる: 直書きに戻ると、/run が非 tmpfs の
	#     mountpoint として現れるホストでこのテストが環境依存で落ちる。
	t="$(mktemp -d)"
	make_entrypoint "$t"
	out="$(printf 'FOO=bar\n' |
		env GIT_REPO="$BARE_REPO" GIT_REF="$COMMIT_SHA" "$t/entrypoint.sh" true 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ] &&
		printf '%s\n' "$out" | grep -q "WARNING: cannot verify that $t/src is a tmpfs"; then
		ok "tmpfs 自己検査: mount 情報が見つからないときは WARNING を出して続行する"
	else
		ng "tmpfs 自己検査: mount 情報が見つからないときは WARNING を出して続行する (rc=$rc out=$out)"
	fi
	if printf '%s\n' "$out" | grep -q "WARNING: cannot verify that $t is a tmpfs"; then
		ok "tmpfs 自己検査: secret 側の対象が secret の置き場の親として導出されている (/run 直書きではない)"
	else
		ng "tmpfs 自己検査: secret 側の対象が secret の置き場の親として導出されている (/run 直書きではない) (out=$out)"
	fi
	rm -rf "$t"
else
	skip "正常系 (secret 保存 / mode 600 / GH_TOKEN 削除 / checkout 復元): git 不在のため未検証"
	skip "値に '=' を含む行が壊れない: git 不在のため未検証 (checkout まで到達できない)"
	skip "CRLF 行の \\r 除去: git 不在のため未検証"
	skip "クォート剥がし: git 不在のため未検証"
	skip "/src 残骸からの復帰: git 不在のため未検証"
	skip "remote 冪等性: git 不在のため未検証"
	skip "named volume 再利用時に tracked file の改変が復元される: git 不在のため未検証"
	skip "存在しない ref -> 明示的なエラーメッセージ: git 不在のため未検証"
	skip "entrypoint が config.yaml 直書きで store を /src へ向ける: git 不在のため未検証"
	skip "entrypoint は pnpm を一度も起動しない: git 不在のため未検証"
	skip "40 桁 hex でない GIT_REF が既定で拒否される: git 不在のため未検証"
	skip "PROD_ALLOW_MUTABLE_REF=1 で警告付き続行: git 不在のため未検証"
	skip "40 桁 hex の GIT_REF は脱出口なしで通る: git 不在のため未検証"
	skip "/run/prod-ref の記録 (GIT_COMMIT / mode 644 / resolved to <sha>): git 不在のため未検証"
	skip "40 桁 hex を名前とする ref が sha として実行されない: git 不在のため未検証"
	skip "大文字の完全 commit sha でも通る: git 不在のため未検証"
	skip "tmpfs 自己検査の WARNING と続行: git 不在のため未検証 (完走まで到達できない)"
fi

# --- 後始末 ----------------------------------------------------------------------
if [ "$HAVE_GIT" -eq 1 ]; then
	rm -rf "$BARE_ROOT" "$WORK_ROOT"
fi
rm -rf "$FAKE_PNPM_DIR"
rm -rf "$TEST_HOME"

# --- result ------------------------------------------------------------------

printf '\n%s passed, %s failed, %s skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
