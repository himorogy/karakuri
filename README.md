# karakuri

**複数のプロジェクトで共通に使う開発基盤を置いておくリポジトリです。**

1 つのプロジェクトで作ったものが、他のプロジェクトでも要るとわかった時点で、ここへ切り出して
バージョンの付いた形にしています。**改善を 1 か所に入れれば全プロジェクトへ伝わる**状態を
保つことが目的です。

収録しているのは、開発コンテナのベースイメージと、そこに載せる部品です。

---

## 収録物

### イメージ

- [**`images/devcontainer-base`**](./images/devcontainer-base) — 全プロジェクト共通の
devcontainer ベースイメージ。Node / pnpm / エージェントが直接使う CLI 群 /
egress-guard 本体を収録している。各プロジェクトは `FROM` で参照する

### パッケージ

- [**`egress-guard`**](./images/shared/egress-guard) — allowlist に無い宛先への
外向き通信を遮断する egress ファイアウォール。npm には公開せず、イメージに焼かれる。
**漏洩先を限定する**
- [**`@himorogy/env-guard`**](./packages/env-guard) — 平文のまま書かれた env ファイルが
git に入るのを止める検査。pre-commit hook と CI が**同じ 1 本のスクリプト**を呼びます。
**秘密がリポジトリに残らないようにする**

### 三者の関係

```
ghcr.io/himorogy/devcontainer-base:4     ← images/devcontainer-base
  ├─ Node / pnpm / git / gh / ripgrep / crit …
  ├─ egress-guard 本体（スクリプトと sudoers）
  │     ↑ images/shared/egress-guard（このリポジトリ）のソースをビルド時に焼く
  └─ env-guard のスキャナと pre-commit hook
        ↑ core.hooksPath をイメージに焼いてあるので全リポジトリに効く

プロジェクトの .devcontainer/Dockerfile
  ├─ FROM ghcr.io/himorogy/devcontainer-base:4
  └─ firewall.json（許可ドメイン。プロジェクトごとに異なる）

プロジェクトの package.json
  └─ @himorogy/env-guard（devDependency）
```

egress-guard は**イメージ側だけ**に入ります。root 権限が要り、コンテナ起動時に効くものだからです。

env-guard は**イメージ側とプロジェクトの依存の両方**に入ります。コンテナの中でコミットする限り
イメージ側の hook が効きますが、ホストの GUI git クライアントのように**コンテナの外から
コミットする経路**にはイメージの設定が届きません。そちらを塞ぐために、パッケージとしても
配っています。

---

## エージェントを前提にした設計

egress-guard と env-guard は、どちらも同じ前提の上に立っています。

**エージェントは指示に従わないことがあり、プロンプトインジェクションを受けることもあります。**
「エージェントが正しく振る舞う」ことを前提にせず、データの出ていく先（通信と、コミット）の
それぞれに、エージェントの側からは外しにくい形で手を打っています。

守れる範囲と守れない範囲は、それぞれの README と `docs/` に書いてあります。
**どちらも万能ではありません。**

allowlist の変更をエージェントに頼むときは
[`images/shared/egress-guard/docs/agent-brief.md`](./images/shared/egress-guard/docs/agent-brief.md)
を読ませてください。遮断をネットワーク障害と診断して迂回を試みるのを防ぐためです。

---

## 使い始める

- **devcontainer をホストで使う** — [`DEVCONTAINER.md`](./DEVCONTAINER.md) にホスト側のセットアップからコンテナ起動までの手順があります
- **新しいプロジェクトに入れる** — [`images/devcontainer-base/examples/`](./images/devcontainer-base/examples)  
の 4 ファイルを `.devcontainer/` にコピーし、`firewall.json` を書く
- **既存の devcontainer を載せ替える** — [`images/devcontainer-base/README.md`](./images/devcontainer-base/README.md) の「既存プロジェクトを載せ替える場合」を読むこと。
ベースイメージが焼いている pnpm の版にプロジェクト側を揃える必要があります
- **パッケージだけ使う** — 各パッケージの README に単体での導入手順があります。
ベースイメージを使わなくても入れられます

---

## 固定値の追従

`images/runtime-base` と `images/devcontainer-base` は、node / pnpm / dotenvx /
wrangler / crit / golang（crit のビルドに使う）の版を固定しています。
固定は上流の侵害リリースを自動で取り込まないための措置なので、上げる作業は自動化せず、
上げ忘れだけを監視で拾います。

- **node は Active LTS を追います。** LTS 化から数パッチ寝かせてから移行します。移行
できない利用側が出た場合は、旧 LTS の fork を検討します
- **固定値の棚卸しは月に1度です。** security advisory の影響下にあるとわかった場合だけ
例外で、即時に上げます。advisory を自動で照会できるのは npm 由来の3つ（pnpm /
dotenvx / wrangler）です。node は配布中のイメージに焼かれた版を nodejs.org の
security release と比べます。crit / golang builder の advisory はこの経路では
照会できません
- **`.github/workflows/monitor.yml` は上げ忘れを拾う装置で、上げる判断はしません。**
通知が異常検知（`alert`）のときだけ即時に対応し、それ以外は月次の棚卸しで「上げる」か
「見送る」かを確定させます。見送った対象が翌月も同じ内容で並ぶのは正常です
- **通知の文面に「advisory は照会対象外」の印が付いている対象は、棚卸しのときに人が
上流のリリースノートを読みます。** 自動で拾えるのは npm 由来の3つと node だけだからです

---

## この repo での開発

pnpm workspace（`packages/*`）です。CI が回すのと同じ 3 つをルートで実行できます。

```sh
pnpm lint      # biome
pnpm lint:sh   # shellcheck（各パッケージへ再帰）
pnpm test      # 各パッケージのテスト
```

パッケージのリリースは changeset を積んでタグを打つと GitHub Actions から公開されます。
経路の設計と、そこに置いたゲートの根拠は [`docs/secure-publish.md`](./docs/secure-publish.md)。
ベースイメージのリリースは別経路で、[`images/devcontainer-base/README.md`](./images/devcontainer-base/README.md)
の「リリース」を参照してください。

脆弱性の報告方法は [`SECURITY.md`](./SECURITY.md)。

---

## この repo 自身が egress-guard の下で動いています

`.devcontainer/firewall.json` がこのコンテナの実効ポリシーのソースです。
**自分で作ったものを自分に適用しているので、壊れればまずここで気づきます。**

### 許可ドメインを足すときは測ってから足す

`allowDomains` の `nodejs.org` がその例です。リモート接続の relay が `node-pty` を
ビルドするため、node-gyp が Node のヘッダを取りに行きます。2026-08-03 に audit モードで
観測しました（`104.16.213.131`）。`~/.cache` / `~/.vscode-server` は
いずれもコンテナローカルなので、**再ビルドのたびに繰り返されます。外すとリモート接続が
壊れます。**

> **これは「観測されなかった」を「不要」と読み違えかけた例でもあります。** 先行する
> enforce の観測に `nodejs.org` は現れていませんでした。しかし実際には、その手前で `apt` が
> `deb.debian.org` に到達できず `openssh-server` が入らないため接続自体が成立せず、
> **node-gyp がそもそも実行されていなかった**というだけでした。経緯は `b1930bd` の
> コミットメッセージにあります。

**推測で書かず、`audit` で測ってから足す。** 手順は
[`docs/archive/egress-guard-measuring-egress.md`](./docs/archive/egress-guard-measuring-egress.md)。
