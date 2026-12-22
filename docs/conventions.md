# 規約

## README の機能節

README（公開面の使い方）が機能を説明する節は、次の3要素を持つ。

- **何のために** — その機能が無いと何が起きるかを1〜2文で書く。必須。個別の論点へ潜ったあとに戻る先であり、利用者が「使うかどうか」を判断する材料でもある
- **どう動くか** — 仕組みの概説。利用者が判断を誤る余地がある場合だけ書く。要否を判断するのは人間である
- **保証** — 保証台帳 `docs/guarantees.md` の該当節への参照。必須

規則は8つ。

- **「何のために」には前提を含める。** 何かを打ち消す・塞ぐ機能は、打ち消す相手を書かなければ
  目的が読めない。相手が外部の道具であればその名前と観測した挙動を書く（採用している道具の名前は
  持ち込み禁止の対象外である）。相手の挙動は変わりうるので、観測した時点は正本の側——制約を
  書いている場所——に残す
- **参照はテストファイル名で書く。** 台帳の見出しに付く連番は節の挿入でずれるため、番号にもアンカーにも依存させない
- **未検証の約束（`テスト困難`）に着地する機能は、その約束の起源チケット id で参照する。**
  裁可済みの節ではないので、指せるテストファイルが無い。`tickets/done/<id>.md` は git 管理下に
  あり、到達性はテストファイル名と変わらない
- **`テスト未作成` に着地する機能と、台帳に行が無い振る舞いは README に書けない。** 書きたければ
  先にテストを足す（`type: test` のチケット）。README の圧縮が、テストを書く引き金になる
- **1つの機能が複数の台帳節に着地してよい。** 台帳の索引はテストファイル単位であり、機能単位ではない
- **参照は README から台帳への片方向。** 台帳から README へは張らない。台帳を現在形の事実の列に保つため
- **台帳の行が README のどこからも参照されないことは正常である。** 台帳は公開面に現れない保証も持つ
- **節が肥大したら `docs/features/<name>.md` へ分離する。** 分離後も README には3要素を残し、移すのは「どう動くか」の詳細だけ

## 解説の正本

同じ仕組みの解説が複数のファイルへ散る場合、正本は**制約を書いている場所**に置く。他は自分の
1行の理由だけを持ち、正本をパスで指す。距離が近いほど、実装を変える人の目に入る。

- **正本** — 制約の実体があるファイル。打ち消しなら打ち消しを書いている場所。打ち消す相手の挙動、
  観測した時点、なぜその手段でなければ効かないかを持つ
- **個々のスクリプト** — その1行がそう書かれている理由だけ。経路全体の解説は持たない
- **README** — 機能節の3要素だけ。詳細は正本を指す
- **台帳とテストが固定している事実は、散文で持たない。** 正本にも書かない

## 環境変数の置き場

devcontainer の環境変数は compose の `environment:` に置く。イメージの `ENV` に置くのは
**利用側が変える前提が無いもの**だけである。判定は「固定する必然性があるか」ではなく
「利用側が変えるか」で行う。

前提として、コンテナは devcontainer ツール（CLI か VS Code 拡張）で作る。素の
`docker compose up` は `features`・`postCreateCommand`・`postStartCommand` を飛ばし、
egress-guard が適用されないコンテナを作るため支援しない。この前提の下では、イメージの `ENV` も
compose の `environment:` も等しく SSH セッションへ届く（機構は
`images/devcontainer-base/PORT-FORWARDING.md`「前提: コンテナは devcontainer ツールで作る」が正本）。

イメージの `ENV` に置くもの:

- `LANG` / `LC_ALL` / `TZ` / `PNPM_HOME` / `NPM_CONFIG_PREFIX` / `PATH` / `SHELL` —
  イメージの構造とロケール
- `GIT_ASKPASS` と `GIT_CONFIG_COUNT` / `GIT_CONFIG_KEY_0` / `VALUE_0` / `KEY_1` / `VALUE_1` —
  変えられると認証がホスト側の資格情報へ落ちる。生死は `git-auth-check` が対話シェルの起動ごとに
  報告する
- `CRIT_NO_UPDATE_CHECK` — 起動の決定性と egress の予測可能性のための設計判断
- `pnpm_config_pm_on_fail` — 焼いた pnpm と違う版を静かに取得させないための設計判断。
  外すのは版をあえて固定するプロジェクトだけで、compose の `environment:` で上書きする

compose の `environment:` に置くもの:

- `NODE_OPTIONS` — マシンのメモリ次第
- `CLAUDE_CONFIG_DIR` — 未設定だと `.claude.json` が `~/.claude` の**外**（`~/.claude.json`）に
  置かれ、`~/.claude` だけを named volume にしている構成ではコンテナの作り直しで失われる。
  既定値と同じパスに見えるが同じではない
- `CRIT_PORT` — 値はプロジェクトが決める。同時に開く別プロジェクトと衝突したらずらす
- `CRIT_PUBLIC_URL` と `CRIT_ALLOW_UNAUTHENTICATED_NETWORK` — 後者は機能の有効化ではなく
  **承認**である。crit は「広告 URL が非空」と「listen が非 loopback」の両方を同じフラグで
  解除するため、イメージに焼くと後者の拒否まで消える。承認はそれを必要とする判断と同じ場所に置く

## 出荷物のメッセージ言語

イメージに焼き込む出荷物が利用者へ出すメッセージ（標準出力・標準エラー）は英語で書く。受け取る側が
このリポジトリの外にいるためである。範囲は `images/*/bin`・`images/runtime-base/shims`・
`packages/env-guard` の `bin` と `hooks`
（`images/runtime-base/tests/shipped-symbols.test.sh` の lenient 検査が見ている範囲と同じ）。

`host-tools/` 配下（ホスト側ツールの usage を含む）はこの範囲の外である。

コード内のコメントは日本語のままでよい。規約が縛るのは外へ出る文字列だけである。

## 配布物の実行可能性

**実行して使うかどうかは shebang の有無で表明し、ファイルの一覧を別に持たない。**
`images/runtime-base/tests/distributed-file-modes.test.sh` と
`.github/scripts/check-published-modes.sh` はどちらもこの規約に依存している——
検査の側は対象を1件ずつ列挙するチェックリストを持たない。列挙を持つのは宣言側の
`publishConfig.executableFiles` であり、そちらは更新漏れが起きる（`files` に
shebang 付きのファイルが増えたのに列挙へ足し忘れる形。現に env-guard の
`hooks/pre-commit` で一度起きた）。検査は shebang の有無と実際の mode を
突き合わせることで、その漏れを拾う。

**発見しにくい事実。** pnpm（2026-09-10 実測、pnpm 11.25.0）が publish 用の
tarball に入れる各ファイルの mode は、ソースの mode を読まずに決まる。読むのは
`package.json` の `bin` フィールドと `publishConfig.executableFiles` の列挙だけで、
どちらにも載っていないファイルは元が 755 でも 644 になる（同時点の npm 11.17.0 は
ソースの mode をそのまま使うため、この挙動は pnpm 固有）。したがって公開物の
mode は git index を見る検査（`distributed-file-modes.test.sh`）では担保できない。
担保しているのは tarball の中身を見る検査
（`.github/scripts/check-published-modes.sh`）で、`.github/workflows/release.yml` の
build ジョブが `pnpm pack` で作った tarball に対して呼ぶ。publish ジョブは
`needs: build` でこれに従属するため、検査は結果として publish より前に効く。
publish ジョブ自身に置かない理由は、`pnpm pack`（同時点、pnpm 11.25.0）が
`prepack` 等のライフサイクルスクリプトを無効化するオプションを持たないため
（`pnpm publish --ignore-scripts` とは異なる）。publish ジョブは `id-token: write`
を持ち、第三者のコードを一切実行しない方針を取っている（[公開経路](#公開経路)）。

## 公開経路

npm へ公開する `.github/workflows/release.yml` と、イメージを GHCR へ push する 3 本のワークフローが、安全性の前提にしている規則と設定。

**`id-token: write` を持つジョブでは、第三者のコード（依存の install、lifecycle script、第三者の action）を動かさない。**
そのジョブのプロセスは OIDC トークンの要求に使う環境変数を読めるので、動いたコードが自力でレジストリ宛の資格情報を取得し、正規の経路として公開できるからである。
`release.yml` は、依存を入れるビルドのジョブと `id-token` を持つ公開のジョブを分け、成果物だけを受け渡している。

### 例外: イメージを push するワークフロー

`devcontainer-base.yml`・`egress-proxy.yml`・`runtime-base.yml` は、`packages: write` を持つジョブで `docker/*` の action を動かしている。
原則から外れると承知のうえで受け入れているのは、次の 2 点による。

- 公開するイメージは egress-guard を含む境界の一部で、汚染されれば利用側の防御が無効になる。守る価値は npm パッケージと同等である
- マルチアーキビルドを第三者の action なしで組むには、QEMU の登録・ビルダーの用意・タグ生成・push を自前で書く必要がある。その自前のコードの誤りのほうが現実的なリスクが大きいと判断した

外す道筋は、ネイティブ arm64 ランナーとの matrix ビルドへの切り替えである。
QEMU が要らなくなり、残る工程は `docker buildx` の直接呼び出しで書けるので、第三者の action をゼロにできる。

`uses:` は、権限を持つワークフローでは 40 桁の commit SHA で固定する。
上流のタグ移動による差し替えは防げるが、固定した SHA の内容そのものが悪意を持つ場合は防げない。
`ci.yml` は書き込み権限を持たないので固定していない。権限を足すときに固定する。

### 前提のリポジトリ設定

公開経路の安全性が依存しているが、リポジトリの中からは確かめられない設定。
現状は GitHub と npm の設定画面でしか確かめられない。

- organization の二要素認証の必須化と、セキュアな方式（パスキー・セキュリティキー等）のみの許可: 外すと、アカウントの奪取だけで承認とブランチ保護を越えられる
- `release.yml` の environment `npm-publish` の承認（承認者が複数、`prevent_self_review`）: 外すと、タグを打てる人間の単独判断で公開に到達する
- environment を `@himorogy/*@*` のタグからだけ使えるようにする限定: 外すと、タグ以外の ref から起動したジョブが公開用の environment を使える
- 公開済みの版を指すタグの削除と強制更新を禁止する ruleset: 外すと、タグを付け替えて `monitor.yml` のタグ照合を欺ける
- `main` のブランチ保護（PR の必須化、コードオーナーのレビュー、status check、force push と削除の禁止）: 外すと、単独の権限でソースや `.github/workflows/` を書き換えて公開に載せられ、`.github/CODEOWNERS` もこの保護に依存する
- 実行できる action の許可リスト（`himorogy` の所有、`actions/*`、`pnpm/action-setup`、`docker/*` の 5 つ）: 外すと、許可していない第三者の action がワークフローに混入できる
- `default_workflow_permissions` を `read` にする設定: 外すと、権限を宣言しないジョブが書き込み権限を持つ
- `main` へのマージを merge commit だけにする設定（squash と rebase を無効にする）と、`Require linear history` を有効にしないこと: squash と rebase は新しい SHA を作るので、レビューを通ったコミットが `main` から消え、attestation の commit SHA と照合できなくなる（PR 単位の履歴は `git log --first-parent main` で読む）
- npm 側の信頼された公開元の登録（`release.yml` と environment `npm-publish`、許可する操作は `npm publish` のみ）: 外すと、OIDC による公開が成立しない
- npm 側の publishing access を二要素認証の必須かつ bypass トークン不許可にする設定: 外すと、トークンによる公開が 2 本目の経路になる

## 発見しにくい事実

internal ネットワークだけに載ったコンテナでは、Docker 内蔵の resolver は外部名を転送しない。
これは Docker の設計で、外へ転送していた振る舞いは CVE-2024-29018 として修正された
（Moby 26.0.0-rc3 / 25.0.5 / 23.0.11 以降。moby の advisory GHSA-mq39-4gv4-mvpx）。
外向きのネットワークに1本でも載っていると転送は戻る。

この性質に依っている箇所: 雛形（`images/devcontainer-base/examples/docker-compose.yaml`）と
karakuri 自身の compose、`verify-l7.sh` の DNS の検査（0051 が足す）、egress-guard の L7 の生存確認。

**テストの fixture は system の git 設定から切り離す。** dev container は `/etc/gitconfig` に `core.hooksPath = /usr/local/share/git-hooks` を焼いており、`git init` しただけの repo もこれを継承する（2026-12-15 に `git config --system --get core.hooksPath` で確認）。
切り離さないと、テストがコンテナ内では赤、CI では緑になる。
既存の例は `images/runtime-base/tests/git-credential.test.sh` で、`GIT_CONFIG_SYSTEM` を fixture 側のファイルへ差し替えている。

**dev container の gh の `gh pr checks` は `--json` を持たない**（gh 2.46.0、2026-12-15 に `unknown flag: --json` を確認）。
判定は素の出力の2列目（`pass` / `pending` / `fail`）で読む。
pending や失敗があると非ゼロで終わるので、exit code だけでは判定しない。

**`.github/workflows/` に触れる変更を push するには、PAT に workflow の権限が要る。**
無いと push が `remote rejected` になる。
マージ側の関門（コードオーナーの承認）は `.github/CODEOWNERS` に書いてある。

**dev container に docker は無いが、イメージの配線はホスト側の使い捨てコンテナで確かめられる。**
`docker build -t <tag> images/devcontainer-base` の後に、`docker run --rm --tmpfs /run:uid=1000,gid=1000,mode=0755 <tag> bash -ic true` を打つ（zsh も同様）。
rc への追記が実際に走るか、出力の順序が正しいかが1行で見える。
dev container を作り直す必要は無い。

## 台帳の行の書き方

**台帳の行は、テストが確かめている範囲より広く言い切らない。**
行の主張がテストの被覆より広いときは、確認できている範囲を行に明示して絞る（例: 「（`karakuri-prod-run` で確認）」「固定しているのは捕捉していることまで」）。

文言を弱めて台帳を実装より弱くすることとは区別する。
実装が台帳どおりでテストだけに穴があるときは、文言を変えずに候補層へ積む。
