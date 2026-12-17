---
status: close
type: docs
base: main
targets:
  - images/devcontainer-base/Dockerfile
  - images/devcontainer-base/.dockerignore
  - images/devcontainer-base/bin/git-identity-setup
  - images/devcontainer-base/bin/personal-setup
  - images/devcontainer-base/tests/git-identity.test.sh
  - images/devcontainer-base/tests/personal-setup.test.sh
  - images/devcontainer-base/examples/Dockerfile
  - images/devcontainer-base/examples/devcontainer.json
  - images/devcontainer-base/examples/docker-compose.yaml
  - .devcontainer/devcontainer.json
  - .devcontainer/docker-compose.yaml
  - images/devcontainer-base/README.md # 拡張: PR レビューで CRIT_PORT の記述の食い違いを直す指示
bundle:
  - 0080-devcontainer-base-migration-archive
  - 0081-devcontainer-base-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# devcontainer-base と .devcontainer のコメントを、台帳・README・雛形と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、devcontainer-base 束の 2 枚目。
家族は 0080（`docs/archive/devcontainer-base-migration.md` の精読と削除、それを指す README 2 本の付け替え）→ 0081（この枚。`images/devcontainer-base/` と `.devcontainer/` のコード内コメントの整理）。
2 枚の間に順序の依存は無い。
0080 は `images/devcontainer-base/README.md` の「既存プロジェクトを載せ替える場合」とその直前の段落だけを直すので、この枚が畳み先として指す README の節は動かない。

対象は targets の 12 ファイルのコード内コメント。
`.devcontainer/firewall.json` はコメントを持たず、`.devcontainer/devcontainer-lock.json` は生成物なので対象外。
着手前の計測は、`images/devcontainer-base/` がコメント 66 ブロック・約 390 行、`.devcontainer/` が 26 ブロック・約 110 行。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列は変えない。
下の「コードを直す対象」に挙げたものも、この枚では直さない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の `images/devcontainer-base/tests/git-identity.test.sh` の節と `images/devcontainer-base/tests/personal-setup.test.sh` の節、未検証の約束 J-a（virtiofs で git が uid の食い違いを拒否しない）、`host-tools/tests/proxy-log.test.sh` の節（`karakuri.egress-log` の label を持つボリュームが書き出し対象）が固定している振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい。
- **この行は真か。** 理由として書かれた事実を周辺のコードと参照先に当てて確かめる。偽なら直す（下の「事実誤り」）。

加えて、次に当たるものは落とす。

- README と同じ説明。コメント側は README の節名を指す 1 行に畳む（下の「畳み先」）
- 経緯だけのコメント（「旧来の〜を廃止した」「かつては〜だった」の類）

外部（Docker と BuildKit、compose、devcontainer の仕様と VS Code の Dev Containers 拡張、apt、OpenSSH の sshd、git、gh、jq、Node と undici、pnpm、curl、squid、virtiofs）が強いる意外さの説明は最優先で残す。
代表は、`FROM` で使う `ARG` のスコープ、クロスコンパイル時の `GOBIN`、openssh-server の postinst がホスト鍵を作ること、`/run` が tmpfs であること、sshd が補助グループを組み直すこと、VS Code が credential helper と `GIT_ASKPASS` を上書きすること、compose で `runArgs`・`containerEnv`・`${devcontainerId}` が効かないこと、internal ネットワークで埋め込みリゾルバが外へ転送しないこと、curl と apt が小文字の proxy 変数しか読まないこと、Node の fetch が proxy に opt-in を要ること。
残す WHY も冗長な言い回しは削るが、情報を落としてまで 1 行に詰めない。

**判断に迷うブロックは残す側に倒す**（削除しないで、必要なら言い回しだけ詰める）。
迷ったブロックは PR 本文に一覧で挙げ、PR レビューで決める。

### `.devcontainer/` は雛形との差分だけを持つ

`.devcontainer/` は `images/devcontainer-base/examples/` を写した、このリポジトリ自身の開発環境である。
コメントの多くは雛形の写しで、雛形より古い（exit 127 の記述、CRIT の有効化の警告の欠落、worktree の引き換えの注意の欠落）。
**`.devcontainer/` 側は、雛形と違う点の理由だけを残し、雛形と同じ説明は雛形の該当コメントを指す 1 行に畳む**（起草の場で人間が決めた）。
雛形と違う点は、たとえば digest pin と `build.pull` を持たないこと、固定名のボリューム、`shutdownAction`、CRIT の有効化、`ports:` のコメントの有無である。
`.devcontainer/docker-compose.yaml:2〜3` の「1 点だけ違う」は、差分が 1 点ではないので、差分を挙げ直すか数を書かない形にする。

### 消してはいけない参照先

次のコメントは他の文書やコメントから正本として指されている。中身を保ったまま残す（言い回しを詰めるのは構わない）。

- `images/devcontainer-base/bin/git-identity-setup` の冒頭コメント。`images/devcontainer-base/README.md:139` が「取得に失敗したときの扱い、追随の判定に使う版の作り方」の置き場として指す
- `.devcontainer/Dockerfile` の pin のコメント（3〜16 行）。`.devcontainer/devcontainer.json:2〜3`、`.devcontainer/docker-compose.yaml:5` と `:132` が指す
- `images/devcontainer-base/examples/devcontainer.json` の `personal-setup` のコメント（101〜105 行）。`.devcontainer/devcontainer.json:37` が指す。台帳が固定する部分（作成時に 1 回、実行主体）は削ってよいが、「フック本体は ro で書けない」は残す
- `images/devcontainer-base/examples/docker-compose.yaml` の個人フックの mount のコメント（150〜157 行）。`.devcontainer/docker-compose.yaml:109` が指す
- `images/devcontainer-base/examples/devcontainer.json:14〜20` の `workspaceFolder` のコメント。`images/devcontainer-base/examples/docker-compose.yaml:147` が指す
- `images/devcontainer-base/examples/docker-compose.yaml:220〜223` の `karakuri.egress-log` の label のコメントのうち、値を自分のプロジェクト名に書き換える指示。利用者への指示で、台帳には無い

### 畳み先

- `Dockerfile:39〜48` の収録方針 → `images/devcontainer-base/README.md`「収録判定」
- `Dockerfile:84〜96` の sshd、`:107〜110` の認可鍵、`:128〜133` の crit のポート → `images/devcontainer-base/PORT-FORWARDING.md` の該当節（「仕組み」「ホスト鍵はコンテナごとに変わる」「公開鍵は karakuri-dock up で注入する」「crit のポート」）。外部の挙動の説明（postinst、tmpfs）は残す
- `Dockerfile:164〜175` の `safe.directory` → `images/devcontainer-base/README.md`「既知のトレードオフ」。`safe.directory` が protected configuration からしか読まれないことと、末尾の `/*` が git 2.46 以降の前方一致であることは外部の事実なので残す
- `bin/personal-setup:4〜7` の internal ネットワークで外へ出られない理由 → `images/devcontainer-base/README.md`「収録判定」
- `examples/docker-compose.yaml:71〜84` の proxy の環境変数 → `images/shared/egress-guard/README.md`「L7 sidecar を用意する」。curl・apt・Node の外部の事実は残す
- `examples/docker-compose.yaml:165〜167` のログの ro マウント → 同 README「proxy のログを読む」
- `examples/docker-compose.yaml:96〜107` の CRIT → `images/devcontainer-base/PORT-FORWARDING.md` の crit の節
- `examples/docker-compose.yaml:122〜134` の `ports:` を書かない理由 → 同「なぜ `ports:` を書かないのか」
- `examples/devcontainer.json:59〜84` の SSH への一本化 → 同「SSH の経路へ寄せる」

`bin/git-identity-setup` の `:64〜72`（jq を 1 回にまとめた理由と `@tsv` を避けた理由）は `tests/git-identity.test.sh:99〜102` と同文である。
コードを変えさせない理由なのでコード側に残し、テスト側はコード側を指す形に詰める。

### 事実誤り（コメントを直す）

行番号は起草時の base（`c5d0700`）のもの。

- `.devcontainer/docker-compose.yaml:12` が存在しない `images/shared/egress-guard/docs/design.md §4.4` を指す。同じ要点は `images/shared/egress-guard/README.md`「ネットワーク構成（推奨）」にあるので、そこを指し直す。`docs/archive/` は指さない
- `.devcontainer/docker-compose.yaml:20〜22` が `container_name` を維持する理由に `provision-devcontainer.sh` を挙げるが、このスクリプトはリポジトリに無い（起草時に `git ls-files` で確認）。`host-tools/` が名前でコンテナを引いていないこと（compose の label で引く）を確かめてから、理由を直すか落とす。`container_name` の値は変えない
- `.devcontainer/docker-compose.yaml:103〜104` の「ずれると `postCreateCommand` が exit 127 で落ちる」。`postCreateCommand` は今 `personal-setup` で、雛形の `examples/devcontainer.json:16〜20` は書き換え済み。雛形を指す形に畳む
- `.dockerignore:2〜3` の「ビルド対象はこのディレクトリ直下の Dockerfile のみ」。`Dockerfile` は `bin/` を COPY しており、除外しているのは `examples/` と `*.md` だけである
- `bin/git-identity-setup:11〜13` の「`tests/git-identity.test.sh` の 1〜5 節は引数なし起動を前提」。引数なしの起動は 8 節を除く全節が使う。節番号の列挙をやめる
- `tests/git-identity.test.sh:191` の「実測: rc=4」。起草の場で jq-1.7 は `echo 'not json' | jq -r .x` に rc=5 を返した。イメージ内の jq の版では確かめていない。値を書かずに「非ゼロ」と書く
- `Dockerfile:128〜133` の「旧来の 0.0.0.0 上書きを廃止した」は経緯なので落とす

### PR レビューで足した修正

- `images/devcontainer-base/README.md`「収録物」の crit の項が「`CRIT_PORT=4588` をイメージが固定」と書くが、`Dockerfile` は `CRIT_PORT` を置かず、compose の `environment:` に任せている。README の記述を `Dockerfile` に合わせて直す（PR レビューで人間が指示した）

### 保留（触らない）

確かめていない仮定を理由にしているコメント。直すには実測が要るので、この枚では触らず、PR 本文の保留一覧に載せる。

- `Dockerfile:118〜119` の「実測: PID 1 は Groups: 13 1000、ssh 経由は 1000」
- `Dockerfile:142〜143` の「GH_TOKEN が無いと非ゼロ終了する」
- `examples/devcontainer.json:69〜71` の「ターミナルのリンククリックなどが報告されている」（出典が無い）
- `examples/docker-compose.yaml:129〜132` の「`sshd -i` が loopback から出るので lo の ACCEPT に当たる」
- `examples/docker-compose.yaml:50〜51` の「l3 でも置いたままで害は無い」
- `.devcontainer/devcontainer.json:39〜40` と `examples/devcontainer.json:112〜114` の `waitFor` の説明の強さの食い違い。`.devcontainer/` 側は差分だけを持つ方針で雛形を指す形に畳むが、雛形側の記述の真偽は確かめない

### コードを直す対象（この枚では直さない）

コメントで説明している「自分たちのコードの意外さ」。直すとコメントが要らなくなるが、コードの変更なのでこの枚には入れない。
PR 本文に 1 件 1 行で挙げ、着地後に起票するかを人間が決める。

- `Dockerfile:154〜160` の検査の `RUN` が、対象外にする変数の理由をコメントで持っている

### strict 走査

`images/devcontainer-base/bin/` は `images/runtime-base/tests/shipped-symbols.test.sh` の lenient 走査に入る（`pnpm test` が走らせる）。
書き直すコメントに次を持ち込まない: 裸の `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 / L7 の型）、「設計書」の語、`rev.N`。
着手時点では `bin/` の 2 ファイルにこれらは 0 件。
`Dockerfile`・`tests/`・`examples/`・`.devcontainer/` は走査の対象外だが、書き直すコメントには同じものを持ち込まない。

### やらないこと

- コードの変更（上の「コードを直す対象」を含む）。設定値・`container_name`・label の値・出力文字列も変えない
- `images/devcontainer-base/README.md`・`PORT-FORWARDING.md`・`images/shared/egress-guard/README.md` の編集。畳み先として指すだけで、節が足りなくても書き足さない。README の付け替えは 0080 の領分（例外は上の「PR レビューで足した修正」の 1 件）
- `Dockerfile:48` の `docs/prod-secret-isolation-design.md §4.5`（実体は `docs/archive/` にある）、`:125` の「設計書 §2.1」、`:219` の「設計書 §4.3 rev.6」。どれも runtime-base の archive を指すので、その archive を精読する runtime-base の束で扱う
- `.devcontainer/docker-compose.yaml` の egress-proxy の pin（1.1.0。タグには 1.1.1 がある）の見直し。選んだ理由（logformat の拡充を含む最初の版）は今も真なので、コメントは直さない
- 説明コメントが欠けている箇所への追記。この枚は既存コメントの剪定だけを扱う
- 保留に挙げた仮定の実測
- 検査の深さ: 残すと判定した外部事実の説明（各ツールの挙動）を実機で測り直すことはしない。周辺のコードと台帳と参照先に当てて真偽を見るところまでとする。ただし上の「事実誤り」の行は直す前に確かめる
- devcontainer-base のタグの打ち直しと、`.devcontainer/` の pin の更新（着地後に人間が行う）

## 保証

### 新たに宣言する保証

- なし。コメントの削除・圧縮・訂正だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- 台帳の `images/devcontainer-base/tests/git-identity.test.sh` の節と `images/devcontainer-base/tests/personal-setup.test.sh` の節。コメントを消す編集がコードの行に触れて振る舞いを変えるリスクがある。テストは変えない
- 台帳の J-a（virtiofs 上で git が拒否しない）。`Dockerfile` の `safe.directory` の設定行の直上のコメントを詰めるので、設定行に触れるリスクがある。イメージのビルドが要り `pnpm test` では捕まらないので、PR の差分で設定行が変わっていないことを見る
- 台帳の `images/runtime-base/tests/shipped-symbols.test.sh` の節。`bin/` の書き直したコメントが走査の禁止記号を持ち込むリスクがある

### 廃止する保証

- なし。約束を取り下げる変更ではない
