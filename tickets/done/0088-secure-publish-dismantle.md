---
status: close
type: docs
base: main
merge: human
targets:
  - docs/secure-publish.md
  - docs/conventions.md
  - README.md
  - SECURITY.md
  - .github/CODEOWNERS
  - .github/workflows/release.yml
  - .github/workflows/monitor.yml
  - .github/workflows/devcontainer-base.yml
  - .github/workflows/egress-proxy.yml
  - .github/workflows/runtime-base.yml
  - images/devcontainer-base/README.md
  - images/runtime-base/tests/shipped-symbols.test.sh
bundle:
  - 0088-secure-publish-dismantle
  - 0089-publish-path-code-fixes
  - 0090-github-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# secure-publish.md を解体して削除し、ルートの README と SECURITY.md を棚卸しする

## 内容

記述整理をアプリの単位ごとに進める束のうち、最後の束（.github とルート）の 1 枚目。
家族は 0088（この枚。`docs/secure-publish.md` の解体と削除、それを指す参照の付け替え、ルートの `README.md` と `SECURITY.md` の棚卸し）→ 0089（公開経路のコードの修正 2 件）→ 0090（`.github/` のコード内コメント全体の整理）。
0090 がコメントを剪定する前に、消える文書への参照をこの枚で片付ける。

`docs/secure-publish.md`（318 行）は現在形の 4 種のどれにも属さない設計書なので削除する。
今も拘束する規則と、公開経路が前提にするリポジトリ設定は `docs/conventions.md` に節を新設して移す（起草の場で人間が決めた）。
利用者向けの事実（利用者による検証、受容した残余リスク）は `SECURITY.md` へ移す（同）。
判断の WHY は、効いている場所のコメントに 1〜2 文で書く。
経緯と移行の記録は移さずに捨てる。

台帳（`docs/guarantees.md`）に公開経路の行は無いので、台帳から重複を理由に落とす分は無い。

### 節ごとの行き先

移す内容は、実装者が削除の前に該当節を読んで書き、現行の `.github/` と `package.json` と食い違わないことを確かめる。
確かめられない内容は、下の「リポジトリ設定」を除いて移さない。

- 冒頭（文書の位置づけ）・§1.2 敵・§1.3 守らないもの・§2.1 以前の経路・§2.2 現行の経路・§4.5 パッケージマネージャの版の固定・§8 移行の状況: 捨てる。
  - §1.3 は `SECURITY.md` の「対象外」が同じことを書いている。
  - §2.2 は `release.yml` のヘッダと publish ジョブのコメントが持っている。
  - §4.5 の版の数字（11.20.0）は偽で、`package.json` の `packageManager` は `pnpm@12.18.0` である。
  - §8 の表は `@himorogy/egress-guard@0.2.0` 以降のタグより古い
- §3.1 手順: ルート README の「この repo での開発」の 1 文が既に持っている。タグを annotated で打つことだけ、下の `release.yml:3〜7` の付け替えで書く
- §3.2 各ゲートが何を防ぐか: 表は捨てる。「1 人では公開まで到達できないこと」が目的である旨を `CODEOWNERS` のヘッダに 1 文で書く
- §4.1・§4.2（マージではなくタグを起点にする理由）: `release.yml` の冒頭に 2 文で書く（マージは日常の操作で、公開は取り消せない、の趣旨）
- §4.3（公開ジョブで第三者のコードを動かさない）・§4.6（許可する action の範囲）・§2.3・§3.2・§4.7・§8「完了した設定」のうちリポジトリ設定にあたるもの: `docs/conventions.md` の新しい節へ（下記）
- §4.4 タグの命名: 形式は `release.yml:5〜7` が持っている。旧 `v<ver>` 形式の扱いは `monitor.yml` が持っているので捨てる
- §1.1 守るもの・§5 利用者による検証・§7.1〜§7.3 受容した残余リスク: `SECURITY.md` へ（下記）
- §6 監視: `monitor.yml` の冒頭に 1〜2 文で書く（タグとの照合は補助であって内容を保証しない、出所の主たる証明は provenance である、の趣旨）
- §7.4 初回公開時の例外: `monitor.yml:47〜48` の `MANUAL_FIRST` の直上に 1 文で書く（未公開のパッケージには信頼された公開元を登録できず、初版は手で公開するしかない、の趣旨）

### conventions の新しい節

`docs/conventions.md` に「公開経路」の節を新設する。
既存の節の並びのどこに置くかは実装者が決める。
書くのは次の 3 つで、経緯は書かない。

- 規則: `id-token: write` を持つジョブでは第三者のコード（依存の install、lifecycle script、第三者の action）を動かさない。理由は、OIDC の要求に使う環境変数をそのジョブのプロセスが読めることである
- 例外: イメージを push する 3 本のワークフロー（`devcontainer-base.yml`・`egress-proxy.yml`・`runtime-base.yml`）は、`packages: write` を持つジョブで `docker/*` の action を動かしている。受け入れている理由と、外す道筋（ネイティブ arm64 ランナーの matrix）を書く。あわせて、権限を持つワークフローの `uses:` は 40 桁の commit SHA で固定すること、権限を持たない `ci.yml` は固定しておらず、権限を足すときに固定すること
- 前提のリポジトリ設定: 公開経路の安全性が依存しているのに、リポジトリの中からは確かめられない設定の一覧。設定の名前と、外すと何が破れるかを 1 項目 1 文で書く。項目は §2.3・§3.2・§4.6・§4.7・§8「完了した設定」から拾う（たとえば 2FA の必須化、`release.yml` の environment の承認、main のブランチ保護、action の許可リスト、merge commit だけを許す設定）。§4.7 の `git log --first-parent` の読み方は、merge commit だけを許す項目の理由として 1 文に縮める

`docs/conventions.md:105〜109` の「（`docs/secure-publish.md` §4.3）」は、新しい節へのリンクに替える。

### 参照の付け替え

着手時点の拾い方（行番号は base `9f03be9`）:

```bash
git grep -n 'secure-publish' -- ':!tickets'
```

完了時は 0 件になる。ただし `images/runtime-base/tests/shipped-symbols.test.sh:153` は記号の検査の否定対照の入力で、参照ではないので残す。

- `.github/CODEOWNERS:2`: 行を落とし、上の §3.2 の 1 文に替える。`:14〜15` は `docs/secure-publish.md` の行を落とし、コメントを残る `SECURITY.md` に合わせる。`docs/conventions.md` は CODEOWNERS に足さない（文書の変更は公開物を変えない）
- `.github/workflows/release.yml:3〜4`: 上の §4.1・§4.2 の 2 文に替える。`:5〜7` のタグ形式に「annotated で打つ」の 1 文を足す（`release.yml` は annotated かを検査していないので、検査しているとは書かない）
- `.github/workflows/release.yml:170`: 「（docs/secure-publish.md §4.3）」を conventions の新しい節を指す形に替える
- `.github/workflows/monitor.yml:4`・`:48`: 上の §6・§7.4 の文に替える
- `.github/workflows/{devcontainer-base,egress-proxy,runtime-base}.yml:18〜19`: 3 本とも「原則から外れる。根拠と外す道筋は conventions の新しい節」を指す同じ文に替える
- `images/devcontainer-base/README.md:264〜265`: 「[secure-publish.md] §4.4」を落とし、npm のタグ形式の例だけを残す
- `images/devcontainer-base/README.md:399〜402`: §4.3・§4.6 への参照を conventions の新しい節に替える
- `images/runtime-base/tests/shipped-symbols.test.sh:16`: 「(docs/secure-publish.md の節を参照している)」を落とす。devcontainer-base の文書を走査の対象に加えるかはこの枚では決めない
- `README.md:119`・`SECURITY.md:58`・`:66`: 下の棚卸しで扱う

### ルートの README

行番号は base `9f03be9`。
直すのは挙げた行だけで、周辺の段落の改行は揃えない。

- `:9`・`:13〜28`（収録物）: 列挙が devcontainer-base・egress-guard・env-guard だけで、`images/runtime-base`・`images/egress-proxy`・`host-tools` が抜けている。3 つを 1〜2 行の要約とリンクで足し、`:9` の 1 文をそれに合わせる
- `:30〜46`（三者の関係の図）: egress-guard 本体と env-guard の hook を焼いているのは runtime-base で、devcontainer-base はそれを `FROM` している（`images/devcontainer-base/Dockerfile:41`、`images/runtime-base/Dockerfile:118〜140`・`:218〜237`）。runtime-base の層を図に足す。見出しの「三者」も合わせて直す
- `:65`: 「それぞれの README と `docs/`」の `docs/` は、ルートの `docs/` に該当する文書が無い。`docs/` を落とす
- `:68〜70`: egress-guard の README の冒頭と同じことを書いている。agent-brief へのリンクを残して 1 文に縮める
- `:77〜78`: 「4 ファイル」は偽で、`images/devcontainer-base/examples/` は 3 ファイルである
- `:80`: pnpm の版を揃える話は devcontainer-base の README が持っている。落としてリンクだけにする
- `:81〜82`: 「各パッケージ」は、公開しているパッケージが env-guard だけの現状に合わない。env-guard の README を指す
- `:86〜104`（固定値の追従）: 方針（Active LTS を追う、月次の棚卸し、advisory のときだけ即時に上げる、見送りは正常）はこのリポジトリでここにしか無いので残す。`:100〜104` の monitor の振る舞いの説明（通知の印、照会できる対象）は `monitor.yml` と台帳 §21 が持っているので縮める
- `:108〜116`（この repo での開発）: 残す。`:119` は「公開経路が守る規則と前提の設定は `docs/conventions.md` の新しい節」を指す形に替える。`:120〜121` のイメージのリリースの案内は devcontainer-base だけを挙げているので、閉じた列挙にせず「各イメージと host-tools の README のリリース節」を指す。リリース節を持たない単位があれば、その単位は挙げない
- `:132〜137`: 観測の日付と IP と `~/.cache` の説明を落とし、「`nodejs.org` は node-gyp が Node のヘッダを取りに行くので要る。外すとリモート接続が壊れる」の要点に縮める
- `:140〜144`（引用ブロック）: 経緯なので落とす。「観測されなかった」を「不要」と読まない、の教訓は `:146` の「測ってから足す」が持っている

### SECURITY.md

- `:56〜66`（公開経路について）: 書き直す。
  - `:58` の secure-publish への参照と `:66` の「移行の進捗は §8」を落とす。
  - `:60` の「移行中」は偽で、移行は完了している。provenance 付きで公開していることを現在形で書く。
  - `npm audit signatures` のブロックは残し、§5 のうち attestation に何が載るか（ビルドしたリポジトリ、コミット、ワークフロー）を 1 文で足す。
  - §7.1〜§7.3 の残余リスク（複数の資格情報の同時侵害、信頼の起点そのものの侵害、ソースコードへの悪意の混入）を 1 項目 1 文で足す。
  - §1.1 のうち「利用者が出所を検証できる」ことが、この節の目的として 1 文で読めるようにする
- `:1〜3`・`:26〜34`・`:52〜54`: 報告の対象範囲は egress-guard と env-guard だけで、GHCR のイメージと host-tools を含まない。範囲を広げるかは方針の変更なので、この枚では触らない（Issue `#137`）

### 書き方

Markdown は 1 文 1 行で書く（kuda 同梱 `docs/writing-rules.md`「並べ方」）。
新しく書く行と書き直す行に、記号（裸の `§`、英大文字 1 字 + 数字 1〜2 桁）を持ち込まない。
`docs/archive/` は存在しないので指さない。

### やらないこと

- `.github/` のコメントのうち、上に挙げた参照の行以外の剪定（0090）
- `monitor.yml` の `LEGACY_TAGGED` の撤去と、`CODEOWNERS` への `/.github/scripts/` の追加（0089）。この枚の `monitor.yml:4`・`:48` と `CODEOWNERS:2`・`:14〜15` の書き換えは、0089 の対象の行に触らない
- `SECURITY.md` の報告の対象範囲を GHCR のイメージと host-tools へ広げること（Issue `#137`）
- リリースタグの署名検証（Issue `#119`）。同 Issue の範囲にある「CODEOWNERS と `docs/secure-publish.md` の見直し」のうち、文書の削除はこの枚が先に行う。CODEOWNERS の要求を外すかは同 Issue のまま
- `images/devcontainer-base/README.md` のほかの節と、ルートの `DEVCONTAINER.md` の棚卸し
- `shipped-symbols.test.sh` の走査対象に devcontainer-base の文書を加えること
- 検査の深さ: リポジトリ設定の一覧は secure-publish.md の記述を写すところまでとし、GitHub の設定画面や API で今の設定を確かめることはしない（リポジトリから確かめられないことを節の中で明記する）。移す文と直す事実の真偽は、該当節を現行の `.github/`・`package.json`・各 README と読み合わせるところまでとする

## 保証

### 新たに宣言する保証

- なし。移す先は conventions と README と SECURITY.md とコメントで、外から観測できる振る舞いを変えない

### 維持する保証

- `docs/guarantees.md` §11（出荷物の記号の検査）。`shipped-symbols.test.sh` はコメントの 1 行だけを変え、否定対照の入力（`:153`）は変えない

### 廃止する保証

- なし。台帳に公開経路の行は無く、消す文書は台帳から参照されていない
