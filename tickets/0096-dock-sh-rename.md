---
status: draft
type: refactor
base: main
targets:
  - host-tools/dock.sh
  - host-tools/dev-container.sh
  - host-tools/karakuri.sh
  - host-tools/README.md
  - host-tools/tests/dock.test.sh
  - host-tools/tests/dev-container.test.sh
  - host-tools/tests/karakuri.test.sh
  - host-tools/tests/dev-inject.test.sh
  - host-tools/tests/prod-run.test.sh
  - images/devcontainer-base/PORT-FORWARDING.md
  - images/devcontainer-base/examples/docker-compose.yaml
  - images/runtime-base/README.md
  - DEVCONTAINER.md
  - package.json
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

# dock.sh を dev-container.sh に改名し、旧名は中継だけを残す

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動時に devcontainer CLI で `postStartCommand` を走らせ、0095 で作り直しのコマンドを足し、0096 で `dock.sh` を改名する。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 4 枚すべてのマージの後にする。

### 解きたい問題

`dock.sh` の名前は入室の関数 `karakuri-dock` に由来するが、その関数は 0093 で無くなった。実際の役目は dev container の起動・secret の有無の確認・SSH の中継・入室で、名前から中身が分からない。同じ場所に並ぶ `dev-inject.sh`・`dev-rebuild.sh` に合わせて `dev-container.sh` へ改める。

0093 で改名しなかったのは、利用者の `~/.ssh/config` の `ProxyCommand` に `dock.sh` の絶対パスが書かれていて、変えると SSH 接続が切れるためだった。旧名を中継として残せばこれを避けられる。

### 変更

- `host-tools/dock.sh` の中身を `host-tools/dev-container.sh` へ移す。オプションと動作は変えない。使い方の表示とエラーの接頭辞 `dock:` は `dev-container:` に改める
- `host-tools/dock.sh` は、新しい名前を stderr に 1 行示し、同じ引数で `dev-container.sh` を `exec` するだけのファイルにする
- `karakuri.sh` は新しい名前を呼ぶ。`kt-*` を使う利用者には旧名の案内は出ない
- テストは `dev-container.test.sh` へ移し、旧名の中継のテストもそこに置く。`package.json` の列挙も改める

旧名のファイルは次を守る。

- `--stdio` の stdout は SSH の通信そのものなので、案内は stderr だけに出し、stdin は読まず、`exec` で終わる
- 自分の置き場所は、symlink をたどってから求める。`host-tools/README.md` は `~/.local/bin/` への symlink を案内しており、`dock.sh` だけを symlink した利用者では、たどらないと隣に `dev-container.sh` が見つからない。macOS で動くよう、`readlink -f` には頼らない

旧名のファイルは、旧名の `karakuri-*` 関数と一緒に、`host-tools-v3.0.0` の次のメジャー版で消す。

### 文書

- `ProxyCommand` の例と `dock.sh` の説明を新しい名前に直す
- `host-tools/README.md` の旧名の対応表に `dock.sh` を加え、`~/.ssh/config` の `ProxyCommand` を書き換えるよう書く。消す時期の記述に旧名のファイルも含める
- `docs/guarantees.md` の節の見出しと公開面の一覧を新しい名前に直し、一覧には旧名のファイルも残す

### やらないこと

- 旧名のファイルの削除。`karakuri-*` の旧名と同じ時期に行う
- 利用者の `~/.ssh/config` の検出や書き換え
- ほかのファイル（`karakuri.sh` など）の改名
- `karakuri.test.sh` の中だけで使う `FAKE_DOCK_*` などの名前の変更
- 改名のついでの動作の変更
- 循環する symlink など、壊れた配置の扱い

### 検収

- `~/.ssh/config` を書き換えていない利用者の SSH 接続と port forwarding が、macOS と Windows の Git Bash で通り、新しい名前が案内されること
- `ProxyCommand` を新しい名前に書き換えると、案内が出ずに通ること

## 保証

### 新たに宣言する保証

`docs/guarantees.md` の `host-tools/tests/dock.test.sh` の節を `host-tools/tests/dev-container.test.sh` に改め、そこへ載せる。

- 旧名の `dock.sh` は、新しい名前を stderr に示し、同じ引数で `dev-container.sh` と同じ動作をする。自身は stdout に何も出さず、stdin も読まない。symlink 経由で呼んでも変わらない（テスト: "dock.sh hands over to dev-container.sh and keeps stdout clean"、"dock.sh works through a symlink"）

### 維持する保証

- `host-tools/tests/dock.test.sh` の節の全行。ファイル名が変わるだけで、約束は変えない
- 「ヘルプは下位スクリプトを一切呼ばず、公開している関数の名前と環境変数の現在値を出す」

### 廃止する保証

- なし（旧名でも同じ動作が続き、取り下げる約束は無い）
