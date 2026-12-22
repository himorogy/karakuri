# prod container と devcontainer-base の共通土台。ここには prod でも動かす実行系と
# 「制約」(secret shim, git hook, egress-guard 本体, sudoers) だけを入れ、エージェント
# や対話体験にしか効かない「能力」は devcontainer-base に積む
# (README「配置規約 — 能力は最小に、制約は最大に」)。
FROM node:26-trixie

ARG USERNAME=node
ARG TZ=Asia/Tokyo
ARG PNPM_VERSION=12.18.0
# 復号ランナーをアプリ依存グラフから切り離すのが本層の存在理由であり、
# prod container 内での動的インストールは禁止しているため、ここで固定した版だけが
# 使われる。
#
# 2.x 系を採る。2.0.0 の BREAKING は全て lib/main のライブラリ API (set / get の
# async 化、doctor / keypair / genexample の export 削除、rotate の削除) で、
# 使っている CLI の run / get / set / encrypt / decrypt / precommit は存続している。
# 一方 2.0.0 は run / config / get を共有 resolver 経由に付け替えており、shim が
# DOTENV_PRIVATE_KEY* を環境変数で注入する経路が 2.x で効くことと、1.x で暗号化した
# .env.* を 2.x が復号できることは、verify-docker.sh の dotenvx の MEASURE が観測
# する (観測だけで、落ちても CI は赤くならない)。
#
# 既存の 4 repo は dotenvx 1.x 系 (^1.63.0) で運用しているが、アプリの依存グラフとは
# 別系統に置くのが主旨なので、ここでは揃えない。
ARG DOTENVX_VERSION=2.38.2
ARG WRANGLER_VERSION=4.159.0

# --- ロケール / タイムゾーン --------------------------------------------------
# LANG 未設定だと locale=POSIX になり、日本語の入出力とソート順が不安定になる。
# ソート順の決定性を優先して C.UTF-8 を採る。ja_JP.UTF-8 が必要なら locales
# パッケージ + locale-gen を足す。
ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ="${TZ}"

RUN ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime \
    && echo "${TZ}" > /etc/timezone

# --- OS パッケージ ------------------------------------------------------------
# prod container でも使うか、init-project-firewall.sh (images/shared/egress-guard)
# の require_commands() が要求するものだけ (iptables / iptables-restore / ipset /
# jq / curl / dig / ip)。dig は bind9-dnsutils (trixie に dnsutils は無い)、ip は
# iproute2 が提供する。aggregate は必須ではなく、欠けても警告に留まり CIDR を
# 圧縮しないまま ipset へ積むだけになるが、常に入れておく。
RUN apt-get update && apt-get install -y --no-install-recommends \
      git \
      gh \
      sudo \
      jq \
      curl \
      iptables \
      ipset \
      iproute2 \
      bind9-dnsutils \
      aggregate \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# --- pnpm ----------------------------------------------------------------------
# pnpm_config_pm_on_fail の挙動は README「packageManager が焼いた版と違うとき」。
# npm_config_ 接頭辞は pnpm に読まれない。
ENV PNPM_HOME=/usr/local/share/pnpm \
    NPM_CONFIG_PREFIX=/usr/local/share/npm-global \
    pnpm_config_pm_on_fail=error
# PATH に載せるのは ${PNPM_HOME}/bin であって ${PNPM_HOME} ではない。pnpm 10 は
# PNPM_HOME 直下に global bin を置いていたが、11 以降は bin/ の下に置く。古い
# レイアウトのままだと pnpm add -g したものが PATH に載らず、pnpm bin -g が
# "global bin directory is not in PATH" で失敗する。
#
# ${NPM_CONFIG_PREFIX}/bin は PATH 上で /usr/local/bin より先に来る。shim を
# /usr/local/bin に置くだけでは負ける罠への対処は、下の shim セクション。
ENV PATH="${PNPM_HOME}/bin:${NPM_CONFIG_PREFIX}/bin:${PATH}"

# chown の対象は ${PNPM_HOME} と ${NPM_CONFIG_PREFIX} の 2 つだけに絞る。親の
# /usr/local/share ごと node 所有にすると、下の git hook (/usr/local/share/git-hooks)
# の親まで node 所有になる。hook ファイルが root:root 0755 でも、親が node 所有なら
# エージェントがディレクトリごと mv で差し替えられる。
RUN mkdir -p "${PNPM_HOME}/bin" "${NPM_CONFIG_PREFIX}" \
    && chown -R ${USERNAME}:${USERNAME} "${PNPM_HOME}" "${NPM_CONFIG_PREFIX}"

USER ${USERNAME}

# 版を固定しないとビルド日時で pnpm が変わり、プロジェクトの packageManager と乖離する。
RUN npm install -g pnpm@${PNPM_VERSION} \
    && pnpm --version

# --- dotenvx / wrangler ---------------------------------------------------------
# npm のグローバル領域は node 所有のため、install は node のまま実行する。
RUN npm install -g @dotenvx/dotenvx@${DOTENVX_VERSION} \
    && npm install -g wrangler@${WRANGLER_VERSION}

USER root

# --- shim: secret を常時環境変数化しないための PATH 差し替え -------------------
# 意味論は README「shim の仕組み」。実体を /opt/tools/bin へ退避する理由と、
# mv ではなく readlink -f でリンクを張り直す理由は README「実体は /opt/tools/bin
# にある」。
RUN mkdir -p /opt/tools/bin \
    && ln -s "$(readlink -f "${NPM_CONFIG_PREFIX}/bin/dotenvx")" /opt/tools/bin/dotenvx \
    && rm "${NPM_CONFIG_PREFIX}/bin/dotenvx" \
    && ln -s "$(readlink -f "${NPM_CONFIG_PREFIX}/bin/wrangler")" /opt/tools/bin/wrangler \
    && rm "${NPM_CONFIG_PREFIX}/bin/wrangler" \
    && mv /usr/bin/gh /opt/tools/bin/gh

COPY shims/wrangler shims/gh shims/dotenvx /usr/local/bin/
RUN chown root:root /usr/local/bin/wrangler /usr/local/bin/gh /usr/local/bin/dotenvx \
    && chmod 0755 /usr/local/bin/wrangler /usr/local/bin/gh /usr/local/bin/dotenvx \
    # _ 付きの呼び名 (npm scripts 用) の理由は shims/wrangler のコメント。
    && ln -s wrangler /usr/local/bin/_wrangler \
    && ln -s gh /usr/local/bin/_gh \
    && ln -s dotenvx /usr/local/bin/_dotenvx

# PATH 解決が shim に当たることをビルド時に検証する。docker を使わない
# tests/shim.test.sh は shim 単体しか検証できず、PATH 解決の勝敗はビルドしないと
# 分からないため、ここでビルドごと落とす。
RUN [ "$(command -v wrangler)" = /usr/local/bin/wrangler ] \
    && [ "$(command -v gh)" = /usr/local/bin/gh ] \
    && [ "$(command -v dotenvx)" = /usr/local/bin/dotenvx ]

# --- egress-guard --------------------------------------------------------------
# スクリプト本体と sudoers は全プロジェクトで同一で、root 所有の場所に置く必要が
# あるので base に入れる。入らないのは実効設定 (firewall.json) だけで、内容が
# プロジェクトごとに異なり、COPY 元が base のビルド時には存在しない。
# プロジェクト側の Dockerfile で入れる (examples/Dockerfile)。
#
# スクリプトはビルド元コミットのソースそのもので、外部から差し替わる経路が無い。
# root 所有の /usr/local/bin に置かれ、パスワードなし sudo の対象になる。
#
# 実体は images/shared/egress-guard にあり、ビルドコンテキスト (images/runtime-base)
# の外にある。env-guard (下の git hook セクション) と同じく named build context
# `egress-guard` で供給する。ビルドする側は
# `--build-context egress-guard=images/shared/egress-guard` (GitHub Actions では
# docker/build-push-action の build-contexts 入力) を渡すこと。渡さなければ以下の
# COPY で落ちる。
COPY --from=egress-guard scripts/init-project-firewall.sh /usr/local/bin/init-project-firewall.sh
RUN chown root:root /usr/local/bin/init-project-firewall.sh \
    && chmod 755 /usr/local/bin/init-project-firewall.sh

# --chmod は COPY が暗黙に作る親ディレクトリにも掛かり、644 では node が
# たどれない。ディレクトリは先に 755 で作る。
RUN install -d -m 755 -o root -g root /usr/share/doc/egress-guard
COPY --from=egress-guard --chown=root:root --chmod=644 docs/agent-brief.md /usr/share/doc/egress-guard/agent-brief.md

# visudo -c は構文検証。sudoers.d 配下に構文エラーがあると、その後の sudo 呼び出し
# 全体がパースエラーで失敗する。この行を編集して引用符や改行を壊すとビルドは通り、
# 派生プロジェクトの起動時に初めて表面化するため、base のビルド時に落とす。
RUN printf '%s ALL=(root) NOPASSWD: /usr/local/bin/init-project-firewall.sh ""\n' \
         "${USERNAME}" > /etc/sudoers.d/node-firewall \
    && chmod 0440 /etc/sudoers.d/node-firewall \
    && visudo -cf /etc/sudoers.d/node-firewall

# --- prod entrypoint / secrets-ingest / git-askpass -----------------------------
# README「prod-entrypoint.sh」。stdin の取込部 (secrets-ingest.sh) は dev でも
# ホスト側の注入スクリプトが `docker exec -i` 経由で同じファイルを呼ぶ。
# git-askpass は clone/fetch の間だけ使われる (README「clone 用トークンの破棄」)。
COPY bin/prod-entrypoint.sh bin/secrets-ingest.sh bin/git-askpass bin/git-auth-check bin/git-credential-gh-token /usr/local/bin/
RUN chown root:root /usr/local/bin/prod-entrypoint.sh /usr/local/bin/secrets-ingest.sh /usr/local/bin/git-askpass /usr/local/bin/git-auth-check /usr/local/bin/git-credential-gh-token \
    && chmod 0755 /usr/local/bin/prod-entrypoint.sh /usr/local/bin/secrets-ingest.sh /usr/local/bin/git-askpass /usr/local/bin/git-auth-check /usr/local/bin/git-credential-gh-token

# --- git: github.com の認証を自前 helper 経由へ固定する -------------------------
# 目的は README「git の認証（github.com）」。VS Code の Dev Containers 拡張が
# global の gitconfig へ書く credential helper と、統合ターミナルへ注入する
# GIT_ASKPASS を打ち消す。認証は成功するので、失敗としては現れない。
# 観測した git は 2.39.5 (Debian 12)。FROM は trixie で、この版では測り直していない。
#
# 打ち消しを環境変数でやる理由。git は credential helper を設定順 (system ->
# global -> local -> 環境変数) に呼び、最初に資格情報を返した helper で解決を
# 確定する。GIT_ASKPASS はどの helper も答えなかった場合のフォールバックでしか
# ない。全ての設定ファイルの後に適用されるのは GIT_CONFIG_COUNT 系だけなので、
# gitconfig の記述順にも environ の注入にも左右されずに認証先を固定できるのは
# こちらだけである。
#
# スロット 0 の空文字は「それまでに積まれた helper を捨てる」git の作法で、
# スロット 1 で自前を積み直す。
#
# VALUE_1 が絶対パスなのは意図的。helper 名を裸で書くと git は PATH から
# git-credential-<name> を探すが、このイメージの PATH は
# ${NPM_CONFIG_PREFIX}/bin が /usr/local/bin より先に来るため、そこへ同名の
# ものを置かれると乗っ取られる (上の shims セクションと同じ罠)。
#
# GIT_ASKPASS を消していないのは、他ホストへの https 認証と、prod の entrypoint
# 経路 (clone/fetch の間だけ使う) で使うため。
#
# GIT_CONFIG_COUNT は git が持つ唯一のカウンタで、イメージがスロット 0 と 1 の
# 2 つを占有する。利用側が同じ仕組みで設定を足すと衝突しうるので、git-auth-check が
# 対話シェルの起動時に生死を確認する (README「設定が黙って外れることへの備え」)。
#
# sshd 経由のセッションには Dockerfile の ENV がそのままでは届かない。devcontainer は
# devcontainer ツールで作る前提で、ツールがコンテナの env 全量を /etc/environment へ写す
# (devcontainer-base の PORT-FORWARDING.md)。prod container は sshd を持たないため対象外。
ENV GIT_CONFIG_COUNT=2 \
    GIT_CONFIG_KEY_0=credential.https://github.com.helper \
    GIT_CONFIG_VALUE_0="" \
    GIT_CONFIG_KEY_1=credential.https://github.com.helper \
    GIT_CONFIG_VALUE_1=/usr/local/bin/git-credential-gh-token

# --- karakuri-context: 注入済み鍵名の表示 ----------------------------
# README「注入済みの鍵は対話シェルで見える」。
#
# /etc/bash.bashrc から source する。profile.d はログインシェルでしか読まれず、
# `docker exec -it <c> bash` は非ログインシェルなので取りこぼす。
# /etc/bash.bashrc は bash が対話シェルとして起動するたびに読む。
COPY bin/karakuri-context /usr/local/bin/karakuri-context
RUN chown root:root /usr/local/bin/karakuri-context \
    && chmod 0755 /usr/local/bin/karakuri-context \
    && printf '%s\n' '. /usr/local/bin/karakuri-context' >> /etc/bash.bashrc

# entrypoint が clone/fetch する先。/src を tmpfs にする理由は README「なぜ `/src` を
# 使い捨てるのか」。
#
# ここで作るのは mount point としてのディレクトリで、起動のたびに tmpfs で覆われる。
# 所有権も compose 側の tmpfs オプション (uid=1000,gid=1000,mode=0755) が決めるが、
# tmpfs を張らずに起動した場合 (テストや素の docker run) に entrypoint (node で
# 実行される) が fetch/checkout で権限エラーにならないよう、イメージ側でも node
# 所有にしておく。
RUN mkdir -p /src && chown ${USERNAME}:${USERNAME} /src

# --- git hook: 平文 .env のコミットを防ぐ -------------------------------------
# `dotenvx precommit --install` は .git/hooks に書くため clone ごとに再実行が
# 要る。core.hooksPath をイメージへ焼き込み、全リポジトリ・全 clone・worktree に
# 自動で効かせる。同時に .husky / .githooks の pre-commit へチェーンし、他の hook
# 管理ツールを黙って上書きしない。git hook は「制約」なので runtime-base に置く
# (README「git hook」「配置規約 — 能力は最小に、制約は最大に」)。
#
# 検査の実体は共有スキャナ env-guard-scan で、CI 側の reusable workflow
# (.github/workflows/env-guard.yml) が第二 checkout で取り出して実行するのと同じ
# 1 本のファイルである。判定の実装が 2 つあると、パターンを揃えても「hook は通る
# のに CI で落ちる」が必ず残るため、実装ごと 1 本にしてある。
#
# 実体は packages/env-guard にあり、ビルドコンテキストの外なので named build
# context `env-guard` で供給する。ビルドする側は
# `--build-context env-guard=packages/env-guard` (GitHub Actions では
# docker/build-push-action の build-contexts 入力) を渡すこと。渡さなければ以下の
# COPY で落ちる。
COPY --from=env-guard bin/env-guard-scan /usr/local/bin/env-guard-scan
RUN chown root:root /usr/local/bin/env-guard-scan \
    && chmod 0755 /usr/local/bin/env-guard-scan

COPY --from=env-guard hooks/pre-commit /usr/local/share/git-hooks/pre-commit
RUN chown root:root /usr/local/share/git-hooks/pre-commit \
    && chmod 0755 /usr/local/share/git-hooks/pre-commit \
    && git config --system core.hooksPath /usr/local/share/git-hooks

USER ${USERNAME}

# このイメージは USER=node で終わる。派生 Dockerfile で root 作業が要る場合は
# 明示的に USER root へ切り替え、最後に USER node へ戻すこと。
