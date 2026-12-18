---
status: draft
type: docs
base: main
targets:
  - images/shared/egress-guard/scripts/init-project-firewall.sh
  - images/shared/egress-guard/tests/firewall-config.test.sh
  - images/shared/egress-guard/tests/firewall-rules.test.sh
  - images/shared/egress-guard/tests/verify-l7.sh
  - images/shared/egress-guard/tests/ptr-spoof-harness.py
  - images/egress-proxy/Dockerfile
  - images/egress-proxy/squid.conf
  - images/egress-proxy/bin/egress-proxy-bake
  - images/egress-proxy/tests/bake.test.sh
bundle:
  - 0083-egress-guard-archive
  - 0084-egress-guard-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# egress-guard と egress-proxy のコメントを、台帳・README と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、egress-guard + egress-proxy 束の 2 枚目。
家族は 0083（`docs/archive/egress-guard-*.md` 6 本の削除と、それを指す文書側の参照の付け替え）→ 0084（この枚。`images/shared/egress-guard/` と `images/egress-proxy/` のコード内コメントの整理）。
0083 が egress-guard の README の節を整えてから着手し、コメントを畳むときはその README の節を指す。

対象は targets の 9 ファイルのコード内コメント。
`images/shared/egress-guard/templates/*.json` はコメントを持たないので対象外。
`images/egress-proxy/CHANGELOG.md` は履歴なので対象外。
着手前の計測は、`images/shared/egress-guard/` の scripts がコメント 126 ブロック・約 720 行、tests が 199 ブロック・約 780 行、`images/egress-proxy/` が 28 ブロック・約 155 行。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列は変えない。
例外は下の「archive と旧パスへの参照」に挙げた `verify-l7.sh:525` の `echo` の 1 行だけである。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の §4（`firewall-config.test.sh`）・§5（`firewall-rules.test.sh`）・§25（`bake.test.sh`）と、未検証の約束 B-a〜B-c・C-3a・H-a・I-a・L-a が固定している振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい。
- **この行は真か。** 理由として書かれた事実を周辺のコードと参照先に当てて確かめる。偽なら直す。

加えて、次に当たるものは落とす。

- egress-guard の README・`images/egress-proxy/README.md` と同じ説明。コメント側は README の節名を指す 1 行に畳む
- 経緯だけのコメント（「旧来の〜を廃止した」「かつては〜だった」の類）

外部（iptables と ipset、netfilter のカーネルの挙動、Docker と埋め込みリゾルバ、dig、curl、squid、bash）が強いる意外さの説明は最優先で残す。
残す WHY も冗長な言い回しは削るが、情報を落としてまで 1 行に詰めない。

**判断に迷うブロックは残す側に倒す**（削除しないで、必要なら言い回しだけ詰める）。
迷ったブロックは PR 本文に一覧で挙げ、PR レビューで決める。

ブロックごとの判定材料（畳み先・事実誤り・保留・コードを直す対象）は、着手の直前の裁可で調べてこの節の下に足す。

### archive と旧パスへの参照

0083 が `docs/archive/egress-guard-*.md` を削除するので、次の参照は指す先を失う（行番号は base `dd63b6d`）。
指していた節の要点がコメントの WHY として要るなら、要点をコメントに 1〜2 行で書き、要らなければ参照ごと落とす。
`docs/archive/` は指さない。

- `init-project-firewall.sh:5`「Spec: images/shared/egress-guard/docs/spec.md」（旧パス。スクリプト全体の仕様）
- `init-project-firewall.sh:60`「See docs/known-issues.md」（旧パス。`LOG` ルールがカーネルログに依存する件で、説明は known-issues ではなく design §2.11 にあった）
- `init-project-firewall.sh:517`「docs/spec.md section 9.1」（旧パス。ワイルドカードを受理しない理由）
- `init-project-firewall.sh:870`・`:1359`「design.md §2.24」（`audit` は L7 では proxy 側の動作であること、実現層の分岐点が 1 箇所であること）
- `tests/ptr-spoof-harness.py:2`、`tests/verify-l7.sh:520`・`:525`「design.md §2.23 の必須要件 2」（名前で判定する ACL に IP リテラルを持ち込ませない。PTR の偽装で許可した名前を作れるため）。`:525` は `echo` の見出しなので、出力文字列から節番号だけを落とす
- `tests/firewall-rules.test.sh:36`、`tests/verify-l7.sh:9`「docs/verification-record.md 5 節」（旧パス。しかも 5 節にこの文は無い。要点は「消えた SKIP は、あったことにされたカバレッジになる」）
- `images/egress-proxy/Dockerfile:6`「docs/archive/egress-guard-design.md §2.23」（squid の据え方の経緯。`squid.conf` のコメントを指せば足りる）

### strict 走査

`images/egress-proxy/bin/` は `images/runtime-base/tests/shipped-symbols.test.sh` の lenient 走査に入る（`pnpm test` が走らせる）。
書き直すコメントに次を持ち込まない: 裸の `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 / L7 の型）、「設計書」の語、`rev.N`。
ほかの targets は走査の対象外だが、書き直すコメントには同じものを持ち込まない。

### やらないこと

- コードの変更。設定値・出力文字列も変えない（例外は上の `verify-l7.sh:525` の 1 行）
- egress-guard の README・`images/egress-proxy/README.md`・`docs/agent-brief.md` の編集。畳み先として指すだけで、節が足りなくても書き足さない。README の付け替えは 0083 の領分
- `images/egress-proxy/CHANGELOG.md` の旧パス
- 説明コメントが欠けている箇所への追記。この枚は既存コメントの剪定だけを扱う
- 検査の深さ: 残すと判定した外部事実の説明（各ツールの挙動）を実機で測り直すことはしない。周辺のコードと台帳と参照先に当てて真偽を見るところまでとする

## 保証

### 新たに宣言する保証

- なし。コメントの削除・圧縮・訂正だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- 台帳 §4・§5（`init-project-firewall.sh` の設定の検証と規則の適用）と §25（`egress-proxy-bake`）。コメントを消す編集がコードの行に触れて振る舞いを変えるリスクがある。テストは変えない
- 台帳 B-c（`verify-l7.sh` の常設化）。`verify-l7.sh` のコメントと `:525` の出力文字列を直すので、検査の行に触れるリスクがある。Docker と外向きの到達性が要り `pnpm test` では捕まらないので、PR の差分で検査の行が変わっていないことを見る
- 台帳 §11（`shipped-symbols.test.sh`）。`images/egress-proxy/bin/` の書き直したコメントが走査の禁止記号を持ち込むリスクがある

### 廃止する保証

- なし。約束を取り下げる変更ではない
