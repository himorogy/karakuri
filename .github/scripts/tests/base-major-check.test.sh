#!/usr/bin/env bash
#
# .github/scripts/base-major-check.sh の判定を、git もネットワークも使わずに
# 検証する。Dockerfile の本文とタグ一覧はすべて標準入力・引数で与える。
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$SCRIPT_DIR/base-major-check.sh"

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

# expect_rc <名前> <期待rc> <実rc>
expect_rc() {
	if [ "$3" -eq "$2" ]; then
		ok "$1"
	else
		ng "$1 (rc=$3, 期待=$2)"
	fi
}

# --- base ------------------------------------------------------------------

echo "base"

rt_dockerfile=$'# comment\nFROM node:26-trixie\nFROM debian:trixie\nFROM node:24-bookworm\n'
out="$(printf '%s' "$rt_dockerfile" | "$CHECK" base runtime-base)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "26-trixie" ]; then
	ok "runtime-base: 最初の FROM node: のタグ全体を土台にする"
else
	ng "runtime-base: 最初の FROM node: のタグ全体を土台にする (rc=$rc out=$out)"
fi

out="$(printf 'FROM node:26-trixie AS build\n' | "$CHECK" base runtime-base)"
if [ "$out" = "26-trixie" ]; then
	ok "runtime-base: AS 付きでもタグだけを取り出す"
else
	ng "runtime-base: AS 付きでもタグだけを取り出す (out=$out)"
fi

dc_dockerfile=$'ARG RUNTIME_BASE_VERSION=3\n\nFROM golang:1.27-trixie AS crit-builder\nFROM ghcr.io/x/runtime-base:${RUNTIME_BASE_VERSION}\n'
out="$(printf '%s' "$dc_dockerfile" | "$CHECK" base devcontainer-base)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "3" ]; then
	ok "devcontainer-base: ARG RUNTIME_BASE_VERSION の値を土台にする"
else
	ng "devcontainer-base: ARG RUNTIME_BASE_VERSION の値を土台にする (rc=$rc out=$out)"
fi

# --- previous --------------------------------------------------------------

echo "previous"

tags=$'runtime-base-v1.0.0\nruntime-base-v2.2.1\nruntime-base-v2.2.2\nruntime-base-v3.0.0\ndevcontainer-base-v9.0.0\nruntime-base-v2.10.0\nruntime-base-v2.2.2-rc1'

out="$(printf '%s\n' "$tags" | "$CHECK" previous runtime-base-v runtime-base-v2.2.2)"
if [ "$out" = "runtime-base-v2.2.1" ]; then
	ok "旧系統への patch は最新タグでなく同系統の直前と比べる"
else
	ng "旧系統への patch は最新タグでなく同系統の直前と比べる (out=$out)"
fi

out="$(printf '%s\n' "$tags" | "$CHECK" previous runtime-base-v runtime-base-v3.1.0)"
if [ "$out" = "runtime-base-v3.0.0" ]; then
	ok "最新を打つときは小さい版の最大を選ぶ"
else
	ng "最新を打つときは小さい版の最大を選ぶ (out=$out)"
fi

out="$(printf '%s\n' "$tags" | "$CHECK" previous runtime-base-v runtime-base-v3.0.0)"
if [ "$out" = "runtime-base-v2.10.0" ]; then
	ok "版は文字列でなく数値で比べる (2.10.0 > 2.2.2)"
else
	ng "版は文字列でなく数値で比べる (2.10.0 > 2.2.2) (out=$out)"
fi

out="$(printf '%s\n' "$tags" | "$CHECK" previous runtime-base-v runtime-base-v1.0.0)"
rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
	ok "小さい版が無いとき前のリリースは空で、異常終了しない"
else
	ng "小さい版が無いとき前のリリースは空で、異常終了しない (rc=$rc out=$out)"
fi

out="$(printf '' | "$CHECK" previous runtime-base-v runtime-base-v1.0.0)"
if [ -z "$out" ]; then
	ok "タグ一覧が空でも前のリリースは空"
else
	ng "タグ一覧が空でも前のリリースは空 (out=$out)"
fi

# --- judge -----------------------------------------------------------------

echo "judge"

"$CHECK" judge runtime-base-v3.0.0 runtime-base-v2.2.1 26-trixie 24-trixie >/dev/null 2>&1
expect_rc "土台が変わり major が上がっている -> 通す" 0 $?

err="$("$CHECK" judge runtime-base-v2.3.0 runtime-base-v2.2.1 26-trixie 24-trixie 2>&1 >/dev/null)"
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$err" | grep -q 'runtime-base-v2.2.1' &&
	printf '%s' "$err" | grep -q 'runtime-base-v2.3.0' &&
	printf '%s' "$err" | grep -q '24-trixie' && printf '%s' "$err" | grep -q '26-trixie'; then
	ok "土台が変わったのに major が上がっていない -> 止める"
else
	ng "土台が変わったのに major が上がっていない -> 止める (rc=$rc err=$err)"
fi

"$CHECK" judge runtime-base-v2.2.1 runtime-base-v3.0.0 26-trixie 24-trixie >/dev/null 2>&1
expect_rc "土台が変わったのに今回の major が前より小さい -> 止める" 1 $?

"$CHECK" judge runtime-base-v2.3.0 runtime-base-v2.2.1 24-trixie 24-trixie >/dev/null 2>&1
expect_rc "土台が同じなら major が上がっていなくても通す" 0 $?

"$CHECK" judge runtime-base-v3.0.0 runtime-base-v2.2.1 24-trixie 24-trixie >/dev/null 2>&1
expect_rc "土台が同じなら major を上げても通す" 0 $?

"$CHECK" judge runtime-base-v1.0.0 "" 26-trixie "" >/dev/null 2>&1
expect_rc "前のリリースが無いとき通す" 0 $?

"$CHECK" judge devcontainer-base-v3.2.0 devcontainer-base-v3.1.0 4 3 >/dev/null 2>&1
expect_rc "devcontainer-base: 土台が変わり major が同じ -> 止める" 1 $?

"$CHECK" judge devcontainer-base-v4.0.0 devcontainer-base-v3.1.0 4 3 >/dev/null 2>&1
expect_rc "devcontainer-base: 土台が変わり major が上がっている -> 通す" 0 $?

"$CHECK" judge runtime-base-v3.0.0 runtime-base-v2.2.1 "" 24-trixie >/dev/null 2>&1
expect_rc "否定対照: 土台を読み出せないとき通さない (今回)" 1 $?

"$CHECK" judge runtime-base-v3.0.0 runtime-base-v2.2.1 26-trixie "" >/dev/null 2>&1
expect_rc "否定対照: 土台を読み出せないとき通さない (前のリリース)" 1 $?

out="$(printf 'FROM --platform=%s node:26-trixie\n' "\$BUILDPLATFORM" | "$CHECK" base runtime-base 2>/dev/null)"
rc=$?
if [ "$rc" -ne 0 ] && [ -z "$out" ]; then
	ok "否定対照: 土台を読み出せないとき通さない (base が非ゼロで空を返す)"
else
	ng "否定対照: 土台を読み出せないとき通さない (base が非ゼロで空を返す) (rc=$rc out=$out)"
fi

# --- result ----------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
