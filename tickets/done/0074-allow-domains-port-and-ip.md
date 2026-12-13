---
status: close
type: feat
base: main
targets:
  - images/shared/egress-guard/scripts/init-project-firewall.sh
  - images/shared/egress-guard/tests/firewall-config.test.sh
  - images/shared/egress-guard/tests/verify-l7.sh
  - images/egress-proxy/squid.conf
  - images/egress-proxy/Dockerfile
  - images/egress-proxy/bin/egress-proxy-bake
  - images/egress-proxy/tests/bake.test.sh
  - docs/guarantees.md
bundle:
  - 0074-allow-domains-port-and-ip
  - 0075-egress-port-docs-and-agent-brief
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# allowDomains にポートと IPv4 を書けるようにし、L7 の proxy で組ごとに許可する

## 内容

束の全体像: L7（既定）で外へ出られるのは、443 番への CONNECT と 80 番の平文 HTTP だけである。
Postgres の 5432 番のような、それ以外のポートへは出られない。
新しいキーは足さない。
`allowDomains` の値にポートと IPv4 アドレスを書けるようにして、proxy が組ごとに許可する。
0074 で設定の検証・proxy の ACL・試験を入れる。
0075 で README とエージェント向けの説明を書き、説明を runtime-base イメージへ焼き込む。
ドキュメントは最後の 1 枚にまとめる方針なので、0074 の着地から 0075 の着地までは、README の「443 番と 80 番だけ」の記述が古いまま残る。

### 書き方と意味

`allowDomains` が受理する値（version 2 のみ）:

```
"nodejs.org"              443 への CONNECT と 80 の平文 HTTP（今と同じ）
".example.com"            同上。サブドメインを含む（今と同じ）
"203.0.113.5"             同上。IPv4 も名前と同じ規則
"db.example.com:5432"     5432 だけ。CONNECT と平文 HTTP の両方
".example.com:8080"       サブドメインを含めて 8080 だけ
"203.0.113.5:22"          その IPv4 の 22 だけ
"db.example.com:5432-5440" 範囲。両端を含む
```

- ポートを書いた値は、そのポート（範囲）だけを開く。同じ名前の 443 と 80 は開かない。`host:443` は 443 だけ、`host:80` は 80 だけを開く
- ポートを書いた値は CONNECT と平文 HTTP を区別しない。同じ組への CONNECT が通る以上、平文 HTTP で新しくできることはない
- 同じ名前をポートなしとポート付きの両方で書けば、和集合になる

拒否する値（`--check-config` が非ゼロで終わる。メッセージは値を含む）:

- private 帯の IPv4。既存の `allowCidrs` と同じ禁止帯（`FORBIDDEN_CIDRS`）を使う。squid.conf の `deny to_private` がどのみち落とすので、黙って効かない設定を受理しないために検査で拒否する
- IPv6 アドレス、CIDR（`203.0.113.0/24`）
- ポートが `0`、65535 超、先頭が `0`（`05432`）、空、数字以外。範囲は下限が上限より大きいものも拒否する。下限と上限が等しい範囲は受理する
- `layer: "l3"` の設定で、ポート付きの値と IPv4。L3 にはポートを持たせる経路がなく、IPv4 には `allowCidrs` がある
- version 1 の設定で、ポート付きの値と IPv4（version 1 は今と同じ規則のまま）
- ワイルドカードは今と同じく拒否する。`*.example.com:5432` も拒否する

先頭が 0 のポートを拒否するのは、bash の算術が `05432` を 8 進数として読むためである。
実測（bash 5.2.37）: `$((05432))` は 2842、`$((08))` はエラーになる。`[ 05432 -le 65535 ]` は 10 進数として比べる。
検査とそれ以外が同じ文字列を別の番号として読む余地を、書式の側で無くす。
既存の `validate_port` の正規表現（`^[1-9][0-9]{0,4}$`）がこの形をすでに満たしている。

### init-project-firewall.sh

- 上記の受理と拒否を `read_config` に入れる。ポートの検査は既存の `validate_port`、IPv4 の検査は既存の `is_ipv4` と `is_forbidden_ipv4` を使う
- `--print-proxy-acl` の出力は変えない。出すのはポートなしの名前だけで、ポート付きの値と IPv4 は出さない
- **`--print-proxy-port-acl` を新設する。** ポート付きの値と IPv4 を、1 行 1 組で次の形で出す。並びは安定させ、重複は除く

  ```
  name db.example.com 5432
  name .example.com 8080
  name db.example.com 5432-5440
  ip 203.0.113.5 22
  ip 203.0.113.5 default
  ```

  `default` は、ポートを省略した IPv4（443 への CONNECT と 80 の平文 HTTP）を表す。
  ポート付き・IPv4 が 1 件も無ければ、何も出さずに 0 で終わる。
  `--print-proxy-acl` と同じく、設定の読み込みを先に通し、ネットワークにも netfilter にも触れない
- `--print-allowlist` は、ポート付きの値と IPv4 を書かれたとおりに表示する
- ポート付きの値と IPv4 を、anchor の候補（`anchor_domain`）に入れない。ポートなしの名前だけから選ぶ
- L3 の `build_allowlist` / `add_domain` には、ポート付きの値と IPv4 が届かない（L3 では検査で拒否されるため）

### egress-proxy

- `squid.conf` に、`http_access deny to_private6` の直後・`http_access deny !allowed` の前に、`include /etc/squid/port-acl.conf` を 1 行足す。この位置なら、private 帯への拒否と manager の拒否が先に効き、`deny !allowed` より前で組の許可が効く
- `Dockerfile` で、`/etc/squid/port-acl.conf` を空で作り、`allowed-domains.txt` と同じく `proxy:proxy` の所有にする。bake は `USER proxy` で走り、既存ファイルの中身を置き換える方式で書くため
- `egress-proxy-bake` は `--print-proxy-port-acl` の出力から `port-acl.conf` の中身を作り、既存の `allowed-domains.txt` と同じく、一時ファイルに書き切ってから置き換える。1 組ごとに次を書く

  ```
  # name db.example.com 5432
  acl pa1 dstdomain -n db.example.com
  acl pa1_port port 5432
  http_access allow pa1 pa1_port

  # ip 203.0.113.5 default
  acl pa2 dst 203.0.113.5
  http_access allow CONNECT pa2 SSL_ports
  http_access allow !CONNECT pa2 HTTP_ports
  ```

  acl の名前は実装者が決めてよい（既存の acl 名と衝突しないこと）。bake は `sh` で書かれ、`lint:sh:images` が `--shell=sh` で検査するので、bash の記法は使えない
- audit のときの書き換え（`deny !allowed` → `allow !allowed`）は変えない

squid の挙動の実測（squid 6.13、Debian trixie の squid パッケージを root なしで展開し、ローカルで起動して確かめた。2026-12-14）:

- `include` で読み込んだファイルの `acl` と `http_access` は、`include` の行の位置に書いたのと同じ順序で評価された。空の `include` ファイルも `squid -k parse` が受理した
- `acl … port 5432-5440` の範囲、`acl … dst 203.0.113.5`、`acl … dstdomain -n .example.net` は `squid -k parse` が受理した
- 上の形の `port-acl.conf` を入れて、curl で依頼を送った。ACL を通った依頼は宛先へ届かず 503 になり、拒否された依頼は 403 になった

  ```
  CONNECT db.example.org:5432     503（通った）    CONNECT db.example.org:443   403
  CONNECT db.example.org:5433     403              CONNECT other.example.org:5432 403
  GET http://db.example.org:5432/ 503（通った）
  CONNECT a.example.net:5435      503（通った）    CONNECT a.example.net:5441   403
  CONNECT 203.0.113.5:22          503（通った）    CONNECT 203.0.113.5:23       403
  CONNECT 198.51.100.7:443        503（通った）    GET http://198.51.100.7/     503（通った）
  CONNECT 198.51.100.7:80         403              GET http://198.51.100.7:443/ 403
  CONNECT 10.0.0.5:22（組に入れても）403           CONNECT api.github.com:5432  403
  ```

- egress-proxy イメージの squid は bookworm の 5.7 であり、5.7 での挙動は未確認。この devcontainer には squid も docker も無い。5.7 での確認は、検収で `pnpm verify:l7` を走らせて行う

### 試験

- `firewall-config.test.sh`: 受理と拒否の各形、`--print-proxy-port-acl` の出力、`--print-proxy-acl` にポート付き・IPv4 が混ざらないこと、`--print-allowlist` の表示、anchor にポート付き・IPv4 が選ばれないこと
- `bake.test.sh`: bake が書く `port-acl.conf` が `--print-proxy-port-acl` の出力に対応すること、組が無い設定では空になること、`squid.conf` の `include` が `deny to_private6` の後・`deny !allowed` の前にあること。この試験は squid を使わない（CI にも squid が無い）
- `verify-l7.sh` に否定対照を足す。ポート付きの値と IPv4 を含む設定で、次を確かめる。足した検査は 5.7 の実機での確認を兼ねる
  - 組の許可が通る
  - 同じ名前の 443、別の名前の同じポート、同じ名前の別のポートが、`TCP_DENIED/403` になる
  - private 帯の IPv4 が拒否される
  - ポートなしの IPv4 は 443 の CONNECT と 80 の平文 HTTP だけを通す
  - 宛先に届くかどうかは見ない。この試験で外へ出られる宛先は限られているので、ACL を通ったこと（拒否されなかったこと）を access log で判定する

やらないこと:

- README・agent-brief・CHANGELOG の更新（0075）
- 新しいキーの追加。`allowHostPorts` には触れない
- IPv6、CIDR、複数の範囲をまとめた書き方（`5432,5433`）
- L3 でポートを許可すること
- squid の `read_timeout` の変更。無通信のトンネルは既定の 15 分で切れるが、値は全体に効き 443 にも及ぶので変えない（README への記載は 0075）
- dev 側の中継（socat など）の同梱。中継は判定点ではない（エージェントは proxy へ自分で CONNECT を送れる）ので、イメージに入れず、手順を README に書くだけにする（0075）
- `.github/workflows/egress-proxy.yml` の smoke test の拡張。workflow は CODEOWNERS の対象になるので、5.7 での確認は `verify:l7` で行う
- 検査の深さ: 名前の長さの上限・ラベルの文字種は既存の `validate_domain` のままとし、ポートの値についての新しい境界は上に挙げたものだけを検査する。1 つの設定に書ける組の数の上限は設けず、大量の組での squid の性能は検査しない

## 保証

### 新たに宣言する保証

- version 2 の `allowDomains` は、ポートを付けた値（`名前:ポート`・`名前:下限-上限`）と IPv4 の単一アドレス（ポートの有無を問わない）を受理する。private 帯の IPv4・IPv6・CIDR・`0`・65535 超・先頭が `0` のポート・下限が上限より大きい範囲は拒否する。`layer` が `l3` の設定と version 1 の設定では、ポートを付けた値と IPv4 を拒否する（`docs/guarantees.md` §4 に足す。テスト: firewall-config.test.sh に足す受理・拒否の各ケース）
- `--print-proxy-port-acl` は、ポートを付けた値と IPv4 を 1 行 1 組で `<name|ip> <値> <ポート|範囲|default>` の形で出し、`--print-proxy-acl` はそれらを出さない。どちらもネットワークにも netfilter にも触れない（`docs/guarantees.md` §4 に足す。テスト: firewall-config.test.sh に足す出力のケース）
- `egress-proxy-bake` が書く組ごとの許可は、同じ設定に対する `--print-proxy-port-acl` の出力に対応し、組が無い設定では何も許可を足さない（`docs/guarantees.md` §25 に足す。テスト: bake.test.sh に足すケース）
- L7 の proxy は、ポートを付けた値についてはそのポート（範囲）だけを CONNECT と平文 HTTP の両方で通し、同じ名前の 443 と 80 は開かない。ポートを省略した IPv4 は、名前と同じく 443 への CONNECT と 80 の平文 HTTP を通す。private 帯へ向かう依頼は、組の許可があっても通さない（台帳の末尾に節を新設する。`未検証の約束 (テスト困難: 稼働中の egress-proxy が要り、pnpm test からは走らせられない。verify-l7.sh で常設化し、検収で走らせる)`）

- `allowDomains` に受理される名前は ASCII のホスト構文だけで、空文字・空白・シェルメタ文字・コマンド置換・改行・連続ドット・先頭や末尾のハイフン・単一ラベルはいずれも拒否する。IP リテラルは、version 2 の IPv4 の単一アドレス（上の行）を除いて拒否する（`docs/guarantees.md` §4。廃止する行の置き換え。テスト: firewall-config.test.sh の既存の拒否のケース）

### 維持する保証

- `--print-proxy-acl` の出力は 1 行 1 ドメインのプレーンテキストで、包含関係にある行は広いほうだけを残す（§4）。ポート付きの値と IPv4 がここへ混ざると、squid が名前として読んでしまう
- `egress-proxy-bake` が書く ACL は `--print-proxy-acl` の出力と一致し、`mode` が `audit` のときだけ allowlist 外を通す（§25）。`squid.conf` に `include` を足すことで、audit の置き換えの対象行が動かないこと
- version 2 の先頭ドットの受理と `*` の拒否、L3 での先頭ドットの拒否（§4）
- proxy は ACL をビルド時に焼き込み、実行中のコンテナに ACL を差し替える経路を持たない（B-b・B-c）。`port-acl.conf` も同じくビルド時にだけ書かれること

### 廃止する保証

- §4 の「`allowDomains` に受理されるのは ASCII のホスト構文だけで、空文字・空白・シェルメタ文字・コマンド置換・改行・連続ドット・先頭や末尾のハイフン・単一ラベル・IP リテラルはいずれも拒否する」。IPv4 の受理と矛盾するので、範囲を直した行（新たに宣言する保証の 5 行目）へ置き換える
