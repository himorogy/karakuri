---
status: close
type: chore
base: main
targets:
  - .devcontainer/Dockerfile
  - package.json
  - pnpm-lock.yaml
verify:
  - pnpm_config_pm_on_fail=download pnpm lint:sh
  - pnpm_config_pm_on_fail=download pnpm lint
  - pnpm_config_pm_on_fail=download pnpm test
---

# karakuri 自身の dev の pin を devcontainer-base 4.0.0 へ上げる

## 内容

karakuri 自身の dev は devcontainer-base 3.1.0 に pin されたままで、その後の 3.2.0（virtiofs 上の git の設定、焼き込み依存の版上げ）と 4.0.0（Node 26 化）を取り込んでいない。
4.0.0 は base を利用する別のリポジトリで rebuild し、普段どおり動くことを確認済み（利用者の申告、2026-12-13）。

### 前提

- `devcontainer-base-v4.0.0` のタグ（打ち済み）。index の digest は `sha256:790adb27200532e6bcd68711c5fdfcefa7ae1055c49a49acaee6087087d62d9d`（2026-12-13 に利用者がホストで `docker buildx imagetools inspect` を打って取得。この dev からは ghcr.io に届かない）
- 4.0.0 は `safe.directory = /workspaces/*` と `core.checkStat = minimal` を `git config --system` で焼いている（`images/devcontainer-base/Dockerfile` の該当の RUN）。0065 が karakuri の Dockerfile に一時的に置いた同じ設定は、pin が 3.2.0 以降に上がったら外す約束だった
- 4.0.0 が焼いた pnpm は 12.18.0（`images/runtime-base/Dockerfile` の `PNPM_VERSION`）。base は `pnpm_config_pm_on_fail=error` を焼いているので、`package.json` の `packageManager` が `pnpm@12.11.2` のままだと、rebuild 後の dev で pnpm が版の不一致で止まる
- egress-guard（`images/shared/egress-guard`）は `devcontainer-base-v3.1.0` と `devcontainer-base-v4.0.0` の間で変わっていない。`.devcontainer/firewall.json` はそのまま使える

### 変えるもの

- `.devcontainer/Dockerfile` の `FROM` を `ghcr.io/himorogy/devcontainer-base:4.0.0@sha256:790adb27200532e6bcd68711c5fdfcefa7ae1055c49a49acaee6087087d62d9d` にする
- pin のコメントのうち、3.1.0 を選んだ理由の段落を 4.0.0 の理由に書き換える。4.0.0 は起票時点で最新版なので、N-1 規律との関係も書く（0065 と同じ論法: 規律の趣旨は「直す環境が最新リリース自身に依存しない」ことで、別のリポジトリで実運用に耐えた版へ上げるなら満たせる。次の版が出れば 4.0.0 は 1 つ前の版になる）
- 「virtiofs 上の git の設定（暫定）」の節（コメントと RUN）を削る。設定元は base の `/etc/gitconfig` に移る
- `package.json` の `packageManager` を `pnpm@12.18.0` にし、`pnpm-lock.yaml` を pnpm 自身に更新させる
  - この dev（3.1.0、pnpm 12.11.2）では、`packageManager` を上げた直後から素の `pnpm` が `ERR_PNPM_BAD_PM_VERSION` で止まる。`pnpm_config_pm_on_fail=download` を前置すると 12.18.0 を取得して動く（2026-12-13 に実測。pnpm 12.11.2 → 12.18.0）
  - lockfile は `pnpm_config_pm_on_fail=download pnpm install` で更新する。`--lockfile-only` で試すと、`12.11.2` の行がすべて `12.18.0` に置き換わり、supply-chain policies の検査も通った（2026-12-13 に実測）
  - verify の各行に同じ前置きを付けているのはこのためで、rebuild 後の dev（pnpm 12.18.0）では前置きは何もしない

### 検収

ホストで rebuild したあと、次を確かめる。

1. `node --version` が v26 系、`pnpm --version` が 12.18.0 を返し、別の版の取得も停止も起きないこと
2. `git config --show-origin --get-all safe.directory` と `git config --show-origin --get core.checkStat` が `file:/etc/gitconfig` を示し、`safe.directory` の行が重複していないこと
3. 前置きなしの `pnpm lint:sh`・`pnpm lint`・`pnpm test` が通ること
4. `pnpm verify:l7` が通ること
5. Claude Code・Codex・VS Code の拡張機能と、ssh で入る経路（sshd、ポートフォワード）が普段どおり動くこと

### やらないこと

- egress-proxy の pin の変更
- CI（`.github/workflows/`）の `node-version` の変更。CI の node は dev の node と独立に決まっている
- `devDependencies` の版上げ
- base への改修

## 保証

### 新たに宣言する保証

- なし（karakuri 自身の開発環境の構成で、公開面に触れない）

### 維持する保証

- 台帳 E-a（pin を上げたあとの rebuild）。検収の rebuild で確かめる
- 台帳 J-a。設定元が karakuri の Dockerfile から base に移っても成立することを、検収 2 で確かめる
- B-c の各行は、`pnpm verify:l7` が通ることで維持する

### 廃止する保証

- なし
