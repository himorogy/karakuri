---
status: close
type: docs
base: main
targets:
  - docs/archive/devcontainer-base-migration.md
  - README.md
  - images/devcontainer-base/README.md
bundle:
  - 0080-devcontainer-base-migration-archive
  - 0081-devcontainer-base-comments
---

# devcontainer-base の載せ替えの archive を削除し、README の参照を現在形の節へ付け替える

## 内容

記述整理をアプリの単位ごとに進める束のうち、devcontainer-base 束の 1 枚目。
家族は 0080（この枚。`docs/archive/devcontainer-base-migration.md` の精読と削除、それを指す README 2 本の付け替え）→ 0081（`images/devcontainer-base/` と `.devcontainer/` のコード内コメントの整理）。
2 枚の間に順序の依存は無いが、0081 がコメントを畳むときの畳み先に devcontainer-base の README を使うので、README の参照を先に片付ける。

### archive の扱い

`docs/archive/devcontainer-base-migration.md`（337 行）は、pnpm 10 の devcontainer を pnpm 11・Node 24・`:1` タグの base へ載せ替えた時点の手順書である。
現行の base は pnpm 12.18.0・`node:26-trixie`・`:4` タグなので、版に依る記述はすべて現行とずれている。
起草時の精読の結果、各節は次のどれかに当たる。

- 現在形の文書に既に書かれている。`build.pull`、プロジェクト側に残るもの、マウント先と `workspaceFolder` の一致、`/workspaces` と親ディレクトリのマウント、移行後の確認。書かれている場所は `images/devcontainer-base/README.md` と `images/devcontainer-base/examples/` のコメント
- 現在形の文書に無い。`allowBuilds` の書き方、`node_modules` の作り直し、`runArgs` から Compose への対応表、`.npmrc` の移し先の列挙、公開経路の `auth.ini`。どれも pnpm 11 での実測かリリースノートに由来し、pnpm 12 では確かめていない
- 偽か古い。base の Node の版、pnpm を上書きする方法（現行は `pnpm_config_pm_on_fail` を上書きする）、Feature の取得の経路
- 経緯だけ。v2.0.0・2.1.0 の変遷、pnpm 11 への推奨順序

**2 番目の群は移さずに捨てる**（起草の場で人間が決めた）。
pnpm 12 で確かめていない記述を現在形へ移すと、確かめていない挙動を書くことになる。
載せ替えの要点は `images/devcontainer-base/README.md`「既存プロジェクトを載せ替える場合」の本文（`strictDepBuilds`、`.npmrc`、`pnpm/action-setup` v6 以上、`packageManager` の版合わせ、`pnpm_config_pm_on_fail`）が既に自足して持っている。

archive のパスを指すのは、root `README.md:79` と `images/devcontainer-base/README.md:180` の 2 箇所だけである（`tickets/done/` を除く。コード・workflow・テスト・CODEOWNERS・`docs/secure-publish.md` からの参照は 0 件。起草時に `git grep devcontainer-base-migration` で確認した）。

### 付け替え

- root `README.md:79〜80`（「使い始める」の「既存の devcontainer を載せ替える」）: 指し先を `images/devcontainer-base/README.md`「既存プロジェクトを載せ替える場合」へ替える。「pnpm 10 のプロジェクトは先に読む」の警告は、base が焼いている pnpm の版に揃える必要がある、という現行の要点に合わせて書き直す
- `images/devcontainer-base/README.md:180`: archive へのリンクと「pnpm 10 の devcontainer を移す場合は先に読むこと」を落とす。181〜185 行の要点は残す。「pnpm 10 の」の限定が要るかは、要点が pnpm 10 からの載せ替えに限らないかを読んで決める

### 同じ節の事実誤り

`images/devcontainer-base/README.md:174〜176` は「マウント先と `workspaceFolder` がずれると `postCreateCommand` が exit 127 で落ちる」と書く。
`postCreateCommand` は今 `personal-setup`（PATH 上のコマンド）で、相対パスで実行していないので、この症状は出ない見込みである。
`images/devcontainer-base/examples/devcontainer.json:16〜20` は「ずれてもエラーでは止まらず、エディタが空のフォルダを開く。かつての exit 127 の形の実行は無くなった」と書き換え済みである。
README の側をこの記述に合わせて直す。
空のフォルダを開くという症状は起草の場で実測していない（未確認）。直す前に、examples の記述の根拠を確かめられる範囲で確かめ、確かめられなければ症状を断定しない書き方にする。

### 書き方

Markdown は 1 文 1 行で書く（kuda 同梱 `docs/writing-rules.md`「並べ方」）。
直すのは上に挙げた行だけで、周辺の段落の改行は揃えない。

### やらないこと

- archive の 2 番目の群（pnpm 12 で確かめていない記述）の実測と、現在形への移設
- `images/devcontainer-base/README.md` と `images/devcontainer-base/PORT-FORWARDING.md` の、上に挙げた行以外の棚卸し。`README.md:266`・`:402` の `docs/secure-publish.md` へのリンクと `:404` 付近の同書への言及は、secure-publish を解体する束で扱う。`PORT-FORWARDING.md:13` の `docs/archive/runtime-base-verification-record.md` への参照は、runtime-base の束で扱う
- root `README.md:147` の `docs/archive/egress-guard-measuring-egress.md` への参照（egress-guard の束で扱う）
- `docs/archive/runtime-base-migration.md:71` が存在しない `images/devcontainer-base/migration.md` を指している件（runtime-base の束で archive ごと扱う）
- コード内コメントの整理（0081）
- 検査の深さ: archive の各節が現行と食い違うことの確認は、現行の Dockerfile・examples・README と読み合わせるところまでとする。pnpm 12 や Node 26 での実測はしない

## 保証

### 新たに宣言する保証

- なし。参照の付け替えと履歴層の文書の削除だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- なし。台帳のどの行もこの 3 ファイルを対象にしていない（`images/runtime-base/tests/shipped-symbols.test.sh` の strict 走査は `images/devcontainer-base` の文書を対象にしない）

### 廃止する保証

- なし。約束を取り下げる変更ではない
