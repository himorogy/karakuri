#!/usr/bin/env bash
#
# 出荷物に、このリポジトリの外では意味を持たない記号が残っていないことの検査。
#
# 設計文書の中でしか通じない記号 (不変条件・残余リスク・設計判断の番号や
# 節番号、版番号) は、書いた本人には意味があるが、イメージやテンプレートを
# 受け取った側には参照先が存在しない。「可変 ref はレビュー対象と実行対象の
# 一致を保証しない (設計書 R10 / D21)」という stderr を運用中に踏んだ人間は、
# R10 も D21 も辿れない。棚卸しを一度やっても、次に手を入れた人がまた書けば
# 戻るので、検査として置く。
#
# 記号は、同じ行に文書へのパスが書かれていても許さない。コメントか本文か、
# 出力する文字列かも問わない。パスが解決できるかは受け取った側で変わるので、
# 参照先が在ることを根拠に記号を通す逃げ道は置かない。
#
# 対象は runtime-base の出荷物、そこへ焼き込まれる packages/env-guard の
# 出荷物、および devcontainer-base・egress-proxy がイメージへ COPY する
# bin/ である。packages/env-guard/README.md は npm パッケージとして他 org の
# 手元へ渡る。devcontainer-base/bin/ と egress-proxy/bin/ も他 org のイメージ
# へ渡るコードなので、同じ理由で含めてある。
#
# images/devcontainer-base の文書は対象外である (docs/secure-publish.md の節を
# 参照している)。bin/ は上記のとおり見る。
#
set -uo pipefail

IMG_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GUARD_DIR="$(cd "$IMG_DIR/../../packages/env-guard" && pwd)"
HOST_TOOLS_DIR="$(cd "$IMG_DIR/../.." && pwd)/host-tools"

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

# 不変条件・リスク・判断の番号 (I6 / R12 / D21)、実測の記号 (N-1 / N-2)。
#
# 直前が `-` か `[` の場合を除くのは、正規表現の文字クラス `[A-Z0-9_]` の中の
# `Z0` を拾ってしまうため。env-guard-scan と shim が実際に持っている書き方で、
# 記号ではない。
NUM_RE='(^|[^-[:alnum:]_[])([A-Z][0-9]{1,2}\b|N-[12]\b)'

# 節番号 (§4.2)、上記の番号、版番号 (rev.7)、「設計書」という語そのもの。
SYMBOL_RE="§|${NUM_RE}|設計書|rev\\.[0-9]+"

# scan_symbols <file> -> 違反行を stdout に出す
scan_symbols() {
	grep -nE "$SYMBOL_RE" "$1" 2>/dev/null
}

# check <ラベル> <ファイル...>
check() {
	local label="$1"
	shift
	local f hits all=""
	for f in "$@"; do
		[ -f "$f" ] || continue
		hits="$(scan_symbols "$f")"
		if [ -n "$hits" ]; then
			all="${all}${f}
${hits}
"
		fi
	done
	if [ -z "$all" ]; then
		ok "$label"
	else
		ng "$label"
		printf '%s\n' "$all" >&2
	fi
}

# check() は存在しないファイルを黙って飛ばすので、対象の置き場が変わったとき
# に「1 件も見ずに緑」へ倒れうる。出荷物が移動したらここで止まるように、
# 一覧を組む段で在ることを確かめる。

die() {
	printf 'FATAL %s\n' "$1" >&2
	exit 1
}

# list_files <ディレクトリ...> — 配下の全ファイルのパスを stdout に出す。
# ディレクトリが無い、または 1 件も入っていなければ落ちる。
list_files() {
	local d found
	for d in "$@"; do
		[ -d "$d" ] || die "検査対象のディレクトリが無い: $d"
		found="$(find "$d" -type f | sort)"
		[ -n "$found" ] || die "検査対象のディレクトリが空: $d"
		printf '%s\n' "$found"
	done
}

# require_files <ファイル...> — 無ければ落ちる。
require_files() {
	local f
	for f in "$@"; do
		[ -f "$f" ] || die "検査対象のファイルが無い: $f"
	done
}

# --- 他リポジトリ・他 org へ出るもの、このリポジトリに留まる README ------------------

TEMPLATE_LIST="$(list_files "$IMG_DIR/templates" "$HOST_TOOLS_DIR")" || exit 1
mapfile -t TEMPLATE_FILES <<<"$TEMPLATE_LIST"

check "templates/ と host-tools/ に設計文書内でしか通じない記号が無い" "${TEMPLATE_FILES[@]}"

# packages/env-guard の README は npm パッケージとして他 org の手元へ渡る。
GUARD_README="$GUARD_DIR/README.md"
require_files "$GUARD_README"

# agent-brief は runtime-base イメージへ焼かれ、コンテナの中で単独で読まれる。
AGENT_BRIEF="$IMG_DIR/../shared/egress-guard/docs/agent-brief.md"
require_files "$AGENT_BRIEF"

check "agent-brief に設計文書内でしか通じない記号が無い" "$AGENT_BRIEF"

check "env-guard の README に設計文書内でしか通じない記号が無い" "$GUARD_README"

require_files "$IMG_DIR/README.md"

check "README に設計文書内でしか通じない記号が無い" "$IMG_DIR/README.md"

# --- イメージに COPY されるコード ---------------------------------------------------
#
# スキャナと pre-commit hook は packages/env-guard にあるが、named build
# context 経由でイメージへ焼き込まれるので、runtime-base の bin / shims と
# 同じ扱いで見る。

BAKED_LIST="$(list_files \
	"$IMG_DIR/bin" \
	"$IMG_DIR/shims" \
	"$GUARD_DIR/bin" \
	"$GUARD_DIR/hooks" \
	"$IMG_DIR/../devcontainer-base/bin" \
	"$IMG_DIR/../egress-proxy/bin")" || exit 1
mapfile -t BAKED_FILES <<<"$BAKED_LIST"

check "イメージに入るコードに記号が無い" "${BAKED_FILES[@]}"

# --- 否定対照: この検査に検知能力があること ----------------------------------------
#
# 「検査が緑であること」と「検査に検知能力があること」は別である。
# 既知の違反を作って、実際に引っかかることを確かめる。

t="$(mktemp -d)"

printf '# 可変 ref を拒否する理由は設計書 §4.6 / D21 を参照\n' >"$t/comment-sample"
if [ -n "$(scan_symbols "$t/comment-sample")" ]; then
	ok "否定対照: 既知の違反 (記号入りコメント) を検知する"
else
	ng "否定対照: 既知の違反 (記号入りコメント) を検知する"
fi

printf 'echo "prod: 可変 ref は一致を保証しない（設計書 R10 / D21）" >&2\n' >"$t/output-sample"
if [ -n "$(scan_symbols "$t/output-sample")" ]; then
	ok "否定対照: 既知の違反 (記号入りの出力文字列) を検知する"
else
	ng "否定対照: 既知の違反 (記号入りの出力文字列) を検知する"
fi

printf '# 判断の根拠は docs/secure-publish.md §4.3 にある\n' >"$t/with-path"
if [ -n "$(scan_symbols "$t/with-path")" ]; then
	ok "否定対照: 文書へのパスを伴う記号も検知する"
else
	ng "否定対照: 文書へのパスを伴う記号も検知する"
fi

rm -rf "$t"

# --- result ----------------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
