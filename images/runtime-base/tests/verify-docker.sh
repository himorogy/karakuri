#!/usr/bin/env bash
# =============================================================================
# verify-docker.sh — docker が要る検証項目の実行ハーネス
#
# docker / docker compose の実挙動に依存する項目を走らせる。dev container は
# docker socket を持たないので、docker のあるホストで実行する (CI の
# ubuntu-latest でも手元の macOS ホストでも同じスクリプトが走る。jq 以外に
# macOS に既定で入っていないツールには依存しない)。
#
# 測定 (MEASURE) と表明 (ASSERT) を分ける:
#
#   - MEASURE: 決着済みの設計判断と README の主張の、実測の根拠を残す記録。
#     観測した事実をそのまま出力し、pass/fail 判定はしない。ケースが失敗
#     (docker が非ゼロ終了する等) してもそれ自体が観測結果なので、スクリプト
#     全体は止めない。条件が確定した観測は ASSERT へ上げる (A36 の前例)。
#   - ASSERT: 確定している性質。落ちたらスクリプトは最後に非ゼロ終了する
#     (CI のジョブを赤くする)。個々の失敗で他の ASSERT / MEASURE は止めない。
#
# 判定はすべて measure() / assert() ヘルパーに閉じ込め、対象コマンドは
# `if value="$(cmd)"; then …` の形 (if の条件式は set -e の対象外) で呼ぶ。
# トップレベルの set -e が対象にするのはセットアップ (bare repo 作成、compose
# ファイル生成) だけで、そこが失敗するのは環境が壊れているということ。
#
# 使い方:
#   RUNTIME_BASE_IMAGE=runtime-base:verify bash verify-docker.sh
#   bash verify-docker.sh runtime-base:verify
#
# pnpm test からは呼ばない (docker 前提のため)。ルート package.json の
# verify:docker スクリプトから直接叩く。
# =============================================================================
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: verify-docker.sh [image]

イメージ参照は第 1 引数か環境変数 RUNTIME_BASE_IMAGE で与える。

  bash verify-docker.sh runtime-base:verify
  RUNTIME_BASE_IMAGE=runtime-base:verify bash verify-docker.sh

docker と docker compose v2 (docker compose、ハイフン無し) が必要。
EOF
}

IMG="${1:-${RUNTIME_BASE_IMAGE:-}}"
if [ -z "$IMG" ]; then
	usage >&2
	exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
	echo "verify-docker: docker が見つからない。このスクリプトは docker のあるホストで実行すること。" >&2
	exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
	echo "verify-docker: docker compose (v2) が見つからない。" >&2
	exit 1
fi

# --- 記録用グローバル状態 ------------------------------------------------------
MEAS_LOG=()
ASSERT_LOG=()
ASSERT_PASS=0
ASSERT_FAIL=0

# measure <id> <label> <fn> [args...]
#
# <fn> の標準出力 (2>&1 で標準エラーも合流) を観測事実として記録する。<fn> が
# 非ゼロ終了してもそれ自体が観測結果でありうる (例: uid= 形が受け付けられな
# かった場合の docker のエラー出力こそが知りたい値) ので、pass/fail は判定しない。
# `if value="$("$@" 2>&1)"` は if の条件式なので set -e が発火せず、失敗時にも
# value には出力が残る。
measure() {
	local id="$1" label="$2"
	shift 2
	local value line
	if value="$("$@" 2>&1)"; then :; fi
	line="$(printf '%-3s %-70s : %s' "$id" "$label" "$value")"
	MEAS_LOG+=("$line")
	printf '%s\n' "$line"
}

# assert <id> <desc> <fn> [args...]
#
# <fn> が exit 0 なら ok、非ゼロなら FAIL として記録する。measure と同じ形で
# set -e から保護し、最終的な非ゼロ終了は summary の末尾でまとめて行う。
assert() {
	local id="$1" desc="$2"
	shift 2
	local out rc line
	rc=0
	out="$("$@" 2>&1)" || rc=$?
	if [ "$rc" -eq 0 ]; then
		line="$(printf 'ok   %s %s' "$id" "$desc")"
		ASSERT_PASS=$((ASSERT_PASS + 1))
	else
		line="$(printf 'FAIL %s %s (rc=%s) %s' "$id" "$desc" "$rc" "$out")"
		ASSERT_FAIL=$((ASSERT_FAIL + 1))
	fi
	ASSERT_LOG+=("$line")
	printf '%s\n' "$line"
}

# --- ハーネス前提の健全性ゲート ---------------------------------------------------
#
# 個々のケースの失敗が「ハーネスの都合」(bare repo のマウント不備など) なのか
# 「測定対象の性質」(docker/dotenvx/git 自体の挙動) なのかを出力から区別できる
# ようにする。$SCRATCH がコンテナへ bind mount されていないと bare repo への
# fetch が全滅し、同じ git エラーが 10 箇所以上に並んで読み取りに手間取った。
#
# HARNESS_GIT_OK は「bare repo がコンテナ内から fetch/checkout できる」前提が
# 生きているかのフラグ。preflight で一度だけ実測して確定させ、0 なら
# measure_git / assert_git を使う bare repo 依存のケースを SKIPPED として記録する。
# fetch より前に終わるケースと、compose config だけを見るケースは対象にしない。
HARNESS_GIT_OK=1

# measure_git <id> <label> <fn> [args...] — 前提が壊れていれば SKIPPED を記録する measure() のラッパー。
measure_git() {
	if [ "$HARNESS_GIT_OK" -eq 0 ]; then
		local id="$1" label="$2" line
		line="$(printf '%-3s %-70s : %s' "$id" "$label" "SKIPPED (harness setup failed: bare repo unreachable from container)")"
		MEAS_LOG+=("$line")
		printf '%s\n' "$line"
		return 0
	fi
	measure "$@"
}

# assert_git <id> <desc> <fn> [args...] — 前提が壊れていれば SKIP を記録する
# assert() のラッパー。SKIP は ASSERT_PASS にも ASSERT_FAIL にも数えない
# (ハーネス側の不備を測定対象の合否として扱わないため)。
assert_git() {
	if [ "$HARNESS_GIT_OK" -eq 0 ]; then
		local id="$1" desc="$2" line
		line="$(printf 'SKIP %s %s (harness setup failed: bare repo unreachable from container)' "$id" "$desc")"
		ASSERT_LOG+=("$line")
		printf '%s\n' "$line"
		return 0
	fi
	assert "$@"
}

# --- 後片付け -------------------------------------------------------------------
# named volume / container は各テスト関数の中で --rm や docker volume rm で自己
# 完結的に片付ける (measure / assert はサブシェル実行なので、グローバルな配列へ
# 登録する方式は使えない)。ここの trap は SCRATCH の削除だけを担う。
SCRATCH="$(mktemp -d)"
cleanup() {
	rm -rf "$SCRATCH" 2>/dev/null || true
}
trap cleanup EXIT

# コンテナへ bind mount する compose ファイル側の ${SCRATCH_DIR} 補間用。docker
# compose はファイルをパースする時点で、起動したシェルの環境から ${...} を展開する。
# ここで export しておけば、単一の SCRATCH パスをホスト側とコンテナ側で共通に使え
# (GIT_REPO の file:// URL をそのまま使い回せる)。
export SCRATCH_DIR="$SCRATCH"

REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SCRIPTS_DIR="$SCRATCH/scripts"
mkdir -p "$SCRIPTS_DIR"

echo "=== setup ==="
echo "image: $IMG"
echo "repo root: $REPO_ROOT"
echo "scratch: $SCRATCH"

# --- テスト用 bare repo ---------------------------------------------------------
# GIT_REPO に file:// URL を渡すと、ネットワークにもトークンにも依存せず
# fetch/checkout の経路をコンテナ内から実際に走らせられる (entrypoint.test.sh と同じ
# 考え方)。2 コミット用意するのは、ref 汚染の測定が「別コミットへのローカルタグ」を
# 必要とするため。
TEST_BARE_DIR="$SCRATCH/test-bare.git"
TEST_WORK_DIR="$SCRATCH/test-work"
git init -q --bare "$TEST_BARE_DIR"
git init -q "$TEST_WORK_DIR"
git -C "$TEST_WORK_DIR" config user.email "verify@example.com"
git -C "$TEST_WORK_DIR" config user.name "verify"
printf 'hello\n' >"$TEST_WORK_DIR/file.txt"
git -C "$TEST_WORK_DIR" add file.txt
git -C "$TEST_WORK_DIR" commit -q -m commit1
git -C "$TEST_WORK_DIR" remote add origin "$TEST_BARE_DIR"
git -C "$TEST_WORK_DIR" push -q origin HEAD:refs/heads/main
TEST_COMMIT="$(git -C "$TEST_WORK_DIR" rev-parse HEAD)"
printf 'world\n' >"$TEST_WORK_DIR/file.txt"
git -C "$TEST_WORK_DIR" commit -q -am commit2
git -C "$TEST_WORK_DIR" push -q origin HEAD:refs/heads/main
TEST_COMMIT2="$(git -C "$TEST_WORK_DIR" rev-parse HEAD)"

# --- このリポジトリ自身の bare mirror (pnpm install --frozen-lockfile 用) -------
# pnpm-lock.yaml を持つ実在のリポジトリで frozen-lockfile install が read_only +
# tmpfs 下で完走するかを見るため、材料にはこのリポジトリ自身を使う。
SELF_BARE_DIR="$SCRATCH/self-bare.git"
git clone -q --bare --no-hardlinks "$REPO_ROOT" "$SELF_BARE_DIR"
SELF_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"

# GitHub Actions の actions/checkout は detached HEAD で checkout するので、そこから
# 作った bare clone は refs/heads/* を持たない。prod-entrypoint.sh の
# `git fetch --tags --prune origin` は既定 refspec (+refs/heads/*:refs/remotes/origin/*)
# なので、ブランチ ref が無いと何も fetch されず、コンテナ内に SELF_COMMIT が存在
# しないまま `checkout --detach` が `fatal: reference is not a tree` で落ちる。
# SELF_COMMIT を指すブランチ ref を明示的に作って fetch 対象にする。test bare repo
# (TEST_BARE_DIR) は push 時に refs/heads/main を作っているので影響を受けない。
# `git branch -f` でなく update-ref なのは、HEAD やカレントブランチに依存しない
# 単なる ref の作成/更新にするため。
git --git-dir="$SELF_BARE_DIR" update-ref refs/heads/main "$SELF_COMMIT"

echo "test bare repo: $TEST_BARE_DIR (commit1=$TEST_COMMIT commit2=$TEST_COMMIT2)"
echo "self bare repo: $SELF_BARE_DIR (commit=$SELF_COMMIT)"

# bare repo にブランチ ref が無いと fetch が全滅するので、診断用に refs を出しておく。
echo "test bare repo refs (git --git-dir=$TEST_BARE_DIR show-ref):"
git --git-dir="$TEST_BARE_DIR" show-ref || echo "(show-ref: refs が無い)"
echo "self bare repo refs (git --git-dir=$SELF_BARE_DIR show-ref):"
git --git-dir="$SELF_BARE_DIR" show-ref || echo "(show-ref: refs が無い)"

# --- コンテナ (uid 1000) から $SCRATCH 配下を読めるようにする -------------------
# $SCRATCH はランナーのユーザー (ubuntu-latest では通常 uid 1001) の所有で作られる
# 一方、コンテナは uid 1000 で走る。素の bind mount (:ro) だけでは、コンテナから
# 見えてもそのユーザーには読めない状態になりうるので、world 読み取り + 実行
# (traverse) 権限を明示的に付与する。
#
# 加えて、file:// fetch は git-upload-pack をコンテナ内で起動するが、git 2.35+ の
# safe.directory (CVE-2022-24765 対策) は、実行ユーザーとリポジトリ所有者の uid が
# 一致しない bare repo を "detected dubious ownership" として拒否する。
#
# GIT_CONFIG_COUNT / GIT_CONFIG_KEY_0 / GIT_CONFIG_VALUE_0 で safe.directory を
# 渡しても**効かない**。git は safe.directory を protected configuration
# (system / global) からしか読まず、-c や GIT_CONFIG_* はコマンドライン相当の
# スコープとして意図的に無視される (信頼できないリポジトリ自身がこの検査を無効化
# できてしまうため)。効くのは「global スコープの config ファイルの場所」を差し
# 替える GIT_CONFIG_GLOBAL で、読み取り専用でマウント済みの $SCRATCH 上に置き、各
# コンテナへ環境変数で渡す。
#
# この dubious ownership はハーネス固有の事情で、実運用の GIT_REPO は https URL
# なのでローカルの所有者検査は関与しない。
chmod -R a+rX "$SCRATCH"

SAFE_GITCONFIG="$SCRATCH/gitconfig-safe"
cat >"$SAFE_GITCONFIG" <<'EOF'
[safe]
	directory = *
EOF
chmod a+r "$SAFE_GITCONFIG"
export SAFE_GITCONFIG

# --- compose ファイル生成 --------------------------------------------------------
# host-tools/compose.prod.yaml は変更せず、検証用の一時コピーを mktemp 配下に生成
# する。プレースホルダ __IMAGE__ を sed で実イメージ参照へ差し替える方式は、
# entrypoint.test.sh / shim.test.sh の「テストごとに一意な tmpdir へ sed で書き換え
# たコピーを使う」スタイルを踏襲している。
#
# quoted heredoc (<<'EOS') を使うのは、compose ファイルに docker compose 自身に
# 展開させたい ${GIT_REPO:?GIT_REPO is required} のような ${...} が含まれるため。
# unquoted だとこのスクリプトのシェルがその場で展開し、GIT_REPO 未設定なら `:?` で
# このスクリプト自体が落ちる。

# --- A: 出荷 host-tools/compose.prod.yaml の構造検証 (docker が要る、jq を使う) --
#
# 下の compose-current.yaml 等は全て自前生成物なので、実際に配布する
# host-tools/compose.prod.yaml との間にずれ (tmpfs のオプション、read_only、user、
# ulimits、logging 等) が入り込んでも検出できない。出荷物そのものを見る。
#
# YAML のパースは js-yaml ではなく `docker compose -f <file> config --format json`
# + jq で行う。CI (runtime-base-verify.yml) は docker イメージのビルドと検証だけを
# 目的に `pnpm install` を行わず、node_modules が存在しないため、js-yaml が見つから
# なくて恒常的に FAIL した。加えて `docker compose config` は compose が実際に
# どう解釈するかを返すので、ファイルを消費する当のパーサで検証できる。
#
# `config` は `${GIT_REPO:?…}` / `${GIT_REF:?…}` を実際に補間するため、実行の
# たびにダミー値を渡す (下の compose_prod_config())。ダミー値は明らかにダミーと
# 分かる文字列にして、出力に紛れ込んでも実在のリポジトリと誤認しないようにする。
#
# A19〜A34 は docker さえあれば動き、bare repo は要らない。preflight の成否には
# 依存させず、常に assert() を使い assert_git() は使わない。
if ! command -v jq >/dev/null 2>&1; then
	echo "verify-docker: jq が見つからない。A19〜A34 (出荷 compose.prod.yaml の構造 ASSERT) は jq が前提。" >&2
	exit 1
fi

COMPOSE_PROD_YAML="$REPO_ROOT/host-tools/compose.prod.yaml"

# compose_prod_config — 出荷ファイルを `docker compose config --format json` で解決
# した JSON を返す。GIT_REPO/GIT_REF のダミー値は `:?` の補間さえ通ればよい
# (config はパースと変数展開だけで、コンテナは起動しない)。
compose_prod_config() {
	GIT_REPO="verify-dummy-git-repo-do-not-use" GIT_REF="verify-dummy-git-ref-do-not-use" \
		docker compose -f "$COMPOSE_PROD_YAML" config --format json
}

# tmpfs_entries_or_fail — services.prod.tmpfs を取り出し、想定した形 (短縮記法
# "<path>:<opts>" の文字列の配列) であることを確認して compact 1 行の JSON 配列を
# 返す。config が object 形へ正規化した場合に、uid=/gid=/exec が現れる場所を推測で
# パースして「たまたま一致」にするより、想定と違う形が来た時点で明確なメッセージで
# 失敗させる方が安全。
tmpfs_entries_or_fail() {
	local json entries
	json="$(compose_prod_config)" || return 1
	entries="$(printf '%s' "$json" | jq -c '.services.prod.tmpfs // []')"
	if ! printf '%s' "$entries" | jq -e '[.[] | type] | all(. == "string")' >/dev/null 2>&1; then
		echo "services.prod.tmpfs が想定した文字列配列 (短縮記法) でない (docker compose config が object 形へ正規化した可能性。要確認・要更新): $entries" >&2
		return 1
	fi
	printf '%s\n' "$entries"
}

# --- B: 出荷 host-tools/compose.prod.yaml からの最小派生 (docker が要る) --------
#
# A が構造の表明 (静的パース) であるのに対し、B は実際にコンテナを起動して
# entrypoint が完走することを見る。出荷ファイルそのものを cp して sed で書き換える
# 「派生」で、加えてよい変更は次の 3 点だけ:
#   1. image: を実イメージ参照 ($IMG) へ差し替える (プレースホルダ digest は
#      実在しないため pull できない)。
#   2. bare repo (file:// URL) を読むための bind mount を volumes: として追加する。
#   3. GIT_CONFIG_GLOBAL を environment: に追加する (safe.directory 対策)。
# sed 置換のたびに効いたかを grep で検証してから先へ進む。効かないまま素通りすると、
# B が出荷ファイルを検証しているつもりで、変化していないファイルを検証してしまう。
COMPOSE_SHIPPED="$SCRATCH/compose-shipped.yaml"
cp "$COMPOSE_PROD_YAML" "$COMPOSE_SHIPPED"

# sed_inplace <script> <file> — BSD sed の -i は拡張子を必須引数にとり GNU sed と
# 書き方が合わない。一時ファイルへ出力して置き換える形ならどちらでも同じ結果になる。
sed_inplace() {
	sed "$1" "$2" >"$2.sedtmp" && mv "$2.sedtmp" "$2"
}

# 変更 1/3: image:。$IMG は展開させたいので二重引用符の sed スクリプトを使う。
sed_inplace "s#^\(    image:\).*#\1 $IMG#" "$COMPOSE_SHIPPED"
if grep -q 'REPLACE_WITH_ACTUAL_DIGEST' "$COMPOSE_SHIPPED"; then
	echo "verify-docker: compose-shipped.yaml の image: 置換が効いていない (プレースホルダが残っている)。B の派生セットアップが壊れている。" >&2
	exit 1
fi
if ! grep -qF "    image: $IMG" "$COMPOSE_SHIPPED"; then
	echo "verify-docker: compose-shipped.yaml の image: が期待どおりに書き換わっていない。B の派生セットアップが壊れている。" >&2
	exit 1
fi

# 変更 2/3: GIT_CONFIG_GLOBAL を environment: に追加。
# `GIT_REF: ...` の行は出荷ファイルに一箇所 (services.prod.environment 直下) しか
# 無いので、その直後に 1 行差し込む。${SAFE_GITCONFIG} はこのスクリプトのシェルでは
# なく docker compose に展開させるので単引用符で囲む (SC2016)。sed の s/// 置換で
# 改行を挿入するには、改行の直前にバックスラッシュを置く古典的な書き方が要る
# (GNU/BSD どちらの sed でも動く)。
# shellcheck disable=SC2016
sed_inplace 's/^\(      GIT_REF: .*\)$/\1\
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}/' "$COMPOSE_SHIPPED"
# shellcheck disable=SC2016
if ! grep -qF '      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}' "$COMPOSE_SHIPPED"; then
	echo "verify-docker: compose-shipped.yaml への GIT_CONFIG_GLOBAL 追加が効いていない。B の派生セットアップが壊れている。" >&2
	exit 1
fi

# 変更 3/3: bare repo 用の bind mount を volumes: として追加。`    read_only: true`
# の直前 (services.prod 直下の 4-space インデント) に差し込む。${SCRATCH_DIR} も
# docker compose に展開させる (SC2016)。
# shellcheck disable=SC2016
sed_inplace 's/^\(    read_only: true\)$/    volumes:\
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro\
\1/' "$COMPOSE_SHIPPED"
# shellcheck disable=SC2016
if ! grep -qF '      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro' "$COMPOSE_SHIPPED"; then
	echo "verify-docker: compose-shipped.yaml への bind mount 追加が効いていない。B の派生セットアップが壊れている。" >&2
	exit 1
fi

echo
echo "=== B: 出荷 compose.prod.yaml からの派生 diff (許される変更は image: / bind mount 追加 / GIT_CONFIG_GLOBAL 追加の 3 点のみ) ==="
diff -u "$COMPOSE_PROD_YAML" "$COMPOSE_SHIPPED" || true

# compose-current.yaml: host-tools/compose.prod.yaml と同一の tmpfs 記法
# (uid=1000,gid=1000,mode=...) + /src は named volume (volume 再利用で起きる問題の
# 再現用)。以降の compose ファイルも、bare repo を見るため $SCRATCH をホスト側パス
# =コンテナ内パスで読み取り専用 bind mount し (read_only: true は追加の bind mount を
# 妨げない)、GIT_CONFIG_GLOBAL で safe.directory を全許可にした config を読ませる
# (GIT_CONFIG_* 形式では効かない理由は $SCRATCH の chmod 直前のコメント)。
cat >"$SCRATCH/compose-current.yaml" <<'EOS'
volumes:
  prod-src:

services:
  prod:
    image: __IMAGE__
    entrypoint: ["/usr/local/bin/prod-entrypoint.sh"]
    working_dir: /src
    environment:
      GIT_REPO: ${GIT_REPO:?GIT_REPO is required}
      GIT_REF:  ${GIT_REF:?GIT_REF is required}
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}
    volumes:
      - prod-src:/src
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro
    read_only: true
    user: "1000:1000"
    tmpfs:
      - /run:uid=1000,gid=1000,mode=0755
      - /tmp:uid=1000,gid=1000,mode=1777
      - /out:uid=1000,gid=1000,mode=0755
      - /home/node:uid=1000,gid=1000,mode=0755
    ulimits:
      core: 0
    logging:
      driver: "none"
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-current.yaml"

# compose-flat.yaml: 「素の短縮形」(`tmpfs: ["/run", "/tmp", "/out", "/home/node"]`)。
# tmpfs の記法は素の形のまま残す (測りたいのはこの形の挙動)。
cat >"$SCRATCH/compose-flat.yaml" <<'EOS'
volumes:
  prod-src:

services:
  prod:
    image: __IMAGE__
    entrypoint: ["/usr/local/bin/prod-entrypoint.sh"]
    working_dir: /src
    environment:
      GIT_REPO: ${GIT_REPO:?GIT_REPO is required}
      GIT_REF:  ${GIT_REF:?GIT_REF is required}
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}
    volumes:
      - prod-src:/src
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro
    read_only: true
    user: "1000:1000"
    tmpfs:
      - /run
      - /tmp
      - /out
      - /home/node
    ulimits:
      core: 0
    logging:
      driver: "none"
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-flat.yaml"

# compose-src-tmpfs.yaml: M9-a/M9-b 専用。/src の tmpfs に `exec` を明示しない
# 「現状形」で、M9-e (exec 付き) との比較対象という意味そのものが測定内容なので、
# ここに exec を足してはならない。
#
# prod-entrypoint.sh の自己検査は /src が noexec だと secrets 取込の直後で exit 1
# するため、この compose を経由する呼び出しは毎回そこで止まる。M9-a/M9-b には
# それ自体が観測結果 (noexec だと動かない) だが、tmpfs /src の他の性質を見たい
# 節は compose-src-tmpfs-exec.yaml (下記) を使う。
cat >"$SCRATCH/compose-src-tmpfs.yaml" <<'EOS'
services:
  prod:
    image: __IMAGE__
    entrypoint: ["/usr/local/bin/prod-entrypoint.sh"]
    working_dir: /src
    environment:
      GIT_REPO: ${GIT_REPO:?GIT_REPO is required}
      GIT_REF:  ${GIT_REF:?GIT_REF is required}
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}
    volumes:
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro
    read_only: true
    user: "1000:1000"
    tmpfs:
      - /run:uid=1000,gid=1000,mode=0755
      - /tmp:uid=1000,gid=1000,mode=1777
      - /out:uid=1000,gid=1000,mode=0755
      - /home/node:uid=1000,gid=1000,mode=0755
      - /src:uid=1000,gid=1000,mode=0755
    ulimits:
      core: 0
    logging:
      driver: "none"
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-src-tmpfs.yaml"

# compose-src-tmpfs-exec.yaml: compose-src-tmpfs.yaml と全く同じで、/src の tmpfs
# オプションに `exec` を明示している点だけが違う。M9-e が M9-b (案B) を exec 付きで
# 測り直すほか、entrypoint を経由して git checkout / pnpm install / ref 汚染確認まで
# 到達する必要のある節がこちらを使う。exec の有無自体を比較する測定ではないので、
# exec を足しても測定の意味は変わらない。
cat >"$SCRATCH/compose-src-tmpfs-exec.yaml" <<'EOS'
services:
  prod:
    image: __IMAGE__
    entrypoint: ["/usr/local/bin/prod-entrypoint.sh"]
    working_dir: /src
    environment:
      GIT_REPO: ${GIT_REPO:?GIT_REPO is required}
      GIT_REF:  ${GIT_REF:?GIT_REF is required}
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}
    volumes:
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro
    read_only: true
    user: "1000:1000"
    tmpfs:
      - /run:uid=1000,gid=1000,mode=0755
      - /tmp:uid=1000,gid=1000,mode=1777
      - /out:uid=1000,gid=1000,mode=0755
      - /home/node:uid=1000,gid=1000,mode=0755
      - /src:exec,uid=1000,gid=1000,mode=0755
    ulimits:
      core: 0
    logging:
      driver: "none"
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-src-tmpfs-exec.yaml"

# compose-anon.yaml: M7 (匿名 volume の削除) 用の最小構成。匿名 volume がひとつ増える
# 設定だけがあればよく、entrypoint を上書きして prod-entrypoint.sh を経由させない。
cat >"$SCRATCH/compose-anon.yaml" <<'EOS'
services:
  prod:
    image: __IMAGE__
    entrypoint: ["true"]
    volumes:
      - /anon-data
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-anon.yaml"

# compose-run-volume.yaml: A36 用。secret の置き場 (/run) だけを tmpfs から外して
# ホスト側ディレクトリの bind mount に差し替えた構成。/src は tmpfs (exec 付き) の
# ままにする — entrypoint の自己検査は /src を先に見るので、/src も named volume に
# すると /run 側の検査に到達しない。
#
# named volume ではなく bind mount にするのは、named volume が root 所有で初期化
# されて uid 1000 の `mkdir -p /run/secrets` が先に失敗するため。uid 1000 が書ける
# ディレクトリを差せば、「secrets を書けるが tmpfs ではない」という検査が想定する
# 状況に近づけられる。
mkdir -p "$SCRATCH/run-bind"
chmod 0777 "$SCRATCH/run-bind"
cat >"$SCRATCH/compose-run-volume.yaml" <<'EOS'
services:
  prod:
    image: __IMAGE__
    entrypoint: ["/usr/local/bin/prod-entrypoint.sh"]
    working_dir: /src
    environment:
      GIT_REPO: ${GIT_REPO:?GIT_REPO is required}
      GIT_REF:  ${GIT_REF:?GIT_REF is required}
      GIT_CONFIG_GLOBAL: ${SAFE_GITCONFIG}
    volumes:
      - ${SCRATCH_DIR}/run-bind:/run
      - ${SCRATCH_DIR}:${SCRATCH_DIR}:ro
    read_only: true
    user: "1000:1000"
    tmpfs:
      - /tmp:uid=1000,gid=1000,mode=1777
      - /out:uid=1000,gid=1000,mode=0755
      - /home/node:uid=1000,gid=1000,mode=0755
      - /src:exec,uid=1000,gid=1000,mode=0755
    ulimits:
      core: 0
    logging:
      driver: "none"
EOS
sed_inplace "s#__IMAGE__#$IMG#" "$SCRATCH/compose-run-volume.yaml"

# --- tmpfs 自己検査を無効化した entrypoint のコピー (M1 の uid= 形 / M6 用) ----
#
# prod-entrypoint.sh の「/src と secret の置き場が tmpfs であること」の自己検査は、
# named volume を /src に差した構成を止める防壁で、A35 が実際に止まることを確認する。
# 一方 M6 は、その構成で ref 汚染 (N-1) と .git/config の持続 (N-2) が再現する
# ことの実測記録で、防壁が checkout 前に止めると測定が成立しない。M1 の uid= 形
# (/run stat) も、compose-current.yaml 経由で /src が named volume なので同じ理由で
# 止まる。
#
# そこでこの 2 つだけは、自己検査の対象パスをどのマウントとも一致しない番兵パスへ
# 差し替えたコピーを entrypoint として使う (自己検査は「該当行なし」の WARNING を
# 出して続行する)。entrypoint を経由しない形は採らない: N-2 が見たいのは
# entrypoint 自身の fetch/checkout/reset/clean が fsmonitor を起動させるかだから。
#
# コピー元は作業ツリーの bin/ ではなくイメージの中身にして、測るのが常に検証対象の
# イメージ側になるようにする。sed が効かなかった場合は、素通りさせず落とす。
# 素通りすると M6 が「自己検査で止まった rc=1」を N-1 / N-2 の結果として記録する。
ENTRYPOINT_IMAGE_COPY="$SCRIPTS_DIR/prod-entrypoint-image.sh"
ENTRYPOINT_NO_TMPFS_CHECK="$SCRIPTS_DIR/prod-entrypoint-no-tmpfs-check.sh"
if ! docker run --rm --entrypoint cat "$IMG" /usr/local/bin/prod-entrypoint.sh >"$ENTRYPOINT_IMAGE_COPY"; then
	echo "verify-docker: イメージから /usr/local/bin/prod-entrypoint.sh を取り出せなかった。M1 の uid= 形 / M6 の named volume ケースの前提が作れない。" >&2
	exit 1
fi
cp "$ENTRYPOINT_IMAGE_COPY" "$ENTRYPOINT_NO_TMPFS_CHECK"
sed_inplace 's#^\([[:space:]]*\)for mnt_target in .*#\1for mnt_target in /verify-tmpfs-self-check-disabled; do#' \
	"$ENTRYPOINT_NO_TMPFS_CHECK"
if grep -q 'for mnt_target in' "$ENTRYPOINT_IMAGE_COPY" &&
	! grep -q '/verify-tmpfs-self-check-disabled' "$ENTRYPOINT_NO_TMPFS_CHECK"; then
	echo "verify-docker: tmpfs 自己検査の無効化 (sed 置換) が効いていない。このまま進めると M6 が「自己検査で止まった結果」を N-1 / N-2 の測定として記録してしまうため停止する。" >&2
	exit 1
fi
# $SCRATCH への chmod -R a+rX はこのファイルを作る前に済んでいるので、コンテナ (uid 1000) から読める・実行できるよう個別に付け直す。
chmod a+rx "$ENTRYPOINT_NO_TMPFS_CHECK"

echo
echo "=== M1 (uid= 形) / M6 (named volume) 用 entrypoint コピーの diff (tmpfs 自己検査の対象パスだけを番兵へ差し替えている) ==="
diff -u "$ENTRYPOINT_IMAGE_COPY" "$ENTRYPOINT_NO_TMPFS_CHECK" || true

# --- docker run 共通ラッパー (compose.prod.yaml と等価な docker run flags) -----
# compose を経由しない ASSERT の多くは、compose のパーサ挙動ではなく entrypoint /
# shim の挙動を見たいので、docker run に host-tools/compose.prod.yaml と同じ
# オプションを直接渡す。M1 で uid= 形式が機能することが前提で、否定的な結果が出れば
# この関数を経由する ASSERT 群も同じ前提で失敗するが、それ自体が「uid= 形式が
# 壊れている」という情報を運ぶのでそのままにする。
#
# docker_prod_run <GIT_REPO> <GIT_REF> <stdin-payload> <cmd...>
#
# -v "$SCRATCH:$SCRATCH:ro" と GIT_CONFIG_GLOBAL の理由は $SCRATCH の chmod 直前の
# コメント。
docker_prod_run() {
	local repo="$1" ref="$2" stdin_payload="$3"
	shift 3
	# /src:exec: prod-entrypoint.sh は /src が noexec だと自己検査で exit 1 する。
	# exec を明示しないと、entrypoint を経由する呼び出し (この関数、preflight、A5、
	# A10) が secrets 取込の直後で毎回落ち、後続の依存ケースが軒並み SKIPPED になる。
	# /run /tmp /out /home/node は自己検査の対象外なので noexec のままでよい
	# (B2 が「/run に noexec があること」を別途 assert している)。
	printf '%s' "$stdin_payload" | docker run --rm -i \
		--read-only \
		--user 1000:1000 \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		--tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
		--tmpfs /out:uid=1000,gid=1000,mode=0755 \
		--tmpfs /home/node:uid=1000,gid=1000,mode=0755 \
		--tmpfs /src:exec,uid=1000,gid=1000,mode=0755 \
		--ulimit core=0 \
		-v "$SCRATCH:$SCRATCH:ro" \
		-e GIT_REPO="$repo" -e GIT_REF="$ref" \
		-e GIT_CONFIG_GLOBAL="$SAFE_GITCONFIG" \
		--entrypoint /usr/local/bin/prod-entrypoint.sh \
		"$IMG" "$@"
}

# compose_run <compose-file> <project> <GIT_REPO> <GIT_REF> <run 引数...>
#
# GIT_REPO / GIT_REF は `docker compose run -e` ではなく docker compose プロセス自身の
# 環境変数として渡す。`${GIT_REPO:?…}` の展開は compose がファイルをパースする時点で
# 起動したシェルの環境を見て行われ、`run -e` では間に合わない。prod-run.sh が
# `GIT_REPO=… GIT_REF=… bash prod-run.sh …` の形を取るのと同じ理由。
compose_run() {
	local file="$1" proj="$2" repo="$3" ref="$4"
	shift 4
	GIT_REPO="$repo" GIT_REF="$ref" \
		docker compose -f "$file" -p "$proj" run "$@"
}

# compose_down <compose-file> <project> — GIT_REPO / GIT_REF は compose のパース時に必須なので down でも要る (値は使われない)。
compose_down() {
	if ! GIT_REPO=unused GIT_REF=unused \
		docker compose -f "$1" -p "$2" down -v >/dev/null 2>&1; then
		echo "verify-docker: compose down が失敗した (project: $2)。ネットワークや volume が残っている可能性がある。" >&2
	fi
}

# =============================================================================
# harness preflight: bare repo がコンテナから見えるか
#
# セットアップ (bare repo が作れた・コンテナからマウント経由で見える) は測定に
# 入る前に検査し、失敗していたら HARNESS ERROR を出して以降の依存ケースを SKIPPED
# として記録する (同じ git エラーを何度も並べない)。docker_prod_run() は
# uid=1000,gid=1000,mode=0755 形の tmpfs を使うので、この preflight が通れば、
# M1 の flat 形以外の全 fetch 依存ケースの前提は生きている。flat 形自身の mkdir
# 可否は M1 が測る対象そのものなのでここでは判定しない。
# =============================================================================
echo
echo "=== harness preflight ==="
preflight_out=""
if preflight_out="$(docker_prod_run "file://$TEST_BARE_DIR" "$TEST_COMMIT" "FOO=bar" true 2>&1)"; then
	echo "ok: bare repo ($TEST_BARE_DIR) をコンテナ内 (docker_prod_run) から fetch/checkout できた"
else
	HARNESS_GIT_OK=0
	echo "HARNESS ERROR: bare repo ($TEST_BARE_DIR) がコンテナから読めない (docker_prod_run 経由)。以降の bare repo fetch 依存ケース (M1 の compose 経由分 / M2 / M6 と ASSERT A5, A6, A10, A16, B1, B2, B3, B4) は SKIPPED (harness setup failed) として記録し、個別には実行しない。"
	echo "--- preflight の生出力 ---"
	echo "$preflight_out"
fi

# =============================================================================
# M1: tmpfs の所有権
#
# 素の短縮形 `tmpfs: ["/run", …]` の挙動を測る。素の形は root:root・noexec の
# tmpfs を作る (host-tools/compose.prod.yaml のコメントに実測がある) ので、実装は
# `uid=1000,gid=1000,mode=0755` を付けている。
# =============================================================================
echo
echo "=== M1: tmpfs の所有権 ==="

m1_docker_version() { docker version; }
measure M1 "docker version" m1_docker_version

m1_compose_version() { docker compose version; }
measure M1 "docker compose version" m1_compose_version

# --- docker run: 素の短縮形 -----------------------------------------------------
m1_run_raw_stat() {
	docker run --rm --tmpfs /run "$IMG" stat -c '%a %U:%G' /run
}
measure M1 "docker run --tmpfs /run (素の形) の /run stat" m1_run_raw_stat

m1_run_raw_mkdir() {
	local out rc=0
	out="$(docker run --rm --tmpfs /run --user 1000:1000 "$IMG" \
		sh -c 'mkdir -p /run/secrets' 2>&1)" || rc=$?
	if [ "$rc" -eq 0 ]; then echo YES; else echo "NO (rc=$rc: $out)"; fi
}
measure M1 "docker run --tmpfs /run (素の形) で uid1000 が mkdir /run/secrets できたか" m1_run_raw_mkdir

m1_run_raw_mkdir_mode() {
	docker run --rm --tmpfs /run --user 1000:1000 "$IMG" \
		sh -c 'umask 077 && mkdir -p /run/secrets && stat -c %a /run/secrets'
}
measure M1 "↑成功時、umask 077 下で作られた /run/secrets の mode" m1_run_raw_mkdir_mode

# --- docker run: uid=/gid=/mode= 形式がそもそも受け付けられるか -----------------
# docker run --tmpfs の uid= / gid= が受理されるかを観測する (docker/containerd の版によっては拒否されうる)。
m1_run_uid_form() {
	docker run --rm --tmpfs /run:uid=1000,gid=1000,mode=0755 "$IMG" \
		stat -c '%a %U:%G' /run
}
measure M1 "docker run --tmpfs /run:uid=1000,gid=1000,mode=0755 が受理されるか + stat" m1_run_uid_form

# --- docker compose run: 両方の記法 (short syntax parser が同じ挙動か) ---------
m1_compose_flat_stat() {
	local proj="verify-m1-flat-$$"
	compose_run "$SCRATCH/compose-flat.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c 'stat -c "%a %U:%G" /run' <<<"FOO=bar"
	compose_down "$SCRATCH/compose-flat.yaml" "$proj"
}
measure_git M1 "docker compose run (素の短縮形 tmpfs: [/run]) の /run stat" m1_compose_flat_stat

m1_compose_flat_mkdir() {
	local proj="verify-m1-flat-mkdir-$$" rc=0
	compose_run "$SCRATCH/compose-flat.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c 'mkdir -p /run/secrets' <<<"FOO=bar" >/dev/null 2>&1 || rc=$?
	compose_down "$SCRATCH/compose-flat.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then echo YES; else echo "NO (rc=$rc)"; fi
}
measure_git M1 "docker compose run (素の短縮形) で node が mkdir /run/secrets できたか" m1_compose_flat_mkdir

m1_compose_uid_stat() {
	local proj="verify-m1-uid-$$"
	# --entrypoint: compose-current.yaml は /src が named volume なので、素の
	# entrypoint だと自己検査が secrets 取込の直後に exit 1 し、見たい `stat /run` に
	# 届かない。測りたいのは compose が uid=/gid=/mode= 形を受理するかなので、検査
	# 対象パスを番兵へ差し替えたコピーを使う。
	compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod sh -c 'stat -c "%a %U:%G" /run' <<<"FOO=bar"
	compose_down "$SCRATCH/compose-current.yaml" "$proj"
}
measure_git M1 "docker compose run (uid=1000,gid=1000,mode=0755 形) が受理されるか + /run stat" m1_compose_uid_stat

# --- /home/node を素の tmpfs (mode 1777) にした場合の影響 -----------------------
# $HOME が world-writable だと ssh / gh / npm が警告や拒否を出す実装がある。
m1_home_worldwritable() {
	docker run --rm --tmpfs /home/node --user 1000:1000 -e HOME=/home/node "$IMG" \
		sh -c '
			stat -c "%a %U:%G" /home/node
			echo "--- gh --version ---"
			gh --version 2>&1 | head -1
			echo "--- npm config get cache ---"
			npm config get cache 2>&1
		'
}
measure M1 "/home/node を素の tmpfs (mode 1777) にした場合の gh / npm の挙動" m1_home_worldwritable


# =============================================================================
# M2: /src の tmpfs 化
#
# read_only 下での git 操作の完走、pnpm install の完走、store の逃げ先、tmpfs
# 既定サイズ、RAM 使用量を測る。compose-src-tmpfs-exec.yaml (/src も
# uid=1000,gid=1000,mode=0755 の tmpfs、exec 付き) を使う。noexec のままだと
# 自己検査が先に exit 1 して何にも到達しない。exec の有無の比較は M9-d/M9-e の役目。
# M1 で uid= 形式が拒否された場合、この節の結果はその制約の上で読むこと。
# =============================================================================
echo
echo "=== M2: /src の tmpfs 化 ==="

m2_git_ops() {
	local proj="verify-m2-git-$$" rc=0 out
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c 'test -f pnpm-lock.yaml && git rev-parse HEAD' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then
		echo "OK (git init+fetch+checkout+clean 完走。HEAD=$out)"
	else
		echo "FAILED (rc=$rc): $out"
	fi
}
measure_git M2 "read_only + tmpfs /src で git init/fetch/checkout/clean が完走するか" m2_git_ops

# pnpm install --frozen-lockfile。PNPM_HOME=/usr/local/share/pnpm は
# read_only なので store がどこへ落ちるかが焦点。
m2_pnpm_install() {
	local proj="verify-m2-pnpm-$$" rc=0 out
	# SC2016: 単引用符は意図的。この sh -c ブロックはコンテナ内で評価させる。
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c '
			set -e
			pnpm install --frozen-lockfile
			echo "--- pnpm store path ---"
			store="$(pnpm store path)"
			echo "$store"
			echo "--- du -sh \$store ---"
			du -sh "$store" 2>/dev/null || echo "du failed (store may not exist)"
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then
		echo "OK: $out"
	else
		echo "FAILED (rc=$rc): $out"
	fi
}
measure_git M2 "read_only + tmpfs /src で pnpm install --frozen-lockfile が完走するか、store の逃げ先" m2_pnpm_install

# tmpfs 既定サイズ。df -h /src は mount 直後の値で、使用量ではなく上限。実運用に足りるかは、M2 の du -sh /src (使用量) と突き合わせて判断する。
m2_df_default_size() {
	local proj="verify-m2-df-$$" out rc=0
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod df -h /src <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then echo "$out"; else echo "FAILED (rc=$rc): $out"; fi
}
measure_git M2 "tmpfs /src の既定サイズ (df -h /src、size= 未指定)" m2_df_default_size

# /src + /out 合計の RAM 使用量。tmpfs の使用量はほぼそのまま RAM 使用量に相当するが、正確な RSS ではなく du の近似値。
m2_ram_usage() {
	local proj="verify-m2-ram-$$" rc=0 out
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c '
			set -e
			pnpm install --frozen-lockfile >/dev/null 2>&1 || true
			mkdir -p /out
			echo dummy-build-artifact > /out/dummy
			du -sh /src /out 2>/dev/null
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then echo "$out"; else echo "FAILED (rc=$rc): $out"; fi
}
measure_git M2 "/src + /out 合計 RAM 使用量 (du -sh、pnpm install 後)" m2_ram_usage


# =============================================================================
# M9: pnpm store の置き場所 (README「pnpm の store」)
#
# read_only: true + tmpfs /src 構成では、イメージの ENV PNPM_HOME=/usr/local/share/pnpm
# による既定 store ($PNPM_HOME/store) を作れず、`pnpm install --frozen-lockfile` が
# `[ENOENT] ... mkdir '/usr/local/share/pnpm/store'` で落ちる。置き場所の 2 案:
#
#   案 A: $HOME 配下 (/home/node/.local/share/pnpm/store)。/src とは別の tmpfs
#         マウントになり、ハードリンクがマウントを跨げず copy にフォールバックして
#         RAM を二重に食う。
#   案 B: /src 配下 (/src/.pnpm-store)。node_modules と同一 tmpfs なのでハードリンク
#         が効く。working tree の中に store を置くことになる。
#
# どちらも tmpfs なので run をまたいだキャッシュは無い。git clean -xdff は entrypoint
# 内で checkout 直後に走り、pnpm install はその後なので、案 B でも同一 run 内で
# store が消えることはない。
#
# M9-a / M9-b は、依存の解決とリンクは成功したのに後続の prepare スクリプトの
# `tsup` が `sh: 1: tsup: Permission denied` / rc=126 で落ちた。store の場所と無関係に
# 出たので、原因は docker の tmpfs に既定で付く noexec (tmpfs 上の node_modules/.bin
# の実行ファイルだけが影響を受ける。git は /usr/bin にあるので影響しない) という
# 仮説を立て、M9-d で直接確認した:
#   - exec を明示しない /src tmpfs (compose-src-tmpfs.yaml と同じ uid=,gid=,mode= 形)
#     で、mount 出力に noexec が付き、自作の実行ファイルが動かないか
#   - `exec` を明示した /src tmpfs (compose-src-tmpfs-exec.yaml) で同じ 2 点がどう
#     変わるか
#   - /run /tmp /out /home/node の mount 出力も併せて出し、noexec の付き方を横並びで見る
# M9-e は案 B (store-dir=/src/.pnpm-store) を exec 付き tmpfs で測り直し、
# `pnpm install --frozen-lockfile` が prepare スクリプト (tsup build) まで完走する
# かを見る。M9-b は exec を付ける前後の比較のため残す。M9-a は RAM が倍という結論が
# 出ているので測り直さない。M9-c は環境変数 (npm_config_store_dir) を与えるだけで
# store-dir が変わるかを見る (pnpm install は走らせない)。
#
# 全て MEASURE で、pass/fail は判定しない。1 ケースあたり pnpm install が走るので、
# pnpm install を走らせるのは M9-a / M9-b / M9-e の 3 ケースに絞っている。
# =============================================================================
echo
echo "=== M9: pnpm store の置き場所 ==="

# M9-d: rc=126 (tsup: Permission denied) が「/src の tmpfs に既定で付く noexec」
# によるものかを直接確認する。pnpm install は走らせず (docker run と mount / 自作
# スクリプトの実行確認だけ)、bare repo も使わないので measure_git ではなく measure。
#
# 2 つの docker run を 1 つの measure() 呼び出しにまとめて出す (m1_home_worldwritable
# と同じスタイル)。前段が非ゼロ終了しても後段が実行されるよう、それぞれを `|| true`
# で保護する。測定表示 (MEAS_LOG) に片方だけ載って比較不能になるのを避けるため。
# 通常は内側の sh -c が `set -e` を使わず、自作スクリプトの実行が失敗しても最後の
# `echo "rc=$?"` まで到達するので、docker run 自体は 0 終了する。
#
# SC2016: sh -c '...' 内の $ はコンテナ内の sh に評価させるので単引用符で囲んでいる。
m9d_tmpfs_exec_diagnosis() {
	echo "=== (1) 現状形: /src:uid=1000,gid=1000,mode=0755 (exec 明示なし。compose-src-tmpfs.yaml と同じ形) ==="
	# shellcheck disable=SC2016
	docker run --rm --read-only --user 1000:1000 \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		--tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
		--tmpfs /out:uid=1000,gid=1000,mode=0755 \
		--tmpfs /home/node:uid=1000,gid=1000,mode=0755 \
		--tmpfs /src:uid=1000,gid=1000,mode=0755 \
		--ulimit core=0 \
		"$IMG" sh -c '
			echo "--- mount | grep <path> (/src /run /tmp /out /home/node) ---"
			for p in /src /run /tmp /out /home/node; do
				echo "[$p]"
				mount | grep " $p " || echo "(mount 行が見つからない: $p)"
			done
			echo "--- /src に自作の実行ファイルを置いて実行 (exec オプション明示なし) ---"
			printf "#!/bin/sh\necho EXEC_OK\n" > /src/t.sh
			chmod +x /src/t.sh
			/src/t.sh
			echo "rc=$?"
		' 2>&1 || true
	echo
	echo "=== (2) exec 明示形: /src:exec,uid=1000,gid=1000,mode=0755 ==="
	# shellcheck disable=SC2016
	docker run --rm --read-only --user 1000:1000 \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		--tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
		--tmpfs /out:uid=1000,gid=1000,mode=0755 \
		--tmpfs /home/node:uid=1000,gid=1000,mode=0755 \
		--tmpfs /src:exec,uid=1000,gid=1000,mode=0755 \
		--ulimit core=0 \
		"$IMG" sh -c '
			echo "--- mount | grep /src ---"
			mount | grep " /src " || echo "(mount 行が見つからない: /src)"
			echo "--- /src に自作の実行ファイルを置いて実行 (exec オプション明示あり) ---"
			printf "#!/bin/sh\necho EXEC_OK\n" > /src/t.sh
			chmod +x /src/t.sh
			/src/t.sh
			echo "rc=$?"
		' 2>&1 || true
}
measure M9 "M9-d: /src tmpfs の noexec 実測 (mount 出力 + 自作実行ファイル。exec 明示なし vs あり)" m9d_tmpfs_exec_diagnosis

# m9a_pnpm_case / m9b_pnpm_case は意図的にほぼ同じ内容 (STORE_DIR とそれに伴う注記
# だけが違う)。M9-a と M9-b の出力を同じ形式で比較できることが目的なので、共通
# ヘルパへ括り出さず並べて書く。
#
# 各ケースの出力は測定表示 (MEAS_LOG) に載せると同時に、$SCRATCH 配下のファイルにも
# 書き出す。m9_summary がそのファイルを読んで比較のまとめ行を組み立てるので、pnpm
# install を二度走らせずに済む (measure() はサブシェル実行でシェル変数は残らないが、
# ファイルへの書き込みは残る)。
#
# SC2016: 各ケースの sh -c '...' 内の $ はコンテナ内の sh に評価させる。

m9a_pnpm_case() {
	local proj="verify-m9-a-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c '
			STORE_DIR="/home/node/.local/share/pnpm/store"
			human_kb() {
				n="$1"
				if [ "$n" -ge 1048576 ]; then printf "%sG" "$((n / 1048576))"
				elif [ "$n" -ge 1024 ]; then printf "%sM" "$((n / 1024))"
				else printf "%sK" "$n"
				fi
			}
			t0=$(date +%s)
			pnpm install --frozen-lockfile --store-dir "$STORE_DIR" >/tmp/m9-install.log 2>&1
			rc=$?
			t1=$(date +%s)
			echo "rc=$rc"
			echo "--- pnpm install 出力の末尾 (トラブル時の手がかり用) ---"
			tail -20 /tmp/m9-install.log
			echo "--- pnpm store path --store-dir $STORE_DIR ---"
			pnpm store path --store-dir "$STORE_DIR" 2>&1
			echo "--- du -sh (store 単体) ---"
			du -sh "$STORE_DIR" 2>&1 || echo "du failed (store may not exist)"
			store_kb=$(du -sk "$STORE_DIR" 2>/dev/null | cut -f1)
			echo "--- du -sh /src (node_modules 込み。store は別 tmpfs マウントなのでここには含まれない) ---"
			du -sh /src 2>&1
			src_kb=$(du -sk /src 2>/dev/null | cut -f1)
			mkdir -p /out
			echo dummy-build-artifact > /out/dummy
			echo "--- du -sh /out ---"
			du -sh /out 2>&1
			out_kb=$(du -sk /out 2>/dev/null | cut -f1)
			total_kb=$(( ${store_kb:-0} + ${src_kb:-0} + ${out_kb:-0} ))
			echo "--- 合計 (store + /src + /out。別マウントなので単純合算): ${total_kb:-0}K = $(human_kb "${total_kb:-0}") ---"
			echo "--- df -h /src ---"
			df -h /src 2>&1
			echo "--- df -h /home/node ---"
			df -h /home/node 2>&1
			echo "--- hardlink 判定: node_modules 内、リンク数 2 以上 (links+1) のファイル数 / 全ファイル数 ---"
			linked=$(find node_modules -type f -links +1 2>/dev/null | wc -l)
			totalf=$(find node_modules -type f 2>/dev/null | wc -l)
			echo "links+1=$linked total=$totalf"
			echo "--- pnpm install 出力中の cross-device / hardlink 関連行 ---"
			grep -iE "cross-device|exdev|hardlink" /tmp/m9-install.log || echo "(該当行なし)"
			echo "--- 所要時間 ---"
			echo "${t1}s - ${t0}s = $((t1 - t0))s"
			echo "M9_RC=$rc"
			echo "M9_STORE_KB=${store_kb:-0}"
			echo "M9_SRC_KB=${src_kb:-0}"
			echo "M9_OUT_KB=${out_kb:-0}"
			echo "M9_LINKED=$linked"
			echo "M9_TOTALF=$totalf"
			echo "M9_ELAPSED=$((t1 - t0))"
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s。pnpm install 個別の rc は本文中の rc= 行を見ること)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m9a-output.txt"
	printf '%s\n' "$out"
}
measure_git M9 "M9-a 案A: store-dir=/home/node/.local/share/pnpm/store (/src とは別 tmpfs マウント)" m9a_pnpm_case

m9b_pnpm_case() {
	local proj="verify-m9-b-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c '
			STORE_DIR="/src/.pnpm-store"
			human_kb() {
				n="$1"
				if [ "$n" -ge 1048576 ]; then printf "%sG" "$((n / 1048576))"
				elif [ "$n" -ge 1024 ]; then printf "%sM" "$((n / 1024))"
				else printf "%sK" "$n"
				fi
			}
			t0=$(date +%s)
			pnpm install --frozen-lockfile --store-dir "$STORE_DIR" >/tmp/m9-install.log 2>&1
			rc=$?
			t1=$(date +%s)
			echo "rc=$rc"
			echo "--- pnpm install 出力の末尾 (トラブル時の手がかり用) ---"
			tail -20 /tmp/m9-install.log
			echo "--- pnpm store path --store-dir $STORE_DIR ---"
			pnpm store path --store-dir "$STORE_DIR" 2>&1
			echo "--- du -sh (store 単体) ---"
			du -sh "$STORE_DIR" 2>&1 || echo "du failed (store may not exist)"
			store_kb=$(du -sk "$STORE_DIR" 2>/dev/null | cut -f1)
			echo "--- du -sh /src (node_modules + store 込み。store は /src の中にあるので二重計上に注意) ---"
			du -sh /src 2>&1
			src_kb=$(du -sk /src 2>/dev/null | cut -f1)
			mkdir -p /out
			echo dummy-build-artifact > /out/dummy
			echo "--- du -sh /out ---"
			du -sh /out 2>&1
			out_kb=$(du -sk /out 2>/dev/null | cut -f1)
			total_kb=$(( ${src_kb:-0} + ${out_kb:-0} ))
			echo "--- 合計 (/src + /out。store は既に /src の値に含まれているので別途は足さない): ${total_kb:-0}K = $(human_kb "${total_kb:-0}") ---"
			echo "--- df -h /src ---"
			df -h /src 2>&1
			echo "--- df -h /home/node ---"
			df -h /home/node 2>&1
			echo "--- hardlink 判定: node_modules 内、リンク数 2 以上 (links+1) のファイル数 / 全ファイル数 ---"
			linked=$(find node_modules -type f -links +1 2>/dev/null | wc -l)
			totalf=$(find node_modules -type f 2>/dev/null | wc -l)
			echo "links+1=$linked total=$totalf"
			echo "--- pnpm install 出力中の cross-device / hardlink 関連行 ---"
			grep -iE "cross-device|exdev|hardlink" /tmp/m9-install.log || echo "(該当行なし)"
			echo "--- 所要時間 ---"
			echo "${t1}s - ${t0}s = $((t1 - t0))s"
			echo "M9_RC=$rc"
			echo "M9_STORE_KB=${store_kb:-0}"
			echo "M9_SRC_KB=${src_kb:-0}"
			echo "M9_OUT_KB=${out_kb:-0}"
			echo "M9_LINKED=$linked"
			echo "M9_TOTALF=$totalf"
			echo "M9_ELAPSED=$((t1 - t0))"
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s。pnpm install 個別の rc は本文中の rc= 行を見ること)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m9b-output.txt"
	printf '%s\n' "$out"
}
measure_git M9 "M9-b 案B: store-dir=/src/.pnpm-store (/src と同一 tmpfs マウント)" m9b_pnpm_case

# M9-e: 採用済みの案 B (store-dir=/src/.pnpm-store) を、/src の tmpfs に `exec` を
# 明示した compose-src-tmpfs-exec.yaml で測り直す。M9-b をほぼ踏襲しつつ (STORE_DIR
# は同じ)、「/src 上に置かれた実行ファイルが実際に exec できるか」を直接聞く。
# node_modules/.bin の実体を 1 つ実行してその終了コードを見る: noexec のマウント上
# の実行ファイルは EACCES になり、シェルは "Permission denied" と報告して rc=126 を
# 返す。prepare スクリプトの生成物の有無のような間接的な問いは、測定対象が消えると
# 「NO」を返し続けるので使わない。
#
# SC2016: sh -c '...' 内の $ はコンテナ内の sh に評価させる。
m9e_pnpm_case_exec() {
	local proj="verify-m9-e-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm prod sh -c '
			STORE_DIR="/src/.pnpm-store"
			human_kb() {
				n="$1"
				if [ "$n" -ge 1048576 ]; then printf "%sG" "$((n / 1048576))"
				elif [ "$n" -ge 1024 ]; then printf "%sM" "$((n / 1024))"
				else printf "%sK" "$n"
				fi
			}
			t0=$(date +%s)
			pnpm install --frozen-lockfile --store-dir "$STORE_DIR" >/tmp/m9-install.log 2>&1
			rc=$?
			t1=$(date +%s)
			echo "rc=$rc"
			echo "--- pnpm install 出力の末尾 (トラブル時の手がかり用) ---"
			tail -20 /tmp/m9-install.log
			echo "--- pnpm store path --store-dir $STORE_DIR ---"
			pnpm store path --store-dir "$STORE_DIR" 2>&1
			echo "--- du -sh (store 単体) ---"
			du -sh "$STORE_DIR" 2>&1 || echo "du failed (store may not exist)"
			store_kb=$(du -sk "$STORE_DIR" 2>/dev/null | cut -f1)
			echo "--- du -sh /src (node_modules + store 込み。store は /src の中にあるので二重計上に注意) ---"
			du -sh /src 2>&1
			src_kb=$(du -sk /src 2>/dev/null | cut -f1)
			mkdir -p /out
			echo dummy-build-artifact > /out/dummy
			echo "--- du -sh /out ---"
			du -sh /out 2>&1
			out_kb=$(du -sk /out 2>/dev/null | cut -f1)
			total_kb=$(( ${src_kb:-0} + ${out_kb:-0} ))
			echo "--- 合計 (/src + /out。store は既に /src の値に含まれているので別途は足さない): ${total_kb:-0}K = $(human_kb "${total_kb:-0}") ---"
			echo "--- df -h /src ---"
			df -h /src 2>&1
			echo "--- df -h /home/node ---"
			df -h /home/node 2>&1
			echo "--- hardlink 判定: node_modules 内、リンク数 2 以上 (links+1) のファイル数 / 全ファイル数 ---"
			linked=$(find node_modules -type f -links +1 2>/dev/null | wc -l)
			totalf=$(find node_modules -type f 2>/dev/null | wc -l)
			echo "links+1=$linked total=$totalf"
			echo "--- pnpm install 出力中の cross-device / hardlink 関連行 ---"
			grep -iE "cross-device|exdev|hardlink" /tmp/m9-install.log || echo "(該当行なし)"
			echo "--- /src 上の実行ファイルが実際に exec できるか ---"
			echo "--- 判定材料: node_modules/.bin の実体を 1 つ実行し、その終了コードを見る ---"
			ls -la node_modules/.bin 2>&1 || echo "(ls に失敗 = node_modules/.bin が無い)"
			bin_name=""
			if [ -d node_modules/.bin ]; then
				if [ -e node_modules/.bin/biome ]; then
					bin_name="biome"
				else
					bin_name=$(ls -1 node_modules/.bin 2>/dev/null | head -1)
				fi
			fi
			if [ -z "$bin_name" ]; then
				echo "M9_E_EXEC=UNKNOWN (node_modules/.bin が無いか空。install が期待どおり完了していない)"
			else
				echo "--- 実行: ./node_modules/.bin/$bin_name --version (stdout/stderr はそのまま出す) ---"
				"./node_modules/.bin/$bin_name" --version 2>&1
				erc=$?
				echo "(exit code: $erc)"
				if [ "$erc" -eq 0 ]; then
					echo "M9_E_EXEC=YES ($bin_name)"
				elif [ "$erc" -eq 126 ]; then
					echo "M9_E_EXEC=NO (Permission denied = noexec。/src 上の実行ファイルが動いていない)"
				else
					echo "M9_E_EXEC=UNKNOWN (rc=$erc)"
				fi
			fi
			echo "--- pnpm install 出力中の tsup / Permission denied 関連行 (CI 5 回目の症状の再現有無) ---"
			grep -iE "tsup|permission denied" /tmp/m9-install.log || echo "(該当行なし)"
			echo "--- 所要時間 ---"
			echo "${t1}s - ${t0}s = $((t1 - t0))s"
			echo "M9_RC=$rc"
			echo "M9_STORE_KB=${store_kb:-0}"
			echo "M9_SRC_KB=${src_kb:-0}"
			echo "M9_OUT_KB=${out_kb:-0}"
			echo "M9_LINKED=$linked"
			echo "M9_TOTALF=$totalf"
			echo "M9_ELAPSED=$((t1 - t0))"
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s。pnpm install 個別の rc は本文中の rc= 行を見ること)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out"
}
measure_git M9 "M9-e 案B + exec 明示: store-dir=/src/.pnpm-store、/src tmpfs に exec を付けた場合 (node_modules/.bin の実行確認込み)" m9e_pnpm_case_exec

# M9-c: store-dir を環境変数で変えられるか。pnpm install は走らせず (store path の
# 確認だけ)、bare repo も使わないので measure_git ではなく measure を使う。
#
# `-w /tmp` で cwd を書ける場所に変える: `pnpm store path` は cwd にテンポラリ
# ファイルを作って書き込み可否を確かめるが、docker の既定 cwd (WORKDIR 未設定の `/`) は
# root:root 755 で uid 1000 からは書けず、EACCES で落ちる。両方がエラーのまま文字列
# 比較すると「変わった」と誤判定するので、両方がエラーなく完走したことを確認して
# から比較し、片方でもエラーが残れば UNKNOWN として記録する。
m9c_store_dir_env() {
	local out
	# shellcheck disable=SC2016
	out="$(docker run --rm --user 1000:1000 -w /tmp "$IMG" sh -c '
			echo "--- 素の pnpm store path (環境変数なし。既定は \$PNPM_HOME/store のはず。cwd=/tmp に変更して書き込み不可による EACCES を避けている) ---"
			default_path=$(pnpm store path 2>&1)
			default_rc=$?
			echo "$default_path"
			echo "--- 素の pnpm config get store-dir ---"
			pnpm config get store-dir 2>&1
			echo "--- npm_config_store_dir=/home/node/.local/share/pnpm/store を与えた場合の pnpm store path ---"
			env_path=$(npm_config_store_dir=/home/node/.local/share/pnpm/store pnpm store path 2>&1)
			env_rc=$?
			echo "$env_path"
			echo "--- 同条件での pnpm config get store-dir ---"
			npm_config_store_dir=/home/node/.local/share/pnpm/store pnpm config get store-dir 2>&1
			echo "--- default_rc=$default_rc env_rc=$env_rc (両方 0 でなければ比較は判定不能) ---"
			if [ "$default_rc" -ne 0 ] || [ "$env_rc" -ne 0 ]; then
				echo "M9_C_CHANGED=UNKNOWN (エラーのため判定不能: default_rc=$default_rc env_rc=$env_rc)"
			elif [ "$default_path" != "$env_path" ]; then
				echo "M9_C_CHANGED=YES"
			else
				echo "M9_C_CHANGED=NO"
			fi
			echo
			echo "--- 追加測定: PNPM_HOME を変えず、pnpm config set store-dir --global の書き込み先 ---"
			echo "--- (read_only ではないコンテナだが、PNPM_HOME=/usr/local/share/pnpm はイメージのルート fs 上にあり、コンテナ起動時に書き込み権限が広げられていなければ失敗しうる。設定ファイルの実際の置き場所は pnpm のバージョン依存のため、ここではコマンドの成否と出力をそのまま記録するにとどめる) ---"
			if set_out=$(pnpm config set store-dir /home/node/.local/share/pnpm/store --global 2>&1); then
				echo "$set_out"
				echo "--- pnpm config list --global (設定がどこに反映されたか) ---"
				pnpm config list --global 2>&1
				echo "M9_C_GLOBAL_SET=OK"
			else
				set_rc=$?
				echo "$set_out"
				echo "M9_C_GLOBAL_SET=FAILED (rc=$set_rc)"
			fi
			echo
			echo "--- /usr/local/etc/npmrc (npm のグローバル設定ファイル) に store-dir= を書いた場合に効くかは、イメージ側の変更が要るためこの測定では確認していない (未確認・未実施) ---"
		' 2>&1)"
	printf '%s\n' "$out" >"$SCRATCH/m9c-output.txt"
	printf '%s\n' "$out"
}
measure M9 "M9-c: 環境変数 npm_config_store_dir だけで pnpm store path / config get store-dir が変わるか (cwd=/tmp に修正。pnpm install は走らせない)" m9c_store_dir_env

# M9 まとめ: M9-a / M9-b / M9-c の出力ファイル ($SCRATCH/m9{a,b,c}-output.txt) を
# 読み、一目で比較できる 3 行にする。A と B の「合計」は二重計上を避ける: 案 A は
# store が /src とは別マウントなので store+/src+/out を合算し、案 B は store が
# /src の中にあり du に既に含まれているので /src+/out だけを合算する (store の値
# 自体は比較用に別途表示する)。
#
# M9-d と M9-e は含めない。d は pnpm install を伴わず a/b/e と同じフィールドを
# 持たず、e を足すと a/b の 2 行比較が崩れるため。それぞれの measure() の出力を
# そのまま参照する。
m9_summary() {
	to_int() { case "$1" in '' | *[!0-9]*) echo 0 ;; *) echo "$1" ;; esac; }
	kb_to_human() {
		awk -v kb="$1" 'BEGIN {
			if (kb >= 1024*1024) { printf "%.1fG", kb/1024/1024 }
			else if (kb >= 1024) { printf "%.0fM", kb/1024 }
			else { printf "%dK", kb }
		}'
	}
	field() { grep "^$2=" "$1" 2>/dev/null | tail -1 | cut -d= -f2-; }

	local a_file="$SCRATCH/m9a-output.txt" b_file="$SCRATCH/m9b-output.txt" c_file="$SCRATCH/m9c-output.txt"
	local a_line b_line c_line

	if [ -f "$a_file" ]; then
		local a_rc a_store_kb a_src_kb a_out_kb a_linked a_totalf a_elapsed a_total_kb
		a_rc="$(field "$a_file" M9_RC)"
		a_store_kb="$(to_int "$(field "$a_file" M9_STORE_KB)")"
		a_src_kb="$(to_int "$(field "$a_file" M9_SRC_KB)")"
		a_out_kb="$(to_int "$(field "$a_file" M9_OUT_KB)")"
		a_linked="$(field "$a_file" M9_LINKED)"
		a_totalf="$(field "$a_file" M9_TOTALF)"
		a_elapsed="$(field "$a_file" M9_ELAPSED)"
		a_total_kb=$((a_store_kb + a_src_kb + a_out_kb))
		a_line="$(printf 'A(別tmpfs) rc=%s store=%s /src=%s(node_modules込) 合計=%s(store+/src+/out、別マウントにつき単純合算) hardlink=%s/%s 所要=%ss' \
			"${a_rc:-?}" "$(kb_to_human "$a_store_kb")" "$(kb_to_human "$a_src_kb")" "$(kb_to_human "$a_total_kb")" \
			"${a_linked:-?}" "${a_totalf:-?}" "${a_elapsed:-?}")"
	else
		a_line="A(別tmpfs): SKIPPED (M9-a 未実行。harness preflight 失敗の可能性が高い)"
	fi

	if [ -f "$b_file" ]; then
		local b_rc b_store_kb b_src_kb b_out_kb b_linked b_totalf b_elapsed b_total_kb
		b_rc="$(field "$b_file" M9_RC)"
		b_store_kb="$(to_int "$(field "$b_file" M9_STORE_KB)")"
		b_src_kb="$(to_int "$(field "$b_file" M9_SRC_KB)")"
		b_out_kb="$(to_int "$(field "$b_file" M9_OUT_KB)")"
		b_linked="$(field "$b_file" M9_LINKED)"
		b_totalf="$(field "$b_file" M9_TOTALF)"
		b_elapsed="$(field "$b_file" M9_ELAPSED)"
		# store は /src の中にあるので /src の値に既に含まれる。合計へ二重に足さない。
		b_total_kb=$((b_src_kb + b_out_kb))
		b_line="$(printf 'B(同tmpfs) rc=%s store=%s(/srcの値に含まれる) /src=%s(node_modules+store込) 合計=%s(/src+/out。storeは/srcに含まれるため加算しない) hardlink=%s/%s 所要=%ss' \
			"${b_rc:-?}" "$(kb_to_human "$b_store_kb")" "$(kb_to_human "$b_src_kb")" "$(kb_to_human "$b_total_kb")" \
			"${b_linked:-?}" "${b_totalf:-?}" "${b_elapsed:-?}")"
	else
		b_line="B(同tmpfs): SKIPPED (M9-b 未実行。harness preflight 失敗の可能性が高い)"
	fi

	if [ -f "$c_file" ]; then
		if grep -q '^M9_C_CHANGED=YES$' "$c_file"; then
			c_line="c: npm_config_store_dir で store path が変わる=YES"
		elif grep -q '^M9_C_CHANGED=NO$' "$c_file"; then
			c_line="c: npm_config_store_dir で store path が変わる=NO"
		elif grep -q '^M9_C_CHANGED=UNKNOWN' "$c_file"; then
			c_line="c: 判定不能 (default/env のいずれかがエラー終了。$c_file の M9_C_CHANGED=UNKNOWN 行を参照)"
		else
			c_line="c: 判定不能 (出力形式が想定と異なる。$c_file を直接参照)"
		fi
	else
		c_line="c: SKIPPED (M9-c 未実行)"
	fi

	# a_line / b_line / c_line は各分岐で接頭辞込みに組み立て済みなので、重ねず並べるだけにする。
	printf '%s\n%s\n%s' "$a_line" "$b_line" "$c_line"
}
measure M9 "3 ケースのまとめ (A/B の合計は二重計上を避けて計算。詳細は各ケースの出力を参照)" m9_summary


# =============================================================================
# M10: prod で store-dir を既定にする手段
#
# store を /src/.pnpm-store (node_modules と同一 tmpfs) に置くことは M9 で確定して
# いる。ここでは、フラグを一切渡さずに設定ファイル側で store-dir を既定化できるかを
# 測る。既に分かっていること (M9-c): 環境変数 npm_config_store_dir は効かず、
# `pnpm config set store-dir <path> --global` は効く (read_only + tmpfs /src の
# 組み合わせでは未検証だった)。
#
# $HOME (/home/node) が tmpfs で read_only 下でも書けることを使う 3 つの手段
# (M10-a/b/c) と、効いた手段で --store-dir フラグなしの install が完走するか
# (M10-d) を測る。compose-src-tmpfs-exec.yaml (M9-d/e と同じファイル) を使う。
# 狙いの値は /src/.pnpm-store/v11 (`pnpm store path` は store-dir 直下に v11 を付けて
# 返す。既定のままなら /usr/local/share/pnpm/store/v11)。
#
# 全て MEASURE で、pass/fail は判定しない。pnpm install が走るのは M10-d の 1 ケース
# だけ (M10-a/b/c は `pnpm store path` / `pnpm config get` / `pnpm config set` を
# 見るだけ)。
#
# M10-a と M10-b は必ず別々のコンテナで実行する。同じコンテナで両方書くと、
# `pnpm store path` が変わった原因が $HOME/.npmrc と $HOME/.config/pnpm/rc の
# どちらか切り分けられない。compose_run() は呼ぶたびに新しいコンテナを起動する
# ので、m10a/m10b/m10c/m10d を独立した関数にしておけば満たされる。
#
# M10-d が使う「最初に効いた方法」は、host 側が $SCRATCH/m10{a,b,c}-output.txt
# (m10a/b/c が書き出したもの) を a → b → c の順で読み、最初に `M10_?_EFFECTIVE=YES`
# が付いたものを採る。識別子 (a/b/c) は `docker compose run -e M10D_METHOD=<method>`
# でコンテナへ渡し、sh 側で case 分岐する。bash 側で prep コマンド文字列を組み
# 立てて sh -c へ埋め込むより誤引用のリスクが無く、「sh -c '...' は常に単引用符で
# まるごと囲む」書き方を崩さずに済む。三つとも NO (または出力ファイルが無い) なら
# `M10_D=SKIPPED (no working method)` を出し、install は走らせない。
#
# $HOME は uid 1000 実行時に /home/node へ解決される前提で書いている (Dockerfile は
# ENV HOME= を明示せず、base image node が uid 1000 の node ユーザーを home
# /home/node で作ることに依存する)。崩れていれば `$HOME/.npmrc` が `/.npmrc` に
# 化けて read_only のルート fs への書き込みで失敗するので、各ケースの冒頭で
# `echo "$HOME"` を出して前提が崩れたらすぐ分かるようにしている。
# =============================================================================
echo
echo "=== M10: prod で store-dir を既定にする手段 ==="

# M10-a: $HOME/.npmrc に store-dir= を書く。
#
# SC2016: sh -c '...' 内の $ はコンテナ内の sh に評価させるので単引用符で囲んでいる。
m10a_home_npmrc() {
	local proj="verify-m10-a-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '
			echo "--- \$HOME (前提の確認。/home/node のはず) ---"
			echo "$HOME"
			write_rc=0
			printf "store-dir=/src/.pnpm-store\n" > "$HOME/.npmrc" || write_rc=$?
			echo "--- \$HOME/.npmrc への書き込み rc=$write_rc ---"
			echo "--- cat \$HOME/.npmrc ---"
			cat "$HOME/.npmrc" 2>&1
			echo "--- pnpm store path (--store-dir フラグなし) ---"
			store_path=$(pnpm store path 2>&1)
			echo "$store_path"
			echo "--- pnpm config get store-dir ---"
			pnpm config get store-dir 2>&1
			case "$store_path" in
				/src/.pnpm-store*) echo "M10_A_EFFECTIVE=YES" ;;
				*) echo "M10_A_EFFECTIVE=NO" ;;
			esac
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m10a-output.txt"
	printf '%s\n' "$out"
}
measure_git M10 "M10-a: \$HOME/.npmrc に store-dir= を書き、フラグなしで pnpm store path が /src/.pnpm-store を指すか" m10a_home_npmrc

# M10-b: $HOME/.config/pnpm/rc に store-dir= を書く。M10-a とは別関数・別 project 名
# なので別コンテナになる。
#
# SC2016: 上と同じ理由。
m10b_pnpm_rc() {
	local proj="verify-m10-b-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '
			echo "--- \$HOME (前提の確認。/home/node のはず) ---"
			echo "$HOME"
			mkdir_rc=0
			mkdir -p "$HOME/.config/pnpm" || mkdir_rc=$?
			write_rc=0
			printf "store-dir=/src/.pnpm-store\n" > "$HOME/.config/pnpm/rc" || write_rc=$?
			echo "--- mkdir \$HOME/.config/pnpm rc=$mkdir_rc、\$HOME/.config/pnpm/rc への書き込み rc=$write_rc ---"
			echo "--- cat \$HOME/.config/pnpm/rc ---"
			cat "$HOME/.config/pnpm/rc" 2>&1
			echo "--- pnpm store path (--store-dir フラグなし) ---"
			store_path=$(pnpm store path 2>&1)
			echo "$store_path"
			echo "--- pnpm config get store-dir ---"
			pnpm config get store-dir 2>&1
			case "$store_path" in
				/src/.pnpm-store*) echo "M10_B_EFFECTIVE=YES" ;;
				*) echo "M10_B_EFFECTIVE=NO" ;;
			esac
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m10b-output.txt"
	printf '%s\n' "$out"
}
measure_git M10 "M10-b: \$HOME/.config/pnpm/rc に store-dir= を書き、フラグなしで pnpm store path が /src/.pnpm-store を指すか (M10-a とは別コンテナ)" m10b_pnpm_rc

# M10-c: `pnpm config set store-dir <path>` (--global なし) が read_only 下で成功
# するか、成功した場合どのファイルに書かれるかを見る。$HOME/.npmrc /
# $HOME/.config/pnpm/rc に加え、working_dir (/src) 直下の npmrc も確認する (どの想定
# にも当てはまらず UNKNOWN と誤判定するのを避けるため)。
#
# SC2016: 上と同じ理由。
m10c_config_set() {
	local proj="verify-m10-c-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '
			if set_out=$(pnpm config set store-dir /src/.pnpm-store 2>&1); then
				set_rc=0
			else
				set_rc=$?
			fi
			echo "--- pnpm config set store-dir /src/.pnpm-store (--global なし) rc=$set_rc ---"
			echo "$set_out"
			echo "--- pnpm store path (--store-dir フラグなし) ---"
			store_path=$(pnpm store path 2>&1)
			echo "$store_path"
			echo "--- pnpm config get store-dir ---"
			pnpm config get store-dir 2>&1
			echo "--- ls -la \$HOME/.npmrc \$HOME/.config/pnpm/rc (どちらに書かれたか特定) ---"
			ls -la "$HOME/.npmrc" "$HOME/.config/pnpm/rc" 2>&1
			echo "--- ls -la /src/.npmrc (working_dir 直下。念のための追加確認) ---"
			ls -la /src/.npmrc 2>&1

			# 上の候補 3 つがいずれも外れ、書き込み先が UNKNOWN のまま残ることがある。
			# read_only: true 下で rc=0 だった以上、書けるのは tmpfs のいずれか
			# (/run /tmp /out /home/node /src) に限られるので、候補の列挙をやめ、
			# マーカーより新しいファイルを直接探す。
			#
			# marker は set の「前」に作る必要があるが、この時点では既に実行済みなので、
			# 別の値でもう一度 set して前後の差分を取る。設定は最後の実行が勝つため、
			# 探索後に本来の値へ戻す。
			echo "--- 書き込み先の探索: marker より新しいファイルを tmpfs 上から探す ---"
			: > /tmp/.m10c-marker
			pnpm config set store-dir /src/.pnpm-store-probe >/dev/null 2>&1 || true
			find /home/node /src /tmp /run /out -newer /tmp/.m10c-marker -type f 2>/dev/null \
				| grep -v "/.m10c-marker$" | head -20
			echo "--- 上記のうち store-dir を含むものの中身 ---"
			find /home/node /src /tmp /run /out -newer /tmp/.m10c-marker -type f 2>/dev/null \
				| while read -r f; do
					if grep -q store-dir "$f" 2>/dev/null; then
						echo "[$f]"
						cat "$f"
					fi
				done
			pnpm config set store-dir /src/.pnpm-store >/dev/null 2>&1 || true

			wrote_to=UNKNOWN
			if [ -f "$HOME/.npmrc" ] && grep -q store-dir "$HOME/.npmrc" 2>/dev/null; then
				wrote_to="$HOME/.npmrc"
			elif [ -f "$HOME/.config/pnpm/rc" ] && grep -q store-dir "$HOME/.config/pnpm/rc" 2>/dev/null; then
				wrote_to="$HOME/.config/pnpm/rc"
			elif [ -f /src/.npmrc ] && grep -q store-dir /src/.npmrc 2>/dev/null; then
				wrote_to="/src/.npmrc"
			fi
			echo "M10_C_SET_RC=$set_rc"
			echo "M10_C_WROTE_TO=$wrote_to"
			case "$store_path" in
				/src/.pnpm-store*) echo "M10_C_EFFECTIVE=YES" ;;
				*) echo "M10_C_EFFECTIVE=NO" ;;
			esac
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m10c-output.txt"
	printf '%s\n' "$out"
}
measure_git M10 "M10-c: pnpm config set store-dir (--global なし) が read_only 下で成功するか、どこに書かれるか" m10c_config_set

# m10_pick_method: M10-a/b/c が書き出した出力ファイルを a → b → c の順で読み、最初に
# `M10_?_EFFECTIVE=YES` が付いたものの識別子を返す。どれも無ければ "none"。docker を
# 呼ばない host 側の判定なので measure() を経由させず、m10d_install_case() から直接
# 呼ぶ。
m10_pick_method() {
	if [ -f "$SCRATCH/m10a-output.txt" ] && grep -q '^M10_A_EFFECTIVE=YES$' "$SCRATCH/m10a-output.txt"; then
		echo a
	elif [ -f "$SCRATCH/m10b-output.txt" ] && grep -q '^M10_B_EFFECTIVE=YES$' "$SCRATCH/m10b-output.txt"; then
		echo b
	elif [ -f "$SCRATCH/m10c-output.txt" ] && grep -q '^M10_C_EFFECTIVE=YES$' "$SCRATCH/m10c-output.txt"; then
		echo c
	else
		echo none
	fi
}

# M10-d: m10_pick_method() が選んだ方法で、--store-dir フラグなしの
# `pnpm install --frozen-lockfile` が完走するかを見る。pnpm-lock.yaml を持つ実在の
# リポジトリが要るので、TEST_BARE_DIR ではなく M9 と同じ SELF_BARE_DIR を使う。
# 識別子を環境変数 M10D_METHOD で渡す理由は M10 の節の冒頭のコメント。
#
# SC2016: 上と同じ理由。
m10d_install_case() {
	local method
	method="$(m10_pick_method)"

	if [ "$method" = none ]; then
		printf '%s\n' "M10_D=SKIPPED (no working method: M10-a/b/c のいずれも EFFECTIVE=YES にならなかった)"
		return 0
	fi

	local proj="verify-m10-d-$$" out rc=0
	# shellcheck disable=SC2016
	out="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$SELF_BARE_DIR" "$SELF_COMMIT" \
		-T --rm -e M10D_METHOD="$method" prod sh -c '
			case "$M10D_METHOD" in
				a) printf "store-dir=/src/.pnpm-store\n" > "$HOME/.npmrc" ;;
				b) mkdir -p "$HOME/.config/pnpm" && printf "store-dir=/src/.pnpm-store\n" > "$HOME/.config/pnpm/rc" ;;
				c) pnpm config set store-dir /src/.pnpm-store ;;
				*) : ;;
			esac
			echo "--- 採用した方法 (M10-a/b/c のうち最初に EFFECTIVE=YES だったもの): $M10D_METHOD ---"
			echo "--- pnpm install --frozen-lockfile (--store-dir フラグなし) ---"
			pnpm install --frozen-lockfile >/tmp/m10d-install.log 2>&1
			rc=$?
			echo "rc=$rc"
			echo "--- pnpm install 出力の末尾 (トラブル時の手がかり用) ---"
			tail -20 /tmp/m10d-install.log
			echo "--- \"Packages are hard linked\" / \"copied\" を含む行 (hardlink か copy かの一次判定) ---"
			grep -iE "hard linked|copied" /tmp/m10d-install.log || echo "(該当行なし)"
			echo "--- pnpm store path (--store-dir フラグなし) ---"
			pnpm store path 2>&1
			echo "--- hardlink 判定: node_modules 内、リンク数 2 以上 (links+1) のファイル数 / 全ファイル数 ---"
			linked=$(find node_modules -type f -links +1 2>/dev/null | wc -l)
			totalf=$(find node_modules -type f 2>/dev/null | wc -l)
			echo "links+1=$linked total=$totalf"
			echo "--- store の実際の場所 (du -sh /src/.pnpm-store) ---"
			du -sh /src/.pnpm-store 2>&1 || echo "du failed (store may not exist)"
			echo "M10_D_METHOD=$M10D_METHOD"
			echo "M10_D_RC=$rc"
			echo "M10_D_LINKED=$linked"
			echo "M10_D_TOTALF=$totalf"
		' <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	if [ "$rc" -ne 0 ]; then
		out="$(printf 'HARNESS: compose_run 自体が非ゼロ終了 (rc=%s。pnpm install 個別の rc は本文中の rc= 行を見ること)\n%s' "$rc" "$out")"
	fi
	printf '%s\n' "$out" >"$SCRATCH/m10d-output.txt"
	printf '%s\n' "$out"
}
measure_git M10 "M10-d: 最初に効いた方法 (a→b→c の順) で --store-dir フラグなしの pnpm install --frozen-lockfile が完走するか" m10d_install_case

# M10 まとめ: M10-a/b/c/d の出力ファイルを読み、a/b の YES/NO、c の書き込み先、d の
# rc/hardlink 比を 1 ブロックにまとめる。ファイルをテキストとして読むだけの host 側
# 処理なので measure_git ではなく measure を使う。
m10_summary() {
	field() { grep "^$2=" "$1" 2>/dev/null | tail -1 | cut -d= -f2-; }

	local a_file="$SCRATCH/m10a-output.txt" b_file="$SCRATCH/m10b-output.txt"
	local c_file="$SCRATCH/m10c-output.txt" d_file="$SCRATCH/m10d-output.txt"
	local a_eff b_eff c_eff c_wrote d_summary

	if [ -f "$a_file" ]; then
		a_eff="$(field "$a_file" M10_A_EFFECTIVE)"
	else
		a_eff="SKIPPED (M10-a 未実行)"
	fi

	if [ -f "$b_file" ]; then
		b_eff="$(field "$b_file" M10_B_EFFECTIVE)"
	else
		b_eff="SKIPPED (M10-b 未実行)"
	fi

	if [ -f "$c_file" ]; then
		c_eff="$(field "$c_file" M10_C_EFFECTIVE)"
		c_wrote="$(field "$c_file" M10_C_WROTE_TO)"
	else
		c_eff="SKIPPED (M10-c 未実行)"
		c_wrote="-"
	fi

	if [ -f "$d_file" ]; then
		if grep -q '^M10_D=SKIPPED' "$d_file"; then
			d_summary="SKIPPED (no working method)"
		else
			local d_method d_rc d_linked d_totalf
			d_method="$(field "$d_file" M10_D_METHOD)"
			d_rc="$(field "$d_file" M10_D_RC)"
			d_linked="$(field "$d_file" M10_D_LINKED)"
			d_totalf="$(field "$d_file" M10_D_TOTALF)"
			d_summary="$(printf 'method=%s rc=%s hardlink=%s/%s' "${d_method:-?}" "${d_rc:-?}" "${d_linked:-?}" "${d_totalf:-?}")"
		fi
	else
		d_summary="SKIPPED (M10-d 未実行)"
	fi

	# shellcheck disable=SC2016
	printf 'M10 まとめ: a($HOME/.npmrc)=%s  b($HOME/.config/pnpm/rc)=%s\n            c(config set, 書き込み先=%s)=%s\n            d(効いた方法で install)=%s' \
		"${a_eff:-?}" "${b_eff:-?}" "${c_wrote:-?}" "${c_eff:-?}" "${d_summary}"
}
measure M10 "4 ケースのまとめ (書式はタスク指示のとおり)" m10_summary


# =============================================================================
# M3: dotenvx 2.x の環境変数注入
#
# dotenvx 2.0.0 は keyring 対応で run / config / get を @dotenvx/primitives 由来の
# 共有 resolver 経由へ付け替えている。shim (shims/dotenvx) が依存する
# DOTENV_PRIVATE_KEY_* の env 注入経路が、Dockerfile が焼く 2.x でも効くかを測る。
#
# M3-3 (複数鍵の同居) は、`dotenvx encrypt -f <file>` が既存の平文 KEY=value 行を
# その場で暗号化し、同じディレクトリの .env.keys に DOTENV_PRIVATE_KEY_<NAME>=… を
# 積み上げる (NAME は -f のファイル名規約、.env.test → TEST) ことを前提にしている。
# =============================================================================
echo
echo "=== M3: dotenvx 2.x の環境変数注入 ==="

# 測った dotenvx の版を実行ログに残す (M3・M4 共通)。
m3_dotenvx_version() { docker run --rm "$IMG" /opt/tools/bin/dotenvx --version; }
measure M3 "イメージ内の dotenvx の版" m3_dotenvx_version

# 1. 環境変数 DOTENV_PRIVATE_KEY_TEST を直接与えて get / run が復号できるか (shim を経由せず /opt/tools/bin の実体を直接呼ぶ)。
m3_envvar() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		key="$(grep "^DOTENV_PRIVATE_KEY_TEST=" .env.keys | cut -d= -f2-)"
		rm -f .env.keys
		export DOTENV_PRIVATE_KEY_TEST="$key"
		echo "--- dotenvx get -f .env.test FOO ---"
		/opt/tools/bin/dotenvx get -f .env.test FOO
		echo "--- dotenvx run -f .env.test -- printenv FOO ---"
		/opt/tools/bin/dotenvx run -f .env.test -- printenv FOO
	' 2>&1
}
measure M3 "DOTENV_PRIVATE_KEY_TEST env var で get/run が復号できるか (shim 経由なし)" m3_envvar

# 2. shim 経由 (/run/secrets/DOTENV_PRIVATE_KEY_TEST にファイルを置き、env は設定
#    しない)。get の前後で ls -la が変わらない (ファイルを作らない) ことも確認する。
m3_shimfile() {
	# --tmpfs /run が無いと /run はイメージのルート fs 上の root:root 755 のままで、
	# uid 1000 は mkdir /run/secrets できない (M1 が確定させた事実)。
	# uid=1000,gid=1000,mode=0755 の tmpfs を明示して、実運用と同じ書き込み可能な
	# /run/secrets にする。
	docker run --rm --user 1000:1000 -e HOME=/tmp \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		"$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		key="$(grep "^DOTENV_PRIVATE_KEY_TEST=" .env.keys | cut -d= -f2-)"
		rm -f .env.keys
		mkdir -p /run/secrets
		printf "%s" "$key" > /run/secrets/DOTENV_PRIVATE_KEY_TEST
		before="$(ls -la .)"
		echo "--- dotenvx get -f .env.test FOO (shim 経由) ---"
		dotenvx get -f .env.test FOO
		after="$(ls -la .)"
		if [ "$before" = "$after" ]; then
			echo "ls -la: 前後で差分なし (ファイルを作らない)"
		else
			echo "ls -la: 前後で差分あり"
			echo "before: $before"
			echo "after:  $after"
		fi
	' 2>&1
}
measure M3 "shim 経由 (/run/secrets ファイル) で get が復号できるか + ファイル増加なしの確認" m3_shimfile

# 3. 複数鍵の同居: _LOCAL と _TEST を同時に /run/secrets へ置き、-f .env.test で正しい鍵が選ばれるか。
m3_multikey() {
	# m3_shimfile と同じ理由で --tmpfs /run:uid=... を明示する。
	docker run --rm --user 1000:1000 -e HOME=/tmp \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		"$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=from-local\n" > .env.local
		printf "FOO=from-test\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.local >/dev/null
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		key_local="$(grep "^DOTENV_PRIVATE_KEY_LOCAL=" .env.keys | cut -d= -f2-)"
		key_test="$(grep "^DOTENV_PRIVATE_KEY_TEST=" .env.keys | cut -d= -f2-)"
		rm -f .env.keys
		mkdir -p /run/secrets
		printf "%s" "$key_local" > /run/secrets/DOTENV_PRIVATE_KEY_LOCAL
		printf "%s" "$key_test" > /run/secrets/DOTENV_PRIVATE_KEY_TEST
		echo "--- dotenvx get -f .env.test FOO (期待値: from-test) ---"
		dotenvx get -f .env.test FOO
		echo "--- dotenvx get -f .env.local FOO (期待値: from-local) ---"
		dotenvx get -f .env.local FOO
	' 2>&1
}
measure M3 "DOTENV_PRIVATE_KEY_LOCAL + _TEST 同居時、-f .env.test が正しい鍵を選ぶか" m3_multikey


# =============================================================================
# M4: dotenvx 1.x で暗号化したファイルを 2.x が復号できるか
#
# 既存 4 repo は enclave-env の peer range ^1.63.0 下で運用中で、runtime-base は
# dotenvx 2.x (Dockerfile の DOTENVX_VERSION) を焼く。1.x で暗号化された .env.* が
# 2.x でそのまま読めるかが移行可否を左右する。
#
# 暗号化はコンテナ外で npx @dotenvx/dotenvx@1.75.1 を使って行うので、Node.js (npx)
# と npm レジストリへの到達性が前提。npx が無いホストでは SKIPPED として記録し、
# スクリプト自体は止めない。
# =============================================================================
echo
echo "=== M4: dotenvx 1.x → 2.x 互換性 ==="

m4_legacy_decrypt() {
	if ! command -v npx >/dev/null 2>&1; then
		echo "SKIPPED: npx が見つからない (Node.js 未インストール)"
		return 0
	fi
	local dir out rc=0
	dir="$SCRATCH/m4-legacy"
	mkdir -p "$dir"
	(
		cd "$dir"
		printf 'FOO=legacy-value\n' >.env.legacy
		npx --yes @dotenvx/dotenvx@1.75.1 encrypt -f .env.legacy
	) >"$dir/encrypt.log" 2>&1 || rc=$?
	if [ "$rc" -ne 0 ]; then
		echo "FAILED: ランナー側での 1.75.1 暗号化に失敗 (rc=$rc): $(cat "$dir/encrypt.log")"
		return 0
	fi
	local key
	key="$(grep '^DOTENV_PRIVATE_KEY_LEGACY=' "$dir/.env.keys" | cut -d= -f2-)"
	if [ -z "$key" ]; then
		echo "FAILED: .env.keys に DOTENV_PRIVATE_KEY_LEGACY が見つからない: $(cat "$dir/.env.keys" 2>&1)"
		return 0
	fi
	# .env.keys は 2.x 側に持ち込まない (env var 経由の復号だけを見たいため。
	# .env.keys があると自動フォールバックで「env var が効いていなくても
	# 通ってしまう」誤検知になる)。
	rm -f "$dir/.env.keys" "$dir/encrypt.log"
	out="$(docker run --rm --user 1000:1000 -v "$dir:$dir:ro" -w "$dir" \
		-e DOTENV_PRIVATE_KEY_LEGACY="$key" \
		"$IMG" dotenvx get -f .env.legacy FOO 2>&1)" || rc=$?
	if [ "$rc" -eq 0 ] && [ "$out" = "legacy-value" ]; then
		echo "OK: 1.75.1 で暗号化したファイルを焼き込み版の 2.x が復号できた (FOO=$out)"
	else
		echo "FAILED (rc=$rc): $out"
	fi
}
measure M4 "dotenvx 1.75.1 で暗号化したファイルを焼き込み版の 2.x が DOTENV_PRIVATE_KEY_* env var で復号できるか" m4_legacy_decrypt


# =============================================================================
# M5: pnpm run 内側のローカル dotenvx に鍵が届くか
#
# `pnpm run <script>` は node_modules/.bin を PATH の先頭に積むので、プロジェクトが
# ローカルに dotenvx を持つと shim に勝つ。ここではローカル dotenvx として
# /opt/tools/bin/dotenvx (shim の実体そのもの) を node_modules/.bin へシンボリック
# リンクする。npm レジストリからの追加インストールなしに「ローカルにも実体の
# dotenvx がある」状況を再現する代用で、バイナリの出自は異なるが、PATH 解決と環境
# 変数の継承という見たい性質には影響しない。
# =============================================================================
echo
echo "=== M5: pnpm run 内側のローカル dotenvx への鍵到達 ==="

m5_pnpm_local_dotenvx() {
	# ケース B が /run/secrets へ書き込む (shim 経由の鍵注入) ため、m3_shimfile と同じ理由で --tmpfs /run:uid=... を明示する。
	docker run --rm --user 1000:1000 \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		"$IMG" sh -c '
		set -e
		mkdir -p /tmp/proj/node_modules/.bin
		ln -s /opt/tools/bin/dotenvx /tmp/proj/node_modules/.bin/dotenvx
		cd /tmp/proj
		cat > package.json <<PKGJSON
{"name":"m5-test","version":"0.0.0","scripts":{"deploy":"dotenvx run -f .env.test -- printenv FOO"}}
PKGJSON
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		key="$(grep "^DOTENV_PRIVATE_KEY_TEST=" .env.keys | cut -d= -f2-)"
		rm -f .env.keys

		echo "=== ケース A: pnpm deploy を直接呼ぶ (鍵はどこにも無い) ==="
		set +e
		out_a="$(pnpm run deploy 2>&1)"
		rc_a=$?
		set -e
		echo "rc=$rc_a"
		echo "$out_a"
		echo

		echo "=== ケース B: dotenvx run -f .env.test -- pnpm deploy (最上位に dotenvx、鍵は shim 経由) ==="
		mkdir -p /run/secrets
		printf "%s" "$key" > /run/secrets/DOTENV_PRIVATE_KEY_TEST
		set +e
		out_b="$(dotenvx run -f .env.test -- pnpm run deploy 2>&1)"
		rc_b=$?
		set -e
		echo "rc=$rc_b"
		echo "$out_b"
	' 2>&1
}
measure M5 "ケース A (直接 pnpm deploy、失敗が期待値) / ケース B (dotenvx run 経由、成功が期待値)" m5_pnpm_local_dotenvx


# =============================================================================
# M6: N-1 / N-2 が tmpfs 化で消えることの確認
#
# named volume での再現と、tmpfs にした場合の消滅の両方を測る。M6 全体を MEASURE
# として扱うのは、「tmpfs にすれば N-1 / N-2 が構造的に消える」が tmpfs の実装細部
# (compose の run ごとに本当にまっさらになるか等) に依存し、実際に踏まないと確定
# できないため。
# =============================================================================
echo
echo "=== M6: N-1 / N-2 と tmpfs 化 ==="

# --- N-1: ref 汚染 --------------------------------------------------------------
m6_n1_named_volume() {
	local proj="verify-m6-n1-$$" rc1=0 rc2=0 out2
	# --entrypoint: 素の entrypoint は named volume の /src を検出して checkout 前に
	# exit 1 するため、N-1 の再現 (1st run で打ったタグが 2nd run に残るか) に到達
	# できない。残したいのは「named volume だと穴が残る」ことの実測記録なので、自己
	# 検査の対象パスだけを番兵へ差し替えたコピーを使う (ENTRYPOINT_NO_TMPFS_CHECK の
	# コメント。防壁自体が効くことは A35 が別途 assert する)。
	compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod sh -c "git tag v9.9.9 $TEST_COMMIT2" <<<"FOO=bar" >/dev/null 2>&1 || rc1=$?
	# PROD_ALLOW_MUTABLE_REF=1: この測定は GIT_REF にタグ (v9.9.9) を渡して成立するが、
	# entrypoint は完全な commit sha 以外を既定で拒否するので、ref 解決に到達せず
	# 「rc=1」だけが残る。tmpfs 側は期待どおりの rc に見えてしまう — 意図した経路を
	# 通らずに期待値と一致する偽の合格になる。脱出口を明示して tag 経路を実際に通す。
	# `-e` はコンテナの env に効く (compose ファイルの ${...} 補間とは別経路で、
	# パース時点を過ぎていても間に合う)。
	out2="$(compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "v9.9.9" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-e PROD_ALLOW_MUTABLE_REF=1 \
		-T --rm prod cat file.txt <<<"FOO=bar" 2>&1)" || rc2=$?
	compose_down "$SCRATCH/compose-current.yaml" "$proj"
	echo "1st run (commit1 を checkout 後、ローカルタグ v9.9.9 を commit2 に打つ): rc=$rc1"
	echo "2nd run (同じ volume、GIT_REF=v9.9.9、PROD_ALLOW_MUTABLE_REF=1): rc=$rc2 file.txt=$out2"
	echo "  読み方: file.txt が world なら汚染された ref (commit2) が解決された = N-1 再現。"
	echo "  hello (commit1) なら再現せず。'must be a full 40-character commit sha' が出ていたら"
	echo "  脱出口が届いておらず、この測定は N-1 を測れていない。"
}
measure_git M6 "named volume 再利用: ref 汚染 (N-1) が再現するか" m6_n1_named_volume

m6_n1_tmpfs() {
	local proj="verify-m6-n1-tmpfs-$$" rc1=0 rc2=0 out2
	# exec なしの compose-src-tmpfs.yaml だと /src noexec 自己検査で 1st run の checkout
	# 前に落ち、「tag を打った後の 2nd run で state が消えているか」に到達できない。
	# exec 付きの compose-src-tmpfs-exec.yaml を使う。
	compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c "git tag v9.9.9 $TEST_COMMIT2" <<<"FOO=bar" >/dev/null 2>&1 || rc1=$?
	# PROD_ALLOW_MUTABLE_REF=1: m6_n1_named_volume と同じ理由。tmpfs 側は特に紛らわしく、
	# ゲートで落ちても「rc=1」になって期待値と一致して見える。
	out2="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "v9.9.9" \
		-e PROD_ALLOW_MUTABLE_REF=1 \
		-T --rm prod cat file.txt <<<"FOO=bar" 2>&1)" || rc2=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	echo "1st run: rc=$rc1"
	echo "2nd run (GIT_REF=v9.9.9、PROD_ALLOW_MUTABLE_REF=1。tmpfs なので /src は毎回まっさら): rc=$rc2 out=$out2"
	echo "  読み方: 'does not resolve to a commit' で落ちていれば、前回のタグが残っておらず"
	echo "  fail-closed になった = tmpfs 化が効いている。file.txt の中身が出ていたらタグが"
	echo "  残っている。'must be a full 40-character commit sha' なら脱出口が届いていない。"
}
measure_git M6 "tmpfs /src: ref 汚染 (N-1) が消えるか" m6_n1_tmpfs

# --- N-2: .git/config 持続 (core.fsmonitor) --------------------------------------
m6_n2_named_volume() {
	local proj="verify-m6-n2-$$" rc1=0 rc2=0 out2
	# --entrypoint: m6_n1_named_volume と同じ理由 (tmpfs 自己検査の迂回)。N-2 は
	# entrypoint 自身の fetch/checkout/reset/clean が仕込まれた fsmonitor を起動させるかを
	# 見るので、entrypoint を外す形では迂回できない。
	compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod git config core.fsmonitor 'sh -c "echo FSMONITOR_RAN >> /tmp/fsmonitor-marker; exit 1"' \
		<<<"FOO=bar" >/dev/null 2>&1 || rc1=$?
	out2="$(compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod cat /tmp/fsmonitor-marker <<<"FOO=bar" 2>&1)" || rc2=$?
	compose_down "$SCRATCH/compose-current.yaml" "$proj"
	echo "1st run (core.fsmonitor をローカルに仕込む): rc=$rc1"
	echo "2nd run (同じ GIT_REF で再実行。entrypoint 自身の fetch/checkout/reset/clean が fsmonitor を起動させたか): rc=$rc2 marker=$out2"
}
measure_git M6 "named volume 再利用: core.fsmonitor 持続 (N-2) が再現するか" m6_n2_named_volume

m6_n2_tmpfs() {
	local proj="verify-m6-n2-tmpfs-$$" rc1=0 rc2=0 out2
	# m6_n1_tmpfs と同じ理由で exec 付きの compose-src-tmpfs-exec.yaml を使う。
	compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod git config core.fsmonitor 'sh -c "echo FSMONITOR_RAN >> /tmp/fsmonitor-marker; exit 1"' \
		<<<"FOO=bar" >/dev/null 2>&1 || rc1=$?
	out2="$(compose_run "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c 'grep -c fsmonitor /src/.git/config 2>/dev/null || echo "0 (fresh .git/config)"' \
		<<<"FOO=bar" 2>&1)" || rc2=$?
	compose_down "$SCRATCH/compose-src-tmpfs-exec.yaml" "$proj"
	echo "1st run: rc=$rc1"
	echo "2nd run (tmpfs なので /src は毎回まっさらのはず): rc=$rc2 fsmonitor 設定の有無=$out2"
}
measure_git M6 "tmpfs /src: core.fsmonitor 持続 (N-2) が消えるか" m6_n2_tmpfs

# credential.helper 経由の GH_TOKEN 窃取の試み。file:// transport は認証を必要としない
# ので、git がそもそも credential.helper を呼ばない可能性が高い。試みた内容と結果を
# そのまま記録する。
m6_n2_credential_helper() {
	local proj="verify-m6-n2-cred-$$" rc1=0 rc2=0 out2
	# --entrypoint: m6_n1_named_volume と同じ理由 (tmpfs 自己検査の迂回)。
	compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod git config credential.helper '!cat /run/secrets/GH_TOKEN > /src/.stolen-token 2>/dev/null; echo done' \
		<<<"FOO=bar" >/dev/null 2>&1 || rc1=$?
	out2="$(compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		--entrypoint "$ENTRYPOINT_NO_TMPFS_CHECK" \
		-T --rm prod sh -c 'if [ -f /src/.stolen-token ]; then cat /src/.stolen-token; else echo NOT_PRESENT; fi' \
		<<<"$(printf 'GH_TOKEN=dummy-gh-token\nFOO=bar\n')" 2>&1)" || rc2=$?
	compose_down "$SCRATCH/compose-current.yaml" "$proj"
	echo "1st run (credential.helper に窃取コマンドを仕込む): rc=$rc1"
	echo "2nd run (GH_TOKEN 付きで再実行): rc=$rc2 result=$out2"
	echo "注記: file:// はホスト上のパスへの直接アクセスであり認証を要求しないため、git が credential.helper 自体を呼ばない可能性が高い。上記はその前提込みの生の観測結果。"
}
measure_git M6 "named volume 再利用: credential.helper 経由の GH_TOKEN 窃取の試み" m6_n2_credential_helper

# --- git: github.com の credential helper 固定 (実イメージでの確認) --------------
#
# 仕組みは Dockerfile の ENV GIT_CONFIG_COUNT の直上。打ち消しと積み直しのロジック
# そのものは tests/git-credential.test.sh が docker なしで見ている。ここで見るのは
# 「実際にビルドされたイメージの ENV にそれが載っていて、実効値が自前 helper 1 本に
# なっているか」で、ENV 行が消えたり別のレイヤで上書きされたりしたら落ちる。VS Code が
# 書くのと同じ形 (global の generic な helper) をコンテナ内で再現してから確認する。
#
# shellcheck disable=SC2016 # $(...) と "$..." はコンテナ内の sh に評価させる。
m6_credential_reset() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		printf "#!/bin/sh\nexit 0\n" > /tmp/vscode-helper.sh
		chmod +x /tmp/vscode-helper.sh
		git config --global credential.helper /tmp/vscode-helper.sh
		echo "ENV=[$(env | grep ^GIT_CONFIG_ | sort | tr "\n" " ")]"
		echo "github.com (固定あり)=[$(git config --get-urlmatch credential.helper https://github.com)]"
		echo "github.com (否定対照: ENV を外す)=[$(env -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 -u GIT_CONFIG_KEY_1 -u GIT_CONFIG_VALUE_1 git config --get-urlmatch credential.helper https://github.com)]"
		echo "gitlab.com (打ち消しは URL 限定)=[$(git config --get-urlmatch credential.helper https://gitlab.com)]"
	'
}
measure M6 "github.com の credential helper 固定がイメージに載っているか" m6_credential_reset

# shellcheck disable=SC2016 # 同上。
a6_credential_reset() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		printf "#!/bin/sh\nexit 0\n" > /tmp/vscode-helper.sh
		chmod +x /tmp/vscode-helper.sh
		git config --global credential.helper /tmp/vscode-helper.sh
		[ "$(git config --get-urlmatch credential.helper https://github.com)" = /usr/local/bin/git-credential-gh-token ] || exit 1
		[ "$(env -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 -u GIT_CONFIG_KEY_1 -u GIT_CONFIG_VALUE_1 git config --get-urlmatch credential.helper https://github.com)" = /tmp/vscode-helper.sh ] || exit 2
		[ "$(git config --get-urlmatch credential.helper https://gitlab.com)" = /tmp/vscode-helper.sh ] || exit 3
	'
}
assert M6 "github.com の helper が自前 1 本になり、否定対照 (ENV なし) と他ホストでは VS Code 相当が残る" a6_credential_reset

# トークンが無いときに helper が連鎖ごと止めること。helper が「答えない」だけだと
# git は次の helper や GIT_ASKPASS へフォールスルーして、そこで成功しうる。prod
# container は /run/secrets/GH_TOKEN が無い状態で起動できるので、そのまま
# `git credential fill` を流して quit=1 の効果を見る。GIT_ASKPASS には「答えてしまう」
# ものを置き、それが呼ばれないことまで確かめる。
#
# shellcheck disable=SC2016 # 同上。
a6_credential_quit() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		printf "#!/bin/sh\necho ASKPASS_RAN >> /tmp/log\necho host-pw\n" > /tmp/askpass.sh
		chmod +x /tmp/askpass.sh
		: > /tmp/log
		printf "protocol=https\nhost=github.com\n\n" | GIT_ASKPASS=/tmp/askpass.sh git credential fill > /tmp/out 2>/tmp/err
		[ $? -ne 0 ] || exit 1
		grep -q "told us to quit" /tmp/err || exit 2
		[ ! -s /tmp/log ] || exit 3
		grep -q "^password=" /tmp/out && exit 4
		exit 0
	'
}
assert M6 "GH_TOKEN 不在時、helper が quit=1 で連鎖を止め askpass へ落ちない" a6_credential_quit

# 固定が黙って外れたときに気づける側 (git-auth-check) も、実イメージで「実効 helper の
# パスと、イメージ固定の生死を常に1行報告する」ことを見る。イメージが焼く GIT_CONFIG_*
# が実際に効いていることを確認できる唯一の経路でもあるので、GIT_CONFIG_* を落とした
# 状態も併せて叩く。
#
# shellcheck disable=SC2016 # 同上。
a6_auth_check() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		printf "#!/bin/sh\nexit 0\n" > /tmp/vscode-helper.sh
		chmod +x /tmp/vscode-helper.sh
		git config --global credential.helper /tmp/vscode-helper.sh
		alive="$(git-auth-check 2>&1)"
		[ -n "$alive" ] || exit 1
		printf "%s\n" "$alive" | grep -q "git-credential-gh-token" || exit 2
		printf "%s\n" "$alive" | grep -q "alive" || exit 3
		broken="$(env -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 -u GIT_CONFIG_KEY_1 -u GIT_CONFIG_VALUE_1 git-auth-check 2>&1)"
		printf "%s\n" "$broken" | grep -q "broken" || exit 4
	'
}
assert M6 "git-auth-check が実効 helper のパスと固定の生死を常に1行報告する" a6_auth_check

# --- git 設定優先順位 ------------------------------------------------------------
m6_hookspath_precedence() {
	# `git -C /src` で対象リポジトリを明示する。docker_prod_run (docker run) は compose の
	# working_dir: /src を経由しないので、exec された "$@" のカレントディレクトリは
	# イメージの既定 WORKDIR のままで、git repo ではない。
	#
	# 測りたいのは「/src/.git/config (local スコープ) に core.hooksPath を書いたとき、
	# イメージの /etc/gitconfig (system スコープ。A3 が /usr/local/share/git-hooks と
	# 確定させている) の値を上書きするか」。実効値 (--get) と、どのスコープの値が
	# 並んでいるか (--show-origin --get-all) の両方を出力する。
	#
	# SC2016: 単引用符は意図的。この $(...) はコンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	docker_prod_run "file://$TEST_BARE_DIR" "$TEST_COMMIT" "FOO=bar" \
		sh -c 'git -C /src config core.hooksPath /tmp/local-hooks &&
			echo "effective (git -C /src config --get core.hooksPath): $(git -C /src config --get core.hooksPath)" &&
			echo "--- git -C /src config --show-origin --get-all core.hooksPath ---" &&
			git -C /src config --show-origin --get-all core.hooksPath'
}
measure_git M6 "/src/.git/config の core.hooksPath がシステム設定 (/etc/gitconfig) を上書きするか" m6_hookspath_precedence

# =============================================================================
# M7: 匿名 volume の削除 (参考測定)
#
# /src は tmpfs にすると決まっていて実運用への影響は無いが、記録として測る。
# compose-anon.yaml は GIT_REPO / GIT_REF も prod-entrypoint.sh も使わない最小構成
# (匿名 volume ひとつだけを持つ)。
# =============================================================================
echo
echo "=== M7: 匿名 volume の削除 ==="

# run 前後の volume 数だけを見ると、compose run が (mount 不備等で) 起動に失敗した
# 場合に「作られなかった」のか「作られて --rm で消えた」のか区別できない。そこで
# (1) compose-anon.yaml の entrypoint を sleep に差し替えて run 中に観測できる時間を
# 作り、(2) run 前後で volume 名の集合を diff して「増えた名前」を特定し、(3) その
# 名前が sleep 終了後に消えているかを見る。compose run 自体の rc も必ず記録する。
m7_anon_volume_cleanup() {
	local proj="verify-m7-$$" run_rc=0 cid stderr_file before_vols during_vols final_vols created tries
	before_vols="$(docker volume ls -q | sort)"
	stderr_file="$SCRATCH/m7-run-stderr-$$.log"
	# compose-anon.yaml の既定 entrypoint (["true"]) は起動直後に終了し、-d の戻りを
	# 待つ頃には --rm で消えていて「作られた」ことを観測できない。--entrypoint sleep で
	# 上書きして観測用の時間を作る。標準出力 (コンテナ ID) と標準エラー (警告等) は
	# 混ぜない — 混ぜると $cid にコンテナ ID 以外の行が入り、後段の `docker wait "$cid"` が
	# 壊れる。
	#
	# compose-anon.yaml は GIT_REPO / GIT_REF を参照しないので compose_run には空文字列
	# を渡す。
	cid="$(compose_run "$SCRATCH/compose-anon.yaml" "$proj" "" "" \
		-d --rm --entrypoint sleep prod 5 2>"$stderr_file")" || run_rc=$?
	if [ "$run_rc" -ne 0 ]; then
		compose_down "$SCRATCH/compose-anon.yaml" "$proj"
		echo "HARNESS ERROR: docker compose -f $SCRATCH/compose-anon.yaml run -d --rm --entrypoint sleep prod 5 の起動に失敗 (rc=$run_rc): $(cat "$stderr_file" 2>/dev/null) $cid"
		return 0
	fi
	during_vols="$(docker volume ls -q | sort)"
	created="$(comm -13 <(printf '%s\n' "$before_vols") <(printf '%s\n' "$during_vols") | head -1)"
	# sleep 5 の終了 (--rm がコンテナと専有 volume を片付けるタイミング) を待つ。
	# docker wait は --rm の後片付け完了までは保証しない可能性があるので、volume 消滅を
	# 数回ポーリングして確認する。
	docker wait "$cid" >/dev/null 2>&1 || true
	tries=0
	while :; do
		final_vols="$(docker volume ls -q | sort)"
		if [ -z "$created" ] || ! printf '%s\n' "$final_vols" | grep -qxF "$created"; then
			break
		fi
		tries=$((tries + 1))
		[ "$tries" -ge 20 ] && break
		sleep 0.5
	done
	compose_down "$SCRATCH/compose-anon.yaml" "$proj"
	echo "compose run (-d --rm --entrypoint sleep prod 5) rc=$run_rc"
	if [ -z "$created" ]; then
		echo "run 中に新しい volume が確認できなかった (作成そのものを観測できなかった)"
	elif printf '%s\n' "$final_vols" | grep -qxF "$created"; then
		echo "run 中に作られた匿名 volume ($created) が run 後も残っている (削除されていない)"
	else
		echo "run 中に作られた匿名 volume ($created) は run 後に削除された"
	fi
}
measure M7 "docker compose run --rm が匿名 volume を削除するか" m7_anon_volume_cleanup


# =============================================================================
# M8: 復号失敗を非ゼロ終了にする手段があるか (MEASURE)
#
# M5 ケース A の実測で、鍵がどこにも無い状態の `dotenvx run -f .env.test --
# printenv FOO` は rc=0 のまま "encrypted:..." という暗号文リテラルを値として注入
# する (secret の欠落が沈黙した成功になる)。dotenvx 側にそれを防ぐ手段が何用意
# されているかを MEASURE する。pass/fail は判定せず、対処は測定結果を見て決める
# (README「`--strict` / `--no-armor` はイメージ側で強制しない」)。
# =============================================================================
echo
echo "=== M8: 復号失敗を非ゼロ終了にする手段があるか (MEASURE) ==="

m8_run_help() {
	docker run --rm --user 1000:1000 "$IMG" dotenvx run --help
}
measure M8 "dotenvx run --help の全文 (--strict 等のフラグの有無を確認する)" m8_run_help

# M5 ケース A ("鍵はどこにも無い") と同じ条件を pnpm の足場なしで再現する (見たいのは --strict の有無で rc が変わるかだけ)。
m8_strict_case_a() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		rm -f .env.keys
		set +e
		out="$(dotenvx run --strict -f .env.test -- printenv FOO 2>&1)"
		rc=$?
		set -e
		echo "rc=$rc"
		echo "$out"
	' 2>&1
}
measure M8 "鍵なしで dotenvx run --strict -f .env.test -- printenv FOO を実行したときの rc" m8_strict_case_a

m8_get_no_key() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		rm -f .env.keys
		set +e
		out="$(dotenvx get -f .env.test FOO 2>&1)"
		rc=$?
		set -e
		echo "rc=$rc"
		echo "$out"
	' 2>&1
}
measure M8 "鍵なしで dotenvx get -f .env.test FOO を実行したときの rc と出力" m8_get_no_key

# 呼び出し側が rc に頼らず、注入された値そのもの ("encrypted:" 接頭辞)
# を見て復号失敗を検出できるかの確認。
m8_caller_detects_prefix() {
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		cd /tmp
		printf "FOO=bar\n" > .env.test
		/opt/tools/bin/dotenvx encrypt -f .env.test >/dev/null
		rm -f .env.keys
		set +e
		dotenvx run -f .env.test -- sh -c "case \"\$FOO\" in encrypted:*) exit 1 ;; esac"
		rc=$?
		set -e
		echo "rc=$rc (1 なら呼び出し側で encrypted: 接頭辞を検出して失敗にできたことを意味する)"
	' 2>&1
}
measure M8 "呼び出し側が注入値の encrypted: 接頭辞で復号失敗を検出できるか" m8_caller_detects_prefix

# =============================================================================
# A36: secret の置き場 (/run) が tmpfs でない構成で何が起きるか
#
# entrypoint の tmpfs 自己検査は /src と「secret を書く先の親」の 2 つを見る。/src 側
# は A35 が押さえる。/run 側は、`read_only: true` と /run への bind mount の併用が
# 受理され、uid 1000 が `mkdir -p /run/secrets` や secret の書き込みに先に失敗せず
# 自己検査まで届くかが問題になる。実測で、read_only との併用は受理され、uid 1000 は
# 0777 の bind mount 先に書けて、自己検査まで到達した:
#
#   prod-entrypoint: /run is not a tmpfs: fstype=ext4
#   prod-entrypoint:   mount line: /dev/root /run ext4 rw,relatime,... 0 0
#
# 当初は MEASURE として生の rc と出力を記録し (推測で ASSERT を書くと、別の理由で
# 落ちているものを「防壁が効いた」と誤読する)、出力に "is not a tmpfs" を含む
# 昇格条件を満たしたので ASSERT に上げた。measure のままだと、この経路が壊れても
# 記録に残るだけで CI が緑になる。
#
# fetch 依存ではない (自己検査は fetch より前) ので、A11 / A17 と同じく preflight
# ゲートの対象にしない = assert_git ではなく assert を使う。
# =============================================================================
echo
echo "=== A36: /run が tmpfs でない構成 ==="

a36_run_not_tmpfs_rejected() {
	local proj="verify-a36-$$" rc=0 out
	out="$(compose_run "$SCRATCH/compose-run-volume.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod true <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-run-volume.yaml" "$proj"
	# 「落ちた」だけでは通さない。別の理由 (compose の起動エラー、mkdir の Permission
	# denied) で落ちたのを「防壁が効いた」と誤読しないよう、自己検査のメッセージが
	# 出ていることまで確認し、失敗時は実際の出力を出す。
	if [ "$rc" -eq 0 ]; then
		echo "secret の置き場が tmpfs でないのに entrypoint が完走した (rc=0)。出力:" >&2
		echo "$out" >&2
		return 1
	fi
	case "$out" in
	*"is not a tmpfs"*) return 0 ;;
	esac
	echo "非ゼロ終了はしたが、自己検査のメッセージ ('is not a tmpfs') が無い。" >&2
	echo "別の理由 (compose の起動エラー / mkdir の権限) で落ちた可能性がある。rc=$rc 出力:" >&2
	echo "$out" >&2
	return 1
}
assert A36 "secret の置き場が tmpfs でない構成で entrypoint が非ゼロ終了し、tmpfs でないことを名指しする [compose-run-volume.yaml。自己検査は fetch より前なので harness preflight とは無関係]" a36_run_not_tmpfs_rejected

# =============================================================================
# ASSERT: 確定している性質。落ちたらスクリプトは最後に非ゼロ終了する。
# 測定結果 (M1〜M8) に依存しないものだけをここに置く。
# =============================================================================
echo
echo "=== ASSERT ==="

a1_path_resolution() {
	docker run --rm "$IMG" sh -c '
		[ "$(command -v dotenvx)" = /usr/local/bin/dotenvx ] &&
		[ "$(command -v wrangler)" = /usr/local/bin/wrangler ] &&
		[ "$(command -v gh)" = /usr/local/bin/gh ]
	'
}
assert A1 "PATH 解決が shim (/usr/local/bin/{dotenvx,wrangler,gh}) に当たる" a1_path_resolution

a2_shim_passthrough() {
	docker run --rm "$IMG" sh -c '[ ! -e /run/secrets ] && dotenvx --version'
}
assert A2 "/run/secrets 不在時に shim が素通しする (dotenvx --version が動く)" a2_shim_passthrough

a3_hookspath_system() {
	docker run --rm "$IMG" sh -c '[ "$(git config --system --get core.hooksPath)" = /usr/local/share/git-hooks ]'
}
assert A3 "git config --system --get core.hooksPath が /usr/local/share/git-hooks を返す" a3_hookspath_system

a4_executable_bits() {
	docker run --rm "$IMG" sh -c 'test -x /usr/local/bin/prod-entrypoint.sh && test -x /usr/local/share/git-hooks/pre-commit'
}
assert A4 "prod-entrypoint.sh と pre-commit hook が実行可能" a4_executable_bits

a37_agent_brief_baked() {
	local src="$REPO_ROOT/images/shared/egress-guard/docs/agent-brief.md"
	docker run --rm "$IMG" cat /usr/share/doc/egress-guard/agent-brief.md | cmp -s - "$src" &&
		docker run --rm "$IMG" sh -c '
			[ "$(stat -c %a:%U:%G /usr/share/doc/egress-guard/agent-brief.md)" = "644:root:root" ] &&
			[ ! -x /usr/share/doc/egress-guard/agent-brief.md ]
		'
}
assert A37 "/usr/share/doc/egress-guard/agent-brief.md がソースと同一の内容で、root 所有・実行可能でない" a37_agent_brief_baked

a5_secrets_mode_tmpfs() {
	# SC2016: 単引用符は意図的。$(...) はコンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	docker_prod_run "file://$TEST_BARE_DIR" "$TEST_COMMIT" "FOO=bar" \
		sh -c '[ "$(stat -c %a /run/secrets/FOO)" = "600" ] && mount | grep -Eq "(^| )/run type tmpfs| on /run type tmpfs"'
}
assert_git A5 "entrypoint 実行後、/run/secrets/<VAR> が mode 600 で tmpfs 上にある [docker_prod_run: --read-only --tmpfs uid= 形]" a5_secrets_mode_tmpfs

# docker inspect の出力全文 (Config.Env / Mounts を含む JSON 全体) に secret の値
# そのものが現れないことを、marker 文字列の grep で確認する。jq を使わないのは
# macOS ホストに既定で入っていないため。--rm を使わず docker create/start/inspect/rm
# を手動で行うのは、コンテナ終了後に inspect する必要があるため。
a6_no_secret_in_inspect() {
	local cid marker create_out create_rc=0 start_out start_rc=0 \
		inspect_out inspect_rc=0 rm_out rm_rc=0
	marker="A6MARKERVALUE_$$"

	# `docker create` に -i/--interactive が要る。コンテナの STDIN が開いているかは
	# create (もしくは run) 時点で固定され、後段の `docker start -ai` の -i は「開いて
	# いる STDIN に attach する」だけなので、create 時点で閉じていると pipe した
	# secrets が届かず即 EOF になり、entrypoint が "no secrets received on stdin" で
	# exit 1 する。
	# /src:exec: docker_prod_run() 冒頭のコメントと同じ理由。--entrypoint で
	# prod-entrypoint.sh を明示しているので、noexec のままだと secrets 取込直後の
	# 自己検査で start が非ゼロ終了し、検証したい「inspect に secret が漏れないこと」
	# まで到達できない。
	create_out="$(docker create \
		--read-only --user 1000:1000 --interactive \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		--tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
		--tmpfs /out:uid=1000,gid=1000,mode=0755 \
		--tmpfs /home/node:uid=1000,gid=1000,mode=0755 \
		--tmpfs /src:exec,uid=1000,gid=1000,mode=0755 \
		--ulimit core=0 \
		-v "$SCRATCH:$SCRATCH:ro" \
		-e GIT_REPO="file://$TEST_BARE_DIR" -e GIT_REF="$TEST_COMMIT" \
		-e GIT_CONFIG_GLOBAL="$SAFE_GITCONFIG" \
		--entrypoint /usr/local/bin/prod-entrypoint.sh \
		"$IMG" true 2>&1)" || create_rc=$?
	if [ "$create_rc" -ne 0 ]; then
		echo "docker create failed (rc=$create_rc): $create_out" >&2
		return 1
	fi
	cid="$create_out"

	# `docker start -ai` は attach + interactive で、プロセスの終了まで同期的に
	# ブロックするので、inspect が entrypoint の完走を待たずに行われることはない。
	# start の出力は握りつぶさず、失敗時に何が起きたかを残す。
	start_out="$(printf 'FOO=bar\nDOTENV_PRIVATE_KEY_TEST=%s\n' "$marker" | docker start -ai "$cid" 2>&1)" || start_rc=$?

	inspect_out="$(docker inspect "$cid" 2>&1)" || inspect_rc=$?
	rm_out="$(docker rm -f "$cid" 2>&1)" || rm_rc=$?

	if [ "$start_rc" -ne 0 ]; then
		echo "docker start -ai failed (rc=$start_rc): $start_out" >&2
		return 1
	fi
	if [ "$inspect_rc" -ne 0 ]; then
		echo "docker inspect failed (rc=$inspect_rc): $inspect_out" >&2
		return 1
	fi
	if [ "$rm_rc" -ne 0 ]; then
		echo "docker rm -f failed (rc=$rm_rc): $rm_out (secrets check was still performed)" >&2
	fi

	if printf '%s' "$inspect_out" | grep -qF "$marker"; then
		# secret 値そのものは出力しない。何行目に現れたかだけ示す。
		local hit_line
		hit_line="$(printf '%s' "$inspect_out" | grep -nF "$marker" | head -1 | cut -d: -f1)"
		echo "secret marker found in 'docker inspect' output at line $hit_line (value withheld)" >&2
		return 1
	fi
	return 0
}
assert_git A6 "docker inspect の Config.Env / Mounts に secret 値が一切現れない [docker create: --read-only --tmpfs uid= 形、手動 start/inspect/rm]" a6_no_secret_in_inspect

# a7〜a9: entrypoint は stdin のパースに入る前に無条件で `mkdir -p /run/secrets` する。
# --tmpfs /run:uid=... を与えないと素の /run は root:root 755 相当で、既定 USER
# (uid 1000) の mkdir が Permission denied で落ちる。rc は非ゼロになるので assert は
# どのみち "ok" になるが、検証したいのはパース失敗の経路であって mkdir の権限エラー
# ではないので、書き込み可能な /run を明示して意図した経路を通す。
a7_empty_stdin_fails() {
	local rc=0
	printf '' | docker run --rm -i \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		-e GIT_REPO=unused -e GIT_REF=unused \
		--entrypoint /usr/local/bin/prod-entrypoint.sh \
		"$IMG" true >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A7 "stdin が空のとき entrypoint が非ゼロ終了する [docker run: --tmpfs /run:uid= 形、既定 USER (node)]" a7_empty_stdin_fails

a8_empty_value_fails() {
	local rc=0
	printf 'KEY=""\n' | docker run --rm -i \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		-e GIT_REPO=unused -e GIT_REF=unused \
		--entrypoint /usr/local/bin/prod-entrypoint.sh \
		"$IMG" true >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A8 'KEY="" を与えたとき entrypoint が非ゼロ終了する [docker run: --tmpfs /run:uid= 形、既定 USER (node)]' a8_empty_value_fails

a9_no_reflect_marker() {
	local marker out rc=0
	marker="A9MARKER_$$"
	out="$(printf '%s\n' "$marker" | docker run --rm -i \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		-e GIT_REPO=unused -e GIT_REF=unused \
		--entrypoint /usr/local/bin/prod-entrypoint.sh \
		"$IMG" true 2>&1)" || rc=$?
	[ "$rc" -ne 0 ] || return 1
	! printf '%s' "$out" | grep -qF "$marker"
}
assert A9 "パース失敗時の stderr に、与えた目印文字列 (secret 相当) が現れない [docker run: --tmpfs /run:uid= 形、既定 USER (node)]" a9_no_reflect_marker

a10_gh_token_removed() {
	docker_prod_run "file://$TEST_BARE_DIR" "$TEST_COMMIT" "$(printf 'GH_TOKEN=dummy\nFOO=bar\n')" \
		sh -c '[ ! -e /run/secrets/GH_TOKEN ]'
}
assert_git A10 "checkout 後に /run/secrets/GH_TOKEN が存在しない [docker_prod_run: --read-only --tmpfs uid= 形]" a10_gh_token_removed

a11_missing_git_ref_fails() {
	local rc=0
	env -u GIT_REF GIT_REPO="file://$TEST_BARE_DIR" \
		docker compose -f "$SCRATCH/compose-current.yaml" -p "verify-a11-$$" \
		run -T --rm prod true <<<"FOO=bar" >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A11 "GIT_REF 未指定で docker compose run が失敗する [compose-current.yaml。compose のパース時点 (\${GIT_REF:?}) で落ちるため harness preflight とは無関係]" a11_missing_git_ref_fails

a12_logging_none_stdout() {
	local out marker
	marker="A12MARKER_$$"
	out="$(docker run --rm --log-driver none "$IMG" echo "$marker" 2>&1)"
	printf '%s' "$out" | grep -qF "$marker"
}
assert A12 "logging: driver: none でもアタッチ時に stdout が手元に出る" a12_logging_none_stdout

a13_ulimit_core_zero() {
	local out
	out="$(docker run --rm --ulimit core=0 "$IMG" sh -c 'ulimit -c')"
	[ "$out" = "0" ]
}
assert A13 "ulimits: core: 0 下で 'ulimit -c' が 0 を返す" a13_ulimit_core_zero

a14_precommit_rejects_plaintext_env() {
	local rc=0
	docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		mkdir -p /tmp/repo && cd /tmp/repo
		git init -q
		git config user.email t@example.com
		git config user.name t
		printf "FOO=bar\n" > .env
		git add .env
		git commit -q -m test
	' >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A14 "core.hooksPath 下で平文 .env の commit が拒否される" a14_precommit_rejects_plaintext_env

a15_husky_chain_runs() {
	local out rc=0
	out="$(docker run --rm --user 1000:1000 -e HOME=/tmp "$IMG" sh -c '
		set -e
		mkdir -p /tmp/repo/.husky && cd /tmp/repo
		git init -q
		git config user.email t@example.com
		git config user.name t
		printf "#!/bin/sh\necho HUSKY_HOOK_RAN\n" > .husky/pre-commit
		chmod +x .husky/pre-commit
		printf "hello\n" > README.md
		git add README.md .husky/pre-commit
		git commit -q -m test
	' 2>&1)" || rc=$?
	[ "$rc" -eq 0 ] || return 1
	printf '%s' "$out" | grep -q "HUSKY_HOOK_RAN"
}
assert A15 ".husky/pre-commit を置いたリポジトリで、チェーン先の hook が実行される" a15_husky_chain_runs

a16_recovers_from_leftover() {
	# /src:exec: docker_prod_run() 冒頭のコメントと同じ理由。leftover を仕込んだ後
	# `exec /usr/local/bin/prod-entrypoint.sh` するので、noexec のままだと自己検査で
	# 即 exit 1 し、検証したい「/src 非空・.git 無しの状態からの復帰」に到達できない。
	docker run --rm -i \
		--read-only --user 1000:1000 \
		--tmpfs /run:uid=1000,gid=1000,mode=0755 \
		--tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
		--tmpfs /out:uid=1000,gid=1000,mode=0755 \
		--tmpfs /home/node:uid=1000,gid=1000,mode=0755 \
		--tmpfs /src:exec,uid=1000,gid=1000,mode=0755 \
		--ulimit core=0 \
		-v "$SCRATCH:$SCRATCH:ro" \
		-e GIT_REPO="file://$TEST_BARE_DIR" -e GIT_REF="$TEST_COMMIT" \
		-e GIT_CONFIG_GLOBAL="$SAFE_GITCONFIG" \
		--entrypoint sh \
		"$IMG" -c '
			mkdir -p /src/leftover-dir &&
			echo leftover > /src/leftover-file &&
			exec /usr/local/bin/prod-entrypoint.sh test -f /src/file.txt
		' <<<"FOO=bar"
}
assert_git A16 "entrypoint が /src 非空・.git 無しの状態から復帰できる [docker run: --read-only --tmpfs uid= 形一式]" a16_recovers_from_leftover

a17_prod_run_pipefail() {
	local fake_broker rc=0
	fake_broker="$SCRATCH/fake-broker-fail.sh"
	cat >"$fake_broker" <<'EOS'
#!/usr/bin/env bash
echo "fake broker: authorization denied" >&2
exit 7
EOS
	chmod +x "$fake_broker"
	PROD_COMPOSE_FILE="$SCRATCH/compose-current.yaml" \
		PROD_BROKER="$fake_broker" \
		GIT_REPO="file://$TEST_BARE_DIR" \
		GIT_REF="$TEST_COMMIT" \
		bash "$REPO_ROOT/host-tools/prod-run.sh" true >/dev/null 2>&1 || rc=$?
	# prod-run.sh は -p を付けず、project 名は compose ファイルのあるディレクトリ
	# から決まる。run --rm はネットワークを消さないので、同じ形で down する。
	if ! GIT_REPO=unused GIT_REF=unused \
		docker compose -f "$SCRATCH/compose-current.yaml" down -v >/dev/null 2>&1; then
		echo "verify-docker: A17 の compose down が失敗した。ネットワークが残っている可能性がある。" >&2
	fi
	[ "$rc" -ne 0 ]
}
assert A17 "broker (フェイク) が非ゼロ終了したとき、prod-run.sh 経由でパイプ全体が非ゼロ終了する [compose-current.yaml 経由 prod-run.sh。broker が secrets を一切渡さず失敗する経路のため harness preflight とは無関係]" a17_prod_run_pipefail

a18_home_empty_no_fallback() {
	docker run --rm --tmpfs /home/node:uid=1000,gid=1000,mode=0755 --user 1000:1000 -e HOME=/home/node "$IMG" \
		sh -c '[ -z "$(ls -A /home/node 2>/dev/null)" ] && [ ! -e /home/node/.config/gh ] && [ ! -e /home/node/.wrangler ]'
}
# SC2016: 説明文中の $HOME は展開させたくない文字どおりの文字列。
# shellcheck disable=SC2016
assert A18 '$HOME が tmpfs で空であり、fallback 資格情報 (~/.config/gh 等) が存在しない' a18_home_empty_no_fallback

# =============================================================================
# A19〜A34: 出荷 host-tools/compose.prod.yaml の構造検証 (docker が要る、jq を使う)
#
# compose_prod_config() / tmpfs_entries_or_fail() は上の「compose ファイル生成」節で
# 定義済み。ここでは 1 検査 1 assert() で並べる。bare repo は使わないので preflight
# (HARNESS_GIT_OK) には依存させず、常に assert() を使う。
# =============================================================================
# jq による構造検査の共通ヘルパ。
#
# 失敗時に「何を見たのか」を必ず stderr へ出す。`jq -e ... >/dev/null` だけだと
# 落ちた事実は分かっても実際の値が分からず、正規化形を推測し直す羽目になる。判定式
# と一緒に、失敗したときに表示する部分の jq パスを受け取る。
#
#   jq_check <判定式> <失敗時に表示する jq パス>
jq_check() {
	local expr="$1" show="$2" cfg
	cfg="$(compose_prod_config)" || {
		echo "docker compose config の実行に失敗した" >&2
		return 1
	}
	if printf '%s' "$cfg" | jq -e "$expr" >/dev/null 2>&1; then
		return 0
	fi
	printf '実際の値 (%s): %s\n' "$show" \
		"$(printf '%s' "$cfg" | jq -c "$show" 2>&1)" >&2
	return 1
}

a19_read_only_true() {
	jq_check '.services.prod.read_only == true' '.services.prod.read_only'
}
assert A19 "services.prod.read_only が true [docker compose config の解決結果]" a19_read_only_true

a20_user_1000_1000() {
	jq_check '.services.prod.user == "1000:1000"' '.services.prod.user'
}
assert A20 'services.prod.user が "1000:1000" [docker compose config の解決結果]' a20_user_1000_1000

a21_working_dir_src() {
	jq_check '.services.prod.working_dir == "/src"' '.services.prod.working_dir'
}
assert A21 "services.prod.working_dir が /src [docker compose config の解決結果]" a21_working_dir_src

a22_entrypoint_exact() {
	jq_check '.services.prod.entrypoint == ["/usr/local/bin/prod-entrypoint.sh"]' '.services.prod.entrypoint'
}
assert A22 'services.prod.entrypoint が ["/usr/local/bin/prod-entrypoint.sh"] [docker compose config の解決結果]' a22_entrypoint_exact

# `docker compose config` は ulimits の値 0 を落とす:
#
#   実際の値 (.services.prod.ulimits): {"core":{}}
#
# `core: 0` と書いてあるのに空オブジェクトになる (Go 側の omitempty がゼロ値を
# 落としているとみられる)。config の出力では「core が 0」と「core が未設定」を区別
# できず、値の検査はこの経路では原理的に不可能なので、ここでは「core キーが存在
# すること」= ulimits の指定がまるごと消えていないことだけを見る。
#
# 実効値が 0 であることは B5 で確認する — 出荷ファイル由来のコンテナを実際に起動して
# `ulimit -c` を読む。値を見たいなら挙動を見るしかない。
#
# 他の A 系検査がこの罠を踏まないのは、read_only は true、user / working_dir /
# logging.driver は文字列、entrypoint / tmpfs は配列で、いずれもゼロ値ではなく
# omitempty の対象にならないため。
a23_ulimits_core_present() {
	jq_check '(.services.prod.ulimits // {}) | has("core")' '.services.prod.ulimits'
}
assert A23 "services.prod.ulimits に core キーが存在する (値 0 は config が落とすため実効値は B5 で見る) [docker compose config の解決結果]" a23_ulimits_core_present

a24_logging_driver_none() {
	jq_check '.services.prod.logging.driver == "none"' '.services.prod.logging'
}
assert A24 'services.prod.logging.driver が "none" [docker compose config の解決結果]' a24_logging_driver_none

# A25〜A27: 「キーが存在しない」ではなく「実質的に空である」を見る。docker compose
# config は宣言していないキーにも既定の空コンテナ (例: トップレベル volumes: {}) を
# 補って出力する可能性があり、その場合 `has("volumes")` は常に true になって検査として
# 意味を失う。`(.volumes // {} | length) == 0` の形なら「キー自体が無い」「キーは
# あるが空」のどちらでも 0 になり、prod-src 等が復活した場合 (length > 0) だけを
# 検出できる。
a25_no_top_level_volumes() {
	local n
	n="$(compose_prod_config | jq '.volumes // {} | length')" || return 1
	[ "$n" = "0" ]
}
assert A25 "トップレベル volumes: が実質的に空 (/src を tmpfs にしたので無い。config が既定の空コンテナを補う場合に備え has() ではなく length で見る) [docker compose config の解決結果]" a25_no_top_level_volumes

a26_no_service_volumes() {
	local n
	n="$(compose_prod_config | jq '.services.prod.volumes // [] | length')" || return 1
	[ "$n" = "0" ]
}
assert A26 "services.prod.volumes が実質的に空 [docker compose config の解決結果]" a26_no_service_volumes

a27_no_secrets_anywhere() {
	local json svc_n top_n
	json="$(compose_prod_config)" || return 1
	svc_n="$(printf '%s' "$json" | jq '.services.prod.secrets // [] | length')"
	top_n="$(printf '%s' "$json" | jq '.secrets // {} | length')"
	[ "$svc_n" = "0" ] && [ "$top_n" = "0" ]
}
assert A27 "services.prod.secrets もトップレベル secrets: も実質的に空 (compose secrets は read_only と併用できないので使わない) [docker compose config の解決結果]" a27_no_secrets_anywhere

a28_tmpfs_five_mounts() {
	local entries paths
	entries="$(tmpfs_entries_or_fail)" || return 1
	paths="$(printf '%s' "$entries" | jq -c '[.[] | split(":")[0]] | sort')"
	[ "$paths" = '["/home/node","/out","/run","/src","/tmp"]' ]
}
assert A28 "services.prod.tmpfs に /src /run /tmp /out /home/node の 5 つが過不足なく揃っている [docker compose config の解決結果]" a28_tmpfs_five_mounts

# SC2016: 単引用符は意図的。$opts はこのスクリプトのシェルではなく jq の
# 文字列内挿で展開させる。
# shellcheck disable=SC2016
a29_tmpfs_src_has_exec() {
	local entries opts
	entries="$(tmpfs_entries_or_fail)" || return 1
	opts="$(printf '%s' "$entries" | jq -r '.[] | select(split(":")[0] == "/src") | (split(":")[1] // "")')"
	if [ -z "$opts" ]; then
		echo "/src の tmpfs エントリが見つからない: $entries" >&2
		return 1
	fi
	case ",$opts," in
	*,exec,*) return 0 ;;
	esac
	echo "/src の tmpfs オプションに exec が無い: $opts" >&2
	return 1
}
assert A29 "/src の tmpfs エントリに exec が含まれる (node_modules/.bin を動かすため) [docker compose config の解決結果]" a29_tmpfs_src_has_exec

a30_tmpfs_run_out_no_exec() {
	local entries run_opts out_opts
	entries="$(tmpfs_entries_or_fail)" || return 1
	run_opts="$(printf '%s' "$entries" | jq -r '.[] | select(split(":")[0] == "/run") | (split(":")[1] // "")')"
	out_opts="$(printf '%s' "$entries" | jq -r '.[] | select(split(":")[0] == "/out") | (split(":")[1] // "")')"
	if [ -z "$run_opts" ]; then
		echo "/run の tmpfs エントリが見つからない: $entries" >&2
		return 1
	fi
	if [ -z "$out_opts" ]; then
		echo "/out の tmpfs エントリが見つからない: $entries" >&2
		return 1
	fi
	case ",$run_opts," in
	*,exec,*)
		echo "/run の tmpfs オプションに exec が含まれる (noexec のままであるべき): $run_opts" >&2
		return 1
		;;
	esac
	case ",$out_opts," in
	*,exec,*)
		echo "/out の tmpfs オプションに exec が含まれる (noexec のままであるべき): $out_opts" >&2
		return 1
		;;
	esac
	return 0
}
assert A30 "/run と /out の tmpfs エントリに exec が含まれない (noexec のまま) [docker compose config の解決結果]" a30_tmpfs_run_out_no_exec

a31_tmpfs_all_uid_gid_1000() {
	local entries bad
	entries="$(tmpfs_entries_or_fail)" || return 1
	bad="$(printf '%s' "$entries" | jq -r '
		.[]
		| . as $e
		| ($e | split(":")[1] // "") as $opts
		| select((",\($opts)," | contains(",uid=1000,") | not) or (",\($opts)," | contains(",gid=1000,") | not))
		| $e
	')"
	if [ -n "$bad" ]; then
		echo "uid=1000/gid=1000 のいずれかを欠くエントリ: $bad" >&2
		return 1
	fi
	return 0
}
assert A31 "全 tmpfs エントリに uid=1000 と gid=1000 が含まれる [docker compose config の解決結果]" a31_tmpfs_all_uid_gid_1000

# A32/A33: `${VAR:?...}` は config が補間した後の JSON には現れない (補間済みの値に
# なる) ので、文字列一致では検査できない。代わりに「その変数を与えずに docker compose
# config を実行すると失敗すること」を見る (`:?` が付いていることの直接の証拠)。A11 と
# 同じ `env -u VAR ... docker compose ... config` の形。
a32_missing_git_repo_fails() {
	local rc=0
	env -u GIT_REPO GIT_REF="verify-dummy-git-ref-do-not-use" \
		docker compose -f "$COMPOSE_PROD_YAML" config --format json >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A32 "GIT_REPO 未指定で docker compose config が失敗する (\${GIT_REPO:?...} の直接証拠)" a32_missing_git_repo_fails

a33_missing_git_ref_fails() {
	local rc=0
	env GIT_REPO="verify-dummy-git-repo-do-not-use" -u GIT_REF \
		docker compose -f "$COMPOSE_PROD_YAML" config --format json >/dev/null 2>&1 || rc=$?
	[ "$rc" -ne 0 ]
}
assert A33 "GIT_REF 未指定で docker compose config が失敗する (\${GIT_REF:?...} の直接証拠)" a33_missing_git_ref_fails

# A34: 補間の影響を受けないフィールドなので、A19〜A24 と同じく config の出力をそのまま見る。
a34_image_has_sha256_digest() {
	jq_check '(.services.prod.image | type) == "string" and (.services.prod.image | contains("@sha256:"))' '.services.prod.image'
}
assert A34 'services.prod.image が "@sha256:" を含む (digest pin のまま。タグ参照へ退化していない) [docker compose config の解決結果]' a34_image_has_sha256_digest

# A35: tmpfs 自己検査が named volume の /src を実際に止めること。
#
# 単体テスト (entrypoint.test.sh) は /src を tmpdir へ書き換えたコピーを使い、
# /proc/mounts のどの mountpoint とも一致しないので「該当行なし → WARNING で続行」
# の経路しか通らない。「実際に named volume を差したら exit 1 する」は docker が
# 無いと測れないのでここで確認する。構成は compose-current.yaml (/src が named
# volume) — M6 が N-1 / N-2 の再現に使っている形。
#
# 「落ちた」だけでは足りない (A23 の教訓: 失敗が何も言わない検査は二度手間になる)。
# /src が tmpfs でないことを名指ししたメッセージが出ていることまで見て、失敗時には
# 実際の rc と出力を stderr へ出す。
#
# この経路は fetch より前で終わるので bare repo の到達性に依存しない。A11 / A17 と
# 同じく assert を使う (GIT_REPO には TEST_BARE_DIR を渡すが、自己検査が働けば
# fetch までは進まない)。
a35_named_volume_src_rejected() {
	local proj="verify-a35-$$" rc=0 out
	out="$(compose_run "$SCRATCH/compose-current.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod true <<<"FOO=bar" 2>&1)" || rc=$?
	compose_down "$SCRATCH/compose-current.yaml" "$proj"
	if [ "$rc" -eq 0 ]; then
		echo "entrypoint が exit 0 で完走した (named volume の /src が検出されていない)。実際の出力: $out" >&2
		return 1
	fi
	case "$out" in
		*"/src is not a tmpfs"*) return 0 ;;
	esac
	echo "非ゼロ終了 (rc=$rc) はしたが、/src が tmpfs でないことを名指しするメッセージが無い。実際の出力: $out" >&2
	return 1
}
assert A35 "/src が named volume の構成で entrypoint が非ゼロ終了し、/src が tmpfs でないことを名指しする [compose-current.yaml。自己検査は fetch より前なので harness preflight とは無関係]" a35_named_volume_src_rejected

# =============================================================================
# B1〜B4: 出荷 host-tools/compose.prod.yaml からの最小派生の実挙動 (docker が要る)
#
# compose-shipped.yaml は出荷ファイルへの sed 派生で、加えた変更は image: / bind
# mount 追加 / GIT_CONFIG_GLOBAL 追加の 3 点だけ (diff は setup ログに出力済み)。
# bare repo は TEST_BARE_DIR で足りる (pnpm install は絡まない)。preflight に依存する
# ので assert_git() を使う。
#
# tmpfs 自己検査の誤検知 (正しい構成なのに落とす) は、この B シリーズがそのまま
# 検出器になる: B1〜B5 は出荷ファイル由来の全 tmpfs 構成 (/src /run /tmp /out
# /home/node) で素の entrypoint を完走させる ASSERT なので、自己検査が誤って落とせば
# 軒並み FAIL する。docker_prod_run 経由の A5 / A10 / A16 も同様で、誤検知のための
# 専用 ASSERT は足していない。
# =============================================================================
b1_entrypoint_secrets_mode() {
	local proj="verify-b1-$$" rc=0
	# SC2016: 単引用符は意図的。$(...) はコンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	compose_run "$SCRATCH/compose-shipped.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '[ "$(stat -c %a /run/secrets/FOO)" = "600" ]' <<<"FOO=bar" || rc=$?
	compose_down "$SCRATCH/compose-shipped.yaml" "$proj"
	return "$rc"
}
assert_git B1 "entrypoint 完走後、/run/secrets/FOO が mode 600 で作られる [出荷 compose.prod.yaml からの最小派生]" b1_entrypoint_secrets_mode

b2_mount_noexec() {
	local proj="verify-b2-$$" rc=0
	# SC2016: 単引用符は意図的。$(...) はコンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	compose_run "$SCRATCH/compose-shipped.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '
			src_line="$(mount | grep " /src ")" || exit 1
			run_line="$(mount | grep " /run ")" || exit 1
			case "$src_line" in *noexec*) exit 1 ;; esac
			case "$run_line" in *noexec*) : ;; *) exit 1 ;; esac
		' <<<"FOO=bar" || rc=$?
	compose_down "$SCRATCH/compose-shipped.yaml" "$proj"
	return "$rc"
}
assert_git B2 "mount 出力: /src に noexec が無く、/run に noexec がある [出荷 compose.prod.yaml からの最小派生]" b2_mount_noexec

b3_src_exec_runs() {
	local proj="verify-b3-$$" rc=0
	# SC2016: 単引用符は意図的。コンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	compose_run "$SCRATCH/compose-shipped.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '
			printf "#!/bin/sh\necho EXEC_OK\n" > /src/t.sh
			chmod +x /src/t.sh
			[ "$(/src/t.sh)" = "EXEC_OK" ]
		' <<<"FOO=bar" || rc=$?
	compose_down "$SCRATCH/compose-shipped.yaml" "$proj"
	return "$rc"
}
assert_git B3 "/src に置いた実行ファイルが動く (exec が効いている直接確認) [出荷 compose.prod.yaml からの最小派生]" b3_src_exec_runs

b4_run_owner_node() {
	local proj="verify-b4-$$" rc=0
	# SC2016: 単引用符は意図的。コンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	compose_run "$SCRATCH/compose-shipped.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '[ "$(stat -c "%U:%G" /run)" = "node:node" ]' <<<"FOO=bar" || rc=$?
	compose_down "$SCRATCH/compose-shipped.yaml" "$proj"
	return "$rc"
}
assert_git B4 "stat -c '%U:%G' /run が node:node を返す [出荷 compose.prod.yaml からの最小派生]" b4_run_owner_node

# `docker compose config` は ulimits の値 0 を落として {"core":{}} にするため
# (A23 のコメント参照)、コアダンプ抑止が実際に効いているかは起動して読むしかない。
# 出荷ファイル由来のコンテナで `ulimit -c` が 0 を返すことを直接確認する。
b5_ulimit_core_zero() {
	local proj="verify-b5-$$" rc=0
	# SC2016: 単引用符は意図的。コンテナ内の sh に評価させる。
	# shellcheck disable=SC2016
	compose_run "$SCRATCH/compose-shipped.yaml" "$proj" "file://$TEST_BARE_DIR" "$TEST_COMMIT" \
		-T --rm prod sh -c '[ "$(ulimit -c)" = "0" ]' <<<"FOO=bar" || rc=$?
	compose_down "$SCRATCH/compose-shipped.yaml" "$proj"
	return "$rc"
}
assert_git B5 "ulimit -c が 0 を返す (コアダンプ抑止の実効確認。config では値が見えない) [出荷 compose.prod.yaml からの最小派生]" b5_ulimit_core_zero

# =============================================================================
# summary
# =============================================================================
echo
echo "=== MEASUREMENTS ==="
for line in "${MEAS_LOG[@]}"; do
	printf '%s\n' "$line"
done
echo "=== ASSERTIONS ==="
for line in "${ASSERT_LOG[@]}"; do
	printf '%s\n' "$line"
done
printf '\n%s measurements recorded, %s assertions passed, %s failed\n' \
	"${#MEAS_LOG[@]}" "$ASSERT_PASS" "$ASSERT_FAIL"
if [ "$HARNESS_GIT_OK" -eq 0 ]; then
	echo "HARNESS ERROR: bare repo がコンテナから読めなかったため、SKIP と記録したケース (M1 の compose 経由分 / M2 / M6 / A5 / A6 / A10 / A16 / B1 / B2 / B3 / B4) は測定・検証できていない。上の preflight のログを見ること。"
fi

# 明示的な `exit N` ではなく、この判定式自身の終了コードをスクリプトの終了コード
# にする。`trap cleanup EXIT` を登録した後段で文字どおりの `exit` 文を書くと、
# 到達可能性解析 (shellcheck 0.9.0) が、動的ディスパッチ (measure/assert の "$@" 経由)
# でしか呼ばれない mN_* / aN_* 関数群を「到達不能」と誤検出し、SC2317 が数百件
# 連鎖する。ASSERT_FAIL が 0 なら真 (exit 0)、1 以上なら偽 (exit 1)。
# HARNESS_GIT_OK=0 (preflight 失敗) も非ゼロ終了にする — SKIP は「合否未検証」で
# あって「合格」ではないので、ハーネス自体が壊れているのに CI が緑になるのを避ける。
[ "$ASSERT_FAIL" -eq 0 ] && [ "$HARNESS_GIT_OK" -eq 1 ]
