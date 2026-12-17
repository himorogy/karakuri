# syntax=docker/dockerfile:1

# =============================================================================
# crit builder
#
# TARGETARCH 向けにクロスコンパイルする。ビルドは常に BUILDPLATFORM 上で行い、
# arm64 ビルド時の QEMU エミュレーションを回避する。
# =============================================================================
ARG CRIT_VERSION=v0.23.2

# 下段の `FROM ghcr.io/himorogy/runtime-base:${RUNTIME_BASE_VERSION}` が使う。
# **ここから動かさないこと。** FROM の中で参照する ARG は、最初の FROM より前
# (グローバルスコープ) で宣言する。ステージの中で宣言したものは次の FROM からは
# 見えず、空文字に展開されて `ghcr.io/himorogy/runtime-base:` という壊れた参照に
# なり、pull の前に「invalid reference format」で落ちる。イメージが取得できない
# のとは別の失敗で、エラーだけを読むと取り違えやすい。
ARG RUNTIME_BASE_VERSION=3

FROM --platform=$BUILDPLATFORM golang:1.27-trixie AS crit-builder

ARG CRIT_VERSION
ARG TARGETOS
ARG TARGETARCH

# GOBIN はクロスコンパイル時に使えないため、go install の出力先が
#   ネイティブ:       /go/bin/crit
#   クロスコンパイル: /go/bin/${GOOS}_${GOARCH}/crit
# と変わる。両方を吸収して /out/crit に正規化する。
RUN GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
      go install github.com/tomasz-tomczyk/crit/cmd/crit@${CRIT_VERSION} \
    && mkdir -p /out \
    && cp "$(find /go/bin -type f -name crit | head -n 1)" /out/crit


# =============================================================================
# devcontainer base
#
# images/runtime-base を土台とし、そこに「能力」だけを積み増す。収録方針は
# README「収録判定」。prod container でも使うものは images/runtime-base 側に置く
# (設計書 docs/prod-secret-isolation-design.md §4.5)。
# =============================================================================
FROM ghcr.io/himorogy/runtime-base:${RUNTIME_BASE_VERSION}

ARG USERNAME=node

USER root

# --- OS パッケージ (devcontainer 固有) -----------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
      zsh \
      less \
      procps \
      man-db \
      unzip \
      gnupg2 \
      ripgrep \
      fd-find \
      vim-tiny \
      openssh-server \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && rm -f /etc/ssh/ssh_host_* \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# --- sshd (inetd モード専用) ----------------------------------------------------
# 仕組みは PORT-FORWARDING.md「仕組み」、鍵の扱いは同「ホスト鍵はコンテナごとに
# 変わる」「公開鍵は karakuri-dock up で注入する」。
#
# openssh-server の postinst はビルド時にホスト鍵を生成するので、上の RUN で消す
# (残すと全コンテナ同一鍵になる)。
#
# mkdir -p /run/sshd は privilege separation ディレクトリ。/run を tmpfs にする
# 構成 (examples/docker-compose.yaml) では起動のたびに消えるため、毎回作る。
RUN printf '%s\n' \
      '#!/bin/sh' \
      '# sshd を inetd モードで起動する。ProxyCommand (docker exec) 専用。' \
      'set -eu' \
      'mkdir -p /run/sshd' \
      'ls /etc/ssh/ssh_host_*_key >/dev/null 2>&1 || ssh-keygen -A' \
      'exec /usr/sbin/sshd -i -e "$@"' \
    > /usr/local/sbin/sshd-inetd \
    && chmod 0755 /usr/local/sbin/sshd-inetd \
    && printf '%s\n' \
         '# 認可鍵は dev-inject (broker) が /run/secrets へ注入したものを第一に読む。' \
         '# 専用の注入スクリプトを不要にするため。GH_TOKEN 等の secret と同じ 1 回の' \
         '# dev-inject で SSH も有効になる (公開鍵は秘密ではない。搬送の一本化が目的)。' \
         '# ~/.ssh/authorized_keys は broker を使わない導入形態向けに残す。' \
         'AuthorizedKeysFile /run/secrets/SSH_AUTHORIZED_KEYS .ssh/authorized_keys' \
       > /etc/ssh/sshd_config.d/60-authorized-keys.conf

# node を proxy グループ (gid 13、Debian の base-passwd が固定で持つ番号。
# sidecar の `user: "13:13"` と同じ) の補助グループに入れる。compose の
# `group_add:` は PID 1 と docker exec 経由でしか効かず、上の sshd-inetd 経由の
# ログインは sshd が /etc/group から補助グループを組み直すため 13 が落ちる
# (実測: PID 1 は `Groups: 13 1000`、ssh 経由は `Groups: 1000`)。イメージ側で
# 所属を持たせ、どちらの経路でも egress-proxy の access log を読めるようにする。
RUN usermod -aG proxy ${USERNAME}

# --- crit ---------------------------------------------------------------------
# Claude Code 連携がコンテナ内の crit CLI とローカル daemon を前提とするため、
# ホストではなくコンテナ側に置く。prod container はエージェントを含まないため
# (設計書 §2.1)、crit は devcontainer-base 側だけの「能力」である。
COPY --from=crit-builder /out/crit /usr/local/bin/crit

# CRIT_HOST は設定しない (crit の既定 127.0.0.1 に委ねる)。crit は認証を持たず、
# リポジトリのファイルを読め、設定された agent_cmd を起動しうるため、loopback
# のみへ bind する。VS Code の自動転送も SSH port forwarding もコンテナ内
# loopback から接続するので、到達にはこれで足りる。
#
# CRIT_PORT と CRIT_PUBLIC_URL はここに置かない。どちらも利用側が変える値なので
# 置き場は compose の environment: (PORT-FORWARDING.md「crit のポート」、
# docs/conventions.md「環境変数の置き場」)。
#
# 更新チェックは起動の決定性と egress の予測可能性のために無効化する。利用側が
# 変える前提が無いのでここに置く。
#
# GIT_ASKPASS: git の認証を /run/secrets/GH_TOKEN から取る (注入されていなければ、
# 認証が要る操作が非ゼロ終了して顕在化する)。スクリプト本体は runtime-base が焼く。
ENV CRIT_NO_UPDATE_CHECK=1 \
    GIT_ASKPASS=/usr/local/bin/git-askpass

# GIT_CONFIG_COUNT / GIT_CONFIG_KEY_0 / GIT_CONFIG_VALUE_0 / GIT_CONFIG_KEY_1 /
# GIT_CONFIG_VALUE_1 は runtime-base が焼く。VS Code の Dev Containers 拡張が
# global gitconfig へ credential helper を書き込み、さらに統合ターミナルの
# environ へ GIT_ASKPASS を注入して上書きしてくる以上、dev で最も効かせたい
# 5 つである (狙いは runtime-base の README「git の認証（github.com）」)。
#
# 値の原本は runtime-base 側なので、名前が変わればこの層は黙って穴が開く。それを
# 避けるため、ビルド時に存在を確かめて落とす (VALUE_0 は空が正常値なので対象に
# できない。KEY_0 が在れば VALUE_0 も在るという前提を取る。VALUE_1 は自前 helper の
# 絶対パスで非空が正常値のため、KEY_1 と併せて確認対象にする)。
RUN [ -n "${GIT_CONFIG_COUNT}" ] && [ -n "${GIT_CONFIG_KEY_0}" ] \
    && [ -n "${GIT_CONFIG_KEY_1}" ] && [ -n "${GIT_CONFIG_VALUE_1}" ]

RUN crit --version

# --- virtiofs 上の作業ツリー向けの git 設定 (system) ----------------------------
# 理由と、守りが下がらない根拠は README「既知のトレードオフ」。
# safe.directory は protected configuration (system / global / コマンドライン) からしか
# 読まれないので、root 所有の /etc/gitconfig に置く。末尾の /* は git 2.46 以降の
# 前方一致で、/workspaces 自体には一致しない。
RUN git config --system --add safe.directory '/workspaces/*' \
    && git config --system core.checkStat minimal

# --- git identity ---------------------------------------------------------------
# 呼び出しは下の bash.bashrc / zshrc への追記 (karakuri-context より後) から行う。
# 呼ぶ理由は README「git identity」、導出の中身は bin/git-identity-setup 冒頭の
# コメントを参照。
COPY bin/git-identity-setup /usr/local/bin/git-identity-setup
RUN chown root:root /usr/local/bin/git-identity-setup \
    && chmod 0755 /usr/local/bin/git-identity-setup

# --- personal hook ---------------------------------------------------------------
# 狙いは bin/personal-setup 自身のコメントと README を参照。
COPY bin/personal-setup /usr/local/bin/personal-setup
RUN chown root:root /usr/local/bin/personal-setup \
    && chmod 0755 /usr/local/bin/personal-setup

# --- シェル履歴の永続化 --------------------------------------------------------
# git-identity-setup --once もここで足す (理由は「--- git identity ---」節)。
RUN mkdir -p /commandhistory \
    && touch /commandhistory/.bash_history \
    && chown -R ${USERNAME}:${USERNAME} /commandhistory \
    && printf '%s\n' \
         "export PROMPT_COMMAND='history -a'" \
         "export HISTFILE=/commandhistory/.bash_history" \
         "git-identity-setup --once" \
       >> /etc/bash.bashrc

# --- zsh 最小設定 --------------------------------------------------------------
# /etc/zsh/zshrc は interactive shell でのみ読まれる。
#
# karakuri-context (images/runtime-base 由来) は /etc/bash.bashrc からは既に
# source されているが、zsh は devcontainer-base 側にしかない (prod
# container に zsh は無い) ため、ここで zshrc にも同じ source 行を足す。
# zsh は POSIX 互換モードで karakuri-context を解釈でき (対話判定の
# `case $- in *i*)` は zsh でも効き、/run/secrets の列挙は glob ではなく
# `ls -A` で行うため zsh の nomatch 既定でも落ちない)、bash 用に書き分ける
# 必要はない (設計書 §4.3 rev.6)。
#
# git-identity-setup --once は karakuri-context の source より後に置く
# (理由は「--- git identity ---」節)。
RUN printf '%s\n' \
      'autoload -Uz compinit && compinit' \
      'HISTFILE=/commandhistory/.zsh_history' \
      'HISTSIZE=10000' \
      'SAVEHIST=10000' \
      'setopt SHARE_HISTORY APPEND_HISTORY' \
      '. /usr/local/bin/karakuri-context' \
      'git-identity-setup --once' \
    >> /etc/zsh/zshrc

# --- ディレクトリ --------------------------------------------------------------
# /workspaces は複数形。devcontainer の既定 (VS Code / Codespaces) が
# /workspaces/<リポジトリ名> にワークスペースを置くため、そこへ合わせる。
# 実際のリポジトリのディレクトリは bind mount で現れるので、ここでは親だけ作る。
RUN mkdir -p /workspaces /home/${USERNAME}/.claude /home/${USERNAME}/.codex \
    && chown -R ${USERNAME}:${USERNAME} \
         /workspaces /home/${USERNAME}/.claude /home/${USERNAME}/.codex

WORKDIR /workspaces

ENV SHELL=/bin/zsh

USER ${USERNAME}

# このイメージは USER=node で終わる。派生 Dockerfile で root 作業が要る場合は
# 明示的に USER root へ切り替え、最後に USER node へ戻すこと。
