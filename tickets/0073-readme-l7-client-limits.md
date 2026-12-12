---
status: open # draft → open → close
type: docs
base: main
targets:
  - images/shared/egress-guard/README.md
verify:
  - bash images/shared/egress-guard/tests/firewall-config.test.sh
---

# egress-guard の README に L7 で通らない通信の型を書き足す

## 内容

利用側で `layer: "l7"`（既定）を運用したとき、`allowDomains` に宛先を書いても通らない通信の型が README に無い。
そのため利用者は「許可したのに 403 / 接続失敗」の原因を自分で掘ることになる。
`images/shared/egress-guard/README.md` に次の3点を書き足す。

1. **L7 で通るポートは、443 番への CONNECT と 80 番の平文 HTTP だけである**（「既知の課題・制限」に1項を足す）
   - 根拠は `images/egress-proxy/squid.conf` の `SSL_ports` / `HTTP_ports` と `http_access allow` の2行である。
   - 書くこと: Postgres の 5432 番のような、それ以外のポートへの接続は `allowDomains` に書いても proxy に拒否される。`allowHostPorts` はホスト網への L3 の許可であり、外部の宛先には効かない。回避は、同じ相手に HTTP(S) で話す経路があればそれを使うこと（DB なら HTTP 経由のドライバなど。特定の製品名は出さない）。
2. **proxy の環境変数を読まないクライアントの通信は、外へ出られない**（「既知の課題・制限」に1項を足す）
   - dev は proxy 以外に外への経路を持たないので、`HTTPS_PROXY` 等を見ずに直接つなぐクライアントは止まる。ssh の場合は既に L7 sidecar の節に書いてあるので、そこへのリンクで済ませる。
   - 例として `wrangler dev` を挙げる。`wrangler dev` の Worker（workerd）の `fetch()` は proxy の環境変数を読まない。wrangler の proxy の設定が効くのは wrangler 自身の通信だけである。
     - 実測: wrangler 4.173.1 / miniflare 5.20261208.1 で、proxy の環境変数を設定しても Worker の `fetch()` が名前解決で失敗した（2026-12-13）。
     - workers-sdk の issue `#4515` は not planned で close されている。README に issue 番号は書かない。
   - 迂回策: wrangler の `unstable_startWorker` に `dev.outboundService` を渡し、Worker の外向き通信を Node 側の関数で受けて Node の `fetch`（`NODE_USE_ENV_PROXY=1` で proxy を通る）に中継する。
     - 実測: wrangler 4.173.1 で GET が通った。利用側では wrangler 4.158.0 で GET / POST とも通った。リダイレクトは未確認。
     - `unstable_` の API であり公開の型定義にも無いことを書く。観測した版を併記する。
     - コード例は載せない。版で変わる API の写しになるため。
3. **宛先はクライアントのライブラリが決める**（「特定の通信だけが通らない」の手順 3 に1〜2文を足す）
   - 設定したホストとは別のホスト（共用の API ホストなど）へ送るライブラリがあるので、`allowDomains` を絞って 403 が出たら、access log に出た宛先の名前を見る。

置く場所・見出しの文言・既存の項との並び順は実装者が決める。
既存の項の型（言い切りの見出し、太字の結論、機序、回避策）に合わせる。

やらないこと:

- 443 / 80 以外のポートを通せるようにする機能。別途検討中であり、このチケットでは現状を書くだけにする
- 特定の DB 製品やライブラリの設定手順（ドライバの選び方、エンドポイントの上書きなど）。製品の版で変わり、このリポジトリでは直せない
- `docs/agent-brief.md` の「遮断はどう見えるか」に L7 の 403 を足すこと。表が L3 前提で書かれており、L7 の見え方の整理は別の変更として扱う
- README の英語の指示書の節（「エージェントへの指示書」）への反映
- workerd 以外の、proxy の環境変数を読まないクライアントの網羅。例は1つに留める
- 書いた主張の再実測（上の実測で足りる。実装者は版の併記と食い違いが無いかだけを見る）

## 保証

### 新たに宣言する保証

- なし（README に現状の制限と迂回策を書くだけで、振る舞いは変えない。443 / 80 の制限は squid の設定が持つ現状であり、約束として台帳に載せると、別途検討中のポートの許可と衝突する）

### 維持する保証

- なし（変更は README の文章だけで、`firewall-config.test.sh` の「documented examples」が検査する json のコードブロックは足さない・触らない）

### 廃止する保証

- なし（取り下げる約束は無い）
