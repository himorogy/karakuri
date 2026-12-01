---
status: close
type: docs
base: main
targets:
  - host-tools/README.md
verify: []
---

# ホストで dotenvx の実体を利用側が用意することを README に書く

## 内容

`host-tools/shims/_dotenvx` は鍵の有無を確かめた後、`exec dotenvx "$@"` で実体を PATH 解決に任せる。
ホストには karakuri が持つ dotenvx の実体が無いので、利用側のプロジェクトかホストに dotenvx が無いと、鍵の受け渡しが成功した後に `exec: dotenvx: not found`（exit 127）で落ちる。
この前提は shim のコメントにだけあり、`host-tools/README.md`「ホストで実行するコマンドへ鍵を渡す（`karakuri-run` と `_dotenvx`）」の「利用側が受け入れのために行う作業」には無い。
利用者は `karakuri-run` 経由で `_dotenvx` を呼ぶ scripts を実行して初めてこれに気づく。

この枚では、上の「利用側が受け入れのために行う作業」の一覧に、dotenvx の実体を用意する項目を1行足す。

- 書くのはプロジェクトの devDependencies に `@dotenvx/dotenvx` を入れること。素の `dotenvx` という名前の npm パッケージは無く、`pnpm add -D dotenvx` は 404 で失敗する（npm 11.19.1 で `npm view dotenvx` が 404、`npm view @dotenvx/dotenvx bin` が `dotenvx` と `dx` を返すことを 2026-12-01 に観測）
- パッケージ名を間違えやすいことが今回の摩擦の一部なので、スコープ付きの名前を明記する

### やらないこと

- shim の変更（実体が見つからないときの案内文を足すなど）。今回は文書だけで閉じる
- グローバル導入（Homebrew など）の手順を書くこと。版がプロジェクトごとに揃わない経路を推奨として並べない
- CI のレシピ節の変更。runner 側の dotenvx の扱いは今回の対象外
- 他の README・`images/runtime-base` 側の記述の変更。コンテナ側は実体を焼き込んでいる

## 保証

### 新たに宣言する保証

- なし（利用者向けの手順の追記で、振る舞いの約束ではない）

### 維持する保証

- なし（文書だけの変更で、shim・スクリプトには触れない）

### 廃止する保証

- なし
