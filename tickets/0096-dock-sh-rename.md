---
status: draft
type: feat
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

# dock.sh を dev-container.sh に改名し、モードをサブコマンドにする

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動時に devcontainer CLI で `postStartCommand` を走らせ、0095 で作り直しのコマンドを足し、0096 で `dock.sh` を改名する。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 4 枚すべてのマージの後にする。

### 解きたい問題

`dock.sh` の名前は入室の関数 `karakuri-dock` に由来するが、その関数は 0093 で無くなった。実際の役目は dev container の起動・状態の確認・SSH の中継・入室で、名前から中身が分からない。同じ場所に並ぶ `dev-inject.sh`・`dev-rebuild.sh` に合わせて `dev-container.sh` へ改める。

モードの指定も実態と合っていない。オプション無しが入室で、`kt-dev-up` の起動の本体が `--ensure-running` なので、主従が逆に見える。`--ensure-running` は状態を確かめるだけに読めるが、実際には project の全コンテナを止めて起動し直すことがある。`--secrets-ok` は secret だけを見るように読めるが、コンテナが停止中のときも非ゼロを返す。

0093 で改名しなかったのは、利用者の `~/.ssh/config` の `ProxyCommand` に `dock.sh` の絶対パスが書かれていて、変えると SSH 接続が切れるためだった。旧名を `--stdio` の中継として残せばこれを避けられる。

### 変更

`host-tools/dock.sh` の中身を `host-tools/dev-container.sh` へ移し、モードを先頭のサブコマンドで選ぶ形にする。

```
dev-container.sh up     -p <compose-project> [-s <service>]
dev-container.sh shell  -p <compose-project> [-s <service>] [-w <workspace>]
dev-container.sh stdio  -p <compose-project> [-s <service>]
dev-container.sh check  -p <compose-project> [-s <service>]
```

| 今の `dock.sh` | `dev-container.sh` | 役目 |
| --- | --- | --- |
| `--ensure-running` | `up` | 使える状態でなければ project 全体を起動し直す |
| オプション無し | `shell` | 起動中のコンテナで対話シェルを開く |
| `--stdio` | `stdio` | 起動中で secret が注入済みのコンテナへ SSH を中継する |
| `--secrets-ok` | `check` | 起動中で secret が注入済みかを終了コードで返す |

- コンテナを起動するのは `up` だけである。`shell` と `stdio` を `up` のオプションにしないのは、どちらも起動しないため。`stdio` が起動すると、SSH クライアントの自動再接続のたびに、止めたコンテナが起き上がる（0043）
- 各サブコマンドの動作は、対応する今のモードから変えない
- サブコマンドが無いとき、または知らないものを渡されたときは、コンテナを探す前に使い方を stderr に出して非ゼロで終わる
- `-w` は `shell` だけが受け取り、ほかのサブコマンドでは未知のオプションとして扱う。`kt-dev-shell` は今 `--secrets-ok` にも `-w` を渡しているので、`check` には渡さないようにする
- `-h` / `--help` は、サブコマンドの有無によらず使い方を出して 0 で終わる
- 使い方の表示とエラーの接頭辞 `dock:` は `dev-container:` に改める。利用者が直接書くのは `stdio` だけで、残りは `kt-*` が呼ぶ内部用であることは、今と同じく使い方に書く
- 冒頭の CONTRACT のコメントを含め、モードを指す記述は新しい名前に直す
- `karakuri.sh` は新しい名前を呼ぶ。`kt-*` を使う利用者には旧名の案内は出ない

### 旧名の `dock.sh`

`~/.ssh/config` に書かれた `--stdio` の呼び出しだけを中継する。

- `--stdio` があれば、新しい書き方を stderr に示し、`--stdio` を除いた残りの引数を付けて `dev-container.sh stdio` を `exec` する。`--stdio` の位置は問わない
- `--stdio` が無ければ、`kt-dev-up` と `kt-dev-shell` を stderr に案内して非ゼロで終わる。ほかのモードは内部用で、直接打つ使い方は案内してこなかった
- stdout は SSH の通信そのものなので何も出さず、stdin は読まない
- 自分の置き場所は、symlink をたどってから求める。`host-tools/README.md` は `~/.local/bin/` への symlink を案内しており、`dock.sh` だけを symlink した利用者では、たどらないと隣に `dev-container.sh` が見つからない。`readlink -f` は使わない。古い macOS に無いとされるため（未確認）
- 隣に `dev-container.sh` が見つからなければ、`ProxyCommand` を新しい書き方に直すよう stderr に示して非ゼロで終わる。Git Bash の `ln -s` は既定で symlink でなく複製を作るとされ（未確認）、複製された `dock.sh` からは元の場所をたどれない

このファイルは、旧名の `karakuri-*` 関数と一緒に、`host-tools-v3.0.0` の次のメジャー版で消す。

### テスト

- `dock.test.sh` を `dev-container.test.sh` へ移し、旧名の中継のテストもそこに置く。`package.json` の列挙も改める
- `karakuri.test.sh` のフェイクは、モードをサブコマンドから読むように直す

### 文書

- `ProxyCommand` の例を `dev-container.sh stdio -p %h` の形に直し、`dock.sh` の説明も新しい名前に直す
- `host-tools/README.md` の旧名の対応表に `dock.sh ... --stdio` を加え、`~/.ssh/config` の `ProxyCommand` を書き換えるよう書く。旧名は非ゼロで終わるという記述には、この中継が例外であることを足す。消す時期の記述に旧名のファイルも含める
- `docs/guarantees.md` の節の見出しと公開面の一覧を新しい名前に直し、一覧には旧名のファイルも残す

### やらないこと

- 旧名のファイルの削除。`karakuri-*` の旧名と同じ時期に行う
- 利用者の `~/.ssh/config` の検出や書き換え
- ほかのファイル（`karakuri.sh` など）の改名
- `karakuri.test.sh` の中だけで使う `FAKE_DOCK_*` などの名前の変更
- `up` が起動し直す条件や手順の変更
- `dev-container.sh` で旧来のオプション（`--stdio` など）を受け付けること
- `--stdio` という文字列を `-p` などの値として渡す呼び出しや、循環する symlink など、壊れた使い方の扱い

### 検収

- `~/.ssh/config` を書き換えていない利用者の SSH 接続と port forwarding が、macOS と Windows の Git Bash で通り、新しい書き方が案内されること
- `ProxyCommand` を `dev-container.sh stdio -p %h` に書き換えると、案内が出ずに通ること
- `kt-dev-up` と `kt-dev-shell` が、macOS と Windows の Git Bash で今までどおり動くこと

## 保証

### 新たに宣言する保証

`docs/guarantees.md` の `host-tools/tests/dock.test.sh` の節を `host-tools/tests/dev-container.test.sh` に改め、そこへ載せる。

- `dev-container.sh` は、サブコマンドが無いとき、または知らないサブコマンドを渡されたとき、コンテナ探索の前に非ゼロで終わり、使い方を stderr に出す。stdout は空である（テスト: "a missing or unknown subcommand prints usage and fails"）
- 旧名の `dock.sh` に `--stdio` を付けた呼び出しは、新しい書き方を stderr に示し、`dev-container.sh stdio` と同じ動作をする。自身は stdout に何も出さず、stdin も読まない。symlink 経由で呼んでも変わらない（テスト: "dock.sh --stdio hands over to dev-container.sh and keeps stdout clean"、"dock.sh --stdio works through a symlink"）
- 旧名の `dock.sh` を `--stdio` 無しで呼ぶと、コンテナに触れず、`kt-dev-up` と `kt-dev-shell` を stderr に案内して非ゼロで終わる（テスト: "dock.sh without --stdio points to the kt- commands and fails"）

### 維持する保証

- `host-tools/tests/dock.test.sh` の節の、下で廃止する 1 行を除く全行。約束は変えず、呼び名とテスト名だけを改める。「起動確認モード」は「`up`」、「標準入出力モード」は「`stdio`」とし、compose プロジェクトの指定が無いときの行の「`--secrets-ok` と引数なしの呼び出しで確認」は「`check` で確認」とする
- 「`kt-dev-up` は、起動確認 → secret の注入確認 →（未注入のときだけ注入）→ port forwarding の順に進み、…」。「起動確認」は「起動」に改める
- 「`kt-dev-shell` は、起動中で secret が注入済みのコンテナにだけ対話シェルを開く。…」
- 「ヘルプは下位スクリプトを一切呼ばず、公開している関数の名前と環境変数の現在値を出す」

### 廃止する保証

- 「モードを指定するオプションを2つ同時に渡すと、コンテナ探索より前に非ゼロ終了し、衝突した両方の名前を出す」: サブコマンドは 1 つしか取れず、2 つの指定が起こりえないため。余分な語は「素の位置引数は…非ゼロ終了する」の行が拒否する
