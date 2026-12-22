#!/bin/sh
# 呼び出し元は 2 つ。prod の prod-entrypoint.sh は stdin を引き継いで呼び、dev の
# ホスト側の注入スクリプトは
# `<broker> | docker exec -i <container> /usr/local/bin/secrets-ingest.sh` の形で
# 呼ぶ。方言パーサをこの 1 ファイルに保つのは、2 実装になると挙動の食い違い
# (片方だけ通る入力) がそのまま搬送路の穴になるため。
set -eu

# broker の OS (ひいては改行コード) は読めないため、行末の CR は毎行剥がす。
# 剥がし忘れると鍵名や値の末尾に不可視の \r が残り、shim のファイル比較や
# dotenvx の鍵選択が不可解に失敗する。
cr=$(printf '\r')

umask 077
mkdir -p /run/secrets
# 入力を反射しない (README「入力を反射しない」)。位置は行番号だけで示す。
#
# lineno は読んだ全行 (空行・コメント行も数える)、n は取り込んだ件数。別カウンタ
# にするのは、後段の `[ "$n" -gt 0 ]` が「1 件も来なかった」を検出するため。
n=0
lineno=0
names=""
while IFS= read -r line || [ -n "$line" ]; do
  lineno=$((lineno+1))
  line=${line%"$cr"}
  case "$line" in ''|\#*) continue ;; esac

  case "$line" in
    *=*) ;;
    *) echo "invalid secret input at stdin line $lineno: missing '='" >&2; exit 1 ;;
  esac

  k=${line%%=*}
  v=${line#*=}

  case "$k" in
    [A-Za-z_]*) ;;
    *) echo "invalid secret input at stdin line $lineno: invalid key" >&2; exit 1 ;;
  esac
  case "$k" in
    *[!A-Za-z0-9_]*) echo "invalid secret input at stdin line $lineno: invalid key" >&2; exit 1 ;;
  esac

  case "$v" in
    \"*\") v=${v#\"}; v=${v%\"} ;;
    \'*\') v=${v#\'}; v=${v%\'} ;;
  esac

  [ -n "$v" ] || { echo "invalid secret input at stdin line $lineno: empty secret" >&2; exit 1; }
  printf '%s' "$v" > "/run/secrets/$k"
  n=$((n+1))
  names="$names $k"
done
[ "$n" -gt 0 ] || { echo "no secrets received on stdin" >&2; exit 1; }

echo "secrets-ingest: injected:$names" >&2
