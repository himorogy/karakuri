#!/bin/sh
# broker (ホスト側で秘密鍵を保管・認可する任意のコマンド) の dotenv 形式出力を
# stdin から受け取り、/run/secrets へ書いてから、明示された git ref で /src を
# 復元して "$@" を exec する。処理の順序の理由は README「prod-entrypoint.sh」。
# secret を環境変数で渡さないので、ホストシェルの environ にも compose
# プロセスの environ にも docker inspect の Config.Env にも現れない。
set -eu
: "${GIT_REPO:?}" "${GIT_REF:?}"

umask 077

# 取込は secrets-ingest.sh。dev container への注入 (`docker exec -i` 経由) と
# 同じ実装を共有する。パーサが 2 実装になると、挙動の食い違いがそのまま搬送路の
# 穴になる。
/usr/local/bin/secrets-ingest.sh
export GIT_ASKPASS=/usr/local/bin/git-askpass

# --- self-check: /src が exec であること ----------------------------------------
# docker の tmpfs は既定で noexec が付き、uid=/gid=/mode= を渡しても消えない。
# `exec` を書き忘れても /src のマウントは成立して起動してしまい、失敗は
# pnpm install が node_modules/.bin の実行ファイルを呼ぶ段になって
# "sh: 1: tsup: Permission denied" (rc=126) という、原因 (mount オプション) が
# 読み取れない形で出る。/src を使い始める前に名指しして落とす。
#
# 検査は /proc/mounts の該当行を読むだけにする。mount(8) を必須の依存として
# 管理していないため。/proc/mounts が読めない環境では、検査自体が新しい失敗原因に
# ならないようスキップする。
if [ -r /proc/mounts ]; then
  src_mount_line=$(grep ' /src ' /proc/mounts 2>/dev/null || true)
  case "$src_mount_line" in
    *noexec*)
      echo "prod-entrypoint: /src is mounted noexec: $src_mount_line" >&2
      echo "prod-entrypoint:   compose's /src tmpfs mount needs an explicit 'exec' option" >&2
      echo "prod-entrypoint:   (example: tmpfs: [\"/src:exec,uid=1000,gid=1000,mode=0755\"])" >&2
      echo "prod-entrypoint:   docker tmpfs defaults to noexec; passing uid=/gid=/mode= does not remove it" >&2
      exit 1
      ;;
  esac
fi

# --- self-check: /src と secret の置き場が tmpfs であること ---------------------
# README「tmpfs であることを自分で確かめる」。noexec 検査は診断なので検査できない
# 環境では黙ってスキップしてよいが、こちらは防壁なので別ブロックにし、検査できな
# かったことを警告する。secret の置き場が tmpfs でないと、平文の secret が
# writable layer (ホストの不揮発ディスク) へ落ち、stdin 経由にした意味が消える。
#
# 検査対象は /run と直書きせず、secret の置き場の親として導出する。dirname(1) を
# 呼ばずパラメータ展開で済ませるのは、外部コマンドを増やさないため。
secrets_parent=/run/secrets
secrets_parent=${secrets_parent%/*}
# secret の置き場が最上位 (/foo) だと ${x%/*} は空文字になる。空のまま
# 検査すると「該当行なし」で WARNING に化けて防壁が黙って外れるので / に戻す。
[ -n "$secrets_parent" ] || secrets_parent=/

if [ -r /proc/mounts ]; then
  for mnt_target in /src "$secrets_parent"; do
    mnt_fstype=""
    mnt_line=""
    # 同じ mountpoint に複数行がある場合、実際に見えているのは最後にマウント
    # されたものなので、break せず最後の一致を採る。フィールドは 1 個の空白
    # 区切りなので、$mnt_dev 以降を空白で繋ぎ直せば元の行が復元できる。
    while read -r mnt_dev mnt_point mnt_type mnt_rest; do
      if [ "$mnt_point" = "$mnt_target" ]; then
        mnt_fstype="$mnt_type"
        mnt_line="$mnt_dev $mnt_point $mnt_type $mnt_rest"
      fi
    done < /proc/mounts

    if [ -z "$mnt_line" ]; then
      echo "prod-entrypoint: WARNING: cannot verify that $mnt_target is a tmpfs: no such mountpoint in /proc/mounts" >&2
      echo "prod-entrypoint:   proceeding without this check (it is a safety guard; it does not skip silently)" >&2
    elif [ "$mnt_fstype" != tmpfs ]; then
      echo "prod-entrypoint: $mnt_target is not a tmpfs: fstype=$mnt_fstype" >&2
      echo "prod-entrypoint:   mount line: $mnt_line" >&2
      echo "prod-entrypoint:   expected: tmpfs (/src is disposable and restored from git on every startup;" >&2
      echo "prod-entrypoint:   the secrets location holds a plaintext secret; neither may remain on the" >&2
      echo "prod-entrypoint:   host's non-volatile disk)" >&2
      echo "prod-entrypoint:   check whether compose adds a volumes: / bind mount pointing at $mnt_target" >&2
      exit 1
    fi
  done
else
  echo "prod-entrypoint: WARNING: cannot verify that /src and $secrets_parent are tmpfs: /proc/mounts is not readable" >&2
  echo "prod-entrypoint:   proceeding without this check (it is a safety guard; it does not skip silently)" >&2
fi

# README「`GIT_REPO` に資格情報を埋めない」。remote の設定より前に置く。
case "$GIT_REPO" in
  *://*@*)
    echo "prod-entrypoint: GIT_REPO must not embed credentials in the URL" >&2
    echo "prod-entrypoint:   credentials embedded in the URL remain in .git/config via remote set-url," >&2
    echo "prod-entrypoint:   readable via git config by the untrusted code that runs after exec" >&2
    echo "prod-entrypoint:   authentication is designed to use the GH_TOKEN passed over stdin via" >&2
    echo "prod-entrypoint:   GIT_ASKPASS, so pass GIT_REPO a URL that does not embed credentials" >&2
    exit 1
    ;;
esac

# --- workspace: clone/fetch + 明示 ref へ復元 ---
# git clone は非空ディレクトリで失敗するため init + fetch にする。/src は tmpfs で
# 毎回空だが、その前提が崩れて残骸があっても壊れないようにする (多重防御。
# README「復元の三段階は重複ではない」)。
if [ ! -d /src/.git ]; then
  git init -q /src
fi
# remote が既にある場合 (/src が再利用された場合) は set-url で冪等にする。
# add は二回目の呼び出しで "remote origin already exists" になるため。
if git -C /src remote get-url origin >/dev/null 2>&1; then
  git -C /src remote set-url origin "$GIT_REPO"
else
  git -C /src remote add origin "$GIT_REPO"
fi
git -C /src fetch --tags --prune origin

# --- GIT_REF: 完全な commit sha を既定で強制する --------------------------------
# dev 側が書いたコードを prod がそのまま実行する構造の唯一のゲートは deploy 前の
# 人間のレビューで、その前提は「レビューした対象と流したものが一致する」こと
# である。ブランチ名はその一致を切る (押した瞬間に何を流したか分からず、後から
# 再現もできない)。sha は content-addressed で偽装できず、失敗しても「古い
# かもしれないが既知で再現可能」に留まる。失敗の性質が違うため既定は拒否とし、
# ブランチ運用を選ぶ余地だけ PROD_ALLOW_MUTABLE_REF=1 という明示的な脱出口で残す。
#
# この検査は entrypoint 側に置く。ラッパー (prod-run.sh) を迂回して直接
# `docker compose run` された場合も効くようにするため。ラッパー側の同種の
# チェックは権威ではなく早期フィードバックである。
case "$GIT_REF" in
  *[!0-9a-fA-F]*|"") mutable=1 ;;
  *) [ "${#GIT_REF}" -eq 40 ] && mutable=0 || mutable=1 ;;
esac
if [ "$mutable" -eq 1 ]; then
  if [ "${PROD_ALLOW_MUTABLE_REF:-}" = 1 ]; then
    echo "prod-entrypoint: WARNING: GIT_REF is not a full commit sha: $GIT_REF" >&2
    echo "prod-entrypoint:   a mutable ref does not guarantee that what was reviewed matches what runs" >&2
  else
    echo "prod-entrypoint: GIT_REF must be a full 40-character commit sha: $GIT_REF" >&2
    echo "prod-entrypoint:   set PROD_ALLOW_MUTABLE_REF=1 if this is intended" >&2
    exit 1
  fi
fi

# README「存在しない ref は明示的に落とす」。`git checkout --detach --force -- "$GIT_REF"`
# で曖昧さを断つ案は採らない: `--` 以降は無条件にパスとして扱われるため、正しい
# ref を渡しても checkout が壊れる。断ちたいのは「ref 解決に失敗した後にパスへ
# フォールバックする」あいまいさなので、事前の rev-parse --verify だけで足りる。
commit=$(git -C /src rev-parse --verify --quiet "${GIT_REF}^{commit}") || {
  echo "GIT_REF does not resolve to a commit in the fetched repository: $GIT_REF" >&2
  exit 1
}

# README「完全な sha であることと、それ自身に解決されることは別」。上の書式検査
# だけでは、40 桁 hex を名前とするブランチやタグが ref として解決された場合に
# mutable=0 のまま可変 ref の内容が実行される。rev-parse がそう解決するかは
# git の版に属するので、版に依らず解決結果が GIT_REF 自身と一致することを確かめる。
if [ "$mutable" -eq 0 ]; then
  # git が出力する sha は常に小文字。書式検査の hex クラスを [0-9a-f] に絞ると
  # 大文字混じりの sha が可変 ref に分類され、PROD_ALLOW_MUTABLE_REF=1 で通って
  # しまい意味がずれる。書式検査は大文字を受け入れたまま、比較のためだけに
  # ここで小文字へ畳む。
  git_ref_lc=$(printf '%s' "$GIT_REF" | tr 'A-F' 'a-f')
  if [ "$git_ref_lc" != "$commit" ]; then
    echo "prod-entrypoint: GIT_REF looks like a commit sha but resolved to a different object: $GIT_REF" >&2
    echo "prod-entrypoint:   resolved to: $commit" >&2
    echo "prod-entrypoint:   this happens when upstream has a branch/tag named with the same" >&2
    echo "prod-entrypoint:   40-digit hex; a mutable ref's contents then run as an immutable sha" >&2
    exit 1
  fi
fi

# 記録の意味と読み方は README「完全な sha であることと、それ自身に解決されることは別」。
echo "prod-entrypoint: GIT_REF=$GIT_REF resolved to $commit" >&2

printf 'GIT_REF=%s\nGIT_COMMIT=%s\nMUTABLE_REF=%s\n' \
  "$GIT_REF" "$commit" "$mutable" > /run/prod-ref
chmod 644 /run/prod-ref

# 三段階は重複ではない。README「復元の三段階は重複ではない」。
git -C /src checkout --detach --force "$GIT_REF"
git -C /src reset --hard "$GIT_REF"
git -C /src clean -xdff

# store を node_modules と同一の tmpfs (/src) に置く理由と、環境変数
# npm_config_store_dir が効かないことは README「pnpm の store」。設定を書く
# ファイルは下の store-dir の設定のコメントを参照。
#
# store 本体 (/src/.pnpm-store) は /src の中にあるので clean -xdff の対象になる。
# pnpm install は exec された側で clean より後に走るため、同一 run 内では消えない。

# --- self-check: $HOME が書けること ---------------------------------------------
# $HOME が書けない構成 (tmpfs の /home/node 指定漏れ、実行 uid と tmpfs の uid= の
# ずれ) だと、直後の書き込みが set -e で落ちるだけで、$HOME が原因だと画面上は
# 分からない。何を期待していて何が実際かを名指しして落とす。
if [ ! -w "$HOME" ] || ! mkdir -p "$HOME/.config/pnpm" 2>/dev/null; then
  echo "prod-entrypoint: \$HOME is not writable: $HOME" >&2
  echo "prod-entrypoint:   expected: a writable tmpfs at \$HOME (compose's /home/node tmpfs setting," >&2
  echo "prod-entrypoint:   with uid=/gid= matching the running uid) so that" >&2
  echo "prod-entrypoint:   the store-dir config (\$HOME/.config/pnpm/config.yaml) can be written" >&2
  echo "prod-entrypoint:   actual: mkdir -p \"\$HOME/.config/pnpm\" failed (see compose tmpfs / uid config)" >&2
  exit 1
fi

# store-dir の設定は pnpm を起動せず、設定ファイルへ直接書く。pnpm (9.7+) は
# cwd の package.json の packageManager を見て自分自身をその版へ切り替える
# (self-switch)。この行は clone 後の /src で走るため、プロジェクトが別系列
# (例: pnpm@10.9.0) を pin していると `pnpm config set` は焼いた pnpm ではなく
# 切替先の版の挙動で走り、read_only の既定 store ($PNPM_HOME/store) を mkdir
# しようとして ENOENT で落ちる。pnpm を起動しなければ self-switch も起きない。
#
# 同じ値を 2 形式へ書く。読む側が pnpm の版で割れているため:
#   - config.yaml (storeDir:) … v11 系が読む。v11 系は rc を読まない
#   - rc (store-dir=) … self-switch した v10 系の install が読む。v10 系の
#     `pnpm store path` は config.yaml を読んで正しい値を返すのに、install の
#     store controller は rc しか読まず、既定 store の mkdir で ENOENT になる。
#     `store path` の出力は install の挙動の根拠にならない
#
# 書き込み失敗は set -eu でここで落ちる。store を設定できないまま進めても後続の
# pnpm install が ENOENT で落ちるだけなので、ここで早く落ちた方が原因を追いやすい。
printf 'storeDir: /src/.pnpm-store\n' > "$HOME/.config/pnpm/config.yaml"
printf 'store-dir=/src/.pnpm-store\n' > "$HOME/.config/pnpm/rc"

# README「clone 用トークンの破棄」。
rm -f /run/secrets/GH_TOKEN
unset GIT_ASKPASS

[ "$#" -gt 0 ] || { echo "no command given" >&2; exit 1; }
exec "$@"
