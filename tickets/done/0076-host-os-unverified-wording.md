---
status: close
type: docs
base: main
targets:
  - host-tools/README.md
  - host-tools/loopback-setup.sh
  - host-tools/tests/loopback-setup.test.sh
verify:
  - bash images/runtime-base/tests/shipped-symbols.test.sh
  - pnpm lint:sh
---

# ホスト OS の扱いを「実測した範囲」と「未検証」の書き方へ揃える

## 内容

host-tools の文書とコメントは、Linux を「対象にしない」と書いている。
実際に言えるのは「実測しているのは macOS と Windows(Git Bash)。Linux は未検証」までであり、Linux を避ける理由は書かれていない。
また prod の実行について、ホスト側の安全性を実測したのが macOS だけであることがどこにも書かれていない。
挙動は変えず、記述だけを次の3点で直す。

1. **`host-tools/README.md` の対象ホストの記述（「初回インストール」の冒頭）**
   - 「対象のホストは macOS と Windows(Git Bash / MSYS2) の 2 つで、Linux はホストとしては対象にしない」を、「実測しているのは macOS と Windows(Git Bash / MSYS2)。Linux は未検証」という書き方に改める。
   - 同じ箇所か、`karakuri-loopback` を説明している箇所に、Linux の既知の制限を1つ書く。`karakuri-loopback` は macOS 以外では何もせずに終わるので、Linux では `/etc/hosts` の管理ブロックが書かれない。Linux で SSH 経路のホスト名を使うなら、`/etc/hosts` へ自分で書く。
     - 根拠は `host-tools/loopback-setup.sh` の `uname -s` が `Darwin` でなければ `exit 0` する分岐である。
     - Windows で書かなくてよいのは、Git Bash の `/etc/hosts` が Windows の名前解決に使われないからである（同ファイルのコメント）。Linux ではこの前提が成り立たない。
2. **`host-tools/README.md` の「prod でコマンドを実行する」節**
   - ホスト側の安全性の実測は macOS でしか取っていないこと、Windows は未検証であることを短く書く。危険だとは書かない。
   - 実測した項目は次の3つである（2026-08 に macOS 実機で確認）。
     - prod のコンテナが core dump を残さないこと
     - ホスト側の git hook が平文の `.env` の commit を拒み、スキャナが無いときは fail-closed で止まること
     - コンテナを止めると `/run/secrets` の中身が消えること（tmpfs。dev のコンテナで確認）
   - 文言には設計書の記号や設計書へのパスを入れない（`shipped-symbols.test.sh` が host-tools/ を strict に走査する）。
3. **`host-tools/loopback-setup.sh` と `host-tools/tests/loopback-setup.test.sh` のコメント**
   - 「対応 OS は macOS と Windows の 2 つで、Linux は対象にしない」「非 Darwin は Windows だけ」を、「判定は Darwin かどうかの二値で、非 Darwin を Windows とみなしている。Linux ではこの前提が成り立たず、`/etc/hosts` が名前解決に効くのに管理ブロックが書かれない（README の既知の制限）」という書き方に改める。
   - テスト側の「対応 OS と宣言した Windows(Git Bash) の uname 出力でも同じ主張を通しておく」は、「実測している Windows(Git Bash) の uname 出力でも」に改める。テストの処理は変えない。

やらないこと:

- `loopback-setup.sh` の挙動の変更（Linux で `/etc/hosts` の管理ブロックを書くこと）。直すには Linux 実機での実測が要るため、記述だけで済ませる
- `loopback-setup.sh` が非 macOS で出す stderr の文言の変更。Linux でも Windows の理由が出るが、出力の変更は挙動の変更として扱い、今回は触れない
- Linux や Windows での新たな実測。今回は、実測していない範囲を「未検証」と書くことだけをする
- `host-tools/karakuri.sh` の「Linux は 127.0.0.0/8 が最初から自分宛て」のコメント、テストを走らせる環境が Linux であることを述べたテストのコメント。どちらも Linux を対象外とは言っていない
- prod を推奨するホストの指定。実測の範囲を書くだけにとどめる

## 保証

### 新たに宣言する保証

- なし（記述の訂正だけで、配布物の振る舞いは変わらない。実測の範囲は利用者が依存する振る舞いではない）

### 維持する保証

- macOS 以外では `karakuri-loopback` の全サブコマンドが何も変更せず 0 で終わる（`docs/guarantees.md` の `loopback-setup.sh` の節）。コメントの書き換えでこの行と食い違わないこと

### 廃止する保証

- なし（「Linux を対象にしない」は台帳の行ではなく、取り下げる約束が無い）
