---
status: open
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
裁可時（base `873833d`）の計測は、Dockerfile が 21 ブロック・220 行、bin が 46 ブロック・約 406 行、shims が 11 ブロック・約 99 行、templates が 8 ブロック・約 152 行、tests が 368 ブロック・約 1,870 行（うち `verify-docker.sh` が 140 ブロック・約 1,128 行）。
剪定の中心は `Dockerfile`・`bin/prod-entrypoint.sh`・`tests/verify-docker.sh` で、この 3 本で全体の約 8 割を占める。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列は変えない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の §2・§3・§6〜§12・§23 と、未検証の約束 C-2a・C-2b・M-a などが固定している振る舞いの説明は、WHY の体裁でも削除する。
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

行番号は base `873833d`（0086 のマージ後）で取った。
ここに挙げたブロック以外も判定の門を通す。挙げたものは門の結論の候補であって、実装者が周辺のコードと台帳に当てて確かめる。

**README の節へ畳む候補**（節名は `images/runtime-base/README.md` の見出し）

- `Dockerfile:75-81`（`pm_on_fail`）→「packageManager が焼いた版と違うとき」
- `Dockerfile:82-92`・`:120-141`（PATH の順序、shim の三値と実体の退避）→「実体は `/opt/tools/bin` にある」「shim の仕組み」
- `Dockerfile:146-151`（`_` 付きの呼び名）→ `shims/wrangler:15-30` が正本なので Dockerfile 側は 1 行
- `Dockerfile:156-161`（ビルド時の `command -v`）→「実体は `/opt/tools/bin` にある」
- `Dockerfile:205-212`（entrypoint の概要）→ prod-entrypoint.sh の節
- `Dockerfile:278-283`（`/src` を tmpfs にする理由）→「なぜ `/src` を使い捨てるのか」
- `bin/prod-entrypoint.sh:30-131`（noexec と tmpfs の自己検査）→「tmpfs であることを自分で確かめる」
- `bin/prod-entrypoint.sh:134-145` →「`GIT_REPO` に資格情報を埋めない」、`:170-183` →「復元の三段階は重複ではない」、`:216-237` →「存在しない ref は明示的に落とす」、`:239-258` →「完全な sha であることと…」、`:282-301` →「pnpm の store」、`:347-349` →「clone 用トークンの破棄」
- `bin/secrets-ingest.sh:19-26` →「入力を反射しない」
- `bin/karakuri-context:3-6` →「注入済みの鍵は対話シェルで見える」
- `shims/dotenvx:41-47` →「`--strict` / `--no-armor` は…」

**台帳・テストが固定していて削除する候補**

- `Dockerfile:231` の括弧書き、`:233-240`・`:246-248` のうち §10 が固定する事実（askpass へ到達しない、store が全 helper へ配られる、local 設定の helper も閉じる、URL 限定）
- `Dockerfile:162-164`・`:319`（C-2a）、`:193-195` の sudoers 末尾の `""`（C-2b）。`:197-199` の `visudo -c` の理由は残す
- `bin/prod-entrypoint.sh:14-18`（umask）・`:141-144`・`:269-276`・`:353-356`（§6）。`:319-343` は §6 が 2 形式を固定しているので、事実と理由は残し実測の経緯だけを畳む
- `bin/secrets-ingest.sh:18-20`・`:39-41`・`:46-57`（§7）
- `shims/*` の `env -u NODE_OPTIONS`（§8）。`v=$(cat "$f") || exit 1` を独立の文で書く理由は `shims/wrangler:36-42`・`shims/gh:31-36`・`shims/dotenvx:27-33` の同文 3 本なので、wrangler に寄せて他の 2 本は参照にする
- `bin/git-credential-gh-token:34-39`、`bin/git-auth-check:17-39`（§10）
- `bin/karakuri-context:28-35`・`:48-60` と対話判定（§9）

**真偽を確かめて直す候補**

- `bin/prod-entrypoint.sh:239-243`: rev-parse が `refs/remotes/origin/<40桁hex>` へ解決すると断定している。README の同じ節と台帳 §6 は「git の版に依存」「2.39.5 では無視される、trixie は未実測」としている。断定を版依存へ弱めるか、README の節を指して落とす
- `Dockerfile:223`: 「観測は git 2.39.5 (Debian)」。FROM は `node:26-trixie` なので、観測した版が今のベースと違うことが読めるように書く（測り直しはしない）
- `bin/prod-entrypoint.sh:297-301`: 「store の設定を clean より後に置くこと」。設定の書き先は `$HOME/.config/pnpm` で `clean -xdff` の対象外に見える。順序が効くのが store 本体の位置だけなら、そう直す
- `bin/prod-entrypoint.sh:158-159`・`:163`: 「volume 再利用」「前回失敗の残骸」。今の構成では `/src` は tmpfs で、自己検査が先に止める。多重防御として残す経路だと読める書き方にする
- `bin/karakuri-context:68-70`: 「entrypoint が鍵名検査を通した」。検査しているのは `bin/secrets-ingest.sh:46-56` で、dev では entrypoint を通らない
- `Dockerfile:22-35`: 「verify-docker.sh の M3 / M4 が測る」。M3・M4 は MEASURE で、落ちても CI は赤くならない。ゲートと読めない書き方にする
- `Dockerfile:250` の「0 と 1 の 2 番を占有」: スロット 0 と 1 の 2 つと読めるように直す

**経緯だけで削除する候補**

- `bin/karakuri-context:57-58`（以前の誤記の訂正）
- `bin/prod-entrypoint.sh:187-188`（後続の `:189-200` の WHY は残す）、`:335-337`、`:16`・`:145` と `Dockerfile:29` の「従来どおり」
- `bin/prod-entrypoint.sh:319-327` の前半の実測の経緯。pnpm の self-switch という外部の事実は残す
- `tests/verify-docker.sh` の「CI N 回目で発覚」「regression」の類（約 33 行。例 `:1000`・`:1081`・`:1855`・`:2507-2536`）と、`:1905` の「タスク指示のとおり」。`tests/entrypoint.test.sh`・`shim.test.sh`・`hook.test.sh` の「修正前」の注記も同じ

**残す側に倒すもの**

- `Dockerfile:241-244`（VALUE_1 が絶対パスである理由）。台帳が固定しておらず、README の「`ENV GIT_CONFIG_COUNT` の直上」が指す正本の中心
- `Dockerfile:94-100`・`:174-183`・`:188-189`・`:255-257`・`:270-272`、`bin/prod-entrypoint.sh:94-96`・`:105-107`・`:227-233`、`shims/dotenvx:20-33`・`:66-72`（docker・git・bash・sh・mount・dotenvx の挙動、自前の判断）
- `templates/project/env-guard.{conf,yml}`。配布先の利用者が単独で読む文書なので畳まない。台帳 §2 が固定する `env-guard.conf` 自身の除外の説明（`env-guard.conf:11-14`）も、配布先での読みやすさを優先して残してよい

**動かすと空振りする参照先**

- 「`Dockerfile` の `ENV GIT_CONFIG_COUNT` の直上」を指す箇所: README の「git の認証（github.com）」、`bin/git-askpass:12`、`bin/git-auth-check:14`、`bin/git-credential-gh-token:5`、`images/devcontainer-base/bin/git-identity-setup:6`。直上のコメントは畳んでも、仕組みの正本としてここに残す
- `shims/wrangler:15-30` の `_` 付き呼び名の説明を指す箇所: `Dockerfile:151`、`shims/gh:21`、`shims/dotenvx:18`
- Dockerfile の shim の節を指す箇所: `Dockerfile:90`・`:244`、`host-tools/README.md:163`、`.github/workflows/runtime-base.yml:198`
- `bin/karakuri-context:78-79`（git-auth-check のコメント）、`bin/prod-entrypoint.sh:294-295`（下の store-dir の設定のコメント）
- `tests/git-credential.test.sh:72-125` と `.github/workflows/monitor.yml:333-343` は Dockerfile の `ENV` 行・`ARG` 行・`FROM` 行の形式を読む。コメントだけを変える限り影響しないが、行の形を崩さない
- README の冒頭「個々の判断の根拠は、それが効いている場所（entrypoint のコメント…）にも書いてある」は、剪定後も entrypoint に WHY が残るので真のまま。README は編集しない

**0086 からの持ち越しの現状**

- 回帰 12（`tests/entrypoint.test.sh:401-420`）と回帰 11（`:384-399`）: テストの作業ツリーは tmpfs でないので、自己検査は警告で続行し、復元の段だけを走らせている。拾うのは実運用の経路ではなく、README「復元の三段階は重複ではない」が言う、前提が崩れても壊れないための多重防御（`reset --hard` を落とすと落ちる）。コメントをその目的で書き直す。テスト名の「named volume」は台帳 §6 が固定しているので変えない
- `tests/verify-docker.sh:14-17`: 今の MEASURE は未確定の判断を決めるための観測ではなく、決着済みの判断と README の主張の実測の根拠を残す記録である（M1・M2 は tmpfs の所有権とサイズ、M3・M4 は dotenvx 2.x への移行可否、M5 は `pnpm run` の内側で shim を迂回すること、M6 は volume 再利用で起きる問題と tmpfs で消えること、M9・M10 は store の置き場所、M7・M8 は参考）。条件が確定した観測は ASSERT へ上げる（A36 の前例）ことも一言添えてよい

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
