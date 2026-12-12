#!/bin/sh
# /usr/local/bin/prod-entrypoint.sh
#
# broker (ホスト側で秘密鍵を保管・認可する任意のコマンド) の dotenv 形式
# 出力を stdin から受け取り、コンテナ内 tmpfs (/run/secrets) へ書き出す。
# その後、明示された git ref から /src (tmpfs。起動ごとに捨てることで、前回
# 実行が打ったローカル ref や書き残した .git/config を持ち越さない) を復元し、
# "$@" を exec する。環境変数を一切経由しないため、ホストシェルの environ にも
# compose プロセスの environ にも docker inspect の Config.Env にも
# secret は現れない
# (docs/prod-secret-isolation-design.md §4.1 / §4.6)。
set -eu
: "${GIT_REPO:?}" "${GIT_REF:?}"

# umask はここ (取込の外) でも設定する。取込スクリプトは自分の umask を
# 自分で設定するが、それは子プロセスの中で閉じる。この entrypoint 自身が
# 以降に作るファイル (/run/prod-ref 等) の既定も秘匿寄りに保つため、従来
# どおり冒頭で 077 にしておく (/run/prod-ref は後段で明示的に 0644 へ緩める)。
umask 077

# --- secrets: stdin (dotenv 形式) -> /run/secrets (tmpfs) ---
# 取込 (方言パース + /run/secrets への umask 077 書き込み + 取込件数と
# 各値非空の検証) は secrets-ingest.sh に切り出してある。dev container への
# ホストからの注入 (`docker exec -i` 経由) と同じ実装を共有するためで、
# パーサが 2 実装になると挙動の食い違いがそのまま搬送路の穴になる
# (docs/prod-secret-isolation-design.md §4.1 / §4.9)。
# stdin は子プロセスとして走る取込スクリプトが EOF まで消費する。失敗時は
# set -eu によりこの entrypoint ごとここで落ちる。
/usr/local/bin/secrets-ingest.sh
export GIT_ASKPASS=/usr/local/bin/git-askpass

# --- self-check: /src が exec であること ----------------------------------------
# docker の tmpfs は既定で noexec が付き、uid=/gid=/mode= を渡してもそれは
# 消えない (docs/prod-secret-isolation-design.md §4.2)。これを忘れて
# `/src:uid=1000,gid=1000,mode=0755` のように `exec` を明示し忘れると、
# /src 自体のマウントは成立したまま起動してしまう。失敗が表面化するのは
# ずっと後、pnpm install が node_modules/.bin 配下の実行ファイル
# (例えば tsup) を呼ぶ段になってからで、"sh: 1: tsup: Permission denied"
# / rc=126 という、原因 (mount オプション) が読み取れない形で出る。ここで
# /src を使い始める前に自己検査し、早く原因を名指しして落とす。
#
# secrets の取込より後・git 操作より前に置く: secret が無い状態で落ちても
# 診断の役に立たず (この entrypoint が守るのは「secret や前提の欠落が沈黙
# した成功にならず、読み取れる失敗になる」ことであって、たまたま先に来た
# 検査を通すことではない)、また git 操作より前に置けば無駄な fetch を
# 避けられる。
#
# 検査手段は /proc/mounts の該当行を読むだけに留める。`mount` コマンドの
# 出力を併用する案もあったが、mount(8) はこのイメージに必須の依存として
# 入れておらず (util-linux は node ベースイメージに元から入っているが、
# 明示的な依存として管理していない)、/proc/mounts は procfs がマウント
# されていれば常に読めるカーネル由来の情報源なので、外部コマンドに頼らず
# 検査できるこちらを選んだ (この判断は docker が使える環境での実測なしに
# 書いている。docker を要する検証項目
# (docs/prod-secret-isolation-design.md §10) に追加すべき)。
#
# /proc/mounts が読めない環境 (procfs 非マウント等) では検査自体が新しい
# 失敗原因になっては本末転倒なので、スキップして続行する。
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
# 上の noexec 検査とは別のブロックにする。扱いが違うため: noexec 検査は
# 診断が目的なので検査できない環境では黙ってスキップしてよいが、こちらは
# 防壁そのもの (下記) なので、検査できなかったことを黙って飲み込まない。
#
# /src が tmpfs でなくなる経路は現実的にありうる。「毎回 clone するのは
# 遅い」という動機で compose に `volumes: [prod-src:/src]` を足すと、起動も
# deploy も正常に成功し続ける。表面上は何も壊れないまま、前回実行の
# 信頼しないコードが /src/.git/config に書き残した設定 (core.fsmonitor 等、
# git が任意コマンドを起動する設定) が、次回の entrypoint 自身の git 操作で
# 発火する経路が復活する (CI で 8 回の発火を実測した)。checkout 前に走る
# のは entrypoint であって "$@" ではないため、後段の clean -xdff では防げ
# ない。
#
# secret の置き場が tmpfs でなくなれば、そこへ書いた平文 secret がコンテナの
# writable layer — すなわちホストの不揮発ディスク — へ落ちる。stdin 経由で
# 環境変数を避けた意味がここで消える。
#
# 検査対象は "/run" と直書きせず、secret を書く先 (/run/secrets) の親として
# 導出する。ここで守りたいのは「/run という名前のパス」ではなく「secret を
# 書く先が不揮発ディスクへ落ちないこと」であり、導出する方が検査の意図に
# 近い (secret の置き場を将来移しても検査が自動的に追随する)。dirname(1) を
# 呼ばずパラメータ展開で済ませるのは、上の noexec 検査と同じ理由 —
# 外部コマンドへの依存を増やさないため。
secrets_parent=/run/secrets
secrets_parent=${secrets_parent%/*}
# secret の置き場が最上位 (/foo) だと ${x%/*} は空文字になる。空のまま
# 検査すると「該当行なし」で WARNING に化けて防壁が黙って外れるので / に戻す。
[ -n "$secrets_parent" ] || secrets_parent=/

# この検査は secret を書いた後になるが、順序はこのままにする。検査を
# secrets 取込より前へ動かすと、broker 出力が壊れている場合の
# 診断 (行番号付きのパースエラー) がこの検査の後になり、読み取りにくくなる。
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

# --- GIT_REPO: URL への資格情報の埋め込みを拒否 ---------------------------------
# `GIT_REPO=https://x:<token>@github.com/...` の形で渡されると、下の
# `remote set-url` によってトークンが /src/.git/config へそのまま残る。
# checkout 後に /run/secrets/GH_TOKEN を消しても、exec で走る信頼しない
# コードが `git config remote.origin.url` で読めてしまい、取得用の資格情報を
# 実行側に残さないという前提が空振りになる。
#
# fetch より前ではなく remote の設定より前に置く: 一度でも set-url が走れば
# 資格情報はディスク上の config に書かれてしまうため。
#
# メッセージに $GIT_REPO を出さない (埋まっているのは資格情報そのもの)。
# ssh 形式 (git@github.com:owner/repo.git) は "://" を含まないためこの
# パターンには一致せず、従来どおり通る。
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
# git clone は非空ディレクトリで失敗するため init + fetch にする。前回
# 実行が失敗した残骸で /src が非空になっていても壊れない。
if [ ! -d /src/.git ]; then
  git init -q /src
fi
# remote が既にある場合 (volume 再利用) は set-url で冪等にする。
# add は二回目の呼び出しで "remote origin already exists" になるため。
if git -C /src remote get-url origin >/dev/null 2>&1; then
  git -C /src remote set-url origin "$GIT_REPO"
else
  git -C /src remote add origin "$GIT_REPO"
fi
# /src が非空の状態から始まっても、確実に $GIT_REF の内容へ戻すために
# 三段構えにする。三つの役割は重複ではない: checkout --detach --force が
# HEAD を動かし (HEAD が既に $GIT_REF を指していると checkout 単体では
# working tree を復元しない。--force を付けても「切り替えが起きない」ので
# 同じ)、reset --hard が tracked file の改変を $GIT_REF の内容へ戻し
# (clean が消すのは untracked / ignored のみで、これは担わない)、
# clean -xdff が untracked / ignored を消す。
#
# /src は tmpfs であり毎回まっさらなので、実運用ではこの三段構えは冗長に
# 見える。それでも残すのは、「毎回まっさら」が compose run --rm の挙動と
# tmpfs 指定という外部の前提に依存しているためで、その前提が崩れても
# 「明示された ref の内容が実行される」が成立するようにしておく (多重防御)。
# 前回実行が途中で失敗して /src に残骸が残っているケースも、この経路が
# 拾う (docs/prod-secret-isolation-design.md §4.6)。
git -C /src fetch --tags --prune origin

# --- GIT_REF: 完全な commit sha を既定で強制する --------------------------------
# 以前はラッパー (prod-run.sh) の警告だけで、ブランチ名やタグでも
# そのまま実行が続いていた。これは契約と実装がずれている: dev 側が書いた
# コードを prod がそのまま実行するという構造に対する唯一の
# ゲートは deploy 前の人間のレビューであり、その前提は「レビューした対象と
# 流したものが一致する」ことである。ブランチ名はその一致を切る (押した
# 瞬間に何を流したか分からず、後から再現もできない)。sha は content-
# addressed で偽装できず「古いかもしれないが既知で再現可能」という失敗に
# 留まる。失敗の性質が違うため既定は拒否とし、危険を理解した上でブランチ
# 運用を選ぶ余地だけ PROD_ALLOW_MUTABLE_REF=1 という明示的な脱出口で残す。
#
# この検査は entrypoint 側に置く。ラッパーを迂回して直接
# `docker compose run` された場合や、ラッパー自体の改変・迂回があっても
# 効くようにするため (ラッパー側の同種チェックは「権威」ではなく早期
# フィードバックに過ぎない。
# docs/prod-secret-isolation-design.md §4.6)。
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

# GIT_REF が fetch 後の repo で commit として解決できない場合、
# 後続の `git checkout --detach --force "$GIT_REF"` は git の「ref として
# 解決できなければパス名として解釈する」挙動により
# "fatal: git checkout: --detach does not take a path argument '<ref>'"
# という、原因 (指定された ref が存在しない) を読み取れないメッセージで
# 落ちる。ここで先に ref 解決だけを検証し、読み取れる失敗にする
# (この設計の不変条件: secret や前提の欠落が沈黙した成功にならず、原因の
# 読み取れる失敗になること)。
# $GIT_REF は秘匿情報ではない (GIT_REPO / GIT_REF は stdin 経由の secret
# とは別に、通常の環境変数として渡す設計) ので、メッセージに含めてよい。
#
# `git checkout --detach --force -- "$GIT_REF"` のように `--` で ref と
# パスの曖昧さを断つことも検討したが採らない: `--` を付けると git は
# それ以降の引数を無条件にパスとして扱うため、正しい ref を渡した場合
# でも checkout がパス引数として解釈してしまい壊れる。ここで断ちたいのは
# 「ref 解決に失敗した後にパスへフォールバックする」あいまいさであって
# checkout の引数解釈そのものではないため、事前の `rev-parse --verify` に
# よる検証だけで十分。
commit=$(git -C /src rev-parse --verify --quiet "${GIT_REF}^{commit}") || {
  echo "GIT_REF does not resolve to a commit in the fetched repository: $GIT_REF" >&2
  exit 1
}

# 40 桁 hex は「sha である」ことを意味しない。dev 側 (信頼しない側) は 40 桁
# hex を名前とするブランチやタグを push でき、その hex に対応するオブジェクト
# が存在しなければ、上の rev-parse は refs/remotes/origin/<40 桁 hex> へ
# フォールバックして解決に成功する。上の書式検査だけでは mutable=0 のまま
# 可変 ref の内容が実行され、/run/prod-ref にも MUTABLE_REF=0 と記録されて
# しまう。解決結果が GIT_REF 自身と一致することをここで確かめて塞ぐ。
if [ "$mutable" -eq 0 ]; then
  # git が出力する sha は常に小文字。書式検査側の hex クラスを [0-9a-f] に
  # 絞る案もあったが、それだと大文字混じりの sha が「可変 ref」に分類され
  # PROD_ALLOW_MUTABLE_REF=1 で通ってしまい、意味がずれる。書式検査は
  # 大文字を受け入れたまま、比較のためだけにここで小文字へ畳む。
  git_ref_lc=$(printf '%s' "$GIT_REF" | tr 'A-F' 'a-f')
  if [ "$git_ref_lc" != "$commit" ]; then
    echo "prod-entrypoint: GIT_REF looks like a commit sha but resolved to a different object: $GIT_REF" >&2
    echo "prod-entrypoint:   resolved to: $commit" >&2
    echo "prod-entrypoint:   this happens when upstream has a branch/tag named with the same" >&2
    echo "prod-entrypoint:   40-digit hex; a mutable ref's contents then run as an immutable sha" >&2
    exit 1
  fi
fi

# 何をデプロイしたかを残す。可変 ref を許した場合 (PROD_ALLOW_MUTABLE_REF=1)、
# これが「何をデプロイしたか」の唯一の記録になる。`logging: driver: none`
# のため docker logs では取れないが、アタッチしている手元の stderr には出る。
# 対話シェルを二段構え (`compose run -dT` で起動しておき `docker exec -it`
# で入る) にした場合は entrypoint の出力が detached 側へ行くため、
# `docker exec` で入ったシェルからは /run/prod-ref を読む (karakuri-context が
# 表示する。docs/prod-secret-isolation-design.md §4.3 / §4.6)。
echo "prod-entrypoint: GIT_REF=$GIT_REF resolved to $commit" >&2

# /run/prod-ref は umask 077 (このファイル冒頭) の影響を受けて既定では
# 0600 になる。sha は秘匿情報ではなく (GIT_REF / GIT_REPO は通常の環境
# 変数で渡す設計)、対話二段構えで `docker exec -it <c> bash` して入った
# シェル (entrypoint とは別プロセス・別 umask) から node ユーザーとして
# 読めるようにする必要があるため、明示的に 0644 へ緩める。
printf 'GIT_REF=%s\nGIT_COMMIT=%s\nMUTABLE_REF=%s\n' \
  "$GIT_REF" "$commit" "$mutable" > /run/prod-ref
chmod 644 /run/prod-ref

git -C /src checkout --detach --force "$GIT_REF"
git -C /src reset --hard "$GIT_REF"
git -C /src clean -xdff

# pnpm の store を node_modules と同一の tmpfs (/src) に置く。
# `read_only: true` の下では既定の $PNPM_HOME/store
# (/usr/local/share/pnpm/store) を作れず、pnpm install が ENOENT で落ちる。
# store は node_modules と別のマウント (例えば $HOME 配下) に置いてもよい
# わけではない: pnpm はパッケージをハードリンクで store から
# node_modules へ配るが、ハードリンクはマウントを跨げないため別マウント
# だと copy にフォールバックし、RAM 使用量が実測で倍になる (260M vs
# 131M。リンク数 2 以上のファイルが 0/3546 vs 3491/3546。pnpm 自身が
# `copied` / `hard linked` と出力で明言する)。
#
# 環境変数 npm_config_store_dir は効かない (実測)。$HOME/.npmrc や
# $HOME/.config/pnpm/rc に手で書いても効かない。`pnpm config set` だけが
# 効くことを実測で確認した。ただしこの設定が実際どのファイルへの
# 書き込みに依存して効いているのかは特定できていない
# (docs/prod-secret-isolation-design.md §11 の未決事項)。この行が壊れた
# ときにどこを見ればよいかは今のところ不明。
#
# store (/src/.pnpm-store) は /src の中にあるため、上の `clean -xdff` の
# 対象になる。entrypoint は checkout -> clean -> exec "$@" の順であり、
# pnpm install はその後 (exec された側) で走るため同一 run 内で消える
# ことはない。この順序 (store の設定を clean より後に置くこと) を
# 入れ替えてはならない。
#
# --- self-check: $HOME が書けること ---------------------------------------------
# store-dir の設定 (下記) は $HOME/.config/pnpm/config.yaml を書く。$HOME
# が書けない構成 (tmpfs の /home/node 指定漏れ、コンテナ実行 uid と tmpfs の
# uid= がずれている、等) だと、直後の書き込みが set -e で落ちるだけになり、
# "$HOME" が原因だと画面上は分からない (mkdir/open の ENOENT や EACCES が
# そのまま出るだけで、期待していた前提が書かれない)。ここで先に検査し、
# 何を期待していて何が実際かを名指しで出してから落とす。
if [ ! -w "$HOME" ] || ! mkdir -p "$HOME/.config/pnpm" 2>/dev/null; then
  echo "prod-entrypoint: \$HOME is not writable: $HOME" >&2
  echo "prod-entrypoint:   expected: a writable tmpfs at \$HOME (compose's /home/node tmpfs setting," >&2
  echo "prod-entrypoint:   with uid=/gid= matching the running uid) so that" >&2
  echo "prod-entrypoint:   the store-dir config (\$HOME/.config/pnpm/config.yaml) can be written" >&2
  echo "prod-entrypoint:   actual: mkdir -p \"\$HOME/.config/pnpm\" failed (see compose tmpfs / uid config)" >&2
  exit 1
fi

# store-dir の設定は pnpm を起動せず、設定ファイルへ直接書く。以前は
# `pnpm config set store-dir` を呼んでいたが、実機で落ちた: pnpm (9.7+) は
# cwd の package.json の packageManager を見て**自分自身をその版へ切り替える**
# (self-switch)。この行は clone 後の /src で走るため、プロジェクトが別系列
# (例: pnpm@10.9.0) を pin していると config set はイメージに焼いた pnpm では
# なく切替先の版の挙動で走り、read_only の既定 store ($PNPM_HOME/store) を
# mkdir しようとして ENOENT で死ぬ (実測 2026-08-08。空の /src では再現せず、
# packageManager 付きの package.json を cwd に置くと再現する)。pnpm を起動
# しなければ self-switch も起きない。
#
# 同じ値を 2 形式へ書く。読む側が版で割れているためで、どちらも実測起点
# (docs/prod-secret-isolation-design.md §4.5):
#
#   - config.yaml (YAML, storeDir:) … v11 系が読む。`pnpm config set` の
#     書き込み結果の再現。v11 系は rc を読まない (実測)
#   - rc (ini, store-dir=) … self-switch した v10 系の install が読む。
#     v10 系の `pnpm store path` は config.yaml を読んで正しい値を返すのに、
#     install の store controller は rc しか読まず既定 store の mkdir で
#     ENOENT 死する (実機 install で実測。`store path` の観測を根拠に
#     config.yaml 単独へ削って一度失敗した — 権威は install 自身)
#
# 値は同一なので、どちらを読む実装が来ても答えは一つ (判定の 2 実装には
# ならない)。書き込み失敗は set -eu (リダイレクト失敗を含む) でここで
# 落ちる。それでよい: store を設定できないまま進めても、後続の pnpm
# install が ENOENT で落ちるだけなので、ここで早く落ちた方が原因を追い
# やすい。
printf 'storeDir: /src/.pnpm-store\n' > "$HOME/.config/pnpm/config.yaml"
printf 'store-dir=/src/.pnpm-store\n' > "$HOME/.config/pnpm/rc"

# clone 用トークンは checkout 後に破棄する。以降 exec で走るのは
# checkout 済みの信頼しないコードであり、そこから /run/secrets/GH_TOKEN
# を読ませない。取得用と実行用の資格情報を同一セッションに同居させない
# (docs/prod-secret-isolation-design.md §4.6)。
rm -f /run/secrets/GH_TOKEN
unset GIT_ASKPASS

# exec は引数なしだと何もせず exit 0 を返す。無引数呼び出しを「成功」
# として見逃さないよう、ここで明示的に落とす (前提の欠落を沈黙した成功に
# しない)。
[ "$#" -gt 0 ] || { echo "no command given" >&2; exit 1; }
exec "$@"
