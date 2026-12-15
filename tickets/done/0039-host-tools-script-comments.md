---
status: close
type: docs
base: main
targets:
  - host-tools/karakuri.sh
  - host-tools/dock.sh
  - host-tools/host-run.sh
  - host-tools/dev-inject.sh
  - host-tools/prod-run.sh
  - host-tools/compose.prod.yaml
  - host-tools/broker-bitwarden.sh
  - host-tools/broker-macos-keychain.sh
  - host-tools/broker-macos-keychain-set.sh
  - host-tools/loopback-setup.sh
  - host-tools/loopback/karakuri-loopback-aliases
  - host-tools/loopback/com.karakuri.loopback-aliases.plist
  - host-tools/proxy-log-setup.sh
  - host-tools/proxy-log/karakuri-proxy-log-export
  - host-tools/proxy-log/com.karakuri.proxy-log-export.plist
  - host-tools/shims/_dotenvx
  - host-tools/shims/_dotenvx.cmd
bundle:
  - 0038-host-tools-readme
  - 0039-host-tools-script-comments
  - 0040-host-tools-test-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# host-tools のスクリプトのコメントを、台帳・README・usage と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、host-tools 束の 2 枚目。
家族は 0038（`host-tools/README.md` の新設。着地済み）→ 0039（この枚。`host-tools/` のスクリプトのコメント整理）→ 0040（`host-tools/tests/` のコメント整理）。
0038 が `host-tools/README.md` を使い方の正本として書いたので、この枚はスクリプト側に残っている同じ説明を落とし、README へのポインタに畳む。
host-tools は `docs/archive/` に依存しないので、この束に archive の削除は無い。

対象は `host-tools/` 直下と `loopback/`・`proxy-log/`・`shims/` の 17 ファイルのコード内コメント（`README.md` と `tests/` を除く）。
着手前の計測はコメント行が約 2,000 行（`loopback-setup.sh` 約 500、`karakuri.sh` 約 500、`karakuri-proxy-log-export` 約 200、`compose.prod.yaml` 約 150、`dock.sh` 約 140、その他 12 本で約 500）。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・usage や `karakuri-help` の出力文字列・エラーメッセージは変えない。
下の「コードを直す対象」に挙げたものも、この枚では直さない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の host-tools の節（`karakuri.sh` / `dock.sh` / `dev-inject.sh` / `prod-run.sh` / `broker-bitwarden.sh` / `loopback-setup.sh` / `host-run.sh` / `_dotenvx` / `karakuri-proxy-log-export` のそれぞれに対応する節）が固定している振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい。
- **この行は真か。** 理由として書かれた事実を周辺のコードに当てて確かめる。偽なら直す（下の「事実誤り」）。

加えて、次に当たるものは落とす。

- `host-tools/README.md` と同じ説明。スクリプト側は README の節名を指す 1 行に畳む（clone 先を workspace の外に置く理由、broker の契約 5 項、bw の入手）
- 叩けば機械が教えるもの（`karakuri-help`、各スクリプトの usage）
- 日付入りの経緯（「元は cp だった」「実機で確認済みの不具合と同型」の類）。経緯の終点が台帳の固定する振る舞いなら残さない

外部（bash と zsh の差、bash 3.2、macOS の launchd・ifconfig・lo0、OpenSSH、docker と compose、Bitwarden CLI、`security` コマンド、cmd.exe、Git Bash のパス変換、BSD と GNU の date）が強いる意外さの説明は最優先で残す。
残す WHY も冗長な言い回しは削るが、情報を落としてまで 1 行に詰めない。

**判断に迷うブロックは残す側に倒す**（削除しないで、必要なら言い回しだけ詰める）。
迷ったブロックは PR 本文に一覧で挙げ、PR レビューで決める。

### 消してはいけない参照先

次のコメントは他の文書やメッセージから正本として指されている。中身を保ったまま残す（言い回しを詰めるのは構わない）。

- `host-tools/compose.prod.yaml` の `GIT_REF` のコメント（57〜64 行）。`host-tools/README.md`「prod でコマンドを実行する」が正本として指す
- `host-tools/broker-bitwarden.sh` の契約の充足内訳（15〜19 行）。`host-tools/README.md`「broker」が指す
- `host-tools/broker-macos-keychain.sh` 冒頭の手動手順（29〜58 行）。同ファイル 124 行目のエラー文が「冒頭の手順」として指すので、エラー文を変えないこの枚では畳まない。`broker-macos-keychain-set.sh` と重複する partition list の説明は、どちらか一方に寄せてよい
- `images/runtime-base/README.md` 17 行目が `compose.prod.yaml` のコメント全般を指している。`compose.prod.yaml` は WHY が大半なので、削るのは台帳 §12 が固定するプレースホルダの説明（24〜27 行）と冗長な言い回しに留める

`broker-bitwarden.sh` 冒頭の契約 5 項を README へのポインタに畳むときは、`broker-macos-keychain.sh` 71 行目と `broker-macos-keychain-set.sh` 31 行目の「契約 3」の参照が行き先を失わないよう、README の「broker」節を指す形に書き換える。

### 畳み先

- 置き場所（clone 先を workspace の外に置く理由）: `karakuri.sh` 3〜17、`host-run.sh` 5〜18、`prod-run.sh` 5〜21、`dev-inject.sh` 5〜17 → `host-tools/README.md`「これは何か」。`prod-run.sh` の「compose パスを推測しない」の 2 行は README に無いので残す
- broker の契約: `broker-bitwarden.sh` 5〜13・21〜24、`broker-macos-keychain.sh` 10〜15 → `host-tools/README.md`「broker」
- ssh config の書き方: `dock.sh` 45〜55 → `images/devcontainer-base/PORT-FORWARDING.md`「1. `~/.ssh/config`」
- macOS は lo0 の alias を張らないと bind できず再起動で消える、の説明: `loopback-setup.sh` 16〜28、`loopback/karakuri-loopback-aliases` 12〜18、`loopback/com.karakuri.loopback-aliases.plist` 4〜8 → `images/devcontainer-base/PORT-FORWARDING.md`「2. `/etc/hosts` と loopback エイリアス」。`host-tools/README.md` にはこの節が無いので README へは向けない。各ファイルに macOS の外部事実の 1 行は残してよい
- 端末 2 枚の手順: `karakuri.sh` 1051〜1064 のうち手順の部分 → `host-tools/README.md`「prod でコマンドを実行する」。stdin が鍵の搬送路なので TTY を付けられず detach もできない、という docker の挙動の説明は残す

### 事実誤り（コメントを直す）

行番号は着手時の base（`52d9428`）のもの。

- `karakuri.sh:80` と `:1163` が「ファイル末尾の alias の例」を指すが、alias の例は 0038 で `host-tools/README.md`「alias と設定の例」へ移った。`:1177〜1179` の「この下にあった alias 例を削った」も経緯なので落とす
- `karakuri.sh:646` が「`dock.sh` 冒頭のコメント参照」と書くが、`--secrets-ok` / `--ensure-running` の役割は `dock.sh` 冒頭ではなく 217〜219 行と 231〜233 行にある
- `dock.sh:86`（CONTRACT 6「Keep `sshd -e`」）。`-e` は `dock.sh` に無く、`images/devcontainer-base/Dockerfile` の `sshd-inetd` の中にある
- `host-run.sh:73〜75` が「secret をシェル変数へ代入しない」と書くが、76 行目の `host_run_broker_output` と 117 行目の `host_run_v` に代入している。実際に守っている性質（ファイルにも argv にも出さない、など）に合わせて書き直す
- `prod-run.sh:38〜39` が「broker が受け取る項目名は `PROD_BROKER` 等で渡る」と書くが、`PROD_BROKER` は broker のパスで、項目名は `BROKER_BW_ITEM` で渡る（`dev-inject.sh:45` の書き方が正しい）
- `broker-macos-keychain.sh:6〜8` が「どの broker を標準とするかは未決」と書くが、`host-tools/README.md` は Bitwarden を標準と書いている
- `broker-bitwarden.sh:28〜31` が README の「bw 本体を用意する」節に Releases からの入手とハッシュ照合があると書くが、その節は `DEVCONTAINER.md` を指している。入手手順の実在する置き場所を確かめてから指し直す
- `loopback-setup.sh:462` の「規律は 3 つ」。464〜467 行に 4 項目ある
- `loopback-setup.sh:125` の「下の『3 パスの読み直し』の項」。その名前の項は無い（459〜481 行の本文に「(3 パス)」とあるだけ）
- `loopback-setup.sh:175〜177` の「古い写しを掴む余地」。135 行目の `mktemp` が毎回一意の名前を作るので成り立たない見込み。確かめてから落とすか直す
- `loopback/karakuri-loopback-aliases:55〜57` の「覚え書きを将来許すための余地」。行末の覚え書きは既に許されている（`loopback-setup.sh` 384 行の awk、台帳の `karakuri-loopback-aliases` の行）
- `proxy-log-setup.sh:8` の「違うのは特権の要否だけ」。`--interval`、docker の実体の解決、plist のプレースホルダ置換も違う
- `proxy-log-setup.sh:118〜119` が引く「検証は先、変更は後」は `loopback-setup.sh` に原文が無い
- `proxy-log/karakuri-proxy-log-export:12〜14` の `examples/docker-compose.yaml`。正しくは `images/devcontainer-base/examples/docker-compose.yaml`
- `proxy-log/karakuri-proxy-log-export:570〜575` の「version の失敗と同じ扱いにする」。version の失敗は状態ファイルに触れない（562〜566 行）が、一覧取得の失敗は `failed` を書いて 1 で返る（578〜583 行）
- `proxy-log/com.karakuri.proxy-log-export.plist:8` が 1 時間ごとに起こす理由を README「egress-proxy のアクセスログを保管庫へ書き出す」に委ねているが、その節に理由は無い。理由を plist 側で自足させる

### 保留（触らない）

確かめていない仮定や応急処置の正当化を理由にしているコメント。直すには実測か挙動の変更が要るので、この枚では触らず、PR 本文の保留一覧に載せる。

- `compose.prod.yaml:87〜95`（compose spec の可搬性について確証が無いと書く）と `:179〜183`（出典の無い「配置規約」に依る未決事項）
- `prod-run.sh:40〜41`（「当否は実測待ち」）
- `broker-macos-keychain-set.sh:82〜84`（「反映しない可能性を考慮し」）
- `proxy-log/karakuri-proxy-log-export:105` の「（実測ではない）」
- `karakuri.sh:97〜102`（未実装の差し替え候補のメモ）

### コードを直す対象（この枚では直さない）

コメントで説明している「自分たちのコードの意外さ」。直すとコメントが要らなくなるが、コードの変更なのでこの枚には入れない。
PR 本文に 1 件 1 行で挙げ、着地後に backlog の Issue へ積むかを人間が決める。

- `karakuri.sh` 冒頭の関数一覧（54〜76 行）と環境変数の説明（30〜52 行）が `karakuri-help` と二重になっている
- `prod-run.sh:170〜225` と `dev-inject.sh:139〜194` の終了コードの切り分けがほぼ同文
- `broker-bitwarden.sh:140〜144` と `broker-macos-keychain.sh:104〜108` の `if x="$(...)"; then rc=0; else rc=$?; fi` の形（`rc=0; x=$(...) || rc=$?` に直せば `if` の説明が要らない）
- `loopback-setup.sh` の `_hosts_write` / `_atomic_replace` / `_body_add` を `|| exit 1` で呼ぶ規約（`||` の左で `set -e` が効かないことの説明が要る）
- `karakuri-proxy-log-export` の `_dir_state` / `_file_state` の複製、`_count_value` が `$__vals` を暗黙に読むこと、戻り値 1/2 の意味をコメントで持つこと
- 127.0.0.1 の扱いの説明が `loopback-setup.sh`（290〜298、1225〜1235）と `loopback/karakuri-loopback-aliases`（68〜77）に分かれている（配布物が別なので共有はできない）

### strict 走査

`host-tools/` 配下は `images/runtime-base/tests/shipped-symbols.test.sh` の strict 走査に入る（`pnpm test` が走らせる）。
書き直すコメントに次を持ち込まない: `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 / L7 の型）、「設計書」の語、`rev.N`、`docs/archive/` のパス。
台帳を指すときは節番号ではなくテストファイル名（`host-tools/tests/<name>.test.sh`）で書く。
着手時点では対象の 17 ファイルにこれらは 0 件。

### やらないこと

- コードの変更（上の「コードを直す対象」を含む）。usage・`karakuri-help`・エラーメッセージの文字列も変えない
- `host-tools/README.md` と `images/devcontainer-base/PORT-FORWARDING.md` の編集。畳み先として指すだけで、節が足りなくても書き足さない
- `host-tools/tests/` のコメント整理（0040）
- `host-tools/tests/loopback-setup.test.sh:155〜157` の「bootstrap の失敗は `set -e` で止める」が実装（`loopback-setup.sh` 957〜974 行は握って続行する）とずれている件の修正（0040）
- 説明コメントが欠けている箇所への追記（例: `karakuri-proxy-log-export:410` の `--user 13:13` と `trap : TERM; sleep 600`）。この枚は既存コメントの剪定だけを扱う
- 保留に挙げた仮定の実測
- 検査の深さ: 残すと判定した外部事実の説明（各 OS・ツールの挙動）を実機で測り直すことはしない。周辺のコードと台帳に当てて真偽を見るところまでとする。ただし上の「事実誤り」の行は直す前に確かめる
- host-tools のタグの打ち直し（着地後に人間が行う）

## 保証

### 新たに宣言する保証

- なし。コメントの削除・圧縮・訂正だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- 台帳の host-tools の節（`host-tools/tests/*.test.sh` が固定するもの）。コメントを消す編集がコードの行に触れて振る舞いを変えるリスクがある。テストは変えない
- 台帳 §11（`images/runtime-base/tests/shipped-symbols.test.sh`）。書き直したコメントが strict 走査の禁止記号を持ち込むリスクがある
- 台帳 §12（`images/runtime-base/tests/prod-compose-template.test.sh`）。`host-tools/compose.prod.yaml` のプレースホルダの説明を消すが、プレースホルダの値は変えない

### 廃止する保証

- なし。約束を取り下げる変更ではない
