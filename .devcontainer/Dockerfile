# syntax=docker/dockerfile:1

# karakuri 自身の devcontainer。
#
# devcontainer-base を参照するが、他プロジェクト（浮動タグ）とは規律を変え、
# **完全版指定（digest pin）で参照する**（bootstrap 規律。根拠は images/devcontainer-base/README.md の「判断済み」）。
# base は egress-guard を焼き込んでおり、その開発環境がこのリポジトリにある。
# 最新リリースが壊れたときに直す環境が最新リリース自身に依存しないよう、自分の最新版を参照しない。
# 通常は 1 つ前の実証済みリリースへ pin し、pin を上げるのはその版が
# base を利用する別のリポジトリで実運用に耐えたことを確認してから。
#
# 4.0.0 を選ぶ理由。Node 26 化（4.0.0）と、virtiofs 上の git の設定・焼き込み依存の版上げ（3.2.0）を
# 取り込む版で、base を利用する別のリポジトリで rebuild して普段どおり動くことを確認済み。
# 4.0.0 は pin 時点の最新版なので N-1 の字面には合わない。規律の趣旨は
# 「直す環境が最新リリース自身に依存しない」ことで、実運用に耐えた版へ上げるなら満たせる。
# 次の版が出れば 4.0.0 は 1 つ前の版になる。
FROM ghcr.io/himorogy/devcontainer-base:4.0.0@sha256:790adb27200532e6bcd68711c5fdfcefa7ae1055c49a49acaee6087087d62d9d

# --- egress-guard 実効設定 -------------------------------------------------------
USER root

COPY firewall.json /etc/egress-guard/firewall.json
RUN chown -R root:root /etc/egress-guard \
    && chmod 755 /etc/egress-guard \
    && chmod 644 /etc/egress-guard/firewall.json

# --- プロジェクト固有のパッケージ ------------------------------------------------
# shellcheck は `pnpm lint:sh` が使う。
RUN apt-get update && apt-get install -y --no-install-recommends \
      shellcheck \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

USER node
