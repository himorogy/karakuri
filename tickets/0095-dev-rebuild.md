---
status: draft
type: feat
base: main
targets:
  - host-tools/dev-rebuild.sh
  - host-tools/karakuri.sh
  - host-tools/dock.sh
  - host-tools/README.md
  - host-tools/tests/dev-rebuild.test.sh
  - host-tools/tests/karakuri.test.sh
  - host-tools/tests/dock.test.sh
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

# dev container を作り直す kt-dev-rebuild を足す

## 内容

この束は、host-tools の次のメジャー版（`host-tools-v3.0.0`）に載せる破壊的変更をまとめたものである。0093 で公開関数の接頭辞を `kt-` に変えて dev のコマンドを起動と入室に分け、0094 で dev の起動時に devcontainer CLI で `postStartCommand` を走らせ、0095 で作り直しのコマンドを足し、0096 で `dock.sh` を改名する。この順に依存する。利用側はタグの clone で受け取るので、タグを打つのは 4 枚すべてのマージの後にする。

責務の境界は次のとおりとする。karakuri が負うのは、配布物（イメージと host-tools）の安全性と、外部ツールの呼び出し方である。docker・git・ssh・Node・bw・devcontainer CLI の導入・更新・監視は利用者が負い、karakuri は必要なツールと推奨の導入方法を文書に書き、無ければ案内を出して止まる。

dev container の作り直しは、利用者が zsh 用と Git Bash 用の関数を別々に書いて済ませている。これを bash のスクリプト 1 本にまとめ、`kt-dev-rebuild` として配る。コンテナがまだ無いときの最初の作成にも同じコマンドを使えるので、`DEVCONTAINER.md` に抜けている初回作成の手順もこれで埋める。

### 使い方

```
kt-dev-rebuild [--no-cache] [<workspace>]
```

- `<workspace>` はホスト側のディレクトリで、省略時はカレント
- `--no-cache` は CLI の `--build-no-cache` として渡す
- 実体は `host-tools/dev-rebuild.sh`。`devcontainer up --remove-existing-container --workspace-folder <workspace>` を呼ぶ
- Git Bash では `cygpath -am` で `C:/...` の形にしてから渡す
- macOS 標準の bash 3.2 で動くこと。`set -u` のもとで空の配列を展開しない
- 実行前の確認は求めない。名前が動作を明示しており、named volume は残るため
- secret は注入しない。終わったら `kt-dev-up` を打つよう stderr に示す

### docker compose down を使わない理由

`docker compose down` を先に打つ方式は採らない。`@devcontainers/cli` 0.93.0 のコードでは、`--remove-existing-container` は Compose 構成でも対象サービスのコンテナを消す。また `name:` の無い Compose ファイルでは、CLI が使う project 名は `<ワークスペース名>_devcontainer` で、`docker compose -f .devcontainer/...` が使う project 名と食い違う見込みがある（後者は未確認）。食い違うと、別のプロジェクトのコンテナを落としうる。

CLI が消すのは対象サービスのコンテナだけで、egress-proxy などは消えない。設定やイメージが変わったサービスは `docker compose up` が作り直す見込みだが未確認なので、検収で確かめる。

### 文書

- `DEVCONTAINER.md` のコンテナの立ち上げに、最初に `kt-dev-rebuild` で作成し、次に `kt-dev-up` を打つ手順を書く
- `dock.sh` の、コンテナが見つからないときのエラーで `kt-dev-rebuild` を案内する
- 作り直すと、動いている作業が止まり、volume とワークスペースの外に置いたファイルが消えることを書く
- `DEVCONTAINER.md` と `host-tools/README.md` の clone の例のタグを `host-tools-v3.0.0` にする。タグは束のマージの直後に打つ

### やらないこと

- named volume の削除
- `dock.sh` の改名（0096）
- egress-proxy など、対象サービス以外のコンテナの強制的な作り直し
- 作り直しに続けて `kt-dev-up` まで行うこと
- `devcontainer.json` の有無や内容の検査。CLI のエラーに任せる

### 検収

- macOS と Windows の Git Bash で、コンテナが無い状態からの作成と、ある状態からの作り直しが通ること
- 作り直しの後も named volume の中身が残ること
- `firewall.json` を変えて作り直すと、egress-proxy にも反映されること。反映されなければ報告し、このチケットの中で直し方を決める

## 保証

### 新たに宣言する保証

上の 2 行は `docs/guarantees.md` の末尾に `host-tools/tests/dev-rebuild.test.sh` の節を新設して載せる。

- `kt-dev-rebuild` は、指定したワークスペース（省略時はカレント）の dev container を、既存のものがあれば消してから作る。`--no-cache` を付けるとイメージのキャッシュを使わない。固定しているのは CLI へ渡す指定までである（テスト: "dev-rebuild asks the devcontainer CLI to replace the container"）
- devcontainer CLI が無いとき、ワークスペースのディレクトリが無いとき、未知のオプションや余分な引数を渡したときは、コンテナに触れずに非ゼロで終わる（テスト: "dev-rebuild rejects bad input before touching docker"）
- `kt-dev-rebuild` は named volume を消さない: 未検証の約束 (テスト困難: Docker と devcontainer CLI の実物が要る。検収で確認する)

### 維持する保証

- 「ヘルプは下位スクリプトを一切呼ばず、公開している関数の名前と環境変数の現在値を出す」。`kt-dev-rebuild` も一覧に載せる
- コンテナが 0 件のときに非ゼロで終わる `dock.sh` の行。変えるのは案内の文言だけである

### 廃止する保証

- なし（コマンドの追加であり、既存の約束を取り下げない）
