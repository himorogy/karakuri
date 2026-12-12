---
status: close
type: feat
base: main
issue: 36
targets:
  - images/devcontainer-base/Dockerfile
  - images/devcontainer-base/README.md
  - images/devcontainer-base/examples/Dockerfile
  - images/devcontainer-base/examples/docker-compose.yaml
  - README.md
  - .github/workflows/devcontainer-base.yml
bundle:
  - 0068-runtime-base-node26-v3
  - 0069-devcontainer-base-node26-v4
verify:
  - pnpm lint:sh
  - pnpm lint
  - pnpm test
---

# devcontainer-base を runtime-base v3（node 26）の上に載せ v4 にする

## 内容

束の全体像: base イメージ2本の土台を Node 24 から Node 26 へ移し、どちらもメジャー版を上げる。
v24 は 2026-10-20 に maintenance に入り、v26 は 2026-10-28 に Active LTS に入った（nodejs/Release の `schedule.json`、2026-12-12 に取得）。運用の規則は「Active LTS を追う」である。
Node のメジャーが変わると、派生イメージのネイティブアドオンの ABI や、同梱物（npm の版など）が変わる。浮動タグ（runtime-base `:2`、devcontainer-base `:3`）の追従者に黙って届けないため、メジャーを上げる。
順序は次のとおりで、入れ替えられない。

1. 0068: runtime-base を v3 にする（`node:26-trixie`）
2. マージ後、人間が `runtime-base-v3.0.0` を打ち、GHCR に `:3` が載るのを待つ
3. 0069（このチケット）: devcontainer-base を v4 にする（`runtime-base:3` の上に載せる）
4. 人間が `devcontainer-base-v4.0.0` を打つ

旧系統（runtime-base `:2`、devcontainer-base `:3`）は並走させず、v3 / v4 を出した後は焼かない。
このリポジトリの base を使う手持ちのプロジェクトは、すべて新系統へ移す。
v24 系の fork は、移行できないプロジェクトが実際に出た時点で切る。出なければ切らない。

**着手の前提: GHCR に `ghcr.io/himorogy/runtime-base:3` があること。**
このチケットの PR の検証ビルドは `FROM ghcr.io/himorogy/runtime-base:${RUNTIME_BASE_VERSION}` を pull する。`:3` が無いと 403 で落ちる（`.github/workflows/devcontainer-base.yml` 冒頭のコメント）。
着手時に、人間が `runtime-base-v3.0.0` を打ったことと GHCR に `:3` が載ったことを確かめる。起草の devcontainer からは GHCR に届かない。

### 変えるもの

- `images/devcontainer-base/Dockerfile`: `ARG RUNTIME_BASE_VERSION=2` を `3` にする。crit の builder（`golang:1.27-trixie`）と `CRIT_VERSION` は変えない
- `images/devcontainer-base/examples/Dockerfile`: `FROM ghcr.io/himorogy/devcontainer-base:3` を `:4` にする（コメントの `:3` も同じ）
- `images/devcontainer-base/examples/docker-compose.yaml`: 浮動タグの参照を書いたコメントを `:4` にする。いまは `:2` のままで、v3 のときに更新し漏れている
- `images/devcontainer-base/README.md`
  - 「Node 24（`node:24-trixie` 由来）」と、`curl` / `jq` の同梱の記述にある `node:24-trixie` を実態に合わせる
  - 浮動タグの参照（`:3`、`:3.4`、`:3.4.2`、`devcontainer-base-v3.0.0`、`IMAGE=...:3`）を v4 の体系に合わせる
  - 版の条件を書いた文（「`2.7.0` 以降（v3 を含む）」、「3.2.0 以降」の類）は、v4 も条件を満たすと読めるように直す。条件の版そのものは変えない
  - 避難路の「素の `node:24-trixie`」を `node:26-trixie` にする
  - 「リリース」節の「タグ体系」に、浮動タグの約束を runtime-base の README（0068）と同じ趣旨で1段落足す——浮動タグ `:N` の中では土台の Node と Debian のメジャー版を変えず、変えるときはイメージのメジャー版を上げる。機械では検査しておらず、タグを打つ人が守る
- ルートの `README.md`: 「三者の関係」の図にある `devcontainer-base:3`（2か所）を `:4` にする
- `.github/workflows/devcontainer-base.yml`: コメントのうち、浮動タグの例（`:3 / :3.4 / :3.4.2`）、`runtime-base:2` と「既定の RUNTIME_BASE_VERSION（:2 …）」、`node:24-trixie`（`pull: true` の理由）を実態に合わせる。過去のエラーログを引用している行（`load metadata for ghcr.io/himorogy/runtime-base:2`）は記録なので変えない

確かめること（検収で人間が見る。PR の CI だけでは分からないもの）:

- 焼いた node が 26 系を返す（`docker run --rm ghcr.io/himorogy/devcontainer-base:4 node --version`）
- `images/devcontainer-base/README.md` の検査手順（`IMAGE=...` から始まる節）が v4 のイメージで通る
- このイメージを使う別のリポジトリの dev を v4 で rebuild し、次が普段どおり動く
  - `postCreateCommand` から `personal-setup` が名前だけで起動する（台帳 E-a）
  - crit のレビュー（起動・コメント・Finish Review・`crit stop`）
  - エージェントの CLI（claude）が起動する
  - そのリポジトリの `pnpm install` と test。ネイティブアドオンを含む `node_modules` は作り直しが要る

### やらないこと

- タグを打つこと・GHCR に push すること（人間の手作業）
- runtime-base 側の変更（0068）
- このリポジトリ自身の `.devcontainer/Dockerfile` の pin を上げること。上げるのは、v4 が base を利用する別のリポジトリで実運用に耐えてから（`images/devcontainer-base/README.md`「判断済み」の N-1 規律）。上げるときに別のチケットを起票する
- `FROM node:` や runtime-base の参照を digest まで固定すること、digest 更新の PR を自動で作ること、マージを起点にタグを打つこと
- crit・golang builder の版上げ
- v24 系の fork を作ること
- 利用側リポジトリ向けの移行の手引きを文書として足すこと。破壊的な変更点は PR 本文とタグの注釈に書く
- `docs/archive/` の過去の記録にある Node 24 や旧タグの記述
- 検査の深さ: 対話系のツール（zsh・ripgrep・fd など）が node 26 の土台で動くかを一つずつ検証することはしない。土台の Debian は変わらないため

## 保証

### 新たに宣言する保証

- なし（参照する runtime-base のメジャー版を上げるだけで、台帳に載せる振る舞いは増えない。浮動タグの約束は 0068 と同じく README の「リリース」節に利用者向けに書き、台帳の候補層には置かない）

### 維持する保証

- 台帳 E-a（`postCreateCommand` から `personal-setup` が名前だけで起動する）。土台を替えても PATH と配置が変わらないこと。rebuild の検収で確かめる
- 台帳 J-a（`/workspaces` 配下の `safe.directory` と `core.checkStat`）。devcontainer-base の Dockerfile の `git config --system` の区間に触れないこと

### 廃止する保証

- なし（取り下げる約束は無い）
