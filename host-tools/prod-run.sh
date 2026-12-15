#!/usr/bin/env bash
#
# 置き場所の理由は host-tools/README.md「これは何か」。compose ファイルのパスも
# このファイル自身の場所からのリポジトリ相対推測をせず、PROD_COMPOSE_FILE で毎回
# 明示的に受け取る。
#
# デバッグ用の -x / --verbose フラグは意図的に用意していない。broker の出力
# （secret そのもの）が通るのはこのスクリプト内の一箇所（下記パイプ）だけで、
# `set -x` を有効にする経路を残すと、その区間だけ無効化する実装ミスひとつで
# secret がトレース出力に落ちる。そもそも仕込まない方を選ぶ。

set -euo pipefail

# Git Bash(MSYS2) は先頭が `/` の引数（`"$@"` に渡すタスクの引数がコンテナ内の
# 絶対パスであるとき）を Windows パスへ変換するので、コンテナ内で解決できない
# パスに化ける。独立したプロセスなので、この export は呼び出し元のシェルへは
# 漏れない。broker が受け取る項目名は環境変数（BROKER_BW_ITEM 等）で渡るため、
# この変換の対象外。
# `-f "$PROD_COMPOSE_FILE"`（ホスト側のパス）の変換もこの export で止まる
# が、その当否は実測待ちの別論点として扱い、ここでは形を変えない。
export MSYS_NO_PATHCONV=1

# --- pipefail が必須な理由 ---------------------------------------------------
# 無いと、broker が認可失敗で非ゼロ終了しても、bash 既定の $?（パイプ最後のコマンド
# のものだけを見る）は docker が 0 を返せばパイプ全体を成功とみなす。secret が
# 一切注入されないまま `docker compose run` 経由で prod コマンドが走ってしまう。

usage() {
	cat <<'EOF'
Usage: prod-run.sh <command> [args...]

Required environment:
  PROD_COMPOSE_FILE  compose.prod.yaml へのパス
  PROD_BROKER        dotenv 形式を stdout に出す broker コマンド。
                     引数は取れない（単一の実行ファイルとして呼ばれる）。
                     引数が要る broker はラッパースクリプトに包むこと。
  GIT_REPO           clone 元 URL
  GIT_REF            実行対象の ref。完全な 40 桁 commit sha を要求する
                     （既定で拒否。下記 PROD_ALLOW_MUTABLE_REF 参照）

Optional environment:
  PROD_ALLOW_MUTABLE_REF
                     1 を指定すると、GIT_REF が完全な commit sha でなくて
                     も警告付きで実行を続ける（タグの署名検証は未実装な
                     ので、署名タグであっても保証は得られない。危険を
                     理解した上でのみ使うこと）

Example:
  PROD_COMPOSE_FILE=~/.config/acme/compose.prod.yaml \
  PROD_BROKER="$HOME/.local/bin/acme-broker" \
  GIT_REPO=https://github.com/acme/app.git \
  GIT_REF=1234567890abcdef1234567890abcdef12345678 \
  prod-run.sh dotenvx run --strict --no-armor -f .env.prod -- pnpm deploy

package.json の scripts の中で dotenvx を呼ぶときは `_dotenvx` と書くこと。
`pnpm run` は node_modules/.bin を PATH の先頭に積むため、プロジェクトが
ローカルに dotenvx を持っていると script 内の素の dotenvx がイメージの
shim に勝ち、鍵が注入されない。上の例のように pnpm の外側に置くなら素の
dotenvx でよい。

--strict と --no-armor は必須:
  --strict    dotenvx は復号に失敗しても非ゼロ終了せず、暗号文をその
              まま値として注入して rc=0 を返す（実測: FOO=encrypted:...
              のままアプリが起動し、deploy は成功と報告される）。
              --strict を付けると鍵が無い状態で確実に rc=1 になる。
  --no-armor  dotenvx 2.x は既定で Dotenvx Armor（ホスト型サービス）を
              有効にしており、ネットワークへ出る経路になりうる。prod は
              決定性に価値がある層なので切る。
EOF
}

if [ "$#" -eq 0 ]; then
	usage >&2
	exit 1
fi

# --- 必須環境変数の検査（起動前に・欠けている変数名を名指しして） -----------
missing=()
[ -n "${PROD_COMPOSE_FILE:-}" ] || missing+=("PROD_COMPOSE_FILE")
[ -n "${PROD_BROKER:-}" ] || missing+=("PROD_BROKER")
[ -n "${GIT_REPO:-}" ] || missing+=("GIT_REPO")
[ -n "${GIT_REF:-}" ] || missing+=("GIT_REF")

if [ "${#missing[@]}" -gt 0 ]; then
	{
		printf 'prod-run: missing required environment variable(s): %s\n' "${missing[*]}"
		echo
		usage
	} >&2
	exit 1
fi

# --- GIT_REF: 完全な commit sha を既定で強制する ------------------------------
# 理由は host-tools/README.md「prod でコマンドを実行する」と、compose.prod.yaml の
# GIT_REF のコメント。
#
# ここでの検査は早期フィードバックのためで、権威は prod-entrypoint.sh 側にある。
if ! [[ "$GIT_REF" =~ ^[0-9a-fA-F]{40}$ ]]; then
	if [ "${PROD_ALLOW_MUTABLE_REF:-}" = 1 ]; then
		echo "prod-run: WARNING: GIT_REF '$GIT_REF' is not a 40-character commit sha. A branch or lightweight tag can be repointed after the fact, so what you reviewed before deploying is no longer guaranteed to be what runs. PROD_ALLOW_MUTABLE_REF=1 is set, continuing anyway." >&2
	else
		echo "prod-run: GIT_REF '$GIT_REF' is not a 40-character commit sha. Pass the full sha so that the commit you reviewed is the commit that runs. Set PROD_ALLOW_MUTABLE_REF=1 to continue anyway (not recommended; tag signature verification is not implemented, so even a signed tag buys you nothing here)." >&2
		exit 1
	fi
fi

# --- 取得（broker を呼ぶ前に済ませる） ------------------------------------------
# compose の pull 進捗の描画が broker の認可プロンプトの行を上書きするため
# （Docker Compose v5.3.1 で観測）、broker を呼ぶより前にここで取得する。
docker compose -f "$PROD_COMPOSE_FILE" pull prod || true

# --- 起動 ---------------------------------------------------------------------
# secret は broker の stdout → パイプ → `docker compose run` の stdin →
# entrypoint という経路だけを流れる。echo せず、シェル変数にも代入しない（変数に
# 持たせると、その変数がデバッグ出力やエラーメッセージへ漏れる経路が増える）。
#
# broker と docker のどちらが失敗したのかを区別するため、パイプラインを `if` の
# 条件として実行する。`if` の条件式は `set -e` の対象外なので、パイプが失敗しても
# スクリプトはまだ終了せず、両者の終了コードを個別に検査できる。
if "$PROD_BROKER" | docker compose -f "$PROD_COMPOSE_FILE" run -T --rm prod "$@"; then
	broker_rc=0
	docker_rc=0
else
	# PIPESTATUS は直前のパイプラインの各要素の終了コードを持つ配列（0 が broker、
	# 1 が docker compose run）。`set -o pipefail` はパイプ全体を「最後に失敗した
	# 要素のもの」にまとめてしまい、どちらが落ちたかはそれだけでは分からない。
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
	echo "prod-run: docker compose run failed (exit ${docker_rc}); broker received SIGPIPE (exit 141) because docker closed stdin first — docker is the root cause, not the broker" >&2
	exit "$docker_rc"
fi

if [ "$broker_rc" -ne 0 ] && [ "$docker_rc" -ne 0 ]; then
	echo "prod-run: both broker (exit ${broker_rc}) and docker compose run (exit ${docker_rc}) failed" >&2
	exit "$broker_rc"
fi

if [ "$broker_rc" -ne 0 ]; then
	echo "prod-run: broker failed (exit ${broker_rc}); docker compose run did not receive valid secrets" >&2
	exit "$broker_rc"
fi

if [ "$docker_rc" -ne 0 ]; then
	echo "prod-run: docker compose run failed (exit ${docker_rc})" >&2
	exit "$docker_rc"
fi

exit 0
