#!/usr/bin/env bash
#
# 出荷物に、このリポジトリの外では意味を持たない記号が残っていないことの検査。
#
# 設計文書の中でしか通じない記号 (不変条件・リスク・判断の番号、節番号、版番号) は、
# イメージやテンプレートを受け取った側には参照先が存在しない。棚卸しを一度やっても
# 次に書けば戻るので、検査として置く。
#
# 記号は、同じ行に文書へのパスが書かれていても許さない。パスが解決できるかは受け取った
# 側で変わるので、参照先が在ることを根拠に記号を通す逃げ道は置かない。
#
# 対象は runtime-base の出荷物、そこへ焼き込まれる packages/env-guard の出荷物、
# および devcontainer-base・egress-proxy がイメージへ COPY する bin/ である。
# packages/env-guard/README.md は npm パッケージとして、devcontainer-base/bin/ と
# egress-proxy/bin/ は他 org のイメージへ渡るコードとして、他 org の手元へ渡る。
# images/devcontainer-base の文書は対象外 (docs/secure-publish.md の節を参照している)。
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

# 不変条件・リスク・判断の番号 (英大文字 1 字 + 数字 1〜2 桁)、実測の記号 (N-1 / N-2)。
#
# 直前が `-` か `[` の場合を除くのは、正規表現の文字クラス `[A-Z0-9_]` の中の `Z0` を
# 拾ってしまうため。env-guard-scan と shim が実際に持っている書き方で、記号ではない。
NUM_RE='(^|[^-[:alnum:]_[])([A-Z][0-9]{1,2}\b|N-[12]\b)'

# 節番号 (§4.2)、上記の番号、版番号 (rev.7)、「設計書」という語そのもの。
SYMBOL_RE="§|${NUM_RE}|設計書|rev\\.[0-9]+"

scan_symbols() {
	grep -nE "$SYMBOL_RE" "$1" 2>/dev/null
}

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

# check() は存在しないファイルを黙って飛ばし、置き場が変わると「1 件も見ずに緑」へ
# 倒れうる。一覧を組む段で在ることを確かめて、出荷物が移動したらここで止める。

die() {
	printf 'FATAL %s\n' "$1" >&2
	exit 1
}

# list_files <ディレクトリ...> — 配下の全ファイルのパスを出す。無い・空なら落ちる。
list_files() {
	local d found
	for d in "$@"; do
		[ -d "$d" ] || die "検査対象のディレクトリが無い: $d"
		found="$(find "$d" -type f | sort)"
		[ -n "$found" ] || die "検査対象のディレクトリが空: $d"
		printf '%s\n' "$found"
	done
}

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
# スキャナと pre-commit hook は packages/env-guard にあるが、イメージへ焼き込まれる
# ので、runtime-base の bin / shims と同じ扱いで見る。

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
