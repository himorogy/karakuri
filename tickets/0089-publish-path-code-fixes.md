---
status: draft
type: fix
base: main
merge: human
targets:
  - .github/workflows/monitor.yml
  - .github/CODEOWNERS
bundle:
  - 0088-secure-publish-dismantle
  - 0089-publish-path-code-fixes
  - 0090-github-comments
verify: []
---

# monitor から使われない旧タグの例外を外し、公開経路の検査スクリプトをコードオーナーの対象に入れる

## 内容

記述整理をアプリの単位ごとに進める束のうち、最後の束（.github とルート）の 2 枚目。
家族は 0088（`docs/secure-publish.md` の解体と削除、それを指す参照の付け替え、ルートの `README.md` と `SECURITY.md` の棚卸し）→ 0089（この枚。公開経路のコードの修正 2 件）→ 0090（`.github/` のコード内コメント全体の整理）。
起草のための調査で、コメントではなくコードを直すべきものとして見つかった 2 件を扱う。
0090 がコメントを剪定する前にコードを直し、剪定が消えるコードのコメントを相手にしないようにする。

行番号は base `9f03be9`。0088 が同じファイルの別の行を書き換えるので、着手時は行の中身で探す。

### `monitor.yml` の `LEGACY_TAGGED`

`LEGACY_TAGGED`（`:45`）は、単一パッケージの時代に `v<ver>` 形式で打った `@himorogy/enclave-env` のタグを、タグありとして扱うための例外である。
照合のループは `packages/*/package.json` のうち `private` でないものだけを回る（`:245〜247`）。
`packages/` に追跡されているのは `env-guard` だけで、`enclave-env` は廃止済みなので、例外に当たる版がループに現れることは無い。

- `:39〜45` のコメントと `LEGACY_TAGGED` の定義、`:278〜285` の `case` を削る
- `MANUAL_FIRST`（`:47〜50`）とその `case`（`:274〜276`）は `@himorogy/env-guard@0.1.0` に効いているので残す。`:49` の「LEGACY_TAGGED と違い」の文は比べる相手が無くなるので落とす

### `CODEOWNERS` の `/.github/scripts/`

`CODEOWNERS` の冒頭は「公開経路に触れる変更は、必ずここに挙げた誰かの承認を要する」と書くが、`.github/scripts/` を挙げていない。
`.github/scripts/check-published-modes.sh` は `release.yml` の build ジョブが tarball の file mode を確かめるのに呼んでおり（`release.yml:178` 付近）、publish ジョブはこのジョブに `needs:` で従属する。
スクリプトを書き換えれば、承認を経ずに公開前の検査を外せる。

- `/.github/scripts/` の行を、既存の行と同じ 2 名で足す。テスト（`.github/scripts/tests/`）も同じ行に含まれてよい

### やらないこと

- `pin-lag.sh` の `cmd_severity` が第 1 引数（lag）を受け取って使わないこと。起草の調査で候補に挙がったが、台帳 §21 の「遅れの大きさや種別だけでは深刻度が `alert` にならない」を、lag を渡しても無視する実装で示しており、テスト（"major 5 の遅れ + advisory 該当なし -> それでも info（STATUS を上げない）"）がその引数を渡している。欠陥ではないので直さない
- `env-guard.yml` の `ENV_GUARD_SCAN_SHA256` が、リポジトリ内の `packages/env-guard/bin/env-guard-scan` の sha と一致しないこと。起草の場で、公開済みの `@himorogy/env-guard@0.1.0` のスキャナの sha が pin と一致し、リポジトリ内との差がコメント行だけであることを確かめた（npm 11 系の `npm pack`、2026-12-22）。未リリースのコメントの変更であって欠陥ではない
- `monitor.yml` と `CODEOWNERS` のほかのコメントの剪定（0090）と、secure-publish への参照の付け替え（0088）
- GitHub 側の「Require review from Code Owners」の設定の確認。CODEOWNERS の行が効くかはその設定に依るが、リポジトリから確かめられない
- 検査の深さ: `monitor.yml` は手で走らせない。削る `case` に当たる版が今のループに現れないことは、`packages/` の追跡ファイルと照合のループの読み合わせで確かめるところまでとする

## 保証

### 新たに宣言する保証

- なし。`monitor.yml` の照合結果は変わらず（削る例外に当たる版が無い）、`CODEOWNERS` はリポジトリの運用の設定で外から観測できる振る舞いではない

### 維持する保証

- `docs/guarantees.md` §21（`pin-lag.sh`）。`monitor.yml` の `pin-lag` を呼ぶ部分には触らない

### 廃止する保証

- なし。台帳に `monitor.yml` のタグ照合と `CODEOWNERS` の行は無い
