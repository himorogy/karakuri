#!/usr/bin/env bash
#
# 置き場所の理由は host-tools/README.md「これは何か」。
#
# デバッグ用の -x / --verbose フラグは意図的に用意していない。broker の出力
# （secret そのもの）が通るのはこのスクリプト内の一箇所（下記パイプ）だけで、
# `set -x` を有効にする経路を残すと、その区間だけ無効化する実装ミスひとつで
# secret がトレース出力に落ちる。そもそも仕込まない方を選ぶ。

set -euo pipefail

# Git Bash(MSYS2) は先頭が `/` の引数（/usr/local/bin/secrets-ingest.sh という
# コンテナ内の絶対パス）を Windows パスへ変換するので、docker exec がそのパスを
# コンテナ内に見つけられず落ちる。独立したプロセスなので、この export は呼び出し元
# のシェルへは漏れない。broker が受け取る項目名は環境変数（BROKER_BW_ITEM 等）で
# 渡るため、この変換の対象外。
export MSYS_NO_PATHCONV=1

# --- pipefail が必須な理由 ---------------------------------------------------
# 無いと、broker が認可失敗で非ゼロ終了しても、bash 既定の $?（パイプ最後のコマンド
# のものだけを見る）は docker が 0 を返せばパイプ全体を成功とみなす。secret が
# 一切注入されないまま「注入したつもり」になる。

usage() {
	cat <<'EOF'
Usage: dev-inject.sh

引数は取らない。設定は環境変数で渡す。

Required environment:
  DEV_BROKER           dotenv 形式を stdout に出す broker コマンドのパス。
                       引数は取れない（単一の実行ファイルとして呼ばれる）。
                       引数が要る broker はラッパースクリプトに包むこと。
  DEV_COMPOSE_PROJECT  dev container を起動している compose の project 名。
                       注入先のコンテナはこの project 名から引く（コンテナ
                       名の決め打ちは、プロジェクト複製時の直し忘れがその
                       まま「別プロジェクトへの注入」事故になるため採らない）

Optional environment:
  DEV_SERVICE          注入先の compose service 名（既定: dev）

コンテナを起動するたびに、起動後に 1 回実行すること。コンテナ内の
/run/secrets は tmpfs にあり、再作成だけでなく停止 → 再起動でも消える
ため、起動のたびに注入し直す必要がある。再実行は上書きになるので、
何度打っても害はない。

Example:
  DEV_BROKER="$HOME/.local/bin/acme-dev-broker" \
  DEV_COMPOSE_PROJECT=acme \
  dev-inject.sh
EOF
}

if [ "$#" -ne 0 ]; then
	usage >&2
	exit 1
fi

# --- 必須環境変数の検査（欠けている変数名を名指しして） -----------------------
missing=()
[ -n "${DEV_BROKER:-}" ] || missing+=("DEV_BROKER")
[ -n "${DEV_COMPOSE_PROJECT:-}" ] || missing+=("DEV_COMPOSE_PROJECT")

if [ "${#missing[@]}" -gt 0 ]; then
	{
		printf 'dev-inject: missing required environment variable(s): %s\n' "${missing[*]}"
		echo
		usage
	} >&2
	exit 1
fi

service="${DEV_SERVICE:-dev}"

# --- 注入先コンテナの特定 -----------------------------------------------------
cid="$(docker compose -p "$DEV_COMPOSE_PROJECT" ps -q "$service")"

if [ -z "$cid" ]; then
	echo "dev-inject: no running container for service '${service}' in compose project '${DEV_COMPOSE_PROJECT}'. The dev container is not up — start it (the IDE / devcontainer extension does this) and run dev-inject once after each start" >&2
	exit 1
fi

if [ "$(printf '%s\n' "$cid" | wc -l)" -gt 1 ]; then
	echo "dev-inject: multiple containers match service '${service}' in compose project '${DEV_COMPOSE_PROJECT}' — cannot decide which one to inject into. Narrow it down (stop the extras, or point DEV_SERVICE / DEV_COMPOSE_PROJECT at a single container)" >&2
	exit 1
fi

# --- 注入 ---------------------------------------------------------------------
# secret は broker の stdout → パイプ → `docker exec -i` の stdin → コンテナ内の
# 取込スクリプトという経路だけを流れる。echo せず、シェル変数にも代入しない（変数に
# 持たせると、その変数がデバッグ出力やエラーメッセージへ漏れる経路が増える）。
#
# broker と docker のどちらが失敗したのかを区別するため、パイプラインを `if` の
# 条件として実行する。`if` の条件式は `set -e` の対象外なので、パイプが失敗しても
# スクリプトはまだ終了せず、両者の終了コードを個別に検査できる。
if "$DEV_BROKER" | docker exec -i "$cid" /usr/local/bin/secrets-ingest.sh; then
	broker_rc=0
	docker_rc=0
else
	# PIPESTATUS は直前のパイプラインの各要素の終了コードを持つ配列（0 が broker、
	# 1 が docker exec）。`set -o pipefail` はパイプ全体を「最後に失敗した要素のもの」
	# にまとめてしまい、どちらが落ちたかはそれだけでは分からない。
	#
	# 配列全体を 1 回の代入でコピーすること。PIPESTATUS は単純コマンドを 1 個実行する
	# たび（bare な代入文も含む）にその結果（長さ 1 の配列）で上書きされるので、
	# `broker_rc="${PIPESTATUS[0]}"` と `docker_rc="${PIPESTATUS[1]}"` を 2 文に
	# 分けると、2 文目は存在しない要素を読む（`set -u` 下では unbound variable で
	# 落ちる）。
	pipe_status=("${PIPESTATUS[@]}")
	broker_rc="${pipe_status[0]}"
	docker_rc="${pipe_status[1]}"
fi

# --- 原因の切り分け（SIGPIPE を考慮する） -------------------------------------
if [ "$broker_rc" -eq 141 ] && [ "$docker_rc" -ne 0 ]; then
	echo "dev-inject: docker exec failed (exit ${docker_rc}); broker received SIGPIPE (exit 141) because docker closed stdin first — docker is the root cause, not the broker" >&2
	exit "$docker_rc"
fi

if [ "$broker_rc" -ne 0 ] && [ "$docker_rc" -ne 0 ]; then
	echo "dev-inject: both broker (exit ${broker_rc}) and docker exec (exit ${docker_rc}) failed" >&2
	exit "$broker_rc"
fi

if [ "$broker_rc" -ne 0 ]; then
	echo "dev-inject: broker failed (exit ${broker_rc}); the container did not receive valid secrets" >&2
	exit "$broker_rc"
fi

if [ "$docker_rc" -ne 0 ]; then
	echo "dev-inject: docker exec failed (exit ${docker_rc})" >&2
	exit "$docker_rc"
fi

exit 0
