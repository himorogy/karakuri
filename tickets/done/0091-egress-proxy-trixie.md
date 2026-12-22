---
status: close
type: feat
base: main
merge: human
targets:
  - images/egress-proxy/Dockerfile
  - images/egress-proxy/squid.conf
  - images/egress-proxy/README.md
  - images/egress-proxy/CHANGELOG.md
  - images/shared/egress-guard/README.md
  - images/devcontainer-base/examples/docker-compose.yaml
  - .github/workflows/egress-proxy.yml
verify:
  - pnpm test
  - pnpm lint:sh
---

# egress-proxy の土台を debian:trixie-slim へ上げ、メジャー版を 2 にする

## 内容

egress-proxy イメージの土台は `debian:bookworm-slim`（Debian 12）で、bookworm は通常のセキュリティサポートを終えて LTS 期間に入っている。runtime-base / devcontainer-base は既に trixie（Debian 13）である。土台を `debian:trixie-slim` へ上げ、次のリリースを `egress-proxy-v2.0.0` とする。

メジャー版を上げるのは、土台の Debian のメジャー版が変わり、同梱の squid もメジャー版が変わる（bookworm は 5.7。trixie の版は未確認で、6.x の見込み）ため。アクセスログの項目（台帳 I-a）など利用側が読む面に触れうるので、浮動タグ `:1` のまま黙って入れ替えず、利用側に `:2` への書き換えを求める。runtime-base / devcontainer-base の同じ判断（各 README の「浮動タグ `:N` の中では、土台の Node と Debian のメジャー版を変えない」）に揃える。

変えるもの:

- `images/egress-proxy/Dockerfile` の `FROM` を `debian:trixie-slim` にする。squid の版は固定しない（今までどおり）
- `images/egress-proxy/squid.conf`
  - bookworm と squid 5.7 を名指ししているコメント（pinger の既定値の根拠、`logformat karakuri` の確認記録）を、trixie の squid の版で確かめ直して書き換える。確かめられない項目は、確かめていないと書く
  - trixie の squid で `squid -k parse` が通らない、または意味が変わるディレクティブがあれば直す。候補: `logformat karakuri` の `%<st` / `%<a`、`pinger_enable`、`acl ... dstdomain -n`、`memory_pools`、`cache_log stdio:`、`include`。`egress-proxy-bake` が置換する `http_access deny !allowed` 行は残す
- `.github/workflows/egress-proxy.yml` の `pull: true` のコメントから `debian:bookworm-slim` の名指しを外す（土台の名前を書かない形にする）。動作は変えない
- `images/egress-proxy/README.md` と `images/shared/egress-guard/README.md` の `egress-proxy:1` を `egress-proxy:2` にし、タグ体系の表の例を 2 系にする
- `images/devcontainer-base/examples/docker-compose.yaml` の `FROM ghcr.io/himorogy/egress-proxy:1` を `:2` にする
- `images/egress-proxy/CHANGELOG.md` に見出し `egress-proxy-v2.0.0` を足し、土台と squid の版が変わったこと、利用側は `:1` から `:2` へ書き換えること、`COPY --from` で取り込んでいる利用者は sidecar とコンテナの両方を同じ digest で建て直すことを書く
- `images/egress-proxy/README.md` に、runtime-base / devcontainer-base の README と同じ扱いで「浮動タグ `:N` の中では土台の Debian のメジャー版を変えない。変えるときはイメージのメジャー版を上げる」を書く。egress-proxy ではこれを機械で検査していないことも書く（PR レビューで受領）
- 候補層 `docs/guarantee-candidates/0056-runtime-base-trixie-v2.md` を削除する。同じ約束は runtime-base の README にあり、0071 の検査が担っている（PR レビューで受領）

順序の注意: README の `:2` はマージの時点ではまだ存在しない。タグ `egress-proxy-v2.0.0` の push はマージ後に人間が行う。このチケットでタグは打たない。

やらないこと:

- `.devcontainer/docker-compose.yaml` の `egress-proxy:1.1.0@sha256:...` の pin の更新。digest がリリース後にしか決まらないため、リリース後に別途行う
- `.github/scripts/base-major-check.sh` を egress-proxy に広げること（約束は README に書くだけで、機械の検査は足さない）
- squid 6 の新しい機能や既定値に合わせて、設定やログ形式を作り替えること。直すのは parse が通らない・意味が変わるものだけ
- egress-proxy の SBOM の生成と送信（後続で起票する）
- monitor.yml で egress-proxy の土台や squid を見ること
- 検査の深さ: squid のログの各項目の値が 5.7 と完全に一致するかは検査対象にしない。見るのは verify-l7.sh が見ている形（許可と拒否の行が出て、既存の正規表現に当たること）まで

検収（人間がホストで行う。devcontainer の中には docker が無い）:

- `pnpm verify:l7` を走らせ、FAIL が無いことと、SKIP の増減を確かめる
- アクセスログの許可行と拒否行を目で読み、項目の意味が変わっていないことを確かめる（台帳 I-a の見出しが求める手順）
- `docker run --rm --entrypoint squid <image> -v` で squid の版を記録し、PR に残す

## 保証

### 新たに宣言する保証

- なし（浮動タグと土台の Debian のメジャー版の約束は、runtime-base / devcontainer-base と揃えて `images/egress-proxy/README.md` に書き、台帳への昇格は求めない）

### 維持する保証

- 台帳 I-a: アクセスログの項目。squid の版上げで意味が変わりうるため、検収で許可と拒否の両方の行を読む
- 台帳 C-3a: squid が非 root（uid 13 の `proxy`）で起動する。trixie でも `proxy` の uid が 13 であることを検収で確かめる
- 台帳 L-a: ポート付きの許可と private 帯の拒否。verify-l7.sh で検収する
- 台帳 H-a / C-3: egress-proxy イメージの包含物（`egress-proxy-bake`、`squid.conf`、`init-project-firewall.sh`、雛形）。パスは変えない
- 台帳 §25: bake の ACL 検証（`images/egress-proxy/tests/bake.test.sh`）

### 廃止する保証

- なし（土台の入れ替えで、既存の約束を取り下げる変更ではない）
