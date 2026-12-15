#!/usr/bin/env bash
#
# 標準の broker は broker-bitwarden.sh で、これは macOS 向けのもう一つの実装。
# 契約は host-tools/README.md「broker」。
#
# --- セットアップ（初回のみ、対話的に実行する） -------------------------------
#
#   Keychain の対話プロンプト（-w）は 1 行しか受け付けない。複数行の dotenv を
#   そのまま渡そうとすると、全体が 1 行に潰れて「最初の変数の値の一部」として
#   取り込まれる（実測）。そこで dotenv 全文を base64 で 1 行に畳んでから
#   格納し、このスクリプトが取り出し時に復元する。
#
#   登録・更新は同梱の broker-macos-keychain-set.sh を使う（クリップボード不要）:
#
#     BROKER_KEYCHAIN_SERVICE="<project>-prod-env" broker-macos-keychain-set.sh
#
#   手動でやる場合の同等手順:
#
#   1. dotenv 全文を base64 にしてクリップボードへ。端末でそのまま実行し、
#      KEY=value を行ごとに打ち込んで最後に Ctrl-D（stdin 入力なので
#      シェル履歴に残らず、ファイルにも書かない）:
#
#        base64 | pbcopy
#
#   2. Keychain へ登録。プロンプトが出たら base64 の 1 行を貼り付ける。
#      -T "" は「この項目を無認可で読めるアプリを無しにする」指定。省くと
#      項目を作成したアプリが信頼リストに入り、以後の取り出しが認可
#      プロンプトなしで通ることがある。既存項目の更新は -U を足す:
#
#        security add-generic-password \
#          -s "<project>-prod-env" \
#          -a "$(whoami)" \
#          -T "" \
#          -w
#
#   3. partition list を設定する（キーチェーンのパスワードを 1 回聞かれる）。
#      これが無いと、取得のたびに認可プロンプトが「項目 ACL」と
#      「partition list」の 2 層で 2 回出る（実測。理由は
#      broker-macos-keychain-set.sh のコメント）:
#
#        security set-generic-password-partition-list -S apple-tool:,apple: \
#          -s "<project>-prod-env" -a "$(whoami)"
#
#   4. クリップボードに base64（= secret 本体）が残っているので空にする。
#      クリップボード履歴ツールを使っている場合はそちらの履歴からも消すこと:
#
#        pbcopy < /dev/null
#
#   -s に渡した文字列を、このスクリプトを呼ぶ側で BROKER_KEYCHAIN_SERVICE
#   として渡す（例: `BROKER_KEYCHAIN_SERVICE="<project>-prod-env"
#   PROD_BROKER=... prod-run.sh ...` や、プロジェクト別の 1 行ラッパーで
#   export する）。
#
#   登録後、Keychain Access.app（macOS 15 以降は Spotlight で
#   「キーチェーンアクセス」。「パスワード」App には generic password は
#   表示されない）でこの項目を開き「アクセス制御」タブから ACL を選べる。
#   実務上の選択肢はおおむね次の二つ:
#
#     - 都度確認 / Touch ID を要求する — アクセスのたびにユーザー
#       プレゼンスの確認が入る。host-tools/README.md「broker」の契約 3 が
#       求めているのはこちら。
#
#     - 「常に許可」 — 一度許可すると以降は無確認でアクセスできる。
#
#   ⚠️ 「常に許可」を選ぶと、この項目の暗号化は実質的な認証境界としては
#   機能しなくなる。同一ホストユーザーの権限で走る任意のプロセスが、
#   認証プロンプトなしにこの secret を取り出せるようになるためである。
#   dev container からは直接は呼べない（Docker socket が
#   無く、コンテナ内 UID もホストユーザーとは別の名前空間にある）が、
#   コンテナ脱獄・ホストとの連携機能の突破・dev が書いたホスト側スクリプト
#   のいずれかを経由すれば決定的な穴になる。可能な限り「常に許可」は避け、
#   都度確認または Touch ID（ユーザープレゼンス必須）を選ぶこと。
#
set -euo pipefail

# サービス名にデフォルト値は持たせない。決め打ちの名前を置くと、複数
# プロジェクトを同一ホストで扱う際に取り違えて別プロジェクトの鍵束を
# 注入してしまう事故を機構的に防げなくなる。
if [ -z "${BROKER_KEYCHAIN_SERVICE:-}" ]; then
	echo "broker-macos-keychain: BROKER_KEYCHAIN_SERVICE is required (the -s value used at 'security add-generic-password' setup time)" >&2
	exit 1
fi

# security の失敗（項目が見つからない・ユーザーが認可を拒否した・非対話環境で
# 確認ダイアログを出せない、等）を必ず非ゼロで伝播させる（broker 契約 4）。`if` の
# 形にするのは、`set -e` 下でも代入の成否をこちらで判定してから続きを書けるように
# するため（if の条件式は -e の対象外）。security 自身の診断メッセージは標準エラー
# のみでコマンド置換の対象外なので、そのまま流れる。secret を含みうる標準出力だけを
# 変数に取り込む。
if b64="$(security find-generic-password -s "${BROKER_KEYCHAIN_SERVICE}" -w)"; then
	rc=0
else
	rc=$?
fi

if [ "$rc" -ne 0 ]; then
	echo "broker-macos-keychain: security find-generic-password failed (exit ${rc}) for service '${BROKER_KEYCHAIN_SERVICE}'; see the 'security' diagnostic above, if any" >&2
	exit "$rc"
fi

if [ -z "$b64" ]; then
	echo "broker-macos-keychain: keychain item '${BROKER_KEYCHAIN_SERVICE}' returned an empty value" >&2
	exit 1
fi

# エラーメッセージに取り出した値そのものは出さない。
if ! dotenv="$(printf '%s' "$b64" | base64 --decode 2>/dev/null)"; then
	echo "broker-macos-keychain: keychain item '${BROKER_KEYCHAIN_SERVICE}' is not valid base64. Store the dotenv text base64-encoded — the interactive -w prompt accepts only a single line, so a multi-line dotenv must be folded first. See the setup notes at the top of this script." >&2
	exit 1
fi

if [ -z "$dotenv" ]; then
	echo "broker-macos-keychain: keychain item '${BROKER_KEYCHAIN_SERVICE}' decoded to an empty value" >&2
	exit 1
fi

printf '%s\n' "$dotenv"
