---
status: draft
type: docs
base: main
targets:
  - images/runtime-base/Dockerfile
  - images/runtime-base/.dockerignore
  - images/runtime-base/bin/git-askpass
  - images/runtime-base/bin/git-auth-check
  - images/runtime-base/bin/git-credential-gh-token
  - images/runtime-base/bin/karakuri-context
  - images/runtime-base/bin/prod-entrypoint.sh
  - images/runtime-base/bin/secrets-ingest.sh
  - images/runtime-base/shims/dotenvx
  - images/runtime-base/shims/gh
  - images/runtime-base/shims/wrangler
  - images/runtime-base/templates/project/env-guard.conf
  - images/runtime-base/templates/project/env-guard.yml
  - images/runtime-base/tests/distributed-file-modes.test.sh
  - images/runtime-base/tests/entrypoint.test.sh
  - images/runtime-base/tests/env-guard.test.sh
  - images/runtime-base/tests/git-credential.test.sh
  - images/runtime-base/tests/hook.test.sh
  - images/runtime-base/tests/karakuri-context.test.sh
  - images/runtime-base/tests/prod-compose-template.test.sh
  - images/runtime-base/tests/run.sh
  - images/runtime-base/tests/secrets-ingest.test.sh
  - images/runtime-base/tests/shim.test.sh
  - images/runtime-base/tests/shipped-symbols.test.sh
  - images/runtime-base/tests/verify-docker.sh
bundle:
  - 0086-runtime-base-archive
  - 0087-runtime-base-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# runtime-base のコメントを、台帳・README と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、runtime-base 束の 2 枚目。
家族は 0086（`docs/archive/` の runtime-base 系 3 本の削除と、それを指す文書・コメントの参照の付け替え、記号の検査の逃げ道の撤去）→ 0087（この枚。`images/runtime-base/` のコード内コメント全体の整理）。
0086 が消える文書への参照を片付けてから着手し、コメントを畳むときは runtime-base の README の節を指す。

対象は targets のコード内コメント。
起草時（base `34ef448`）の計測は、Dockerfile・bin・shims がコメント 88 ブロック・約 910 行、tests が 268 ブロック・約 1,800 行。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列は変えない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の §2・§3・§6〜§12・§23 と、未検証の約束 C-1・C-2・M-a などが固定している振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい。
- **この行は真か。** 理由として書かれた事実を周辺のコードと参照先に当てて確かめる。偽なら直す。

加えて、次に当たるものは落とす。

- runtime-base の README と同じ説明。コメント側は README の節名を指す 1 行に畳む
- 経緯だけのコメント（「旧来の〜を廃止した」「かつては〜だった」の類）

外部（docker と compose、tmpfs、git、pnpm、dotenvx、wrangler、gh、sh）が強いる意外さの説明は最優先で残す。
残す WHY も冗長な言い回しは削るが、情報を落としてまで 1 行に詰めない。

**判断に迷うブロックは残す側に倒す**（削除しないで、必要なら言い回しだけ詰める）。
迷ったブロックは PR 本文に一覧で挙げ、PR レビューで決める。

### 0086 からの持ち越し

- `tests/entrypoint.test.sh:402` 付近の回帰の目的。named volume の再利用を前提にしているが、今の構成では `/src` は tmpfs である。今の構成で何を拾う検査かを書き直す。拾うものが無ければ PR 本文の「コードを直す対象」に挙げる
- `tests/verify-docker.sh:14〜22` の MEASURE の動機（「未確定の設計判断を確定させる観測」）。M1・M3・M4 などは決着済みなので、今の役割に合わせて書き直す

### 判定材料

ブロックごとの判定材料（畳み先、事実誤り、経緯だけのコメント、台帳が固定していて削除する型、保留、消してはいけない参照先）は、着手直前の後続の裁可で kitsune-scout を再委託して足す。
0086 が参照の行を書き換えるので、行番号はその後の base で取る。

### strict 走査

`bin/`・`shims/`・`templates/` と runtime-base の README は `tests/shipped-symbols.test.sh` の走査に入る（`pnpm test` が走らせる）。
0086 の後は、文書へのパスを伴っていても記号を許さない。
書き直すコメントに次を持ち込まない: 裸の `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 の型）、「設計書」の語、`rev.N`。
ほかの targets は走査の対象外だが、書き直すコメントには同じものを持ち込まない。

### やらないこと

- コードの変更。設定値・出力文字列も変えない
- runtime-base の README の編集。畳み先として指すだけで、節が足りなくても書き足さない
- 説明コメントが欠けている箇所への追記。この枚は既存コメントの剪定だけを扱う
- `packages/env-guard/` と `host-tools/` のコメント
- 検査の深さ: 残すと判定した外部事実の説明（各ツールの挙動）を実機で測り直すことはしない。周辺のコードと台帳と参照先に当てて真偽を見るところまでとする

## 保証

### 新たに宣言する保証

- なし。コメントの整理だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- `docs/guarantees.md` の runtime-base の節（§2・§3・§6〜§12・§23）。コードを変えないので、どの行も変わらない

### 廃止する保証

- なし
