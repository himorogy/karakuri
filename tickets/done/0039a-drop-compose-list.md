---
status: close
type: refactor
base: main
targets:
  - host-tools/karakuri.sh
verify:
  - pnpm lint:sh
  - pnpm test
---

# 呼び出し元の無い `_karakuri_compose_list` を host-tools/karakuri.sh から削除する

## 内容

0039（host-tools のスクリプトのコメント整理）の派生。
0039 のレビューで、`host-tools/karakuri.sh` の `_karakuri_compose_list` に呼び出し元が無いと分かった。
0039 はコメントだけを変える枚だったので関数は残し、ほかにも使われていないものが残っていないかを横断的に確かめたうえで派生で扱う、と裁定された。

### 起票時の棚卸しの結果

横断の範囲はリポジトリ全体（`host-tools/`・`images/`・`packages/`・`.github/`）とし、起票の場で棚卸しを済ませた。
「使われていない」の判定基準は次のとおり。

- コード（同じファイル・他のファイル・テスト・CI）から呼ばれず、読まれもしないものを未使用に数える
- `host-tools/README.md`・`docs/guarantees.md`・usage・`karakuri-help` から案内されているもの、利用者が直接打つ配布物、イメージに焼き込まれて利用者やエージェントが叩くもの、Docker が暗黙に読むもの（`.dockerignore`）は、コード上の呼び出し元が無くても使われていると数える

この基準で未使用に当たったのは `_karakuri_compose_list` の1件だけだった。
レビューで例に挙がった `host-tools/dev-inject.sh` は、`karakuri-dock` が `_karakuri_tool dev-inject.sh` で解決して呼んでおり（`karakuri.sh` の `_karakuri_dev_inject`）、台帳の host-tools の節にも載っているので、使われている。
1件だけなので、棚卸しの結果を束に分けず、削除をこの1枚で行う。

`_karakuri_compose_list` の呼び出しは、0045 の実装（`karakuri-prod-exec` と digest の2関数を削除したコミット）で消えている。
`karakuri-prod-run` と `karakuri-prod-base` は今は `_karakuri_prod_call` 経由で `_karakuri_compose_for` を使う。

### 変えること

- `host-tools/karakuri.sh` から `_karakuri_compose_list` の定義と、その直前のコメントブロックを削除する
- `_karakuri_compose_mode` は `_karakuri_compose_for` も呼んでいるので残す。ほかに `_karakuri_compose_list` だけが使っていた関数は無い
- 関数の中にあるエラーメッセージ2本（`KARAKURI_PROD_COMPOSE_DIR` がディレクトリでないとき・compose ファイルが1枚も無いとき）も一緒に消える。どちらも呼ばれない経路の中にしか無く、台帳・テスト・README のどれも固定していないことを起票時に確かめた

### やらないこと

- `tickets/done/0045-drop-prod-exec-and-digest.md` の「karakuri-prod-run / karakuri-prod-base が使うので残す」という記述は直さない。close 済みのチケットは履歴なので書き換えない
- 未使用の関数を機械で検出する仕組み（lint の追加など）は入れない。ShellCheck 0.10.0 で `host-tools/karakuri.sh` を `--shell=bash --severity=style` で検査しても、この関数について SC2329（呼ばれない関数）も SC2317 も出ないことを起票時に実測した。仕組みを足すなら別のチケットで検討する
- 棚卸しの深さの除外: Dockerfile の `COPY` のワイルドカードや `bin/*` のグロブで取り込まれるファイルの個別の突き合わせ、動的に組み立てた名前での関数呼び出し、設定ファイルのキー単位の未使用は調べていない。焼き込まれる配布物は上の判定基準で使われていると数えるので、この枚の範囲では扱わない
- `karakuri.sh` のほかの関数とコメントには触らない

## 保証

### 新たに宣言する保証

- なし（呼ばれない内部関数の削除であり、利用者から見える振る舞いは増えも減りもしない）

### 維持する保証

- `docs/guarantees.md`「13. `host-tools/tests/karakuri.test.sh` — `host-tools/karakuri.sh`」の、compose ファイルをディレクトリ指定から2つの拡張子で探し、ディレクトリ指定が単一ファイル指定に勝つという行（テスト: "[$s] a repository with both .yaml and .yml fails"）。`_karakuri_compose_list` の隣にある `_karakuri_compose_mode` と `_karakuri_compose_for` がこの行を担っているので、削除の範囲を誤ると壊れる

### 廃止する保証

- なし（削除する関数は台帳のどの行も担っていない）
