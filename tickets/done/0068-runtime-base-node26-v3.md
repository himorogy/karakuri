---
status: close
type: feat
base: main
issue: 36
targets:
  - images/runtime-base/Dockerfile
  - images/runtime-base/README.md
  - images/runtime-base/bin/prod-entrypoint.sh
  - images/runtime-base/tests/verify-docker.sh
  - .github/workflows/runtime-base.yml
bundle:
  - 0068-runtime-base-node26-v3
  - 0069-devcontainer-base-node26-v4
verify:
  - pnpm lint:sh
  - pnpm lint
  - pnpm test
---

# runtime-base の土台を node 26 に移し v3 にする

## 内容

束の全体像: base イメージ2本の土台を Node 24 から Node 26 へ移し、どちらもメジャー版を上げる。
v24 は 2026-10-20 に maintenance に入り、v26 は 2026-10-28 に Active LTS に入った（nodejs/Release の `schedule.json`、2026-12-12 に取得）。運用の規則は「Active LTS を追う」である。
Node のメジャーが変わると、派生イメージのネイティブアドオンの ABI や、同梱物（npm の版など）が変わる。浮動タグ（runtime-base `:2`、devcontainer-base `:3`）の追従者に黙って届けないため、メジャーを上げる。
順序は次のとおりで、入れ替えられない。

1. 0068（このチケット）: runtime-base を v3 にする（`node:26-trixie`）
2. マージ後、人間が `runtime-base-v3.0.0` を打ち、GHCR に `:3` が載るのを待つ
3. 0069: devcontainer-base を v4 にする（`runtime-base:3` の上に載せる）
4. 人間が `devcontainer-base-v4.0.0` を打つ

旧系統（runtime-base `:2`、devcontainer-base `:3`）は並走させず、v3 / v4 を出した後は焼かない。
このリポジトリの base を使う手持ちのプロジェクトは、すべて新系統へ移す。
v24 系の fork は、移行できないプロジェクトが実際に出た時点で切る。出なければ切らない。

### 変えるもの

- `images/runtime-base/Dockerfile`
  - `FROM node:24-trixie` を `FROM node:26-trixie` にする
  - 13行目の書式（`FROM node:<major>-trixie`）は変えない。`.github/workflows/monitor.yml` がこの行から `sed` で node のメジャーを読み、maintenance / EOL までの日数を出している。書式が保たれていれば monitor 側の変更は要らない
  - node のタグに依存するコメント（58行目付近、curl の同梱の記述）を実態に合わせる。`node:26-trixie` に curl が同梱されるかは未確認。無ければ apt の一覧に足す
  - pnpm / dotenvx / wrangler の固定版は変えない。node 26 で動くことを、PR の検証ビルドの smoke test で確かめる
    - 2026-12-12 に `npm view <pkg>@<固定版> engines` で読んだ宣言は、pnpm 12.18.0 が `node >=18`、wrangler 4.159.0 が `node >=22.12.0`。dotenvx 2.38.2 は engines を宣言していない。どれも node 26 を除外していない
    - smoke test が node 26 の上で落ちたときは、同じ major の範囲で版を上げて直す。major を上げる必要が出たら、止まって報告する
- `images/runtime-base/bin/prod-entrypoint.sh`、`images/runtime-base/tests/verify-docker.sh`: `node:24` に触れているコメントを実態に合わせる。コードは変えない
- `.github/workflows/runtime-base.yml`: コメントのうち、node のタグ（`pull: true` の理由）と浮動タグの例（`:2 / :2.0 / :2.0.0`、`runtime-base-v2.0.0`）を実態に合わせる。浮動タグそのものは `docker/metadata-action` がタグ名から作るので、ワークフローの中にメジャー番号の固定は無い
- `images/runtime-base/README.md`
  - 「Node 24」と書いている箇所を「Node 26」にする
  - 浮動タグの参照（`runtime-base:2`、`runtime-base-v2.0.0`）を v3 の体系に合わせる
- `images/runtime-base/README.md` の「リリース」節に、浮動タグの約束を利用者向けに書く（PR レビューで決定。台帳の候補層には置かない）
  - 「浮動タグ `:N` の中では土台の Node と Debian のメジャー版を変えない。変えるときはイメージのメジャー版を上げる」
  - 機械検査で担保されていない約束であることを文面から読み違えられないようにする

利用側への破壊的な変更点として、次を実装時に実測し、PR 本文に書く（タグの注釈にも人間が写す）。

- `node:26-trixie` に同梱の npm の版
- corepack が同梱されているか。Node 25 以降は corepack を同梱しなくなったと理解しているが未確認。`docker run --rm node:26-trixie corepack --version` で確かめる。このリポジトリのイメージは corepack を使っていない（`git grep -i corepack -- images` が空、2026-12-12）
- ネイティブアドオンを含む `node_modules` は作り直しが要ること（ABI が変わるため）

確かめること（検収で人間が見る。PR の CI だけでは分からないもの）:

- 焼いた node が 26 系を返す（`docker run --rm ghcr.io/himorogy/runtime-base:3 node --version`）
- 焼いた pnpm がネットワーク無しで起動する（`docker run --rm --network none ghcr.io/himorogy/runtime-base:3 pnpm --version` が 12.18.0 を返す）
- `pnpm verify:docker`（`images/runtime-base/tests/verify-docker.sh`）が新しいイメージで通る

### やらないこと

- タグを打つこと・GHCR に push すること（人間の手作業）
- devcontainer-base 側の変更（0069）。`.github/workflows/devcontainer-base.yml` の `node:24-trixie` のコメント、devcontainer-base の README・examples、ルートの README（0069）
- `FROM node:` を digest まで固定すること、digest 更新の PR を自動で作ること、マージを起点にタグを打つこと。digest の固定は、自動化と同じ回でまとめて判断する
- pnpm / dotenvx / wrangler の版上げ（smoke test が落ちたときの同じ major の範囲の版上げを除く）。上げると `package.json` の `packageManager` が焼いた pnpm と食い違い、このリポジトリの dev が止まる
- このリポジトリ自身の `.devcontainer/Dockerfile` の pin を上げること
- monitor.yml の変更。node のメジャーは FROM の行から読むので、追従は自動で起きる
- 浮動タグの約束を機械検査で担保すること（タグ push の時点で、同じメジャーの最新タグの `FROM` 行と比べて落とす検査）。0056 の候補層の Debian の行の片付けと合わせて、別チケットで行う
- `.github/scripts/tests/pin-lag.test.sh` の例示の版（24）の書き換え。テストの入力であって、FROM の版とは連動しない
- v24 系の fork を作ること
- 利用側リポジトリ向けの移行の手引きを文書として足すこと。破壊的な変更点は PR 本文とタグの注釈に書く
- 検査の深さ: node 26 で削除・変更された API を利用側のコードについて洗い出すことはしない。このイメージに焼いたツールが動けば足りる

## 保証

### 新たに宣言する保証

- なし（土台の Node のメジャー版を上げるだけで、利用側に差し出す振る舞いは増えない。浮動タグの規則は利用者向けの約束として README に書く）

### 維持する保証

- 台帳 C-2a の各行（3つの shim の配置、dotenvx の shim の素通し、`core.hooksPath`、各スクリプトの実行権、`packageManager` が食い違うときに pnpm が切り替えずに止まること）。土台を替えても成り立つことを、CI の runtime-base ワークフローの smoke test で確かめる
- 台帳 §8 の shim の各行。shim が呼ぶ dotenvx / wrangler が node 26 の上で動くこと

### 廃止する保証

- なし（取り下げる約束は無い）
