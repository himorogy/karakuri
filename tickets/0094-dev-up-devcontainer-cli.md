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
  - 0096-dock-sh-rename
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# kt-dev-up の起動で、devcontainer CLI を使って postStartCommand をすべて走らせる

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動時に devcontainer CLI で `postStartCommand` を走らせ、0095 で作り直しのコマンドを足し、0096 で `dock.sh` を改名する。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 4 枚すべてのマージの後にする。

責務の境界は次のとおりとする。karakuri が負うのは、配布物（イメージと host-tools）の安全性と、外部ツールの呼び出し方である。docker・git・ssh・Node・bw・devcontainer CLI の導入・更新・監視は利用者が負い、karakuri は必要なツールと推奨の導入方法を文書に書き、無ければ案内を出して止まる。

### 解きたい問題

`dock.sh --ensure-running` は、コンテナを `docker start` で起こした後に egress-guard の firewall だけを適用する。`devcontainer.json` の `postStartCommand` に firewall 以外の項目（ローカルの DB の起動など）を持つプロジェクトでは、それが走らないまま起動が終わる。secret が未注入なら作成の直後でも再起動になるので、通常の手順で必ず起きる。

firewall だけを直接適用しているのは、`docker start` が `postStartCommand` を走らせず、`dock.sh` が起動した dev に firewall が無かったためである（0043）。firewall 以外の項目は、そのときの対象に入っていなかった。

### 変更

`--ensure-running` のうち、project が使える状態でないときの処理を次の順にする。使える状態（全コンテナが起動中で secret が注入済み）なら、今までどおり何もせず 0 を返し、CLI も要求しない。

1. `devcontainer` が PATH に無ければ、推奨の導入コマンドを示して非ゼロで終わる
2. 対象コンテナのラベル `devcontainer.local_folder` と `devcontainer.config_file` を読む。ラベルが無いか、指すディレクトリやファイルがホストに無ければ、devcontainer ツールで作り直すよう案内して非ゼロで終わる
3. project の全コンテナを止め、対象サービス以外、対象サービスの順に起動する（今と同じ）
4. `devcontainer run-user-commands --container-id <対象> --workspace-folder <local_folder> --config <config_file> --skip-post-attach` を呼ぶ。失敗なら非ゼロで終わる
5. 対象サービスに firewall が適用されていることを確かめる。適用されていなければ、`devcontainer.json` の `postStartCommand` に雛形の行を書いて作り直すよう案内し、非ゼロで終わる

1 と 2 をコンテナを止める前に行うのは、最後まで進めないと分かっている状態で動いているコンテナを止めないためである。
firewall の直接の適用はやめ、`postStartCommand` に任せる。`dock.sh` を使うプロジェクトは雛形に従っている前提で、雛形の `postStartCommand` は firewall を適用する。secret の注入に `kt-dev-up` が要るので、VS Code だけで開発する利用者も手順 5 の確認を通る。書き忘れは VS Code で起動したときにも firewall が無い状態になるので、`dock.sh` が代わりに適用して隠すより、手順 5 で不備として知らせて `devcontainer.json` を直してもらう。非ゼロで終わるので、firewall の無いコンテナへ secret を注入することも無い。
これで `kt-dev-up` と VS Code の拡張のどちらで起動しても、firewall はプロジェクトの `postStartCommand` が適用する。拡張は `dock.sh` を通らず自分で `postStartCommand` を走らせるので、拡張側の動きは変わらない。

手順 5 は、対象サービスで root として `iptables -S INPUT` を実行し、`-P INPUT DROP` の行があるかを見る。INPUT の既定の方針は `layer` と `mode` のどの組み合わせでも DROP になる（`l3` の `audit` では OUTPUT が ACCEPT になるので、OUTPUT では判定できない）。コンテナを起動し直すとルールは消えるので、前回の適用を誤って拾うことは無い。見るのは適用の有無だけで、許可リストの中身や版の新しさは見ない。

`postAttachCommand` はエディタの接続時のものなので走らせない。
CLI は結果の JSON を stdout に出すので、stderr へ逃がして `--ensure-running` の stdout を空に保つ。
4 か 5 で失敗するとコンテナは起動したまま残るが、secret は未注入なので、次の `kt-dev-up` が再起動からやり直す。

### `devcontainer up` を使わない理由

`devcontainer up` は、既にあるコンテナに対しても、ワークスペースの `devcontainer.json` に書かれた `initializeCommand` をホストで実行する。ワークスペースはコンテナの中の LLM エージェントが書き換えられるので、broker から鍵を出す直前に、エージェントの書いたコマンドがホストで走る経路ができる。clone をワークスペースの外に置いて避けている経路と同じである（`host-tools/README.md`「置き場所」）。
`run-user-commands` はコンテナの中のコマンドだけを走らせる。対象をコンテナの id で指すので、別のコンテナを作ることも、`runServices` から外れたサービスが止まったまま残ることも無い。

### CLI の挙動の根拠

`@devcontainers/cli` 0.93.0 を、応答を偽装した docker に対して実行して確かめた（2026-12-25）。実際の Docker では未確認である。

- `up` は既存のコンテナを見つける前に `initializeCommand` をホストで実行し、`run-user-commands` は実行しない
- `postStartCommand` は、コンテナの起動時刻が変わるたびに 1 回だけ、オブジェクト形式の全項目が走る。失敗すると終了コード 1 を返し、コンテナを再起動するまで再実行されない
- `onCreateCommand` と `postCreateCommand` も、CLI がコンテナの中に残す印が無ければ走る
- 走るのは、コンテナの作成時に記録されたコマンド（ラベル `devcontainer.metadata`）である。後から `devcontainer.json` の `postStartCommand` を変えても、作り直すまで反映されない
- `devcontainer.json` の `remoteEnv` は今のファイルから読まれ、`${localEnv:...}` で指したホストの環境変数がコンテナへ渡る

未確認で、検収で確かめるものは次のとおり。

- 手順 5 の判定が、firewall の適用後に通り、適用前には通らないこと。`init-project-firewall.sh` のコードを読んで決めた条件で、実行はしていない
- VS Code の拡張で作ったコンテナに 3 つのラベルが付くこと。devcontainer CLI で作ったコンテナに付くことは観測済みである（#76）
- VS Code の拡張で作ったコンテナで、CLI の印が無いために `postCreateCommand` がもう一度走るかどうか
- Git Bash で、ラベルの Windows 形式のパスが存在の検査と CLI の両方に通ること

### 文書

- 必要なツールに devcontainer CLI を加え、推奨の導入コマンドとして `npm install -g --ignore-scripts @devcontainers/cli@0.93.0` を示す。必要な Node は 22.12 以上（同版の `package.json` の `engines`）。名前の似た別のパッケージを入れないよう、正しい名前が `@devcontainers/cli` であることを書く
- 上の「責務の境界」を `host-tools/README.md` に書く
- VS Code だけを使う利用者にも、`kt-dev-up` には CLI が要ることを書く。Windows の `ssh <host> bash -lc` の経路では、login shell の PATH に `devcontainer` と `node` が要ることも書く
- `postStartCommand` は secret の注入より前に走ることを書く。secret が要る項目を置くと、そこで失敗して注入へ進めない
- firewall はプロジェクトの `postStartCommand` が適用するので、雛形の行を消さないことを書く。オブジェクト形式は項目が並行に走るので、firewall より後に走らせたいものは同じ項目の中で `&&` でつなぐことも書く
- `postStartCommand` の変更は、コンテナを作り直すまで反映されないことを書く
- `kt-dev-up` を打つシェルに secret を export しておかない理由として、`remoteEnv` の `${localEnv:...}` でコンテナへ渡りうることを書く
- `host-tools/README.md` の、作成中に `kt-dev-up` を打たない旨の記述から「firewall は `kt-dev-up` が適用する」という理由を外し、残りの作成時のコマンドが走りうることを足す

### やらないこと

- CLI の版の検査、導入の代行、ハッシュの固定、SBOM と監視への追加
- CLI が無いときに `postStartCommand` を飛ばして起動すること。`postStartCommand` が走らない不具合が残るため
- コンテナが無いときの作成。今までどおりエラーで終わる（0095）
- 途中で失敗したときに、止めたコンテナを元の状態へ戻すこと
- `dock.sh` の改名（0096）
- ワークスペースのフォルダを作成後に移動した場合の対応。手順 2 の案内で止まる
- `remoteEnv` の `${localEnv:...}` でホストの環境変数が読まれることを塞ぐこと。コンテナの作成時や VS Code の接続時と同じ経路であり、文書の注意に留める
- `postStartCommand` の項目が終わらない場合の打ち切り
- firewall の中身（許可リスト・遮断の実効・スクリプトの版）の検査
- 既に使える状態のコンテナに対する firewall の検査。何もせず 0 を返す約束を変えない

### 検収

- `postStartCommand` に firewall 以外の項目を持つプロジェクトで `kt-dev-up` を打ち、その項目が走り、firewall が適用されていること
- `postStartCommand` に firewall を書いていないプロジェクトでは、案内を出して止まり、secret が注入されないこと
- コンテナの id が前後で変わらないこと
- `initializeCommand` を書いたプロジェクトで、それがホストで走らないこと
- macOS と Windows の Git Bash の両方で通ること
- VS Code の拡張で作ったコンテナでも通ること。`postCreateCommand` がもう一度走るなら報告し、このチケットの中で扱いを決める

## 保証

### 新たに宣言する保証

いずれも `docs/guarantees.md` の `host-tools/tests/dock.test.sh` の節に載せる。

- 起動確認モードは、対象サービスと同じ project の全コンテナが起動中で secret が注入済み、という条件が揃わなければ、project の全コンテナを停止し、対象サービス以外を先に、対象サービスを最後に起動し、`devcontainer.json` の起動時のコマンドを走らせ、対象サービスに egress-guard の firewall が適用されていることを確かめてから 0 を返す。起動時のコマンドに失敗したとき、または firewall が適用されていないときは非ゼロで終わる。固定しているのは適用の有無までで、firewall の中身は見ない。いずれも stdout は空である（テスト: "--ensure-running restarts the project, then runs the start commands"、"--ensure-running fails when the start commands fail"、"--ensure-running fails when the firewall is not in place"）
- devcontainer CLI が無いとき、または作成元のワークスペースがホストに見つからないとき、起動確認モードはどのコンテナも止めずに非ゼロで終わり、対処を stderr に示す（テスト: "--ensure-running stops nothing when it cannot run the start commands"）
- `kt-dev-up` でコンテナを起動すると、コンテナの作成時に `devcontainer.json` にあった `postStartCommand` の全項目が走る: 未検証の約束 (テスト困難: Docker と devcontainer CLI の実物が要る。検収で確認する)
- `kt-dev-up` は、ワークスペースの `devcontainer.json` に書かれたコマンドをホストで実行しない: 未検証の約束 (テスト困難: devcontainer CLI の実物が要る。検収で確認する)

### 維持する保証

- 「起動確認モードは、対象サービスと同じ project の全コンテナが起動中で secret が注入済みなら、どのコンテナも停止・起動せずに 0 を返す」。CLI が無い環境でも成り立つこと
- 標準入出力モードの全行。停止中のコンテナを起動せず、CLI も呼ばない

### 廃止する保証

- 「起動確認モードは、上の条件が揃わなければ project の全コンテナを停止し、…対象サービスに egress-guard の firewall を適用してから 0 を返す。…」: 停止と起動の順序は変えず、上の 1 行目に置き換える。firewall は `dock.sh` が適用するものから、プロジェクトの `postStartCommand` が適用し `dock.sh` が確かめるものに変わる
