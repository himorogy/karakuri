---
status: close
type: docs
base: main
targets:
  - docs/archive/prod-secret-isolation-design.md
  - docs/archive/runtime-base-migration.md
  - docs/archive/runtime-base-verification-record.md
  - images/runtime-base/README.md
  - images/devcontainer-base/PORT-FORWARDING.md
  - example/README.md
  - images/runtime-base/bin/git-askpass
  - images/runtime-base/bin/karakuri-context
  - images/runtime-base/bin/prod-entrypoint.sh
  - images/runtime-base/bin/secrets-ingest.sh
  - images/runtime-base/shims/dotenvx
  - images/runtime-base/shims/gh
  - images/runtime-base/shims/wrangler
  - images/runtime-base/Dockerfile
  - images/devcontainer-base/Dockerfile
  - .github/workflows/env-guard.yml
  - .github/workflows/runtime-base-verify.yml
  - images/runtime-base/tests/entrypoint.test.sh
  - images/runtime-base/tests/shim.test.sh
  - images/runtime-base/tests/git-credential.test.sh
  - images/runtime-base/tests/verify-docker.sh
  - images/runtime-base/tests/shipped-symbols.test.sh
  - docs/guarantees.md
bundle:
  - 0086-runtime-base-archive
  - 0087-runtime-base-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# runtime-base の archive 3 本を削除し、それを指す参照と記号の検査の逃げ道を畳む

## 内容

記述整理をアプリの単位ごとに進める束のうち、runtime-base 束の 1 枚目。
家族は 0086（この枚。`docs/archive/` の runtime-base 系 3 本の削除と、それを指す文書・コメントの参照の付け替え、記号の検査の逃げ道の撤去）→ 0087（`images/runtime-base/` のコード内コメント全体の整理）。
0087 がコメントを剪定する前に、消える文書への参照をこの枚で片付ける。

### archive の扱い

3 本（`prod-secret-isolation-design.md` 1,106 行、`runtime-base-migration.md` 379 行、`runtime-base-verification-record.md` 1,335 行）は削除する。
3 本どうしのパス参照は無く、`docs/secure-publish.md`・`docs/guarantees.md`・`docs/conventions.md` からの参照も無い。
`runtime-base-migration.md` を指す参照は 1 件も無い。

**移すのは、参照元の文が自足するのに要る分と、下の「脅威モデル」だけにする。**
それ以外の記述（却下した案、版付きの実測ログ、検証項目表、未決事項の記録）は移さずに捨てる。
移す内容は、実装者が削除の前に archive の該当節を読んで書き、現行のコード・README・台帳と食い違わないことを確かめる。
確かめられない内容は移さず、文の側を自足する形に書き直す。

### 参照の範囲

直す参照は、3 本のどれかをパスで指すもの（`docs/prod-secret-isolation-design.md §x` や `images/runtime-base/verification-record.md` のように、`archive/` へ移る前の旧パスを含む）と、設計書をパス無しで指すもの（裸の `§x`、「設計書」の語、`rev.N`、設計判断の番号 `D数字`）の両方である（起草の場で人間が決めた）。
着手時点の拾い方（行番号は base `34ef448`）:

```bash
git grep -n -E 'prod-secret-isolation-design|runtime-base-migration|verification-record\.md' -- ':!docs/archive' ':!tickets/done'
git grep -n -E '§|設計書|rev\.[0-9]|\bD[0-9]+\b' -- images/runtime-base images/devcontainer-base/Dockerfile .github/workflows/env-guard.yml .github/workflows/runtime-base-verify.yml
```

後者のうち、記号の検査そのもの（`shipped-symbols.test.sh` の正規表現と否定対照の例文、`shim.test.sh:391`・`git-credential.test.sh:663` の検査ロジック）は参照ではないので残す。
前者は着手時点で 45 行。完了時、前者の grep は 0 件、後者は今挙げた検査ロジックの行だけになる。

指していた節の要点がコメントの WHY として要るなら、要点を 1〜2 文で書くか README の節名を指し、要らなければ参照ごと落とす。
`docs/archive/` は指さない。
参照を落としたあとの文の剪定（周辺のコメントが README と重なる、経緯だけ、など）はこの枚ではしない（0087）。

### 文書の参照元

- `images/runtime-base/README.md:14〜16`: 設計書へのリンクの文を、下の「脅威モデル」の段落に置き換える。「個々の判断の根拠は、それが効いている場所にも書いてある」の文は残す
- `images/runtime-base/README.md:225〜227`: verification-record 0.14 へのリンクと「実測のログ」を落とす。helper でなければ打ち消せない理由とスロットの構成は `Dockerfile` の `ENV GIT_CONFIG_COUNT` の直上（`:227〜259`）にあるので、そこを指す前半は残す
- `images/runtime-base/README.md:678〜680`: 記録先を verification-record から、`runtime-base-verify` ワークフロー（`tests/verify-docker.sh`）の実行ログに替える（起草の場で人間が決めた）。挙げている項目（compose の実挙動、`read_only` 下の pnpm 完走、keychain ACL ごとの挙動、core dump の抑止）のうち verify-docker.sh が走らせるものと走らせないものを実装者が確かめ、走らせないもの（ホスト側の keychain ACL など）は「実機で確かめる」とだけ書く
- `images/devcontainer-base/PORT-FORWARDING.md:13`: 「（実測は `docs/archive/runtime-base-verification-record.md`）」を落とす。文は自足する
- `example/README.md:3`: 「（設計の全体像は `docs/archive/prod-secret-isolation-design.md`）」を落とす

### 脅威モデル

設計書 §2（信頼境界）と §7（受容残余リスク）は現在形のどこにも無く、今も成り立つ（起草時に README・台帳・`example/README.md` を grep して確かめた）。
要点だけを runtime-base の README の冒頭（上の `:14〜16` の位置）へ移す（起草の場で人間が決めた）。
書くのは次の 3 点で、数文に収める。

- 何を信頼し、何を信頼しないか。dev container は LLM エージェントが常駐するので信頼しない。prod container の実行環境は信頼するが、そこで実行するコードそのものは信頼しない
- 維持が必須の前提。dev container に Docker socket を持たせない（同じ README の「恒常チェック」が同じ前提を検査の側から書いているので、そこへの内部リンクにする）
- 受容している最大の残余リスク。dev が書いたコードを prod が実行するのは正規の経路であり、この設計が守るのは秘匿情報の経路であってコードの中身ではない（設計書 §7 の R10）

ほかの残余リスク（R1〜R13 の残り）は移さない。
記号（R10 など）は README に書けない（`shipped-symbols.test.sh` の strict 走査の対象）。

### コード内コメント（bin / shims）

拾い方の前者で出る 28 行は、どれもフルパスと `§x`（一部は `D31`）を同じ行に書いている。
直前の文が根拠を既に述べているので、参照を落とせば自足する。
例外は次の 3 件。

- `bin/prod-entrypoint.sh:205`: `:203` で開いた括弧が参照の直前で閉じる。参照を落とすときに `)` を残す
- `bin/prod-entrypoint.sh:52〜55`: 「この判断は docker が使える環境での実測なしに書いている。docker を要する検証項目に追加すべき」を落とす。実測が無いという前提は古い（`tests/verify-docker.sh:919〜922` が、exec を明示しない `/src` の tmpfs でこの自己検査が先に exit 1 したことを記録している）。ASSERT として固定する作業は Issue #134 に積んだ
- `bin/prod-entrypoint.sh:297〜302`: 事実誤り。「`pnpm config set` がどのファイルへの書き込みに依存して効くかは特定できていない」「どこを見ればよいかは不明」は古く、同じファイルの `:336〜353` と README「pnpm の store」が、`config.yaml`（`storeDir:`）が読まれることを実測つきで書いている。未決の文を落とし、`:336〜353` を指す 1 文に直す

### コード内コメント（Dockerfile・workflow・tests）

ファイル名は `images/runtime-base/` からの相対で書く（devcontainer-base と workflow を除く）。

- `Dockerfile:10`（§4.5、配置規約）: README の冒頭と「配置規約 — 能力は最小に、制約は最大に」が同じことを書いている。参照を落とす
- `Dockerfile:19`・`:34`（§4.5、dotenvx をアプリの依存グラフと別系統に置く）: 同じ段落が主旨を述べている。参照を落とす
- `Dockerfile:27〜31`・`:35〜36`: 事実誤り。「未実測の前提」「1.x で暗号化した `.env.*` を 2.x が復号できることも §10 の実測項目に含める」は古く、verification-record §10 の項目 40・41 は dotenvx 2.19.2 で実測済み（verify-docker.sh の M3・M4）。実装者は M3・M4 がその 2 点を測っていることを確かめ、「verify-docker.sh の M3・M4 が測る」に直す。確かめられなければ、§10 への参照だけを落として文は直さず、PR 本文の保留に挙げる
- `Dockerfile:100`（§4.5）・`:126`（§4.3 / D15）・`:152`（docs §4.3 / D31）・`:266`（rev.6 / §4.3）・`:305`（§8.2）: 文が自足している。参照を落とす。`:152` の `shims/wrangler` のコメントへの参照は残す
- `Dockerfile:213`（§4.6）: README「clone 用トークンの破棄」を指す
- `Dockerfile:223〜225`（旧パスの verification-record 0.14）: 観測の日付と版（2026-08-16 / git 2.39.5）は残し、「経路の切り分けと否定対照は〜にある」の文を落とす
- `Dockerfile:281`（§4.6 / D18）: README「なぜ `/src` を使い捨てるのか」を指す
- `Dockerfile:297〜298`（§4.7 / D11 / D12）: README「git hook」と「配置規約 — 能力は最小に、制約は最大に」を指す
- `images/devcontainer-base/Dockerfile:40`（§4.5）: devcontainer-base の README「収録判定」を指す
- `images/devcontainer-base/Dockerfile:101`（§2.1）・`:177`（§4.3 rev.6）: 文が自足している。参照を落とす
- `.github/workflows/env-guard.yml:7`: 「設計:」の行を落とす。同じファイルの `:10〜24` が説明している
- `.github/workflows/env-guard.yml:59`（「経緯は images/runtime-base/verification-record.md の項目 63 に残してある」）: 文を落とす。直前の段落が結論を述べている
- `.github/workflows/runtime-base-verify.yml:4`: 括弧の中を「docker が要る項目を走らせる `images/runtime-base/tests/verify-docker.sh`」の説明に替える
- `tests/entrypoint.test.sh:105`・`:111`・`:186`・`:202`・`:432`・`:450`・`:492`・`:503`・`:515`・`:551`: `rev.N` / `§x` / `D数字` を落とし、regression の注記は回帰の中身（入力行・鍵名がメッセージに出ない、完全な 40 桁の sha を強制し `PROD_ALLOW_MUTABLE_REF=1` でだけ緩める、store を `/src` へ向けて `config.yaml` へ直書きする、など）を文で書く
- `tests/entrypoint.test.sh:402`（rev.4 §4.6 / §10）: 記号だけを落とす。named volume の再利用を前提にした回帰の目的が今の構成（`/src` は tmpfs）で成り立つかは 0087 で見る
- `tests/git-credential.test.sh:14`: 括弧の「(docs/prod-secret-isolation-design.md)」を README「git の認証（github.com）」に替える
- `tests/shim.test.sh:150`・`:330`（regression: rev.4 §4.3）: 記号を落とす。回帰の中身は直後の文が述べている
- `tests/shim.test.sh:389〜390`: 「設計書を読める人以外にも」を「このリポジトリの外の読者にも」の趣旨に替える。記号の例示（I6 / R12 / D15 / §4.3）は検査対象の説明なので残す。テスト名（`:392`・`:394`）は台帳 §8 が名指ししているので変えない
- `tests/verify-docker.sh:3〜7`: 設計書のパスと §10、既に無い `images/runtime-base/verification-record.md` を落とし、「docker が要る項目の実行ハーネス」の説明に縮める
- `tests/verify-docker.sh:16`・`:500`・`:814〜820`（設計書 §4.2 の tmpfs 短縮形）: 事実誤り。「設計書 §4.2 は素の短縮形を書いている」「mode 1777 で通るのでは、が未検証」は古く、`host-tools/compose.prod.yaml:70〜73` が「素の短縮形は root:root・noexec の tmpfs を作る（実測）」と書いている。M1 の動機を「素の短縮形の挙動を測る」に直す
- `tests/verify-docker.sh:296`（rev.5 確定後にオーケストレーターが直す）: 作業メモなので落とす
- `tests/verify-docker.sh:542`・`:738`・`:920`（rev.6 / codex 指摘 #6）、`:2148〜2149`・`:2178`（D21）: 記号を落とし、中身（`/src` が noexec だと自己検査で exit 1 する、sha の強制で `PROD_ALLOW_MUTABLE_REF=1` が要る）を文で書く
- `tests/verify-docker.sh:2939`・`:2955`: ASSERT のラベル文字列の中の `rev.5/D18`・`D1` を、文の言い換えにする。出力文字列の変更はこの 2 行だけである
- `tests/shipped-symbols.test.sh:7〜9` の例（「設計書 R10 / D21」）は検査の説明に要る例なので残す。ヘッダの二段の説明（`:12〜33`）は下の「記号の検査」に合わせて書き直す

`tests/verify-docker.sh` の「MEASURE は未確定の設計判断を確定させる観測」という動機の説明（`:14〜22`）は、`:16` の参照を直すだけで、ほかは 0087 で見る。

### 記号の検査（`tests/shipped-symbols.test.sh`）

今の検査は、同じ行に `docs/(archive/)?(secure-publish|prod-secret-isolation-design)\.md` が書かれていれば記号を許す（`ALLOWED_REF`、`:71`）。
設計書を消すと、この逃げ道が消えた文書への `§x` 参照を素通りさせる。
加えて `DESIGN_DOC`（`:75`）は、テンプレート一式・agent-brief・env-guard の README が設計書のパスを持たないことを見ているが、探す相手が無くなる。
走査対象の中で `docs/secure-publish.md §` を使う行は 0 件である（`images/devcontainer-base/README.md` の 2 件は走査対象外）。

**逃げ道を畳み、記号はパスを伴っても常に禁止する**（起草の場で人間が決めた）。

- `ALLOWED_REF` と `DESIGN_DOC` と、それを使う検査（`:159`・`:173`・`:177` の `scan_design_doc` の 3 つの `check`）を削る
- strict と lenient は同じ判定（記号がどこにあっても違反）になるので、走査の関数は 1 本にまとめる。対象の一覧（テンプレート一式・host-tools・agent-brief・env-guard の README・runtime-base の README・イメージに入るコード）と、ディレクトリが無い・空のときの致命終了は変えない
- 否定対照: 既知の違反（記号入りのコメント、記号入りの出力文字列）を検知することは残す。`:225` の「フルパス参照付きの節番号を誤検知しない」は反転し、「文書へのパスを伴う記号も検知する」にする。`:232` の「git 管理下の文書への参照は strict でも通る」と `:239` の「templates 向けの検査が設計文書へのパスを検知する」は削る
- 台帳 §11 を下の「保証」のとおりに直す。テスト名を変えたら台帳の行のテスト名も同じコミットで直す

このリポジトリの `docs/` を指す参照は、走査対象の中で記号を伴わなければ今後も書ける（README からのリンクなど）。
受け取った側でパスが解決できないことは、この検査の約束から外れる（下の「廃止する保証」）。

### 書き方

Markdown は 1 文 1 行で書く（kuda 同梱 `docs/writing-rules.md`「並べ方」）。
直すのは上に挙げた行だけで、周辺の段落の改行は揃えない。
コメントに記号（裸の `§`、英大文字 1 字 + 数字 1〜2 桁、「設計書」の語、`rev.N`）を持ち込まない。

### やらないこと

- 上に挙げた行以外のコメントの剪定（README と重なる説明、経緯だけのコメント、台帳が固定する事実の説明）。`tests/entrypoint.test.sh:402` の回帰の目的の見直しと、`tests/verify-docker.sh:14〜22` の MEASURE の動機の書き直しも含む（0087）
- `images/runtime-base/templates/` と `host-tools/` と `packages/env-guard/` のコメント。走査の対象だが、着手時点で設計書への参照は 0 件
- `images/devcontainer-base/README.md:265`・`:401` の `docs/secure-publish.md §4.x`。`docs/secure-publish.md` の解体は最終束で扱う
- `tests/shim.test.sh:392`・`:394` のテスト名の「設計書」の語
- `/src` noexec の自己検査を verify-docker.sh の ASSERT にすること（Issue #134）
- 設計書のほかの節（§4.9 の dev 鍵注入の限界、§8 の伝播など）の移設
- 検査の深さ: 移す記述と直す事実の真偽は、archive の該当節を現行のコード・テスト・README・台帳と読み合わせるところまでとする。verify-docker.sh を docker で走らせての再実測、dotenvx の新しい版での再実測はしない

## 保証

### 新たに宣言する保証

- `docs/guarantees.md` §11: 出荷物の走査対象では、記号は同じ行に文書へのパスが書かれていても許されない。コメントか本文か、出力する文字列かを問わない（テスト: "否定対照: 文書へのパスを伴う記号も検知する"）

### 維持する保証

- `docs/guarantees.md` §11 の次の行。文言はまとめた検査に合わせて直してよいが、約束は変えない
  - 出荷物のどこにも、このリポジトリの外では参照先の無い記号が残らない
  - 検査対象のディレクトリが移動・改名・空になった場合、検査は 0 を返さず即座に致命終了する
  - 検査自身に検知能力があることを、既知の違反を毎回その場で作って確かめる（テスト名は走査の関数をまとめた後の名前に直す）
  - 対象範囲（配布されるテンプレート一式・パッケージの README・このリポジトリに留まる README・イメージへ焼き込まれるコード）。約束するのは記号の不在だけであること
- `docs/guarantees.md` §8 の「警告文に、受け取った側で解決できない記号は出さない」（テスト名を変えない）
- `docs/guarantees.md` §6・§10 など、entrypoint・shim・credential helper の節。この枚はコメントと verify-docker.sh の ASSERT のラベル 2 つしか変えない

### 廃止する保証

- `docs/guarantees.md` §11 の次の 4 行
  - 「禁止の強さは受け取った側が参照先に到達できるかで二段に分かれる」。二段の区別が無くなる
  - 「記号を伴ってよいのは、同じ行に git 管理下の文書へのパスが書かれている場合だけである」（テスト: "否定対照: git 管理下の文書への参照は strict でも通る"）。逃げ道を畳む
  - 「他リポジトリ・他組織へ渡るものは、このリポジトリにしか存在しない設計文書へのパス自体も持てない」（テスト: "否定対照: templates 向けの検査が設計文書へのパスを検知する"）。設計文書が無くなり、塞ぐ逃げ道も無くなる
  - 「イメージへ焼き込まれるコードは、パスを伴わない裸の記号を持たない」。上の新たに宣言する保証に含まれる
