---
status: close
type: docs
base: main
targets:
  - host-tools/tests/loopback-setup.test.sh
  - host-tools/tests/karakuri.test.sh
  - host-tools/tests/proxy-log.test.sh
  - host-tools/tests/dock.test.sh
  - host-tools/tests/dev-inject.test.sh
  - host-tools/tests/prod-run.test.sh
  - host-tools/tests/host-run.test.sh
  - host-tools/tests/host-shim.test.sh
  - host-tools/tests/broker-bitwarden.test.sh
  - host-tools/loopback-setup.sh
  - host-tools/loopback/karakuri-loopback-aliases  # 拡張: テスト側が参照するコメントに同じ事実誤りが残っていた（PR レビューで指示）
bundle:
  - 0038-host-tools-readme
  - 0039-host-tools-script-comments
  - 0040-host-tools-test-comments
verify:
  - pnpm test
  - pnpm lint:sh
---

# host-tools のテストのコメントを、台帳・アサーション名・スクリプト側と重ならない WHY だけに整理する

## 内容

記述整理をアプリの単位ごとに進める束のうち、host-tools 束の 3 枚目で最後の枚。
家族は 0038（`host-tools/README.md` の新設。着地済み）→ 0039（`host-tools/` のスクリプトのコメント整理。着地済み）→ 0040（この枚。`host-tools/tests/` のコメント整理）。
0039 でスクリプト側のコメントを WHY だけに絞ったので、この枚はテスト側に残っている同じ説明・アサーション名の言い換え・経緯を落とす。
host-tools は `docs/archive/` に依存しないので、この束に archive の削除は無い。

対象は `host-tools/tests/` の 9 本のコード内コメントと、0039 で取りこぼした `host-tools/loopback-setup.sh` のコメント 2 箇所（下の「事実誤り」）。
着手前の計測はコメント行が約 1,050 行（`loopback-setup.test.sh` 約 270、`karakuri.test.sh` 約 245、`proxy-log.test.sh` 約 235、`dock.test.sh` 約 75、`prod-run.test.sh` 約 65、`dev-inject.test.sh` 約 60、その他 3 本で約 100）。
成果の指標は、コメントの総量が減って、外部が強いる意外さとテスト手法の非自明な理由が残ること。
件数の目標は置かない。

**コメントだけを変える。** テストのコード・アサーション名・`echo` の見出し文字列は変えない。
下の「コードを直す対象」に挙げたものも、この枚では直さない。

### 判定の門

手順は kuda 同梱 `skills/prune-comment/SKILL.md`「2. 分類」に従う。
規範の正本は kuda 同梱 `docs/writing-rules.md`「禁止事項」。
WHAT / WHY に分ける前に、全ブロックに次の 2 門を掛ける。

- **台帳・テストが固定している事実か。** `docs/guarantees.md` の host-tools の節と、直下のアサーション名・`echo` の見出しが既に言っている振る舞いの説明は、WHY の体裁でも削除する。
  台帳が挙動だけを固定していて、その理由を持たないときは、理由の 1 行を残してよい。
- **この行は真か。** 理由として書かれた事実を、テストのコードと被テストのスクリプトに当てて確かめる。偽なら直す（下の「事実誤り」）。

加えて、次に当たるものは落とす。

- 被テストのスクリプト側のコメントと同じ説明。テスト側は関数名かファイル名を指す 1 行に畳むか、テスト固有の点（何を模しているか）だけを残す
- 同じファイルの中で同じ説明が 2 回以上出るもの。最初の 1 箇所に寄せる
- 日付入りの経緯と「以前は」「元は」「実機で踏んだ」の類。経緯の終点が台帳の固定する振る舞いなら残さない。経緯が今の書き方の理由を兼ねるときは、理由だけを残す

外部（bash と zsh の差、bash 3.2、macOS の launchd・ifconfig・lo0、sudo、OpenSSH、docker と compose、squid の rotate、Bitwarden CLI、Git Bash のパス変換、BSD と GNU の date）が強いる意外さの説明と、テスト手法（フェイクの docker・launchctl・wc、HOME の差し替え、SIGPIPE を模すフェイク、`$$` とカウンタによる一時ファイル名）の非自明な理由は最優先で残す。
残す WHY も冗長な言い回しは削るが、情報を落としてまで 1 行に詰めない。
helper 関数の直上の 1 行（引数の順を示すもの）と、`# --- ... ---` の区切り見出しは残す。

**判断に迷うブロックは残す側に倒す**（削除しないで、必要なら言い回しだけ詰める）。
迷ったブロックは PR 本文に一覧で挙げ、PR レビューで決める。

### 畳み先

- MSYS2 のパス変換の説明: `dock.test.sh` 273〜278、`dev-inject.test.sh` 286〜287、`prod-run.test.sh` 284〜285 → それぞれの被テストスクリプト冒頭（`dock.sh` / `dev-inject.sh` / `prod-run.sh` の `MSYS_NO_PATHCONV` の説明）
- `karakuri.test.sh` の `FAKE_SEQUENCE_LOG` の説明（182〜186、308〜311、471〜474）→ 182〜186 に寄せる。`-G` を別ログにする理由（126〜130 と 1435〜1437）→ 126〜130 に寄せる。「script を退避して呼ぶ」理由（1048〜1051 と 1115〜1118）→ 1048〜1051 に寄せる
- `proxy-log.test.sh` のフェイク docker は、冒頭の見出し（25〜92）とモードごとの分岐（228〜370 の間の 9 箇所）が同じモードを二重に説明している。どちらか一方に寄せる。寄せ先は実装者が決め、PR 本文に書く
- `proxy-log.test.sh` 262〜265（PID 1 に SIGUSR1 を送る理由）→ `karakuri-proxy-log-export` の `_signal_rotate`。793〜794 → 同ファイルの `_find_proxy_container`
- `host-shim.test.sh` 90〜93 → `shims/_dotenvx` の同じ説明

### 事実誤り（コメントを直す）

行番号は着手時の base（`075139f`）のもの。

- `loopback-setup.test.sh:155〜157` の「bootstrap の失敗は `set -e` で止める」。`loopback-setup.sh` 808〜816 は bootstrap の失敗を握って続行し、alias を張り終えてから非ゼロで返す（0039 から申し送り）
- `loopback-setup.test.sh:1541〜1543` の「list は『設定にあるのに lo0 に無い』と言い続ける」。今の list は 127.0.0.1 を「not managed here」と出す（`loopback-setup.sh` 1025〜1028）
- `loopback-setup.test.sh:1315〜1316` の「install だけ済ませてまだ add していない状態」で設定ファイルが無い、という前提。install は設定ファイルの雛形を作る（`loopback-setup.sh` 758〜787）
- `loopback-setup.test.sh:1124〜1125` の「未知のサブコマンドと引数無しの 2 通り」。1194〜1195 のループは `-h` も含めて 3 通り
- `loopback-setup.test.sh:1505` と `loopback-setup.sh:346` の例 `…書くこと。127.0.1.1`。雛形の最終行は今は `…決めごとではない。`（`loopback-setup.sh` 782〜783）
- `loopback-setup.sh:369〜375` の「head / tail」。本文の切り出しは今は `sed -n`（470、504、513 行）
- `karakuri.test.sh:340〜341` の「port forwarding の後始末が `~/.ssh` を触るため」。`karakuri-port-forward` は `~/.ssh` に書かない。HOME を差し替える実在の理由（`$HOME/.local/state` の既定と zsh の起動ファイル）に合わせて書き直す
- `host-shim.test.sh:33〜35` の「鍵の値が引数にも environ にも出ていることを確認できる」。このファイルは記録先（`FAKE_ENV_FILE`）を読まない
- `host-shim.test.sh:156` の「shim 自身の argv / stdout にも現れない」。この区間が見るのは別のサフィックスで通ることだけで、値が出力に出ないことは 145〜154 が見る
- `host-run.test.sh:81` の `run_case <env assignments...> -- <argv...>`。本体（83〜98）は `bash "$HOST_RUN_SH" "$@"` だけで、環境変数の代入も `--` も扱わない
- `dev-inject.test.sh:101〜105` と `prod-run.test.sh:100〜104` が `assert_not_invoked` の偽陽性を理由に挙げるが、両ファイルにその関数は無い（`dock.test.sh` からの写し）。理由を自ファイルの事実に合わせるか、`dock.test.sh:157〜161` の 1 箇所を正にして経緯を落とす
- `proxy-log.test.sh:369〜370` の「exists-check-fail-after と同じ形」。`dir-check-fail` は件数を数えない有無フラグ
- `proxy-log.test.sh:513` の「as the manual `run` does」。手動の `run` が呼ぶのは配置済みの `$JOB_PATH`（`proxy-log-setup.sh` 192〜194）で、テストは `JOB_SRC` を呼ぶ

### 保留（触らない）

直すには実測か設計判断が要るので、この枚では触らず、PR 本文の保留一覧に載せる。

- `loopback-setup.test.sh:1127` の「実測している Windows（Git Bash）」。この環境では確かめられない
- `karakuri.test.sh:1103〜1104` の「関数にも規則を持たせると片方だけ古くなる」。同じ理由が `karakuri.sh` 側に無い。スクリプト側へ移すかは別に決める
- `broker-bitwarden.test.sh:38〜40` の「実物の `bw sync` が文言を stdout に出す」。Bitwarden CLI の挙動は未確認

### コードを直す対象（この枚では直さない）

PR 本文に 1 件 1 行で挙げ、着地後に backlog の Issue へ積むかを人間が決める。

- `karakuri.test.sh` 583〜597 / 773〜787 / 964〜979 の、関数を再定義する heredoc の 3 回の複製。1048〜1051 / 1115〜1118 の「script を退避して呼ぶ」手順の複製
- `karakuri.test.sh` 1228〜1238 が `KARAKURI_PROD_COMPOSE` を `unset` せず、1240〜1242 の注記に頼っている
- `dev-inject.test.sh` と `prod-run.test.sh` の 121〜122・135 の、誰も読まない `CASE_STDOUT`（コメントと shellcheck の disable が付いている）
- `loopback-setup.test.sh:1383` の、`dirname` 同士を比べて実装を見ていないアサーション（1360 が既に同じことを見ている）
- `proxy-log.test.sh` 1131〜1138 の呼び出し回数の数え上げ（マジックナンバー `4`）

### strict 走査

`host-tools/tests/` も `images/runtime-base/tests/shipped-symbols.test.sh` の strict 走査に入る（`list_files` が `host-tools/` を再帰で拾う。`pnpm test` が走らせる）。
書き直すコメントに次を持ち込まない: `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 / L7 の型）、「設計書」の語、`rev.N`、`docs/archive/` のパス。
台帳を指すときは節番号ではなくテストファイル名で書く。
着手時点では対象のコメントにこれらは 0 件。

### やらないこと

- コードの変更（上の「コードを直す対象」を含む）。アサーション名・`echo` の見出し・フェイクの出力文字列も変えない
- `loopback-setup.sh` の、上の「事実誤り」に挙げた 2 箇所以外のコメント。ほかのスクリプトのコメントも触らない（0039 で整理済み）。ただし `karakuri-loopback-aliases` の 127.0.0.1 の分岐の直上のコメントは、`loopback-setup.test.sh:1541〜1543` と同じ事実誤りを持ち、テスト側がそこを参照するので直す（PR レビューで指示）
- `host-tools/README.md` と `images/devcontainer-base/PORT-FORWARDING.md` の編集
- 説明コメントが欠けている箇所への追記。この枚は既存コメントの剪定だけを扱う
- 保留に挙げた仮定の実測
- 検査の深さ: 残すと判定した外部事実の説明（各 OS・ツールの挙動）を実機で測り直すことはしない。周辺のコードと台帳に当てて真偽を見るところまでとする。ただし上の「事実誤り」の行は直す前に確かめる
- host-tools のタグの打ち直し（着地後に人間が行う）

## 保証

### 新たに宣言する保証

- なし。コメントの削除・圧縮・訂正だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- 台帳の host-tools の節（`host-tools/tests/*.test.sh` が固定するもの）。コメントを消す編集がテストのコードやフェイクの heredoc に触れて、検査の中身を変えるリスクがある
- 台帳 §11（`images/runtime-base/tests/shipped-symbols.test.sh`）。書き直したコメントが strict 走査の禁止記号を持ち込むリスクがある

### 廃止する保証

- なし。約束を取り下げる変更ではない
