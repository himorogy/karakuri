# egress-proxy

`images/shared/egress-guard` の `layer: "l7"`（既定）が使う L7 proxy sidecar の、GHCR で配布する prebuilt image。

```
ghcr.io/himorogy/egress-proxy:2
```

**何のために** — squid の据え方（非 root、`-N`、ACL の置き場所、cache manager の拒否、`dstdomain -n`）はどのプロジェクトでも変える理由が無い部分で、それを prebuilt image に焼き込むことで、利用側に残るのは `firewall.json` から ACL と `mode` を焼く 1 コマンドだけになる。

## 何を焼いてあるか

- `squid`（`/etc/squid/squid.conf`。CONNECT と絶対 URI の HTTP だけを扱い、TLS は終端しない）
- `/usr/local/bin/init-project-firewall.sh` — `images/shared/egress-guard`（このリポジトリ、ビルド元コミットのソースそのもの）から named build context 経由で取得
- `/usr/share/egress-guard/templates/` 配下の `firewall.json` / `firewall.audit.json` / `firewall.example.json` — 同じく `images/shared/egress-guard` の雛形。実行可能ではない
- `/usr/local/bin/egress-proxy-bake` — 利用側が呼ぶ焼き込みコマンド
- `USER proxy`（uid 13）で起動する `ENTRYPOINT`

`firewall.json` そのものはこのイメージに含まれない。
利用側が自分の `firewall.json` を `COPY` し、`egress-proxy-bake` で焼く。

`runtime-base` を使わない利用者は、このイメージからスクリプトと雛形を取り出せる。

```dockerfile
FROM your-base-image
COPY --from=ghcr.io/himorogy/egress-proxy:2@sha256:<digest> /usr/local/bin/init-project-firewall.sh /usr/local/bin/init-project-firewall.sh
COPY --from=ghcr.io/himorogy/egress-proxy:2@sha256:<digest> /usr/share/egress-guard/templates/ /usr/share/egress-guard/templates/
```

## 使い方

利用側の compose で `dockerfile_inline` を使い、次の 3 行だけを書く。

```yaml
services:
  egress-proxy:
    build:
      dockerfile_inline: |
        FROM ghcr.io/himorogy/egress-proxy:2
        COPY firewall.json /firewall.json
        RUN egress-proxy-bake /firewall.json
```

`FROM` の直後から `USER proxy` のままで、`USER root` / `USER proxy` の 2 行を挟む必要はない（`egress-proxy-bake` の書き込み先はあらかじめ `proxy:proxy` 所有にしてある）。

`allowDomains` や `mode` を変えたときは、このイメージを再ビルドしないと反映されない。
実行中のコンテナに ACL を差し替える経路は無い。

## 保証

- 台帳 `docs/guarantees.md`（テスト: `images/egress-proxy/tests/bake.test.sh`）
- squid が非 root（uid 13）で起動することは、起源チケット `0035-egress-proxy-image` の未検証の約束として台帳にある（push 済みイメージでの smoke test が要る）
- イメージがスクリプトと雛形をソースと同一の内容・mode で含むことは、起源チケット `0046-egress-guard-from-source` の未検証の約束として台帳にある（push 済みイメージでの smoke test が要る）

## リリース

`.github/workflows/egress-proxy.yml` が `linux/amd64,linux/arm64` のマルチアーキビルドと GHCR への push を行う。
`runtime-base` / `devcontainer-base` のリリースとは独立で、順序の縛りは無い。

### タグ体系

| タグ | 内容 |
|---|---|
| `:2` | メジャー内の最新。**利用側が参照するのはこれ** |
| `:2.0` | マイナー内の最新 |
| `:2.0.0` | 特定バージョン |
| `sha-<commit>` | ビルド元コミット |
| `:edge` | `workflow_dispatch` からの任意ビルド |

`:latest` は生成しない。

浮動タグ `:N` の中では、土台の Debian のメジャー版を変えない。変えるときはイメージのメジャー版を上げる。
runtime-base / devcontainer-base と違い、この約束を機械では検査していない。タグを打つ人が守る。

### 手順

```sh
# CHANGELOG.md の項目は、images/egress-proxy/ と images/shared/egress-guard/ を変えるチケットの中で足しておく
# 見出しは次に打つタグ。変更を main にマージしたあと、タグを打つ
git tag -a egress-proxy-v1.0.0 -m "egress-proxy 1.0.0"
git push origin egress-proxy-v1.0.0
```

タグ名は `egress-proxy-v<MAJOR>.<MINOR>.<PATCH>`。
形式が違うとワークフローが検証で落ちる。
試作は `workflow_dispatch` の `:edge` を使う。
タグを打つときにまとめて書くと、項目を残さずにマージされた変更が記録から漏れる。
