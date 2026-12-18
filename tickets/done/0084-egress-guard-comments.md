---
status: close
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
  - images/shared/egress-guard/README.md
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

対象は targets のうち README を除く 9 ファイルのコード内コメント。
README は下の「README の壊れたアンカー」の 2 箇所だけを直す。
`images/shared/egress-guard/templates/*.json` はコメントを持たないので対象外。
`images/egress-proxy/CHANGELOG.md` は履歴なので対象外。
着手前の計測は、`images/shared/egress-guard/` の scripts がコメント 126 ブロック・約 720 行、tests が 199 ブロック・約 780 行、`images/egress-proxy/` が 28 ブロック・約 155 行。
成果の指標は、コメントの総量が減って、外部が強いる意外さと自前の判断の WHY が残ること。
件数の目標は置かない。

**コメントだけを変える。** コードの行・設定値・`echo` などの出力文字列は変えない。
例外は下の「archive と旧パスへの参照」に挙げた `verify-l7.sh:525` の `echo` の 1 行だけである（README のリンクはコードではない）。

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

以下の判定材料は裁可の場で調べた。行番号は base `705e63b` のもの（targets は `dd63b6d` から動いていないので、下の「archive と旧パスへの参照」の行番号と揃う）。
ファイル名は `scripts/` と `tests/` を `images/shared/egress-guard/` からの相対で、`Dockerfile`・`squid.conf`・`bin/`・`tests/bake.test.sh` を `images/egress-proxy/` からの相対で書く。
ここに挙がらないブロックも、上の 2 門と落とす基準を全部に掛ける。

### 消してはいけない参照先

次のコメントは他のファイルやコードから契約として指されている。中身を保ったまま残す（言い回しを詰めるのは構わない）。

- `squid.conf:104〜112` の logformat の列の説明。`tests/verify-l7.sh` の `proxy_log_has` の正規表現が列の並び（`%Ss/%03>Hs` の直後に `CONNECT host:port`）に依存し、`host-tools/README.md:311` が logformat を正本として指す。テスト側 `verify-l7.sh:179〜184` の同趣旨の説明は squid.conf 側を指す形に詰めてよい
- `squid.conf:95〜98`（audit でも許可・拒否を名前で記録する）。`scripts/init-project-firewall.sh:1062`・`:1439` が「see squid.conf」で指す
- `Dockerfile:60〜64`（非 root 起動と、全 cap を落とすと squid の降格が落ちる件）。`images/devcontainer-base/examples/docker-compose.yaml:177` が「`images/egress-proxy/Dockerfile` 参照」で指す
- `squid.conf:19〜23`（`dstdomain -n` で PTR の偽装を塞ぐ理由）。`Dockerfile:5〜6` の archive 参照の付け替え先にする

### 畳み先

egress-guard の README は 0083 で整えた後の節名を使う。

- `scripts/init-project-firewall.sh:7〜45` の冒頭の要約（先に閉じる、IPv6 を先に閉じる、panic）→「動作の概要」。`:41〜42`（audit でも DNS は固定）は「audit」、`:43〜45` と `:1007〜1016`（リゾルバを resolv.conf から読む）は「DNS リゾルバ」
- `scripts:9〜15`・`:79〜100`（読むのは `/etc/egress-guard/firewall.json` だけで探索しない理由）→「セットアップ」冒頭の段落と「再適用」
- `scripts:101〜113`・`:600〜606`・`:123〜185` の判断基準の部分（profile の既定が空、「全部」の名前が無い、バンドルの切り方）→「基底プロファイル（`profile`）」。各ドメインの実測の記録は下の「保留」
- `scripts:233〜235`・`:1569〜1575`（Docker Desktop でゲートウェイと `host.docker.internal` が別）→「ホストゲートウェイの扱い」
- `scripts:361〜372`・`:1390〜1395`（`sshdPort` と inbound）→「inbound は既定で閉じています（`sshdPort`）」
- `scripts:1495〜1514` のうち v6 を REJECT にする方針の部分 →「audit」。Happy Eyeballs と REJECT がローカル生成であることは外部の事実なので残す
- `scripts:244〜246`・`:1604〜1611`（L7 は sidecar が要り、`depends_on` では足りない）→「L7 sidecar を用意する」
- `scripts:1941〜1946`・`:2031〜2036`（print 系は非特権・非ネットワーク）→「何が許可されているか見る」
- `scripts:60`（`LOG` がカーネルログに依存する件）→「audit」。`nf_log_all_netns` と CAP_SYSLOG の外部の事実は 1 行残してよい
- `scripts:870`・`:1359`（L7 の audit は proxy 側の動作、実現層の分岐点）→「実現層（`layer`）」と「audit」
- `tests/firewall-config.test.sh:376〜413`・`:601〜609`、`tests/firewall-rules.test.sh:1341〜1346`・`:1407〜1425`・`:1487〜1489` →「基底プロファイル（`profile`）」
- `tests/firewall-config.test.sh:454〜458`・`:646〜648` →「何が許可されているか見る」
- `tests/firewall-rules.test.sh:516〜517`・`:911〜942`・`:990〜992` →「ホストゲートウェイの扱い」
- `tests/firewall-rules.test.sh:508〜512`・`:1039〜1050`・`:1091〜1094` →「inbound は既定で閉じています（`sshdPort`）」
- `tests/firewall-config.test.sh:333〜353`、`tests/firewall-rules.test.sh:947〜950` →「拒否される値」
- `tests/firewall-config.test.sh:69〜71`・`:261〜262`・`:363〜366` →「ワイルドカードドメインは使えません」
- `tests/firewall-rules.test.sh:1132〜1144`（SKIP の扱いと変異での確認）→「開発」
- `tests/verify-l7.sh:3〜14` →「L7 の実機での確認」
- `Dockerfile:3〜7` → `images/egress-proxy/README.md` の冒頭。`Dockerfile:43〜49` と `bin/egress-proxy-bake:9〜14` は互いに重複し、`proxy:proxy` 所有の部分は同 README「使い方」と重なる。rename でなく中身を置き換える理由（ディレクトリの書き込み権限を要しない）は README に無いので `bin/egress-proxy-bake` 側に 1 行残し、`Dockerfile` 側はそこを指す
- `squid.conf:1〜8`・`:95〜102` のうち焼き込みとログの一般論 → egress-guard の README「L7 sidecar を用意する」「proxy のログを読む」。`squid.conf:122〜126` は `Dockerfile:25〜28` の言い換えなので片方に寄せる

### テストとスクリプトの重複

テストのコメントがスクリプト本体（`scripts/init-project-firewall.sh`）や `squid.conf` と同趣旨のときは、コードを変えさせない理由をコード側に残し、テスト側は「このアサーションが何を拾い、何を拾えないか」の 1 行だけにする。
主な組（左がテスト、右がコード）:

- `tests/firewall-config.test.sh:69〜71` と `scripts:36〜39`・`:510〜514`（ワイルドカード）
- `tests/firewall-config.test.sh:140〜148`・`:195〜205` と `scripts:700〜728`（root 所有の検査）
- `tests/firewall-config.test.sh:333〜353` と `scripts:764〜775`（NUL・改行・タブ）
- `tests/firewall-config.test.sh:515〜520`、`tests/firewall-rules.test.sh:1505〜1510` と `scripts:180〜197`（openai と anycast）
- `tests/firewall-config.test.sh:897〜901`、`tests/firewall-rules.test.sh:1450〜1452`・`:1529〜1532`・`:1950〜1952` と `scripts:673〜684`（anchor）
- `tests/firewall-rules.test.sh:543〜547` と `scripts:1498〜1512`（IPv6 の REJECT）
- `tests/firewall-rules.test.sh:1012〜1014`・`:1283〜1285` と `scripts:2192〜2205`（初回起動の前の方針）
- `tests/firewall-rules.test.sh:312〜314`・`:339〜343` と `scripts:1299〜1300`（`$*` と IFS）
- `tests/verify-l7.sh:151〜152` と `scripts:1703〜1704`（dig が NXDOMAIN でも 0 を返す）

### 事実誤り（コメントを直す）

- `scripts:36〜40` の「Wildcards belong to the L7 proxy」。`*` は l7 でも拒否され（`scripts:867〜877`）、l7 が受けるのは先頭ドットの形である
- `scripts:510〜517` と `scripts:862〜866` がワイルドカードを拒否する理由を別々に書く（前者は「DNS で列挙できない」、後者は「`*.` は apex を含まない記法として読まれる」）。README「ワイルドカードドメインは使えません」は後者。層ごとに成り立つ方へ揃える
- `scripts:773` の「I1」と `tests/firewall-rules.test.sh:810` の「I2」。egress-guard に定義が無い（削除済みの設計書の不変条件の番号）。番号をやめ、指していた中身（人間が diff で読む値と ipset に入る値が一致すること、netfilter が最後に受理したテーブルを保つこと）を書く
- `scripts:1237` の「Name resolution only」。l7 では名前を解決せず CIDR を足すだけである（`scripts:1632〜1633`）
- `scripts:1337〜1339` の「the Docker resolver」。許可するのは割り当てられたリゾルバ（`$RESOLVERS`）である
- `scripts:1311〜1314` の「the explicit rule below covers the DNAT'ed path」。埋め込みリゾルバへの問い合わせは nat OUTPUT の DNAT が先に掛かり、filter が見る宛先ポートは 53 ではないので、明示の規則ではなく `lo` の規則が受ける。明示の規則が効くのは埋め込みでないリゾルバのときである。netfilter の処理順からの推論で、実機では未確認。実装者は周辺のコード（規則の組み立て）でこの読みが崩れないことだけを確かめ、崩れたら保留へ回す
- `scripts:859〜861` の「the ledger says」。コードのコメントから台帳を指さない。拒否の理由を直接書く
- `tests/firewall-config.test.sh:5〜9` の「規則の適用と自己検証は実機でスクリプト自身を動かして確かめる」。`tests/firewall-rules.test.sh` がスタブでそれを検査している（同ファイル `:3〜9`）。そちらを指す
- `tests/firewall-config.test.sh:515〜517` の「console.anthropic.com は claude バイナリに 0 回」。`scripts:129〜131` は platform.claude.com の旧名として記録を訂正している。スクリプト側に合わせる
- `tests/firewall-rules.test.sh:1636` の「この行より上はすべて `"version":1`」。`:1623` の `print-l7.json` は version 2 の l7 である
- `tests/verify-l7.sh:320〜321` の「runtime-base が焼くのは `scripts/init-project-firewall.sh` だけ」。`images/runtime-base/Dockerfile:192` は `docs/agent-brief.md` も焼く。結論（`squid.conf` と `allowed-domains.txt` が dev に無い）は成り立つ
- `squid.conf:57` の「the Dockerfile flips this one line」と `:7〜8` の「(see Dockerfile)」。書き換えるのは `bin/egress-proxy-bake:92`、焼き込むのも bake で、`port-acl.conf` も焼く
- `tests/bake.test.sh:6〜7` の「出力先 2ファイル」と `:33〜34`。出力先は `allowed-domains.txt`・`port-acl.conf`・`squid.conf` の 3 つ
- `Dockerfile:15〜17` の「`--no-install-recommends` が cachemgr の cgi を外す」。起草の場の trixie（squid 6.13）で `apt-cache depends squid` を打つと squid-cgi は Suggests で、Recommends は libcap2-bin と ca-certificates だった。bookworm（squid 5.7）では未確認。実装者は理由を「推奨パッケージを入れない」へ弱めるか、版を確かめられなければ保留へ回す

### 経緯だけのコメント（落とす）

- `scripts:129〜131`（旧名）、`:361〜363`、`:431〜434`、`:616〜618`、`:670〜672`、`:1261〜1266`、`:1637〜1638`、`:2195〜2202`。`:616〜618` は `profile: default` 専用の拒否メッセージの理由として 1 行残してよい
- `tests/firewall-config.test.sh:269〜274`・`:278〜284`・`:398〜402` の後半・`:410〜413`・`:899〜901`・`:980〜982`、`tests/firewall-rules.test.sh:34〜36`・`:1344〜1346`・`:1407〜1408`・`:1695〜1696`・`:1924〜1925`、`tests/verify-l7.sh:82〜83`・`:173〜176` の経緯の部分
- `Dockerfile:25` のチケット番号だけの参照、`squid.conf:110〜113` の実測日時の注記（実測の結論は保留に従う）

### 台帳が固定していて削除する型

`scripts` の `:54〜61`・`:1074〜1080`（audit の ipset を作り直さない、§5）、`:249〜258`・`:482〜487`・`:1576〜1602`（host 名が公開アドレスなら開かない、§5）、`:463〜469`・`:1134〜1136`（DNS 応答を禁止レンジで篩う、§5）、`:1158〜1248`（GitHub の meta API、§5）、`:1640〜1649`（L7 の待機、§5）、`:1796〜1850`（l7 の自己検証、§5）、`:383〜394`・`:2192〜2202`（panic、§5）、`:329〜336`・`:764〜831`（layer の既定・version・未知キー、§4）が代表である。
テストでは「X は拒否される／X の前に来る」を直下のアサーション名と同じく言い換えたコメント（`tests/firewall-rules.test.sh:454〜460`・`:554〜557`・`:728〜730`、`tests/firewall-config.test.sh:247〜249`・`:317〜320`、`tests/bake.test.sh` の (a)〜(f) の見出し `:40`・`:61`・`:74`・`:87`・`:111`・`:138`）がこの型である。
台帳が結論だけを持ち理由を持たないものは、理由の 1 行を残す。例: `scripts:702〜718` の TOCTOU を防げない但し書き、`scripts:1975〜1981` の Squid が包含関係の片方を落とす理由、`tests/firewall-config.test.sh:123〜125`・`:1065〜1069`、`tests/firewall-rules.test.sh:101〜105`・`:1048〜1050`、`bin/egress-proxy-bake:39〜41`、`squid.conf:50〜53`、`tests/bake.test.sh` の (g)・(h) の見出し。

### 保留（触らない）

実測や外部の事情を根拠にしていて、周辺から真偽を確かめられないもの。この枚では触らず、PR 本文の保留一覧に載せる。

- `scripts:126〜185` の各ドメインの実測の記録（claude バイナリ v2.1.274 の出現数、access log の日付、codex の実測。`:143` の codex 0.154.0 と `:172` の v0.146.0 が同じファイルに並ぶ件を含む）
- `scripts:1400〜1401`（ホストが Tailscale を載せる）
- `tests/firewall-rules.test.sh:76〜79`（Debian の aggregate）・`:163〜165`（Docker Desktop の `host.docker.internal`）・`:788〜795`（restore の回数）・`:1139〜1140`（変異テスト）・`:1795〜1797`（Docker Desktop 29.6.2）
- `tests/firewall-config.test.sh:515` の「13 ドメインを claude-code devcontainer から継承」
- `tests/verify-l7.sh:190〜192`（mawk の `{3}`）
- `squid.conf:70〜79`（pinger の FATAL）、`:73〜76`（SQUID_5_7 が bookworm の squid と一致。`Dockerfile:13` の `debian:bookworm-slim` は版を固定していない）、`:110〜112`（squid 5.7 での `squid -k parse` と `%<st`）
- `Dockerfile:60〜62`（全 cap を落とすと降格で落ちる）。上の「消してはいけない参照先」なので中身は残す

### コードを直す対象（この枚では直さない）

PR 本文に 1 件 1 行で挙げ、着地後に起票するかを人間が決める。

- `tests/verify-l7.sh:370〜372`・`:535〜536`・`:639〜640` の RETURN trap の解除。同じ対処が 3 回出てくる
- `scripts:1261〜1279` の `build_allowlist` が `$LAYER` の分岐と anchor の判定を混ぜていて、コメントで分岐を説明している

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

### README の壊れたアンカー

egress-guard の README の `:251` と `:549` が `[なぜこの置き方なのか](#なぜこの置き方なのか)` へリンクしているが、README にその見出しは無い。
指していた説明（repo 内の `.devcontainer/firewall.json` がソースで `/etc/egress-guard/firewall.json` が実効設定という分離）は「セットアップ」の冒頭の段落（`:99`）にある。
2 箇所のリンク先を `#セットアップ` に直し、リンクの文言もその節を指すものにする（裁可の場で人間が指示した）。
README の編集はこの 2 箇所だけである。起草の場で README の内部リンクを全部見て、壊れているのはこの 1 種だけだった。

### strict 走査

`images/egress-proxy/bin/` は `images/runtime-base/tests/shipped-symbols.test.sh` の lenient 走査に入る（`pnpm test` が走らせる）。
書き直すコメントに次を持ち込まない: 裸の `§`、英大文字 1 字 + 数字 1〜2 桁の記号（I6 / D21 / L7 の型）、「設計書」の語、`rev.N`。
着手時点では `bin/egress-proxy-bake` にこれらは 0 件。
ほかの targets は走査の対象外だが、書き直すコメントには同じものを持ち込まない。

### やらないこと

- コードの変更。設定値・出力文字列も変えない（例外は上の `verify-l7.sh:525` の 1 行）
- egress-guard の README・`images/egress-proxy/README.md`・`docs/agent-brief.md` の編集。畳み先として指すだけで、節が足りなくても書き足さない。README の付け替えは 0083 の領分（例外は上の「README の壊れたアンカー」の 2 箇所）
- `images/egress-proxy/CHANGELOG.md` の旧パス
- 説明コメントが欠けている箇所への追記。この枚は既存コメントの剪定だけを扱う
- 上の「コードを直す対象」と、保留に挙げた仮定の実測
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
