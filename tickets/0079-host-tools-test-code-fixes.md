---
status: open # draft → open → close
type: test
base: main
targets:
  - host-tools/tests/karakuri.test.sh
  - host-tools/tests/dev-inject.test.sh
  - host-tools/tests/prod-run.test.sh
  - host-tools/tests/loopback-setup.test.sh
  - host-tools/tests/proxy-log.test.sh
verify:
  - pnpm test
  - pnpm lint:sh
---

# host-tools のテストの重複・恒真のアサーション・回数の数え上げを直す

## 内容

0040（host-tools のテストのコメント整理）はコードを変えない約束だったので、PR #125 の本文に「コードを直す対象」として 5 件を残した。
この枚はその 5 件のテストのコードを直す。
被テストのスクリプト（`host-tools/*.sh` など）は変えない。

行番号は起票時の `origin/main`（81e53f2）のもの。

### 1. `karakuri.test.sh`: 関数を再定義する heredoc と、script 退避の手順の複製

- 関数を再定義してから呼ぶブロックが 3 箇所ある（`karakuri-broker-command() {` の行が 568 行の `karakuri-prod-run` 版、757 行の `karakuri-run` 版、939 行の `karakuri-dock` 版）。
  - どれも `reset_env` の後、`mktemp` 2 つ、`$SHELL_UNDER_TEST -c '. "$KARAKURI_SH" || exit 90` に続けて関数を定義し、最後のコマンドを打ち、`ok` / `ng` と `rm -f` で終わる同じ並びである。
  - 違うのは再定義する関数の本体と、最後に呼ぶコマンドだけである。
  - `run_case`（325 行）の兄弟として、再定義する関数の定義文字列と呼ぶコマンドを受けて走らせるヘルパーを `karakuri.test.sh` の中に作り、3 箇所をそれに寄せる。
  - ヘルパーの名前と引数の形は実装者が決める。結果の受け取り方（`ok` / `ng` をヘルパーの中で出すか、`CASE_RC` 等に残して呼び出し側で判定するか）も実装者が決める。ただし `ng` の文面に stderr を添える今の診断は落とさない。
- script を退避して `run_case` を回し、戻す手順が 2 箇所ある（1019〜1021 行の `dock.sh`、1079〜1081 行の `loopback-setup.sh`）。
  - 退避と復元をヘルパーに寄せる（`run_case` を挟む形でも、退避・復元の 2 関数でもよい）。
  - **復元はアサーションより前に置く今の順序を保つ。** アサーションが落ちても、後続のケースが script の無い状態で走らないためである。
  - 1029〜1031 行の `chmod -x` / `chmod +x` は退避ではなく mode の検査なので、寄せなくてよい（寄せるかは実装者の判断）。

### 2. `karakuri.test.sh`: ディレクトリ運用のケースが単一ファイル指定を張ったまま走っている

- `reset_env`（276 行）は `KARAKURI_PROD_COMPOSE` を張り、`KARAKURI_PROD_COMPOSE_DIR` だけを `unset` する。既定は単一ファイル運用なので、`reset_env` で `KARAKURI_PROD_COMPOSE` を外すことはしない（外すと単一ファイル前提の大半のケースが落ちる）。
- ディレクトリ運用を見るケース（`KARAKURI_PROD_COMPOSE_DIR` を `export` する 4 件。repo 名から `.yaml` を引く、`.yml` へのフォールバック、両方の拡張子がある、どちらも無い）は、`export` の前に `unset KARAKURI_PROD_COMPOSE` を足し、ディレクトリ指定だけの状態で走らせる。
  - 足し方（各ケースに `unset` を書くか、ディレクトリ運用用の薄いラッパーを作るか）は実装者が決める。
- 「両方設定」を意図して張るケース（`the directory wins over the single shared file when both are set`）はそのまま残す。
- 1189〜1192 行付近の注記（`reset_env` は単一ファイル運用を張ったままなので、上の 2 件も実は「両方設定された状態」を通っている…）は、事実でなくなるので削るか書き直す。
- `host-tools/karakuri.sh` の `_karakuri_compose_mode` はディレクトリ指定を先に見るので、ディレクトリ指定だけでも 4 件は今と同じ結果になる見込みである。**通らなければ被テストの挙動の問題なので、テストを合わせずに停止して報告する。**

### 3. `dev-inject.test.sh` と `prod-run.test.sh`: 誰も読まない `CASE_STDOUT`

- 両ファイルの `run_case` が `CASE_STDOUT` に stdout を残しているが、どのアサーションも読まない（`dev-inject.test.sh` 114〜130 行、`prod-run.test.sh` 116〜132 行）。
- 変数・初期化・代入と、付随する `# shellcheck disable=SC2034` を消す。`run_case` の見出しコメントの `CASE_STDOUT` への言及も直す。
- stdout の一時ファイルを捨てるか（`>/dev/null`）、`mktemp` を残すかは実装者が決める。

### 4. `loopback-setup.test.sh`: `dirname` 同士を比べて実装を見ていないアサーション

- 1353 行の `[ "$(dirname "${HOSTS}.karakuri.new")" = "$(dirname "$HOSTS")" ]` は、テスト側が組み立てた文字列同士を比べており恒真である。
- 意図は「staging したファイルが差し替え先と同じディレクトリにある」こと（同じ fs の中の rename にするため）。
- 実際に被テストが staging した先を `$SUDO_LOG` から読む形に直す: `install ... <宛先>` の宛先と `mv <src> <dst>` の src を、具体的なファイル名（`.karakuri.new`）に頼らない正規表現で抜き出し、両者が同じパスであることと、その `dirname` が `$HOSTS` の `dirname` と等しいことを見る。
  - 抜き出せなかったときは `ng` にする（恒真に戻さない）。`ng` の文面には sudo log を添える（同じ区間のほかのアサーションと同じ形）。
- アサーション名（`hosts rename: the staged file sits in the same directory as its target`）は変えない。

### 5. `proxy-log.test.sh`: 存在確認の呼び出し回数の数え上げ（`4`）

- 1085 行の `printf '4\n' >".../exists-check-fail-after"` は、ジョブが送る `if [ -e` 確認の回数を数えて「5 回目（rm 失敗後の確かめ直し）から失敗させる」ことを表している。ジョブ側の確認の回数が増減すると、テストの意図が黙ってずれる。
- フェイク docker に、回数ではなく状況で失敗させるモードを足す: そのコンテナへ `rm -f` が送られた後の存在確認だけを失敗させる（例: `rm -f` の分岐で「rm が送られた」印のファイルを置き、`if [ -e` の分岐でその印があれば `exit 1`）。モード名は実装者が決める。
- 1085 行のケースをこのモードに置き換え、1078〜1084 行の 4 回の内訳のコメントを消す。
- `exists-check-fail-after` を使うのがこのケースだけになるなら、モードとフェイク冒頭の説明（51 行付近）も消す。
- アサーション名（`unknown recheck: ...`）は変えない。

### やらないこと

- 被テストのスクリプトの変更。
- アサーション名と `echo` の見出し文字列の変更（台帳がテスト名を引いているため）。上の 5 件で消すアサーションも無い。
- `exists-check-fail-until`（1 回目だけ失敗させる）と、`ps-running` などほかの `*-fail-after` 系の回数方式。「1 回目」は数え上げに依らないので今回は直さない。
- `host-tools/tests/` のファイル間で共有するヘルパーの lib 化。各ファイルが自前の `ok` / `ng` を持つ今の形に合わせ、ヘルパーは `karakuri.test.sh` の中に置く。
- 上の 5 件以外のテストのリファクタリングとコメント整理（0040 で済んでいる）。
- 検査の深さ: 4 で `$SUDO_LOG` の行の書式の揺れ（空白・クォートの違い）に耐える抜き出しまでは求めない。今のフェイク sudo が出す書式に合えばよい。

## 保証

### 新たに宣言する保証

- なし（テストのコードの手直しで、被テストの振る舞いも公開面も変えない）

### 維持する保証

- `docs/guarantees.md` の karakuri の節の「broker の呼び出しは2つの関数に閉じており、利用者が同名の関数を再定義すると…」と「broker の差し替え点は既存の2関数のままである…」の行。1 のヘルパー化で、再定義のケースが同じ関数・同じコマンドを検査し続けること。
- 同じ節の「compose ファイルはディレクトリ指定から2つの拡張子で探し、ディレクトリ指定が単一ファイル指定に勝つ…」の行。2 で単一ファイル指定を外した後も、両方設定のケースが優先順位を検査し続けること。
- 同じ節の、script が見つからない・実行ビットが無いときの行。1 の退避のヘルパー化で検査が外れないこと。
- `docs/guarantees.md` の loopback の節の「差し替えは同一ディレクトリへ staging してから rename で被せる形で行う…」の行（テスト: "hosts rename: nothing copies over <hosts> in place"）。4 の書き換えで同じ区間のアサーションが外れないこと。
- `docs/guarantees.md` の proxy-log の節の、書き出しの行が引く "unknown recheck: ..." のテスト。5 の置き換えで、rm 失敗後の確かめ直しが確認できないときの検査が続くこと。

### 廃止する保証

- なし（テストの検査対象を減らす変更ではない）
