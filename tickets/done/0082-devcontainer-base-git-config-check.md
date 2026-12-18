---
status: close
type: refactor
base: main
targets:
  - images/devcontainer-base/Dockerfile
verify: []
---

# devcontainer-base の GIT_CONFIG_* の存在検査を 5 変数すべてに掛け、除外の理由のコメントを落とす

## 内容

0081（devcontainer-base のコメント整理）はコードを変えない約束だったので、PR #128 の本文に「コードを直す対象」として 1 件を残した。
この枚はその 1 件を直す。

行番号は起票時の `origin/main`（d8e859f）のもの。

### 現状

`images/devcontainer-base/Dockerfile:159〜160` の `RUN` は、runtime-base が焼く `GIT_CONFIG_COUNT` / `GIT_CONFIG_KEY_0` / `GIT_CONFIG_VALUE_0` / `GIT_CONFIG_KEY_1` / `GIT_CONFIG_VALUE_1` の 5 つのうち、`VALUE_0` を除く 4 つだけを `[ -n ... ]` で確かめている。
`VALUE_0` は空が正常値（`images/runtime-base/Dockerfile:262` の `GIT_CONFIG_VALUE_0=""`）なので `-n` では検査できず、その事情と「`KEY_0` が在れば `VALUE_0` も在る」という前提を `:155〜158` の括弧書きのコメントが説明している。
コメントが検査の穴を言い訳している形であり、検査そのものを 5 つに揃えれば説明は要らない。

### 直すこと

- `VALUE_0` は「定義されていること」（空でもよい）を確かめる。POSIX sh のパラメータ展開 `${GIT_CONFIG_VALUE_0+x}` のように、未定義と空を区別する形を使う。書き方は実装者が決める
- 残る 4 つは今と同じく非空を確かめる
- `:155〜158` の括弧書き（`VALUE_0` を対象にできない理由、`KEY_0` から `VALUE_0` の存在を推す前提、`VALUE_1` を対象にする理由）を落とす。「値の原本は runtime-base 側なので、名前が変わればこの層は黙って穴が開く。ビルド時に存在を確かめて落とす」という検査の目的の 1 文は残す
- 検査が落ちたときにビルドが失敗する今の振る舞いは変えない

### 外部の道具の挙動について

- Dockerfile の `ENV X=""` で置いた変数が、後段のステージ（`FROM` で引き継いだ層）の `RUN` のシェルに「定義済みで空」として見えること: **未確認**（起草の環境に docker が無い）。
  - 実装の環境にも docker が無ければ、PR の CI（`.github/workflows/devcontainer-base.yml` の検証ビルド）が初めて確かめる。CI が赤なら、原因が「空の ENV が未定義に見える」なのかを PR で報告して止まる

### やらないこと

- 値の正しさ（`GIT_CONFIG_COUNT=2` であること、`KEY_*` が `credential.https://github.com.helper` であること、`VALUE_1` のパス）は検査しない。今回は存在の検査を揃えるだけである。値の生死は `git-auth-check` が対話シェルの起動時に見ている
- runtime-base 側の `ENV` と、その周りのコメントは変えない
- `:147〜154` の前半のコメント（5 変数が何のためにあるか）は変えない
- 失敗したときに、どの変数が欠けたかを出力する診断は足さない

## 保証

### 新たに宣言する保証

- なし（ビルド時の内部検査の書き方を変えるだけで、イメージの利用者から見える振る舞いは変わらない）

### 維持する保証

- 台帳の runtime-base の git-credential の節（10 節。`images/runtime-base/tests/git-credential.test.sh`）: runtime-base の `ENV` と helper に触れないので変わらない

### 廃止する保証

- なし（検査を広げる変更であり、既存の約束を取り下げない）
