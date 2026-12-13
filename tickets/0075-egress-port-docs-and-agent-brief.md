---
status: draft
type: docs
base: main
targets:
  - images/shared/egress-guard/README.md
  - images/shared/egress-guard/docs/agent-brief.md
  - images/egress-proxy/README.md
  - images/egress-proxy/CHANGELOG.md
  - images/runtime-base/Dockerfile
  - images/runtime-base/tests/distributed-file-modes.test.sh
  - images/runtime-base/tests/shipped-symbols.test.sh
  - images/runtime-base/tests/verify-docker.sh
  - docs/guarantees.md
bundle:
  - 0074-allow-domains-port-and-ip
  - 0075-egress-port-docs-and-agent-brief
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# allowDomains のポート指定を README に書き、エージェント向けの説明をイメージへ焼き込む

## 内容

束の全体像: L7（既定）で外へ出られるのは、443 番への CONNECT と 80 番の平文 HTTP だけだった。
`allowDomains` の値にポートと IPv4 アドレスを書けるようにして、proxy が組ごとに許可する。
0074 で設定の検証・proxy の ACL・試験を入れた。
0075 で README とエージェント向けの説明を書き、説明を runtime-base イメージへ焼き込む。
0075 は 0074 の着地の後に着手する。README と agent-brief の `"version"` を含む json のコードブロックは、`firewall-config.test.sh` の documented examples が `--check-config` に通すので、ポート付きの例は 0074 の検証が入っていないと赤になる。

0074 で決めた書き方（README に書く内容の正本）:

```
"nodejs.org"               443 への CONNECT と 80 の平文 HTTP（今と同じ）
".example.com"             同上。サブドメインを含む
"203.0.113.5"              同上。IPv4 も名前と同じ規則
"db.example.com:5432"      5432 だけ。CONNECT と平文 HTTP の両方
".example.com:8080"        サブドメインを含めて 8080 だけ
"203.0.113.5:22"           その IPv4 の 22 だけ
"db.example.com:5432-5440" 範囲。両端を含む
```

拒否されるもの: private 帯の IPv4、IPv6、CIDR、ポートの `0`・65535 超・先頭の `0`、下限が上限より大きい範囲、`layer: "l3"` と version 1 でのポート付きの値と IPv4。

### images/shared/egress-guard/README.md

1. 「既知の課題・制限」の「L7 で通るポートは 443 番と 80 番だけです」の項を書き換える。443 / 80 以外へは、`allowDomains` にポートを付けて書けば出られることを書く。上の書き方と拒否されるものを載せる。設定例の json ブロックを 1 つ置く（documented examples の検査に掛かる）
2. 次の注意を書く
   - ポートを付けた値を 1 件許可すると、そのホストを 443 で許可するのと同じ信頼を与える。proxy はトンネルの中身を検査しない。多数の利用者が 1 つの入口を共有し、入口がトンネルの中の情報（SNI など）で振り分けるサービスでは、許可した名前から入口の利用者全体へ届きうる。先頭ドットは範囲を名前でさらに広げる。特定の製品名は出さない
   - proxy は無通信のトンネルを 15 分で切る（squid の `read_timeout` の既定値）。プールに寝かせた DB 接続は切れるので、再接続する前提で使う。値は全体に効き 443 にも及ぶので変えていない
   - `mode: "audit"` は、ポートの指定の有無にかかわらず、allowlist 外の宛先を全ポート通す（今と同じ）
3. proxy の環境変数を読まないクライアント（psql などの DB クライアント）の使い方を書く。dev の中でローカルに待ち受け、proxy への CONNECT に包み直す中継を、必要なときに起こす。中継は任意であり、イメージには入っていない。中継は判定点ではない。エージェントは proxy へ自分で CONNECT を送れるので、中継の有無で外へ出られる範囲は変わらない。例として次を載せる。socat の書式は版で変わりうるので、観測した版を添える（実装者が手元で確かめる。この devcontainer に socat が無ければ未確認と書く）

   ```
   socat TCP-LISTEN:5432,bind=127.0.0.1,fork,reuseaddr \
         PROXY:egress-proxy:db.example.com:5432,proxyport=3128
   psql "host=db.example.com hostaddr=127.0.0.1 port=5432 sslmode=verify-full ..."
   ```

   libpq は `host` を TLS の SNI と証明書の照合に使い、`hostaddr` を接続先に使う。そのため、中継を挟んでも証明書の検証は元のホスト名で行われる
4. 図を 2 枚、Mermaid で載せる。置く場所は実装者が決める。全体図はこの README の構成の説明に近い位置、一往復の図は L7 の仕組みの説明に近い位置を想定している。文言は README の他の記述に合わせて直してよい

   全体図:

   ```mermaid
   flowchart LR
     subgraph devc["dev コンテナ（internal ネットワークだけに乗る）"]
       cli["curl・npm など<br/>HTTPS_PROXY を読むクライアント"]
       psql["psql"] -- "TCP" --> socat["socat（任意）<br/>127.0.0.1:5432"]
       agent["エージェントが書いたコード<br/>nc / python / node"]
     end
     subgraph proxyc["egress-proxy コンテナ（internal と outward の両方に乗る）"]
       squid["squid :3128<br/>唯一の判定点・名前解決もここ"]
     end
     subgraph net["インターネット"]
       gh["api.github.com:443"]
       deb["deb.debian.org:80"]
       pg["db.example.com:5432"]
       other["一覧にない宛先・ポート"]
     end
     fw["firewall.json"]

     cli -- "CONNECT host:443<br/>GET http://host/" --> squid
     socat -- "CONNECT db.example.com:5432" --> squid
     agent -- "CONNECT 任意:任意" --> squid
     squid -- "許可" --> gh
     squid -- "許可" --> deb
     squid -- "許可" --> pg
     squid -. "拒否" .-x other
     devc -. "直接の経路なし<br/>外部名の DNS も引けない" .-x net
     fw -- "proxy イメージのビルド時に焼き込む<br/>（egress-proxy-bake）" --> squid
     fw -. "dev 側も同じファイルを読む" .-> devc
   ```

   CONNECT の一往復:

   ```mermaid
   sequenceDiagram
     autonumber
     participant C as dev のクライアント
     participant S as egress-proxy（squid）
     participant D as 宛先 api.github.com
     C->>S: TCP 接続（egress-proxy:3128）
     C->>S: CONNECT api.github.com:443
     Note over S: http_access を上から評価<br/>名前解決もここで行う
     S->>D: 自分で解決した IP へ TCP 接続
     S-->>C: 200 Connection established
     rect rgba(0, 168, 107, 0.12)
       C->>D: TLS（SNI・暗号文）
       D->>C: TLS（暗号文）
       Note over S: 中身は読まずにバイトを中継するだけ
     end
     Note over S: 切断時に access.log へ 1 行
   ```

5. 「エージェントへの指示書」の貼り付け用の断片を直す
   - `@himorogy/egress-guard` の名前を外す。npm での公開は廃止済みである
   - 最後の行の参照先を、karakuri リポジトリのパスからコンテナ内のパス（`/usr/share/doc/egress-guard/agent-brief.md`）に替える。以前に断片へ絶対パスを書かなかったのは、断片が任意のリポジトリへ写され、リポジトリ内のパスが写し先ごとに変わるためだった。コンテナ内のパスは写し先に依らない
   - runtime-base を使わない構成ではこのパスにファイルが無いことと、その場合は agent-brief を自分で置くことを、断片の外（README の本文）に書く

### images/shared/egress-guard/docs/agent-brief.md

- 冒頭の「イメージには焼かれないため、…karakuri リポジトリ上のこのファイルを指します」を、焼き込みの事実に合わせて直す
- 焼き込んだファイルはコンテナの中で単独で読まれる。README への相対リンク（`../README.md#…`）はコンテナの中では辿れないので、リンクに頼らずに読める形にする
- 443 / 80 以外のポートの許可を頼まれたときの手順を足す。ポートを付けて `allowDomains` に書く。反映には proxy イメージの再ビルドが要る。中継は任意で、判定点ではない
- 設計書の記号（受け取った側に参照先が無い節番号など）を残さない。下の shipped-symbols の検査に入れる

### images/egress-proxy

- `README.md`: 先頭の `@himorogy/egress-guard` の表記を、今の置き場所（`images/shared/egress-guard`）に合わせて直す
- `CHANGELOG.md`: 0074 と 0075 の変更を、既存の見出しの付け方（egress-proxy のタグが基準）に合わせて追記する。npm 時代の節は直さない

### runtime-base

- `Dockerfile`: `images/shared/egress-guard/docs/agent-brief.md` を `/usr/share/doc/egress-guard/agent-brief.md` に、root 所有・644 で COPY する。既存の named build context `egress-guard` から取る
- `tests/distributed-file-modes.test.sh`: `TARGET_DIRS` に `images/shared/egress-guard/docs` を足す
- `tests/shipped-symbols.test.sh`: 検査の対象に `images/shared/egress-guard/docs/agent-brief.md` を足す
- `tests/verify-docker.sh`: 焼き込んだファイルがソースと同一の内容で、実行可能でないことを確かめる

やらないこと:

- workflow の `paths` の変更。今の `paths` は `images/shared/egress-guard/**` の `*.md` を除外しているので、agent-brief だけを直す将来の変更は runtime-base の検証ビルドを起こさない。タグのビルドでは焼き直される。workflow は CODEOWNERS の対象なので、このチケットでは触れない
- egress-proxy イメージへの agent-brief の焼き込み。読むのは dev のエージェントで、dev は runtime-base を土台にする
- ルート README の agent-brief へのリンク（リポジトリ内のパスとして今も正しい）
- 「遮断はどう見えるか」の表への L7 の 403 の追記（0073 で外した項。L3 前提の表の整理は別の変更）
- devcontainer-base のタグ打ちと、karakuri 自身の pin の更新。タグは人間が打ち、pin は次の定期の更新に相乗りさせる
- 検査の深さ: 文書の内容の検査は既存の documented examples と shipped-symbols に任せる。Mermaid の描画は GitHub での目視（検収）に任せ、構文の機械検査は足さない

## 保証

### 新たに宣言する保証

- runtime-base イメージは `/usr/share/doc/egress-guard/agent-brief.md` に、ビルド元コミットの `images/shared/egress-guard/docs/agent-brief.md` と同一の内容を、実行可能でない形で置く。runtime-base を土台にしたコンテナのエージェントは、このパスで allowlist の変更手順を読める（台帳の末尾に節を新設する。`未検証の約束 (テスト困難: イメージのビルドが要り pnpm test からは走らせられない。runtime-base-verify ワークフローの verify-docker.sh が PR とタグごとに確かめる)`）

### 維持する保証

- 配布物のうち、読み込んで使うファイルは実行可能にならない（§23）。`distributed-file-modes.test.sh` の対象に `docs` を足すので、既存の対象の判定が変わらないこと
### 廃止する保証

- なし（取り下げる約束は無い。README の「443 番と 80 番だけ」の記述は台帳に載っていない現状の説明であり、README の書き換えで済む）
