---
status: draft
type: fix
base: main
targets:
  - host-tools/dock.sh
  - host-tools/karakuri.sh
  - host-tools/README.md
  - host-tools/tests/dock.test.sh
  - DEVCONTAINER.md
  - example/README.md
  - docs/guarantees.md
bundle:
  - 0093-host-tools-command-rename
  - 0094-dev-up-devcontainer-cli
  - 0095-dev-rebuild
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# kt-dev-up の起動を devcontainer CLI に任せ、postStartCommand をすべて走らせる

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動を devcontainer CLI に任せ、0095 で作り直しのコマンドを足す。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 3 枚すべてのマージの後にする。

責務の境界は次のとおりとする。karakuri が負うのは、配布物（イメージと host-tools）の安全性と、外部ツールの呼び出し方である。docker・git・ssh・Node・bw・devcontainer CLI の導入・更新・監視は利用者が負い、karakuri は必要なツールと推奨の導入方法を文書に書き、無ければ案内を出して止まる。

### 解きたい問題

`dock.sh --ensure-running` は、コンテナを `docker start` で起こした後に egress-guard の firewall だけを適用する。`devcontainer.json` の `postStartCommand` に firewall 以外の項目（ローカルの DB の起動など）を持つプロジェクトでは、それが走らないまま起動が終わる。secret が未注入なら作成の直後でも再起動になるので、通常の手順で必ず起きる。

### 変更

`--ensure-running` のうち、project が使える状態でないときの処理を次の順にする。使える状態（全コンテナが起動中で secret が注入済み）なら、今までどおり何もせず 0 を返し、CLI も要求しない。

1. `devcontainer` が PATH に無ければ、推奨の導入コマンドを示して非ゼロで終わる
2. コンテナのラベル `devcontainer.local_folder` と `devcontainer.config_file` を読む。どちらかが無ければ、devcontainer ツールで作り直すよう案内して非ゼロで終わる
3. 今と同じ順序で project の全コンテナを止める
4. `devcontainer up --workspace-folder <local_folder> --config <config_file>` を呼ぶ。失敗なら非ゼロで終わる
5. 最初に特定したコンテナが起動中であることを確かめる。違えば非ゼロで終わる。CLI が別のコンテナを作った場合に、気づかず先へ進まないためである
6. firewall を今と同じスクリプトで直接適用する。失敗なら非ゼロで終わる。`postStartCommand` に firewall を書いていないプロジェクトでも適用されるようにするためで、重ねて適用しても害は無い

1 と 2 をコンテナを止める前に行うのは、起動できないと分かっている状態で動いているコンテナを止めないためである。CLI は結果の JSON を stdout に出すので、stderr へ逃がして `--ensure-running` の stdout を空に保つ。

### CLI の挙動の根拠

配布物 `@devcontainers/cli` 0.93.0 のコードを読んで確かめた。実際の Docker では未確認である。

- `postStartCommand` を走らせたかどうかはコンテナの起動時刻で判定するので、止めて起こすたびに走る
- 既にあるコンテナには `docker compose up -d --no-recreate` を使い、作り直さない
- 失敗すると終了コード 1 を返す

Compose で作ったコンテナに 2 つのラベルが付くことは未確認で、検収で確かめる。

### 文書

- 必要なツールに devcontainer CLI を加え、推奨の導入コマンドとして `npm install -g --ignore-scripts @devcontainers/cli@0.93.0` を示す。必要な Node は 22.12 以上（同版の `package.json` の `engines`）。名前の似た別のパッケージを入れないよう、正しい名前が `@devcontainers/cli` であることを書く
- 上の「責務の境界」を `host-tools/README.md` に書く
- VS Code だけを使う利用者にも、`kt-dev-up` には CLI が要ることを書く
- `postStartCommand` は secret の注入より前に走ることを書く
- `host-tools/README.md` の「起動は…で行う」と、作成中に `up` しない旨の記述を、新しい挙動に合わせて直す

### やらないこと

- CLI の版の検査、導入の代行、ハッシュの固定、SBOM と監視への追加
- CLI が無いときに `docker start` へ落とすこと。`postStartCommand` が走らない不具合が残るため
- コンテナが無いときの作成。今までどおりエラーで終わる（0095）
- 途中で失敗したときに、止めたコンテナを元の状態へ戻すこと
- ワークスペースのフォルダを作成後に移動した場合の対応

### 検収

- `postStartCommand` に firewall 以外の項目を持つプロジェクトで `kt-dev-up` を打ち、その項目が走ること
- コンテナの id が前後で変わらないこと
- macOS と Windows の Git Bash の両方で通ること
- VS Code の拡張で作ったコンテナでも通ること

## 保証

### 新たに宣言する保証

いずれも `docs/guarantees.md` の `host-tools/tests/dock.test.sh` の節に載せる。

- 起動確認モードは、対象サービスと同じ project の全コンテナが起動中で secret が注入済み、という条件が揃わなければ、project の全コンテナを止め、コンテナの作成元のワークスペースを devcontainer CLI に起動させ、対象サービスに egress-guard の firewall を適用してから 0 を返す。CLI の起動か firewall の適用に失敗すれば非ゼロで終わる。いずれも stdout は空である（テスト: "--ensure-running starts the project through the devcontainer CLI"、"--ensure-running fails when the devcontainer CLI fails"、"--ensure-running fails when the firewall cannot be applied"）
- devcontainer CLI が無いとき、または作成元のワークスペースが分からないとき、起動確認モードはどのコンテナも止めずに非ゼロで終わり、対処を stderr に示す（テスト: "--ensure-running stops nothing when it cannot start the project"）
- `kt-dev-up` でコンテナを起動すると、`devcontainer.json` の `postStartCommand` の全項目が走る: 未検証の約束 (テスト困難: Docker と devcontainer CLI の実物が要る。検収で確認する)

### 維持する保証

- 「起動確認モードは、対象サービスと同じ project の全コンテナが起動中で secret が注入済みなら、どのコンテナも停止・起動せずに 0 を返す」。CLI が無い環境でも成り立つこと
- 標準入出力モードの全行。停止中のコンテナを起動せず、CLI も呼ばない

### 廃止する保証

- 「起動確認モードは、上の条件が揃わなければ project の全コンテナを停止し、対象サービス以外を先に、対象サービスを最後に起動し、…」: 起動を CLI に任せるので、起動の順序は compose の `depends_on` が決める。上の 1 行目に置き換える
