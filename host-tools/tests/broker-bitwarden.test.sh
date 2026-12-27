#!/usr/bin/env bash
#
# Tests for broker-bitwarden.sh.
#
# bw CLI なしで走る。`bw` を BROKER_BW_BIN 経由でフェイクへ差し替えるので、
# 実際の Bitwarden vault の挙動はここでは見ない。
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
BROKER_SH="$TEST_DIR/../broker-bitwarden.sh"

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

export BW_STUB_LOG="$WORKDIR/bw-calls.log"
unset BROKER_BW_OPTIONAL_ITEM BROKER_BW_SYNC

# フェイク bw。unlock はセッション鍵らしき文字列を返し、get notes と list items
# は項目名で応答を切り替える。lock / get / list / sync の呼び出しと、そのとき BW_SESSION が
# 渡っていたかをログに記録する。
#
# sync は broker 側の「stdout に secret 以外の何かを混ぜていないか」を
# 検査するため、わざと bw sync らしい出力を stdout と stderr の両方に出す
# （実物の `bw sync` も "Syncing complete." のような文言を stdout に出す）。
# 失敗させたいテストのために終了コードは FAKE_SYNC_EXIT_CODE で切り替えられる
# ようにしてある。
cat >"$WORKDIR/bw" <<'STUB'
#!/usr/bin/env bash
cmd="${1:-}"
case "$cmd" in
unlock)
	printf 'stub-session-token\n'
	;;
lock)
	echo "lock session=${BW_SESSION:-unset}" >>"$BW_STUB_LOG"
	;;
sync)
	echo "sync session=${BW_SESSION:-unset}" >>"$BW_STUB_LOG"
	printf 'Syncing complete.\n'
	echo "bw sync: stub diagnostic on stderr" >&2
	exit "${FAKE_SYNC_EXIT_CODE:-0}"
	;;
list)
	item="${4:-}"
	echo "list session=${BW_SESSION:-unset} item=$item" >>"$BW_STUB_LOG"
	[ "${FAKE_LIST_EXIT_CODE:-0}" -eq 0 ] || exit "$FAKE_LIST_EXIT_CODE"
	case "$item" in
	shared | personal | empty-note | ambiguous) printf '[{"notes":"SECRET_IN_LIST"}]' ;;
	silent-list) ;;
	*) printf '[]' ;;
	esac
	;;
get)
	item="${3:-}"
	echo "get session=${BW_SESSION:-unset} item=$item" >>"$BW_STUB_LOG"
	case "$item" in
	# 末尾改行なし: broker 側の改行継ぎ足しの検査を兼ねる
	shared) printf 'A=from-shared\nGH_TOKEN=shared-token' ;;
	personal) printf 'GH_TOKEN=personal-token\n' ;;
	empty-note) ;;
	ambiguous)
		echo "More than one result was found." >&2
		exit 1
		;;
	*)
		echo "Not found." >&2
		exit 1
		;;
	esac
	;;
esac
STUB
chmod +x "$WORKDIR/bw"

run_broker() {
	# BROKER_BW_ITEM は呼び出し元が環境で与える
	BROKER_BW_BIN="$WORKDIR/bw" bash "$BROKER_SH"
}

# --- 必須環境変数 ---------------------------------------------------------------

echo "BROKER_BW_ITEM が無ければ usage エラー"
: >"$BW_STUB_LOG"
out="$(unset BROKER_BW_ITEM; run_broker 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "BROKER_BW_ITEM is required"; then
	ok "rc=$rc, 変数名を名指しして落ちる"
else
	ng "rc=$rc out=$out"
fi

# --- 単一項目 -------------------------------------------------------------------

echo "単一項目: note がそのまま dotenv として出る"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=personal run_broker 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "GH_TOKEN=personal-token" ]; then
	ok "stdout が note の中身と一致する"
else
	ng "rc=$rc out=$out"
fi

echo "セッション鍵が stdout に混ざらない"
if ! printf '%s' "$out" | grep -q "stub-session-token"; then
	ok "stdout に stub-session-token が現れない"
else
	ng "stdout にセッション鍵が漏れている: $out"
fi

echo "取得後に lock が 1 回だけ呼ばれ、セッションが渡っている"
locks="$(grep -c '^lock session=stub-session-token$' "$BW_STUB_LOG")"
if [ "$locks" -eq 1 ]; then
	ok "lock 1 回・セッション付き"
else
	ng "lock 記録: $(grep '^lock' "$BW_STUB_LOG" || echo none)"
fi

# --- bw sync ----------------------------------------------------------------

echo "sync は unlock の後・get の前に、セッション付きで 1 回だけ呼ばれる"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=shared,personal run_broker 2>/dev/null)"
rc=$?
syncs="$(grep -c '^sync session=stub-session-token$' "$BW_STUB_LOG")"
if [ "$rc" -eq 0 ] && [ "$syncs" -eq 1 ]; then
	ok "複数項目でも sync は 1 回・セッション付き"
else
	ng "rc=$rc syncs=$syncs log: $(cat "$BW_STUB_LOG")"
fi
if [ "$(grep -n '^sync ' "$BW_STUB_LOG" | head -1 | cut -d: -f1)" -lt \
	"$(grep -n '^get ' "$BW_STUB_LOG" | head -1 | cut -d: -f1)" ]; then
	ok "sync のログが get より先に記録される（get の前に呼ばれている）"
else
	ng "sync が get より後に呼ばれている: $(cat "$BW_STUB_LOG")"
fi

echo "sync の stdout がバックエンドの出力（dotenv）に混ざらない"
if ! printf '%s' "$out" | grep -q "Syncing complete"; then
	ok "stdout に bw sync の出力が現れない"
else
	ng "stdout に bw sync の出力が漏れている: $out"
fi

echo "sync が失敗しても取得は成功し、stderr に警告が出る"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=personal FAKE_SYNC_EXIT_CODE=1 run_broker 2>"$WORKDIR/stderr")"
rc=$?
err="$(cat "$WORKDIR/stderr")"
if [ "$rc" -eq 0 ] && [ "$out" = "GH_TOKEN=personal-token" ]; then
	ok "sync 失敗でも取得は成功する"
else
	ng "rc=$rc out=$out"
fi
if printf '%s' "$err" | grep -q "bw sync failed"; then
	ok "sync 失敗が stderr に警告として出る"
else
	ng "stderr に sync 失敗の警告が無い: $err"
fi
if [ "$(grep -c '^get ' "$BW_STUB_LOG")" -eq 1 ]; then
	ok "sync 失敗後も get notes は呼ばれている"
else
	ng "sync 失敗後に get notes が呼ばれていない: $(cat "$BW_STUB_LOG")"
fi

echo "BROKER_BW_SYNC=0 なら sync を呼ばない"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=personal BROKER_BW_SYNC=0 run_broker 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "GH_TOKEN=personal-token" ] && ! grep -q '^sync ' "$BW_STUB_LOG"; then
	ok "BROKER_BW_SYNC=0 で sync が呼ばれず、取得は成功する"
else
	ng "rc=$rc out=$out log: $(cat "$BW_STUB_LOG")"
fi

# --- 複数項目のマージ -----------------------------------------------------------

echo "複数項目: 並び順のまま連結され、末尾改行なしの note でも境界が保たれる"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=shared,personal run_broker 2>/dev/null)"
rc=$?
expected="$(printf 'A=from-shared\nGH_TOKEN=shared-token\nGH_TOKEN=personal-token')"
if [ "$rc" -eq 0 ] && [ "$out" = "$expected" ]; then
	ok "shared → personal の順で 3 行"
else
	ng "rc=$rc out=$(printf '%s' "$out" | tr '\n' '|')"
fi

echo "複数項目でも unlock/lock は 1 回ずつ（プロンプトは増えない）"
locks="$(grep -c '^lock ' "$BW_STUB_LOG")"
gets="$(grep -c '^get ' "$BW_STUB_LOG")"
if [ "$locks" -eq 1 ] && [ "$gets" -eq 2 ]; then
	ok "get 2 回・lock 1 回"
else
	ng "get=$gets lock=$locks"
fi
BW_STUB_LOG="$WORKDIR/bw-calls-skip.log" BROKER_BW_ITEM=shared,no-such-item,personal \
	BROKER_BW_OPTIONAL_ITEM=no-such-item run_broker >/dev/null 2>&1
rc=$?
locks="$(grep -c '^lock ' "$WORKDIR/bw-calls-skip.log")"
gets="$(grep -c '^get ' "$WORKDIR/bw-calls-skip.log")"
if [ "$rc" -eq 0 ] && [ "$locks" -eq 1 ] && [ "$gets" -eq 2 ]; then
	ok "1 項目を飛ばすと 3 項目で get 2 回・lock 1 回"
else
	ng "rc=$rc get=$gets lock=$locks"
fi

echo "get に毎回セッションが渡っている"
if [ "$(grep -c '^get session=stub-session-token ' "$BW_STUB_LOG")" -eq 2 ]; then
	ok "2 回とも BW_SESSION 付き"
else
	ng "get 記録: $(grep '^get' "$BW_STUB_LOG")"
fi

# --- 失敗系 ---------------------------------------------------------------------

echo "存在しない項目: 非ゼロ終了し、どの項目かを名指しし、lock は呼ばれる"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=shared,no-such-item run_broker 2>"$WORKDIR/stderr")"
rc=$?
err="$(cat "$WORKDIR/stderr")"
if [ "$rc" -ne 0 ] && printf '%s' "$err" | grep -q "for item 'no-such-item'"; then
	ok "rc=$rc, 失敗した項目名が stderr に出る"
else
	ng "rc=$rc err=$err"
fi
if [ -z "$out" ]; then
	ok "stdout には何も出ない"
else
	ng "stdout に出力がある: $out"
fi
if ! grep -q '^list ' "$BW_STUB_LOG"; then
	ok "必須の項目では list を呼ばない"
else
	ng "list が呼ばれている: $(cat "$BW_STUB_LOG")"
fi
if grep -q '^lock ' "$BW_STUB_LOG"; then
	ok "失敗時も lock が呼ばれる"
else
	ng "失敗時に lock が呼ばれていない"
fi

echo "空 note: 非ゼロ終了し、どの項目かを名指しする"
out="$(BROKER_BW_ITEM=empty-note run_broker 2>&1 >/dev/null)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "'empty-note' returned an empty note"; then
	ok "rc=$rc"
else
	ng "rc=$rc out=$out"
fi

echo "はぐれカンマ（空の項目名）: 非ゼロ終了する"
out="$(BROKER_BW_ITEM=shared, run_broker 2>&1 >/dev/null)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "empty item name"; then
	ok "rc=$rc"
else
	ng "rc=$rc out=$out"
fi

# --- 任意の項目 ------------------------------------------------------------------

echo "任意の項目が存在しなければ、名指しして飛ばす"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=shared,no-such-item,personal BROKER_BW_OPTIONAL_ITEM=no-such-item run_broker 2>"$WORKDIR/stderr")"
rc=$?
err="$(cat "$WORKDIR/stderr")"
expected="$(printf 'A=from-shared\nGH_TOKEN=shared-token\nGH_TOKEN=personal-token')"
if [ "$rc" -eq 0 ] && [ "$out" = "$expected" ]; then
	ok "残りの項目が並び順のまま出る"
else
	ng "rc=$rc out=$(printf '%s' "$out" | tr '\n' '|') err=$err"
fi
if printf '%s' "$err" | grep -q "'no-such-item' does not exist; skipping"; then
	ok "飛ばした項目名が stderr に出る"
else
	ng "stderr: $err"
fi
if ! grep -q '^get .*item=no-such-item$' "$BW_STUB_LOG"; then
	ok "飛ばした項目には get を呼ばない"
else
	ng "get が呼ばれている: $(cat "$BW_STUB_LOG")"
fi

echo "存在する任意の項目は読み、list の中身はどこにも出さない"
: >"$BW_STUB_LOG"
out="$(BROKER_BW_ITEM=shared,personal BROKER_BW_OPTIONAL_ITEM=shared,personal,not-listed run_broker 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q "A=from-shared" &&
	printf '%s' "$out" | grep -q "GH_TOKEN=personal-token"; then
	ok "カンマ区切りの両方が読まれる"
else
	ng "rc=$rc out=$out"
fi
if ! printf '%s' "$out" | grep -q "SECRET_IN_LIST"; then
	ok "list の出力が stdout にも stderr にも現れない"
else
	ng "list の出力が漏れている: $out"
fi
if [ "$(grep -c '^list session=stub-session-token ' "$BW_STUB_LOG")" -eq 2 ] &&
	! grep -q 'item=not-listed$' "$BW_STUB_LOG"; then
	ok "list はセッション付きで、BROKER_BW_ITEM にある任意の項目だけに呼ばれる"
else
	ng "log: $(cat "$BW_STUB_LOG")"
fi

echo "任意の指定は名前全体で照合する"
out="$(BROKER_BW_ITEM=no-such BROKER_BW_OPTIONAL_ITEM=no-such-item run_broker 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "for item 'no-such'"; then
	ok "任意の名前の一部に当たる項目は必須のまま"
else
	ng "rc=$rc out=$out"
fi

echo "BROKER_BW_SYNC=0 なら、任意の項目の不在は飛ばす"
out="$(BROKER_BW_ITEM=no-such-item,personal BROKER_BW_OPTIONAL_ITEM=no-such-item BROKER_BW_SYNC=0 FAKE_SYNC_EXIT_CODE=1 run_broker 2>/dev/null)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "GH_TOKEN=personal-token" ]; then
	ok "rc=0"
else
	ng "rc=$rc out=$out"
fi

echo "任意の項目でも、不在と確かめられない失敗では止まる"
# assert_stops <説明> <項目名> <stderr に期待する文言> [NAME=VALUE...]
assert_stops() {
	local desc="$1" item="$2" want="$3" out rc err
	shift 3
	out="$(env "$@" "BROKER_BW_ITEM=personal,$item" "BROKER_BW_OPTIONAL_ITEM=$item" \
		"BROKER_BW_BIN=$WORKDIR/bw" bash "$BROKER_SH" 2>"$WORKDIR/stderr")"
	rc=$?
	err="$(cat "$WORKDIR/stderr")"
	if [ "$rc" -ne 0 ] && [ -z "$out" ] && printf '%s' "$err" | grep -qF -- "$want"; then
		ok "$desc"
	else
		ng "$desc: rc=$rc out=$out err=$err"
	fi
}
assert_stops "存在の確認の失敗" shared "bw list items failed (exit 3) for item 'shared'" FAKE_LIST_EXIT_CODE=3
assert_stops "取得の失敗" ambiguous "bw get notes failed (exit 1) for item 'ambiguous'"
assert_stops "list が何も出さずに 0 で終わったら取得へ進む" silent-list "bw get notes failed (exit 1) for item 'silent-list'"
assert_stops "空の内容" empty-note "'empty-note' returned an empty note"
assert_stops "同期に失敗した状態での不在" no-such-item "optional item 'no-such-item' is not in the local vault cache" FAKE_SYNC_EXIT_CODE=1
assert_stops "同期に失敗した状態での不在は BROKER_BW_SYNC=0 を案内する" no-such-item "BROKER_BW_SYNC=0" FAKE_SYNC_EXIT_CODE=1

echo "全項目を飛ばしたら失敗する"
out="$(BROKER_BW_ITEM=gone-a,gone-b BROKER_BW_OPTIONAL_ITEM=gone-a,gone-b run_broker 2>"$WORKDIR/stderr")"
rc=$?
err="$(cat "$WORKDIR/stderr")"
if [ "$rc" -ne 0 ] && [ -z "$out" ] && printf '%s' "$err" | grep -q "nothing to output"; then
	ok "rc=$rc"
else
	ng "rc=$rc out=$out err=$err"
fi

# --- 結果 -----------------------------------------------------------------------

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
