---
status: close
type: chore
base: main
targets:
  - .devcontainer/Dockerfile
  - .devcontainer/docker-compose.yaml
verify:
  - pnpm test
  - pnpm lint:sh
---

# karakuri 自身の dev の pin を devcontainer-base 4.0.1 と egress-proxy 2.0.0 へ上げる

## 内容

karakuri 自身の dev は devcontainer-base 4.0.0 と egress-proxy 1.1.0 に pin されている。
`pnpm verify:l7` は `.devcontainer/docker-compose.yaml` の egress-proxy の `FROM` からスタックを建てるので、pin が 1.1.0 のままでは、0091 で上げた egress-proxy 2.0.0（trixie、squid 6.13）のアクセスログの検収（台帳 I-a）ができない。0091 の後の検収で、`verify:l7` の大半の節が 1.1.0 で走っていたことを確かめた（2026-12-22）。

### 前提

- `devcontainer-base-v4.0.1` のタグ（打ち済み）。index の digest は `sha256:89d784c82b8d5f7bca826d36fa88b58b54acc6db0071f6778f280fc6b1a0d8d5`（2026-12-22 に利用者がホストで取得。この dev からは ghcr.io に届かない）
- `egress-proxy-v2.0.0` のタグ（打ち済み）。index の digest は `sha256:bdff8219436c2866fbc8069f291a58d1af338bd424fd2830ed9b56198f8393b0`（同上）
- devcontainer-base 4.0.0 → 4.0.1 と egress-proxy 1.1.0 → 2.0.0 の間で、`.devcontainer/` の設定（`firewall.json` の書式、compose の egress-proxy サービスの `user` / `cap_drop` / `read_only` / tmpfs / マウント、`egress-proxy-bake` の入力）に追随が要る変更は無い（起票時の調査）
- 4.0.1 が焼いた Node の版は未確認。検収で確かめる

### 変えるもの

- `.devcontainer/Dockerfile` の `FROM` を `ghcr.io/himorogy/devcontainer-base:4.0.1@sha256:89d784c82b8d5f7bca826d36fa88b58b54acc6db0071f6778f280fc6b1a0d8d5` にする
- 同ファイルの「4.0.0 を選ぶ理由」の段落を 4.0.1 の理由に書き換える。4.0.1 は起票時点で最新版なので、N-1 規律との関係も書く（4.0.0 と同じ論法）
- `.devcontainer/docker-compose.yaml` の egress-proxy の `FROM` を `ghcr.io/himorogy/egress-proxy:2.0.0@sha256:bdff8219436c2866fbc8069f291a58d1af338bd424fd2830ed9b56198f8393b0` にする
- 同ファイルの「1.1.0 を選ぶ理由」の行を 2.0.0 の理由に書き換える（trixie と squid 6.13 を、`verify:l7` で検収するため）

### 検収

ホストで rebuild（`docker compose build --pull` を含む）したあと、次を確かめる。

1. `node --version` と `pnpm --version` の値を記録し、`pnpm` が別の版の取得も停止もしないこと
2. 前置きなしの `pnpm lint:sh`・`pnpm lint`・`pnpm test` が通ること
3. `pnpm verify:l7` が通ること。ビルドの出力で egress-proxy が `2.0.0@sha256:bdff82...` から建ったことを確かめる
4. アクセスログの許可行（`TCP_TUNNEL/200`）と拒否行（`TCP_DENIED/403`）を目で読み、許可行の `%<st` / `%<a` を含めて項目の意味が 1.1.0 と変わっていないこと（台帳 I-a。0091 で未確認のまま残った項目）
5. `docker run --rm --entrypoint squid ghcr.io/himorogy/egress-proxy:2.0.0 -v` の版と、同イメージで `id proxy` の uid が 13 であること（台帳 C-3a。0091 の検収項目）
6. Claude Code・Codex・VS Code の拡張機能と、ssh で入る経路が普段どおり動くこと

### やらないこと

- pnpm / dotenvx / wrangler / crit など、焼き込みのツールや `devDependencies` の版上げ
- `.devcontainer/firewall.json` の変更
- base と egress-proxy の改修
- 検査の深さ: squid のログの各項目の値が 5.7 と完全に一致するかは検査対象にしない。見るのは `verify-l7.sh` が見ている形と、許可行と拒否行の目視まで

## 保証

### 新たに宣言する保証

- なし（karakuri 自身の開発環境の構成で、公開面に触れない）

### 維持する保証

- 台帳 E-a / J-a（pin を上げたあとの rebuild）。検収の rebuild で確かめる
- 台帳 B-c / L-a。`pnpm verify:l7` が通ることで維持する
- 台帳 I-a。検収 4 で許可行と拒否行を読む
- 台帳 C-3a。検収 5 で uid を確かめる

### 廃止する保証

- なし
