# host-tools

## これは何か

karakuri のうち、ホスト側で使用できる utility。
担うのは、broker から鍵を取り出してコンテナの stdin へ流す搬送路、dev / prod のコンテナへ入る入口、そして egress-proxy のアクセスログをホストの保管庫へ保全する仕組みである。
コンテナの中身（イメージ・entrypoint・コンテナ側の shim）は別の配布物が持ち、こちらはそれを起動する側だけを持つ。

karakuri が負うのは、配布物（イメージと host-tools）の安全性と、外部ツールの呼び出し方である。
docker・git・ssh・Node・bw・devcontainer CLI の導入・更新・監視は利用者が負う。
karakuri は必要なツールと推奨の導入方法を文書に書き、無ければ案内を出して止まる。

利用側へは `host-tools-v*` タグの clone として渡る。
ファイルを個別にコピーせず clone で受け取るのは、コピーが増えるほど手元のものが正本と同じかを確かめる手段が無くなるからで、clone なら書き換えは `git status` に出る。

**置き場所**
clone は dev container へ bind mount される workspace の外——ホストの固定パス——へ置く。
workspace の中に置くと、そこに常駐する LLM エージェントがこれらを書き換えられ、正規の broker を呼ぶ前後で鍵を複製する経路や、別のイメージで prod を起動する経路が成立する。

## 同梱されているコマンド

`karakuri.sh` は source して使う関数ファイルで、下の `kt-*` はすべてここが定義する。
一覧と、環境変数の説明・現在値は `kt-help` が出す。

**鍵を出す**

- `kt-broker-command` / `kt-broker-env` — broker の実行ファイルと、それへ渡す環境変数を決める差し替え点
- `broker-bitwarden.sh` — Bitwarden CLI を呼ぶ標準の broker

**鍵を渡す**

- `kt-dev-up` — dev container を起動し、未注入なら鍵を注入して、port forwarding まで済ませる（注入先が tmpfs なので、起動はこれで行う）
- `kt-run` — コンテナを経由せず、ホストで実行するコマンドへ鍵を渡す
- `kt-prod-run` — 使い捨ての prod コンテナで、指定した commit sha へ復元したコードに対してタスクランナー経由でタスクを実行する（依存の install を挟む）
- `kt-prod-up` / `kt-prod-shell` — 対話 prod 作業の土台を起動し、別の端末からそこへ入る（`kt-prod-up` は `kt-dev-up` と違い前面で動き続ける）

**コンテナを作る**

- `kt-dev-rebuild` — dev container を作り直す（無ければ作る。鍵は渡さない）

**コンテナへ入る**

- `kt-dev-shell` — 起動・注入済みの dev container へ入る（起動も注入もしない）
- `dev-container.sh` — `kt-dev-up` / `kt-dev-shell` が呼ぶ実行ファイルで、シェル関数を見ない ssh の `ProxyCommand` からは絶対パスでこちらを呼ぶ

**転送と名前解決**

- `kt-port-forward` — ssh の転送を張り直す
- `kt-loopback` — `/etc/hosts` と loopback 別名を設定する

このほかに `shims/_dotenvx`（ホスト側の dotenvx shim）と `compose.prod.yaml`（prod コンテナの定義のひな形）が入っている。
`dev-inject.sh` / `dev-rebuild.sh` / `prod-run.sh` / `host-run.sh` / `loopback-setup.sh` は上の関数が呼ぶ下位スクリプトで、直接打つ必要はない。

`proxy-log-setup.sh` と `proxy-log/` は、`karakuri.sh` の関数からは呼ばれない独立したツールで、直接実行する（詳細は下の「egress-proxy のアクセスログを保管庫へ書き出す」）。

## 旧名との対応

公開する関数の接頭辞は `karakuri-` から `kt-`（karakuri tools の略）へ、`dock.sh` は `dev-container.sh` へ変わった。

| 旧名 | 新名 |
| --- | --- |
| `karakuri-dock ... up` | `kt-dev-up` |
| `karakuri-dock ...`（`up` なし） | `kt-dev-up` の後に `kt-dev-shell` |
| `karakuri-prod-base` | `kt-prod-up` |
| `karakuri-prod-run` | `kt-prod-run` |
| `karakuri-prod-shell` | `kt-prod-shell` |
| `karakuri-run` | `kt-run` |
| `karakuri-port-forward` | `kt-port-forward` |
| `karakuri-loopback` | `kt-loopback` |
| `karakuri-help` | `kt-help` |
| `karakuri-broker-command` | `kt-broker-command` |
| `karakuri-broker-env` | `kt-broker-env` |
| `dock.sh ... --stdio` | `dev-container.sh stdio ...` |

broker の 2 つを除く旧名は、新しい名前を示して非ゼロで終わる。
例外は `dock.sh` の `--stdio` 付きの呼び出しで、新しい書き方を示したうえで `dev-container.sh stdio` へ中継する。
`~/.ssh/config` の `ProxyCommand` は `dev-container.sh stdio -p %h` の形へ書き換える。
`--stdio` を付けない `dock.sh` は、`kt-dev-up` と `kt-dev-shell` を案内して非ゼロで終わる。
旧名の関数と `dock.sh` のファイルは、次のメジャー版で消す。
`karakuri-broker-command` / `karakuri-broker-env` を再定義している場合は新名へ改める。旧名の定義が残っていると、broker を使うコマンドは止まる。

## 推奨の使い方

### 初回インストール

実測しているのは macOS と Windows(Git Bash / MSYS2)。Linux は未検証。
既知の制限として、`kt-loopback` は macOS 以外では何もせずに終わるので、Linux では `/etc/hosts` の管理ブロックが書かれない。
Linux で SSH 経路のホスト名を使うなら、`/etc/hosts` へ自分で書く。
Windows で書かなくてよいのは、Git Bash の `/etc/hosts` が Windows の名前解決に使われないからで、Linux ではこの前提が成り立たない。
clone と `.zshrc` への追記の手順は [`DEVCONTAINER.md`](../DEVCONTAINER.md) の「共通セットアップ」にある。

タグは `host-tools-v*` の系列で、イメージのリリースタグ（`runtime-base-v*`）とはリンクしていない。

`~/.config/karakuri/host-tools` を `PATH` へ足すか、そこから `~/.local/bin/` へ symlink を張る。
Windows(Git Bash) の `~` は `git clone` を打った Git Bash 上のホームで、パスは Unix 形式（`/c/Users/<name>/...`）になる。

Windows(Git Bash) では `karakuri.sh` の source を `~/.bash_profile` に書く。
Git Bash は login shell として起動し、`ssh <host> bash -lc` の経路も login shell なので、`~/.bashrc` にしか書いていないとリモート実行だけ関数が見つからない。

### 更新

更新は明示的に行う。
`git pull` で追随させない——未リリースの状態が prod の経路に入りうる。

```sh
git -C ~/.config/karakuri fetch --depth 1 origin tag host-tools-v<new>
git -C ~/.config/karakuri diff HEAD host-tools-v<new> -- host-tools/
git -C ~/.config/karakuri checkout host-tools-v<new>
```

`DEVCONTAINER.md` の手順で作った `--depth 1` の clone は履歴を持たず、`git log` では変更を読めないので、切り替える前の確認は `git diff` で行う。
履歴ごと clone している場合は、`fetch` から `--depth 1` を外す。付けたまま打つと、その clone が shallow になる（git 2.47.3 で実測）。

更新した後は新しいターミナルを開く。
`source` し直すだけでは前の版の関数が残る。v2 から v3 への更新では、残った `karakuri-broker-command` / `karakuri-broker-env` が原因で `kt-dev-up` が止まる。

### alias と設定の例

短い名前は利用者の側で付ける。
alias は関数にも効き、引数もそのまま渡るので、下をそのまま `.zshrc` / `.bashrc` へ写せばよい。

```sh
alias pf='kt-port-forward'
alias prod-run='kt-prod-run'
alias prod-up='kt-prod-up'
alias prod-shell='kt-prod-shell'
```

`kt-dev-up` と `kt-dev-shell` は alias ではなく短い関数にする。
compose project 名・broker アイテムキー・ssh Host 別名・workspace を引数で受け取るだけで `<project>-dev` のような規約を組み立てないので、引数をそのまま渡す口しか持たない alias では足りない。

```sh
dev-up() { kt-dev-up -p "$1-dev" -b "$1" -H "devc-$1" "${@:2}"; }
dev-shell() { kt-dev-shell -p "$1-dev" -w "/workspaces/$1" "${@:2}"; }
```

これを配布物に入れないのは、汎用的な名前を利用者のシェルへ勝手に持ち込まないためである。
bash に貼る場合、閉じ括弧の前の `;` は省略できない（zsh は省略できる）。

環境変数はこの形で設定する。

```sh
export KARAKURI_BW_BIN="$HOME/.dev-broker/bw"
export KARAKURI_ORG=acme
export KARAKURI_PROD_COMPOSE_DIR="$HOME/.config/acme/compose"   # <repo>.yaml を並べる
```

### bw 本体を用意する

**何のために**
標準の broker は Bitwarden CLI を呼ぶ（採用の理由は下記「broker」）。
bw 本体は karakuri の配布物ではないので clone には含まれない。
取得の手順は [`DEVCONTAINER.md`](../DEVCONTAINER.md) の「ホスト側に bitwarden cli を導入」にある。

**native ビルドを取る。`npm install -g @bitwarden/cli` は使わない**
npm 版はインストール時に postinstall が走り、update で版が黙って動き、node の版ごとのインストールになるため node を切り替えた瞬間に消える。

Windows では、同じ Releases の `bw-oss-windows-<VER>.zip` を同じ手順で置く。

**`~/.dev-broker/` は PATH に入れない**
PATH 上のディレクトリへ置くと、バージョンマネージャの shim など PATH 順で先に来たものが勝ちうる。
broker が呼ぶ実体は `KARAKURI_BW_BIN` で絶対パスを名指しする（設定例は上記「alias と設定の例」）。

鍵束は Secure Note に dotenv 形式の全文で置き、チーム共有分と個人分を別の項目に分ける。
項目名は `kt-broker-env <dev|prod> <project>` が出す。
`shared` の項目は Bitwarden に無ければ飛ばされるので、共有する鍵が無いプロジェクトでは作らなくてよい。ほかの項目は必須である。

**`BW_SESSION` をシェルへ export して常駐させない**
常駐している間は、同一ユーザーで走る任意のプロセスが無認可で vault を読める。

### devcontainer CLI を用意する

**何のために**
`kt-dev-up` は、コンテナを起動し直したときに `postStartCommand` を devcontainer CLI で走らせる。
`kt-dev-rebuild` は、コンテナの作成そのものを devcontainer CLI で行う。
VS Code の拡張だけで開発する場合も、`kt-dev-up` か `kt-dev-rebuild` を使うなら要る。

推奨の導入コマンドは次のとおりで、Node 22.12 以上が要る（同版の `package.json` の `engines`）。

```sh
npm install -g --ignore-scripts @devcontainers/cli@0.93.0
```

### dev container に入る

**何のために**
dev container の `/run/secrets` は tmpfs で、コンテナを起動するたびに空になる。
起動のたびに broker から注入し直す経路は `kt-dev-up` が持ち、入室は `kt-dev-shell` が分けて持つ（`kt-dev-shell` は起動も注入もしない）。

**どう動くか**
SSH port forwarding（`kt-port-forward`）を使う場合は、`~/.ssh/config` の設定と、初回 1 回の `kt-loopback install` が要る。
設定の書き方と、`ProxyCommand` に `dev-container.sh` の絶対パスを書く理由は [`images/devcontainer-base/PORT-FORWARDING.md`](../images/devcontainer-base/PORT-FORWARDING.md) にある。

停止は自由だが、起動は `kt-dev-up`（または devcontainer CLI）で行う。
それ以外で起動した dev は、次の `kt-dev-up` で再起動される。

`kt-dev-up` は、project が使える状態（全コンテナが起動中で secret が注入済み）でなければ project を再起動し、devcontainer CLI で `postStartCommand` を走らせて、firewall が適用されていることを確かめる。
`devcontainer.json` を書くときは次に注意する。

- `postStartCommand` は secret の注入より前に走る。secret が要る項目を置くと、そこで失敗して注入へ進めない
- firewall を適用するのはプロジェクトの `postStartCommand` なので、雛形の `sudo /usr/local/bin/init-project-firewall.sh` の行を消さない
- オブジェクト形式の項目は並行に走る。firewall より後に走らせたいものは、同じ項目の中で `&&` でつなぐ
- `postStartCommand` の変更は、コンテナを作り直すまで反映されない（`@devcontainers/cli` 0.93.0）

`kt-dev-up` を打つシェルに secret を export しておかない。
`devcontainer.json` の `remoteEnv` に `${localEnv:...}` があると、ホストの環境変数がコンテナへ渡りうる（`@devcontainers/cli` 0.93.0）。

devcontainer CLI がコンテナを作成している最中（`postCreateCommand` の実行中）に `kt-dev-up` を打たない。
secret 未注入なので再起動になり、`postCreateCommand` が途中で止まる（止まった `postCreateCommand` は再作成でやり直す）。
さらに、`kt-dev-up` が呼ぶ CLI が、残りの作成時のコマンドを走らせうる。

**保証**
[`tests/dev-inject.test.sh`](./tests/dev-inject.test.sh)、[`tests/dev-container.test.sh`](./tests/dev-container.test.sh)、[`tests/loopback-setup.test.sh`](./tests/loopback-setup.test.sh)、[`tests/karakuri.test.sh`](./tests/karakuri.test.sh)。
`postStartCommand` の全項目が走ることと、`kt-dev-up` がワークスペースに書かれたコマンドをホストで実行しないことは未検証の約束である（起源 `0094-dev-up-devcontainer-cli`）。
この「ホストで実行しない」は `kt-dev-up` だけの約束で、`kt-dev-rebuild` には当てはまらない。

### dev container を作り直す

**何のために**
`devcontainer.json`・Compose ファイル・Dockerfile の変更は、コンテナを作り直すまで反映されない。
`kt-dev-rebuild` は作り直しを 1 コマンドで行う。コンテナがまだ無いときの最初の作成にも使う。

```sh
kt-dev-rebuild [--no-cache] [<workspace>]   # 省略時はカレント
kt-dev-up -p <compose-project>              # 続けて鍵を注入する（普段の -b などを付ける）
```

**どう動くか**
**打つ前に `.devcontainer/` の差分を読む。**
`devcontainer up` は `devcontainer.json` の `initializeCommand` をホストで実行し、ホストのどこを mount するかも Compose ファイルの内容で決まる。
ワークスペースはコンテナの中の LLM エージェントが書き換えられるので、作り直しは `.devcontainer/` の今の内容を信頼する操作になる。
コマンドは内容を検査せず、実行前の確認も求めない。

作り直すと、コンテナの中で動いている作業は止まり、volume とワークスペースのどちらにも置いていないファイルは消える。

Compose ファイルに `name:` が無いと project 名はディレクトリ名から決まるので、ワークスペースのディレクトリ名を変えると、旧コンテナが残り、`-p` に渡す値も変わりうる（`@devcontainers/cli` 0.93.0）。

**保証**
[`tests/dev-rebuild.test.sh`](./tests/dev-rebuild.test.sh)。
named volume を消さないことは未検証の約束である（起源 `0095-dev-rebuild`）。

### prod でコマンドを実行する

**何のために**
prod のコマンドは、明示した commit sha から復元した使い捨てのコンテナの中で走らせる。
dev が書いたコードを prod が実行する経路の唯一のゲートは deploy 前の人間のレビューで、その前提は「レビューした対象と流したものが一致する」ことにある。
ブランチ名はその一致を切るので、完全な commit sha 以外は既定で拒否する（正本は [`compose.prod.yaml`](./compose.prod.yaml) の `GIT_REF` のコメント）。

先に compose ファイルを置く（下記「compose ファイルの置き場所と digest」）。

`package.json` の `scripts` に `_dotenvx get -f .env.prod` を書いたタスク（例: `get-secrets`）を用意し、`kt-prod-run` で呼ぶ。

```sh
kt-prod-run acme/app <sha> get-secrets
```

scripts の中では `_dotenvx` と書く（理由は `images/runtime-base/Dockerfile` の shim の節）。

**対話シェルが要る場合**
stdin が secret の搬送路なので、`docker compose run` の対話 TTY とは両立しない。
二段構えにする。

```sh
kt-prod-up acme/app <sha>   # 端末 1。kt-dev-up と違い、前面で動き続ける
kt-prod-shell app             # 端末 2
```

**実測の範囲**
ホスト側の安全性を実測したのは macOS だけで、Windows は未検証である（2026-08 に macOS 実機で確認）。
実測した項目は、prod のコンテナが core dump を残さないこと、ホスト側の git hook が平文の `.env` の commit を拒みスキャナが無いときは fail-closed で止まること、コンテナを止めると `/run/secrets` の中身が消えること（tmpfs。dev のコンテナで確認）の3つである。

**保証**
[`tests/prod-run.test.sh`](./tests/prod-run.test.sh) と [`tests/karakuri.test.sh`](./tests/karakuri.test.sh)。

## 仕組みと応用

### broker

**何のために**
秘密鍵を保管し、認可を経て dotenv 形式で stdout に出すコマンド。
鍵を環境変数にもファイルにも置かずに prod と dev へ渡すための、唯一の供給元である。

標準に Bitwarden CLI を採用しているのは、下の契約を素の状態で満たしたうえで、対象ホストの 2 つで同じ broker が動き、チーム共有の鍵束と個人の鍵束を項目の並びだけで扱えるからである。
契約をどう満たしているかの内訳は `broker-bitwarden.sh` の冒頭にある。

**どう動くか**
契約さえ満たせば実装は問わない。

1. dotenv 形式（`KEY=value` 行）を stdout に出力する
2. 保管中の実体が不揮発ストレージ上で平文でない
3. 取得時に認可（マスターパスワード等のプロンプト）が働く
4. 非対話環境で認可を得られない場合は非ゼロ終了する
5. stdout 以外へ secret を出さない

鍵束は git 管理しない。
中身は運用者ごとの個人資格情報であり、git 管理する暗号化物はプロジェクト共有の `.env.prod` だけである。

**保証**
[`tests/broker-bitwarden.test.sh`](./tests/broker-bitwarden.test.sh)。

### ホストで実行するコマンドへ鍵を渡す（`kt-run` と `_dotenvx`）

**何のために**
Electron やネイティブ拡張を持つプロジェクトなど、ホストでしかビルドできないものにも鍵が要る。
`kt-run` が broker から取り出した鍵を environ に置いてコマンドを起動し、`_dotenvx` がその鍵の有無を関門にする。

```sh
kt-run -b <broker-key> [-e dev|prod] -- <cmd> [args...]

kt-run -b acme -- dotenvx run -f .env -- pnpm build
```

**どう動くか**
`pnpm run` は `node_modules/.bin` を PATH の先頭に積むため、素の `dotenvx` という名前ではプロジェクトのローカル版に必ず負ける。
`package.json` の呼び出しを `_dotenvx` へ揃えておけば、ローカル版が勝てるのは `dotenvx` という名前の解決だけなので、関門が迂回されない。

Windows 用の `_dotenvx.cmd` も同梱する。
`pnpm` の run-script は Windows で cmd.exe から起動するため、拡張子の無いスクリプトは PATH に置いても解決されない。

`-e prod` を選ぶと、本番の私鍵がホストのビルド木に入り、その木で走る依存・postinstall・ビルドツールの子プロセス全部から読める。
`prod-run.sh` が持つ隔離（tmpfs のコンテナで走り、workspace を mount しない）はホストのビルドでは構造的に取れないので、既定は `dev` で、`prod` は明示的に打たせる。

#### CI から `_dotenvx` を解決する

`_dotenvx` へ揃えた `package.json` のスクリプトは CI からも呼ばれるが、runner には shim が無い。

```sh
git clone --depth 1 --branch host-tools-v3.0.0 https://github.com/himorogy/karakuri.git "$RUNNER_TEMP/karakuri"
export PATH="$RUNNER_TEMP/karakuri/host-tools/shims:$PATH"
```

鍵は secrets から環境変数で渡せばそのまま通る。
Windows runner でも同じレシピが成立する——パスは runner のテンポラリディレクトリを使い、POSIX 固定のパスは書かない。

移行の直後は CI が赤くなりうる。
落ちるのは鍵が供給されていないジョブで、それまで dotenvx が暗号文を値として注入したまま成功に見えていたものが顕在化しただけである。

利用側が受け入れのために行う作業:

- `package.json` の dotenvx 呼び出しを `_dotenvx` へ揃える
- ホスト実行の入口を `kt-run` 経由にする
- プロジェクトの devDependencies に `@dotenvx/dotenvx` を入れる
- ワークツリーに置いていた dotenvx の私鍵ファイルを消す
- CI に shim ディレクトリの `PATH` を足す（上記レシピ）

**保証**
[`tests/host-run.test.sh`](./tests/host-run.test.sh)、[`tests/host-shim.test.sh`](./tests/host-shim.test.sh)、[`tests/karakuri.test.sh`](./tests/karakuri.test.sh)。

### compose ファイルの置き場所と digest

**何のために**
`compose.prod.yaml` は prod の防御（`read_only`・tmpfs の記法・`cap_drop`・`init: true`）を宣言している当のものなので、エージェントが到達できる場所へは置かない。

**この置き場所は git リポジトリにしてよい。ただしどの devcontainer にも mount しない**
mount した時点で、この構成は「書き換えられないもの」から「書き換えられたら diff に出るもの」へ落ちる。

**どう動くか**
`compose.prod.yaml` はプロジェクトごとに 1 枚持つ。
置き場所をまとめて `KARAKURI_PROD_COMPOSE_DIR` に指すと、prod 系の関数が repo 名から `<repo>.yaml` を引く。

```
~/.config/prod-compose/
  <repo>.yaml
```

[`compose.prod.yaml`](./compose.prod.yaml) をこの名前でコピーし、`image:` の digest を実在のものへ差し替える。
digest は配布元のレジストリで確かめて貼る。

全プロジェクトで 1 枚を共有する `KARAKURI_PROD_COMPOSE` も残してあるが、その場合はイメージの更新が全プロジェクトへ一斉に適用される。

**保証**
[`tests/karakuri.test.sh`](./tests/karakuri.test.sh)。

### egress-proxy のアクセスログを保管庫へ書き出す

**何のために**
LLM を通らない経路（パッケージのインストールスクリプト、git hooks、エディタ拡張、常駐プロセスなど）の通信を、後から照会できる記録として残すため。
アクセスログは compose の named volume 1本にしかなく、ローテーションも保持期間も無い。
`docker compose down -v` で消える。

**どう動くか**
label `karakuri.egress-log` を持つボリュームが対象で、値がそのまま保管庫のディレクトリ名になる。
`proxy-log-setup.sh install [--interval <時間>]` が macOS の利用者権限 LaunchAgent を登録し、1時間ごとに [`proxy-log/karakuri-proxy-log-export`](./proxy-log/karakuri-proxy-log-export) を起こす。
起きたジョブは、前回の書き出し成功（状態ファイルの `result` が `ok` か `partial`）から `--interval` で選んだ時間（1〜168、既定24）が経っていなければ何もしない。
`proxy-log-setup.sh run` は手動の実行で、間隔を見ずにその場で書き出す。
Docker が動いていない回は、書き出しも状態ファイルの更新も行わない。
書き出し先は `~/.local/state/karakuri/egress-log/<project>/`（365日を超えたファイルは消える）で、実行結果は `~/.local/state/karakuri/egress-log/status` に `key=value` 形式で残る。

保管庫のファイル名は `access-<YYYYMMDDTHHMMSSZ>.log.gz`（書き出した時刻、UTC）。
状態ファイルは `run_start` / `run_end`（ISO 8601、UTC）、`result`（`ok` / `partial` / `failed`）、`interval_hours`（install で選んだ時間）と、ボリュームごとに `volume.<ボリューム名>=<状態>:<プロジェクト名>[:<行数>]` を持つ。
書き出しを行わなかった回（間隔内のスケジュール実行、Docker 不在）は状態ファイルを更新しないので、`run_start` が古いことは「ジョブが止まっている」「PC が止まっていた」「Docker が動いていなかった」のどれでもあり、状態ファイルだけでは区別できない。
`<状態>` は `running` / `stopped`（書き出し成功、`<行数>` を伴う）、`no-container` / `export-failed`（失敗、プロジェクト名のみ）、`invalid-label` / `duplicate-label`（プロジェクト名の位置に生の label 値が入る）のいずれかである。

```sh
proxy-log-setup.sh install [--interval <時間>]  # 初回 1 回（アップグレード後も）。1〜168、既定 24
proxy-log-setup.sh run                          # 手動で 1 回だけ、間隔を見ずに走らせる
proxy-log-setup.sh uninstall                    # 保管庫と状態ファイルは残る
```

`--interval` は前回の install で選んだ値を引き継がない——アップグレードで `install` を打ち直すときは毎回選び直す。

macOS 以外ではどのサブコマンドも何もせず 0 で終わる。

既存の compose を使っている場合、ボリュームの定義に label を足しただけでは効かない——ボリューム自体を作り直す必要があり、作り直すとそれまでのログは消える（`docker compose down` → `docker volume rm <vol>` → `up`）。
行の形式そのものは `images/egress-proxy/squid.conf` の `logformat` が正本で、ここには写さない。
行の形式（フィールドの並びや意味）は egress-proxy の版によって変わりうる。

**保証**
[`tests/proxy-log.test.sh`](./tests/proxy-log.test.sh)。

## リリース

`host-tools-v*` のタグを打つ。

```sh
git tag host-tools-v<new> && git push origin host-tools-v<new>
```

このタグはどのワークフローのトリガにも一致しないので CI は動かず、リポジトリのある時点に名前が付くだけである。
