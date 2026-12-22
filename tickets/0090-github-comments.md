---
status: draft
type: docs
base: main
merge: human
targets:
  - .github/CODEOWNERS
  - .github/workflows/ci.yml
  - .github/workflows/env-guard.yml
  - .github/workflows/monitor.yml
  - .github/workflows/devcontainer-base.yml
  - .github/workflows/runtime-base.yml
  - .github/workflows/egress-proxy.yml
  - .github/workflows/runtime-base-verify.yml
  - .github/workflows/release.yml
  - .github/scripts/pin-lag.sh
  - .github/scripts/base-major-check.sh
  - .github/scripts/check-published-modes.sh
  - .github/scripts/tests/pin-lag.test.sh
  - .github/scripts/tests/base-major-check.test.sh
  - .github/scripts/tests/check-published-modes.test.sh
bundle:
  - 0088-secure-publish-dismantle
  - 0089-publish-path-code-fixes
  - 0090-github-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# .github のコメントを、台帳・conventions と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、最後の束（.github とルート）の 3 枚目。
家族は 0088（`docs/secure-publish.md` の解体と削除、それを指す参照の付け替え、ルートの `README.md` と `SECURITY.md` の棚卸し）→ 0089（公開経路のコードの修正 2 件）→ 0090（この枚。`.github/` のコード内コメント全体の整理）。
0088 が消える文書への参照を片付け、0089 が使われないコードを消した（どちらも close 済み）。

対象は targets のコード内コメント（`#` で始まるブロック）。
起草時（base `9f03be9`）の計測は、全体で約 114 ブロック・667 行。
剪定の中心は `env-guard.yml`（約 45 行）・`monitor.yml`（約 25 行）・`devcontainer-base.yml`（約 24 行）・`pin-lag.test.sh`（約 22 行）・`runtime-base-verify.yml`（約 20 行）である。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列・step の `name:` は変えない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の §2・§20・§21・§23・§27 と、未検証の約束 C-2a・H-a が固定している振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい（§21・§23・§27 はどれも理由を持たない）。
  0088 が `docs/conventions.md` に新設する「公開経路」の節と同じことを書いているブロックは、その節を指す 1 行に縮める。
- **この行は真か。** 理由として書かれた事実を周辺のコードと参照先に当てて確かめる。偽なら直す。

0088 が書き直した行は、レビューを通ったばかりなので触らない。
対象は `release.yml:3〜11`、`monitor.yml:3〜5` と `MANUAL_FIRST` の上のコメント（`:40〜42`）、`devcontainer-base.yml`・`runtime-base.yml`・`egress-proxy.yml` の「docker/* の 5 つ」のブロック（各 `:16〜18`）、`CODEOWNERS:2` と `:15`。

### 判定の材料

起草の調査で拾ったもの。行番号は 0088・0089 の後の base `de9f22b` に合わせてある。
網羅ではない——挙がっていないブロックにも上の 2 門を掛ける。

- `ci.yml`
  - 削除: `:21〜26`（台帳 §2 の hook と CI の判定一致とテストの説明を写したもの）、`:59〜60`（§20 と step 名の言い換え）
  - 直す: `:49` の「成果物そのもの（egress-guard）」。`lint:sh` は runtime-base・devcontainer-base・host-tools・env-guard まで見ている（`package.json:9〜10`）
  - 残す例: `:55〜58` の cmd.exe の errorlevel の罠、`:12〜19` の自己呼び出しをローカルパスにする理由
- `env-guard.yml`
  - 削除: `:10〜18`（§2 の言い換え）、`:104`、`:109〜110`、`:115〜125`（`:39〜49` と `ci.yml` の重複）、`:139〜144`（手順の言い換え）、`:205`
  - 直す: `:12` の「イメージが /usr/local/bin へ COPY したもの」は偽で、hook は `/usr/local/share/git-hooks/pre-commit` に置かれる（`images/runtime-base/Dockerfile:236`。`/usr/local/bin` はスキャナ）。`:4` の「5 行のスタブ」はテンプレート（`images/runtime-base/templates/project/env-guard.yml`）の実際の行数に合わせるか、数を落とす
  - 縮める: `:51〜57` の `job_workflow_ref` の経緯は「実測で空だった」の 1 行にする
  - 保留: `:23〜28` は dotenvx 2.19.2 での実測を理由にしているが、焼き込みの版は 2.38.2（`images/runtime-base/Dockerfile:24`）で、今の版でも成り立つかは未確認。実装者が確かめられなければ、版を添えたまま残し PR 本文の保留に挙げる
  - 残す例: `:39〜49` の in-tree 分岐を消してはいけない理由、`:58〜64` の SHA256 照合の理由、`:146〜148` の `npm pack` を `$RUNNER_TEMP` で走らせる理由
- `monitor.yml`
  - 削除: `:9〜11`（テストの所在）、`:48`、`:58〜62`（引数の列挙と §21 の 2 値）、`:110〜112`・`:147〜149`（§21）、`:121〜123`（§21 の `not-checked`）、`:322〜325`（§21）
  - 削除: `:84〜88` の末尾「初回実行時の Slack 文面で確認する」は未了の作業メモで、監視は稼働している
  - 残す例: `:253` の `npm view` の戻り値の癖、`:303〜304` の引数 128KiB の上限、`:351〜353` の crit を pin する理由
- `devcontainer-base.yml`
  - 削除: `:5〜8`（`on:` の言い換え）、`:94` の前半、`:121`、`:159`。`:25〜31` は赤かった経緯の記録で、原因の不具合は `images/devcontainer-base/Dockerfile:11〜17` で解消している。「想定した理由と実際のエラーを見比べる」の教訓を残すなら 1 行にする
  - 直す: `:20〜23` の「初回リリース前」は古い（`runtime-base-v3.0.0` のタグがある）。`:42〜47` の「最悪、後述の理由で FROM 解決に失敗して落ちる」は、後述の不具合が解消しているので偽
  - 軽微: `:198` の「pnpm 12 は」は、`runtime-base.yml:191` と `images/runtime-base/Dockerfile:64` の「11 以降」と言い方が揃っていない。偽ではないので、揃えるかは実装者が決める
  - 残す例: `:32〜40` の GHCR の 403（匿名 pull の拒否）の読み方、`:54〜56` の paths を `.dockerignore` に揃える理由
- `runtime-base.yml`
  - 削除: `:5〜8`、`:78` の前半、`:105`、`:143`、`:203〜208`（C-2a の写し）
  - 残す例: `:25〜32` の paths を広い側へずらす理由、`:196〜202` の焼き込み検証との二重化の理由、`:236` の `--network none` の切り分け
- `egress-proxy.yml`
  - 削除: `:5〜8`、`:65`、`:79`、`:117`、`:141`。`:164〜166` は H-a が固定しているので理由の 1 行に縮める
  - 残す例: `:159〜162` の `docker run` を 1 回にまとめる理由、`:28〜31` の paths の理由
- `runtime-base-verify.yml`
  - 削除: `:23〜27`（使っていないものの列挙）、`:105〜110`（「元は〜」「今回の一番の目的」の経緯）、`:120〜121`、`:134〜135`、`:147〜150`
  - 残す例: `:3〜14` の dev container に docker が無い前提と別ワークフローにする理由、`:97〜103` の `set +e` の理由
- `release.yml`
  - 削除: `:20`、`:167〜168`、`:184〜185`、`:213`
  - 保留: `:241〜243` が例に引くパッケージ名（`enclave-env@0.3.0`・`egress-guard@0.1.1`）は今の `packages/` に無い。観測の例として残すか、例を落とすかは実装者が決める
  - 残す例: `:157〜160` の `allowBuilds` と `--ignore-scripts` の関係、`:198〜202` の公開ジョブに `id-token` を限る理由
- `pin-lag.sh`: 削除は `:32`、`:236〜238`（§21 とテスト）。`:10〜16` のサブコマンド一覧は usage と重なるが、出力の説明は usage に無いので、重なる分だけ落とす。`:158〜160` の `differs` の理由は残す
- `pin-lag.test.sh`: 削除は `:85〜87`、`:96〜97`、`:106〜107`、`:154〜155`、`:173〜174`、`:319〜320`、`:328`、`:336`、`:344`、`:352`（テスト名と §21 の写し）。`:190〜194`・`:372〜376` の rc を見る変異の理由は残す
- `base-major-check.sh`: `:26` の `ver_gt` の言い換えを削る。`:3〜5` は §27 が挙動を固定しているので縮める。`:80` の tag_major の理由は残す
- `check-published-modes.sh`: `:3〜10` の置き場所と mode の理由は残す（`docs/conventions.md`「配布物の実行可能性」と食い違っていない）
- テスト 3 本の先頭の実行形態の説明は残してよい
- `CODEOWNERS`: 0088 と 0089 の後の形で 2 門を掛ける。`:4〜6` の「ワークフローを書き換えられる者は任意の内容を正規の経路として公開できる」は残す

### やらないこと

- コードの変更。剪定の途中でコードを直すべきものを見つけたら、直さずに PR 本文の「コードを直す対象」に挙げる
- `pin-lag.sh` の `cmd_severity` の第 1 引数（0089 で直さないと決めた。台帳 §21 の非対称をこの形で示している）
- `docs/conventions.md` と各 README の変更（0088）
- 検査の深さ: ワークフローは手で走らせない。外部の道具の挙動を理由にした行は、版を上げて再実測しない（上の保留の 1 件を除く）。真偽は周辺のコード・台帳・conventions・README との読み合わせで確かめるところまでとする

## 保証

### 新たに宣言する保証

- なし。コメントだけを変え、外から観測できる振る舞いを変えない

### 維持する保証

- `docs/guarantees.md` §21・§23・§27。`.github/scripts/` とそのテストはコメントだけを変え、テスト名と出力文字列を変えない

### 廃止する保証

- なし。コメントだけを変える
