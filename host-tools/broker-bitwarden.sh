#!/usr/bin/env bash
#
# 契約と、broker を差し替える考え方は host-tools/README.md「broker」。
# bw 本体の入手は host-tools/README.md「bw 本体を用意する」（手順は DEVCONTAINER.md
# 「A-1. ホスト側に bitwarden cli を導入」）。
#
# --- Bitwarden CLI での契約の充足（番号は README「broker」の契約の項目） ----------
#   2 … ローカルの vault キャッシュ（data.json）は暗号化されている。lock は
#       このファイルを消すのではなく、復号に使うセッション鍵を失効させる
#   3 … `bw unlock` がマスターパスワードを対話プロンプトで要求する
#   4 … プロンプトを出せない環境では `bw unlock` が非ゼロ終了する
#
# BW_SESSION をシェルに export して常駐させる運用はこの契約の外である（理由は
# host-tools/README.md「bw 本体を用意する」）。
#
# BROKER_BW_ITEM は Bitwarden の Secure Note の名前で、項目名は秘匿情報ではない
# ので環境変数で渡す。カンマ区切りで複数並べると、unlock は 1 回だけで、並び順の
# まま連結して出力する。取込側は同名の鍵を後から来た値で上書きするため、チーム
# 共有の鍵束を先に・個人の鍵束を後に並べると個人側が勝つ。この規約上、項目名に
# カンマは使えない。
#
# プロジェクト別に 1 行のラッパーを置いて固定してもよい:
#   ~/.local/bin/acme-dev-broker:
#     #!/usr/bin/env bash
#     BROKER_BW_ITEM=env/acme/shared/dev,env/acme/dev \
#       exec "$HOME/.local/bin/broker-bitwarden.sh"
#

set -euo pipefail

# bw の実体は BROKER_BW_BIN で絶対パス指定できる（既定は PATH 解決）。PATH 任せだと、
# バージョンマネージャの shim 等、PATH 上で先に来たものが勝つ。broker が呼ぶ
# バイナリは固定的であってほしいので、PATH の外の固定パスへ置いた native 版を使う
# 場合はここで名指しする。
bw_bin="${BROKER_BW_BIN:-bw}"

# 項目名にデフォルト値は持たせない。決め打ちの名前を置くと、複数プロジェクトを
# 同一ホストで扱う際に取り違えて別プロジェクトの鍵束を注入してしまう事故を
# 機構的に防げなくなる。
if [ -z "${BROKER_BW_ITEM:-}" ]; then
	echo "broker-bitwarden: BROKER_BW_ITEM is required (the Bitwarden item name that holds the dotenv text, e.g. env/<project>/dev)" >&2
	exit 1
fi

# ここでマスターパスワードのプロンプトが出る（stderr / tty 経由）。stdout には
# セッション鍵だけが出るので変数に受け、dotenv 出力と混ざらないようにする。
session=$("$bw_bin" unlock --raw)

trap 'BW_SESSION="$session" "$bw_bin" lock >/dev/null 2>&1 || true' EXIT

# 取得の直前に vault キャッシュを更新する。BROKER_BW_SYNC=0 で無効化できるのは、
# オフライン環境で毎回 sync を試みてタイムアウト待ちになるのを避けたい場合のため。
if [ "${BROKER_BW_SYNC:-1}" != "0" ]; then
	if ! BW_SESSION="$session" "$bw_bin" sync >/dev/null; then
		echo "broker-bitwarden: bw sync failed; continuing with the local vault cache, which may return stale values until the next successful sync (set BROKER_BW_SYNC=0 to skip this step)" >&2
	fi
fi

# 空の項目名（先頭・末尾・連続のカンマ）は分割前の文字列で検査する。
# read -a は末尾の区切り文字が作る空要素を黙って落とすため、分割後の
# 検査では「shared,」のような打ち損じを検出できない。
case "$BROKER_BW_ITEM" in
,* | *, | *,,*)
	echo "broker-bitwarden: BROKER_BW_ITEM contains an empty item name (stray comma?): '${BROKER_BW_ITEM}'" >&2
	exit 1
	;;
esac

dotenv=""
IFS=',' read -r -a items <<<"$BROKER_BW_ITEM"
for item in "${items[@]}"; do
	if chunk="$(BW_SESSION="$session" "$bw_bin" get notes "$item")"; then
		rc=0
	else
		rc=$?
	fi

	if [ "$rc" -ne 0 ]; then
		echo "broker-bitwarden: bw get notes failed (exit ${rc}) for item '${item}'; see the 'bw' diagnostic above, if any" >&2
		exit "$rc"
	fi

	if [ -z "$chunk" ]; then
		echo "broker-bitwarden: bitwarden item '${item}' returned an empty note" >&2
		exit 1
	fi

	# note の末尾に改行が無くても項目間の境界が消えないよう、必ず改行で
	# 継ぎ足す（コマンド置換が末尾改行を剥がすので、二重にはならない）。
	dotenv="${dotenv}${chunk}
"
done

printf '%s' "$dotenv"
