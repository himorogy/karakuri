---
status: close
type: docs
base: main
targets:
  - docs/conventions.md
verify: []
---

# 作業で踏みやすい環境の事実と台帳の行の絞り方を conventions に書く

## 内容

このリポジトリで作業すると繰り返し踏む環境の事実と、台帳の行の書き方の方針が、どの現在形の文書にも書かれていない。
`docs/conventions.md` に次の5点を足す。
1〜4 は既存の「発見しにくい事実」節に、5 は新しい節に置く。

1. **テストの fixture は system の git 設定から切り離す。**
   - dev container は `/etc/gitconfig` に `core.hooksPath = /usr/local/share/git-hooks` を焼いており、`git init` しただけの repo もこれを継承する（2026-12-15 に `git config --system --get core.hooksPath` で確認）。
   - 切り離さないと、テストがコンテナ内では赤、CI では緑になる。
   - 既存の例は `images/runtime-base/tests/git-credential.test.sh` で、`GIT_CONFIG_SYSTEM` を fixture 側のファイルへ差し替えている。
2. **dev container の gh の `gh pr checks` は `--json` を持たない**（gh 2.46.0、2026-12-15 に `unknown flag: --json` を確認）。
   - 判定は素の出力の2列目（`pass` / `pending` / `fail`）で読む。pending や失敗があると非ゼロで終わるので、exit code だけでは判定しない。
3. **`.github/workflows/` に触れる変更を push するには、PAT に workflow の権限が要る。**
   - 無いと push が `remote rejected` になる。
   - マージ側の関門（コードオーナーの承認）は `.github/CODEOWNERS` に書いてあるので、ここには書かず、そこへの参照にとどめる。
4. **dev container に docker は無いが、イメージの配線はホスト側の使い捨てコンテナで確かめられる。**
   - `docker build -t <tag> images/devcontainer-base` の後に、`docker run --rm --tmpfs /run:uid=1000,gid=1000,mode=0755 <tag> bash -ic true` を打つ（zsh も同様）。
   - rc への追記が実際に走るか、出力の順序が正しいかが1行で見える。dev container を作り直す必要は無い。
5. **台帳の行は、テストが確かめている範囲より広く言い切らない**（新しい節「台帳の行の書き方」）。
   - 行の主張がテストの被覆より広いときは、確認できている範囲を行に明示して絞る（例: 「（`karakuri-prod-run` で確認）」「固定しているのは捕捉していることまで」）。
   - テストが1つも固定していない行を未検証の約束へ移す規則は kuda の規範が定めているので、ここには書かない。
   - 文言を弱めて台帳を実装より弱くすることとは区別する。実装が台帳どおりでテストだけに穴があるときは、文言を変えずに候補層へ積む。

やらないこと:

- 既存のテストの fixture が system の設定から切り離されているかの点検と修正
- `.github/CODEOWNERS` と `docs/secure-publish.md` の変更（コードオーナーの承認の扱いは Issue #119 で見直す）
- 「発見しにくい事実」節の前書き（載せる基準）の新設。今回は事実を足すだけにする

## 保証

### 新たに宣言する保証

- なし（作業者向けの規約と事実の記述で、配布物の振る舞いは変わらない）

### 維持する保証

- なし（台帳の行に触れない。conventions の既存の節の規則は書き換えない）

### 廃止する保証

- なし（取り下げる約束が無い）
