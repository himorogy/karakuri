---
status: close
type: feat
base: main
targets:
  - host-tools/karakuri.sh
  - host-tools/dock.sh
  - host-tools/loopback-setup.sh
  - host-tools/shims/_dotenvx
  - host-tools/shims/_dotenvx.cmd
  - host-tools/README.md
  - host-tools/tests/karakuri.test.sh
  - host-tools/tests/dock.test.sh
  - host-tools/tests/host-shim.test.sh
  - DEVCONTAINER.md
  - example/README.md
  - images/devcontainer-base/PORT-FORWARDING.md
  - images/devcontainer-base/README.md
  - images/devcontainer-base/Dockerfile
  - images/devcontainer-base/examples/docker-compose.yaml
  - docs/guarantees.md
  - docs/conventions.md
bundle:
  - 0093-host-tools-command-rename
  - 0094-dev-up-devcontainer-cli
  - 0095-dev-rebuild
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# host-tools の公開関数を kt- 接頭辞へ改め、dev のコマンドを起動と入室に分ける

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動を devcontainer CLI に任せ、0095 で作り直しのコマンドを足す。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 3 枚すべてのマージの後にする。

責務の境界は次のとおりとする。karakuri が負うのは、配布物（イメージと host-tools）の安全性と、外部ツールの呼び出し方である。docker・git・ssh・Node・bw・devcontainer CLI の導入・更新・監視は利用者が負い、karakuri は必要なツールと推奨の導入方法を文書に書き、無ければ案内を出して止まる。

このチケットは改名と再編だけを扱う。起動の中身（`dock.sh --ensure-running`）は変えない。

`karakuri-dock` は「起動して入る」ための名前だが、実際には `up` を付けて起動だけに使うことが多い。prod 側は土台の起動と入室が別のコマンドなので、dev もそれに揃える。あわせて、長い `karakuri-` を karakuri tools の略の `kt-` に縮める。

### 名前の対応

- `karakuri-dock ... up` → `kt-dev-up`
- `karakuri-dock ...`（`up` なし） → `kt-dev-up` の後に `kt-dev-shell`
- `karakuri-prod-base` → `kt-prod-up`
- `karakuri-prod-run` / `karakuri-prod-shell` → `kt-prod-run` / `kt-prod-shell`
- `karakuri-run` / `karakuri-port-forward` / `karakuri-loopback` / `karakuri-help` → `kt-run` / `kt-port-forward` / `kt-loopback` / `kt-help`
- `karakuri-broker-command` / `karakuri-broker-env` → `kt-broker-command` / `kt-broker-env`

### コマンドの振る舞い

- `kt-dev-up -p <compose-project> [-b <broker-key>] [-H <ssh-host>] [-s <service>]`: 今の `karakuri-dock ... up` と同じことをする
- `kt-dev-shell -p <compose-project> [-s <service>] [-w <workspace>]`: 起動済みで注入済みのコンテナへ入るだけ。停止中または未注入なら、`kt-dev-up` を案内して非ゼロで終わる
- `kt-prod-up`: 今の `karakuri-prod-base` と同じ。前面で動き続ける点は `kt-dev-up` と違うので、ヘルプと README に書く

### 旧名の扱い

- broker の 2 つを除く旧名は、新しい名前を stderr に示して非ゼロで終わる関数として残す。別名として動かすと旧名が使われ続けるため、動かさない。次のメジャー版で消す
- broker の 2 つは利用者が再定義する差し替え点で、改名すると旧名での再定義が黙って無視され、既定の Bitwarden broker が使われる。そこで、broker を使う時点で旧名の関数が定義されていれば、新しい名前を示して非ゼロで終わる。karakuri 側は旧名の 2 つを定義しない

### 変えないもの

- ファイル名（`karakuri.sh`・`dock.sh` など）と `dock.sh --stdio`。`dock.sh` の絶対パスは利用者の `~/.ssh/config` の `ProxyCommand` に書かれており、変えると SSH 接続が切れる
- 環境変数 `KARAKURI_*`
- `/etc/hosts` の管理ブロックの印と、ホストに置くファイル・daemon の名前（`karakuri-loopback-aliases`・`karakuri-proxy-log-export` など）
- 内部関数の接頭辞 `_karakuri_`

### 文書

- `host-tools/README.md` に旧名と新名の対応表を置く
- `dock` 関数の例（`DEVCONTAINER.md`・`host-tools/README.md`・`example/README.md`）を、起動と入室の 2 つの短い関数の例に替える
- `karakuri.sh` 冒頭の「名前が長い」理由の記述を、`kt-` の接頭辞で衝突を避ける説明に直す
- `docs/guarantees.md` と `docs/conventions.md` にある旧名も新名に直す

### やらないこと

- 起動処理の変更（0094）
- 作り直しのコマンド（0095）
- 旧名での再定義を、broker の 2 つ以外について検出すること
- 旧名の案内で、渡された引数を新しい形へ書き換えて見せること

### 検収

- macOS の zsh と Windows の Git Bash で `kt-dev-up` と `kt-dev-shell` を順に打ち、入れること

## 保証

### 新たに宣言する保証

いずれも `docs/guarantees.md` の `host-tools/tests/karakuri.test.sh` の節に載せる。

- `kt-dev-up` は、起動確認 → secret の注入確認 →（未注入のときだけ注入）→ port forwarding の順に進み、対話シェルを開かずに終わる。転送の失敗は非ゼロで終わる。ssh の実効設定に転送の指定が無ければ、その旨を stderr に出して成功で終わる（テスト: "kt-dev-up stops after port forwarding"）
- `kt-dev-shell` は、起動中で secret が注入済みのコンテナにだけ対話シェルを開く。そうでなければ起動も注入もせず、`kt-dev-up` を案内して非ゼロで終わる（テスト: "kt-dev-shell does not start or inject"）
- broker の差し替え点以外の旧名の関数は、下位スクリプトを起動せず、新しい名前を stderr に示して非ゼロで終わる（テスト: "old names point to the new names and fail"）
- 旧名の broker 関数が定義されているとき、broker を使うコマンドは broker を起動せず、新しい名前を示して非ゼロで終わる（テスト: "an old broker override is refused, not ignored"）

### 維持する保証

- `host-tools/tests/karakuri.test.sh` の節のうち、下の廃止を除く全行。関数名の表記だけを新名に直し、約束の中身は変えない。特に、broker の 2 関数の再定義が `kt-run` を含む全経路に効くこと
- `host-tools/tests/dock.test.sh` の節の全行。標準入出力モードの案内は新しいコマンド名で示す

### 廃止する保証

- 「コンテナへの入室は、起動確認 → secret の注入確認 →（未注入のときだけ注入）→ port forwarding → 対話シェル、の順に下位コマンドを呼ぶ。…」と「`up` を付けた入室は port forwarding まで済ませたところで止まり、対話シェルを開かない」: 起動と入室を別のコマンドに分けるため
- 「ssh の実効設定に転送の指定が無ければ転送を張りに行かず、その旨を stderr に出したうえで成功として対話シェルを開く」と「転送の失敗は `up` を付けたときだけ致命的で、`up` 無しでは警告に留める。…」: 転送を張るのは `kt-dev-up` だけになり、対話シェルを開く経路に転送が無くなるため
