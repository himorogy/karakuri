---
status: close
type: refactor
base: main
targets:
  - images/shared/egress-guard/scripts/init-project-firewall.sh
  - images/shared/egress-guard/tests/verify-l7.sh
verify:
  - pnpm test
  - pnpm lint:sh
---

# egress-guard の anchor の生存確認を build_allowlist から分け、verify-l7.sh の自己解除する RETURN trap を 1 箇所にまとめる

## 内容

0084（egress-guard と egress-proxy のコメント整理）はコードを変えない約束だったので、PR #132 の本文に「コードを直す対象」として 2 件を残した。
この枚はその 2 件を直す。
2 件は互いに独立しており、どちらもコメントがコードの形を言い訳している箇所である。

行番号は起票時の `origin/main`（db9f84b）のもの。PR #132 の本文の行番号は 0084 の整理前のものなので、ここでは使わない。

### 1. `build_allowlist` が実現層の分岐と anchor の判定を抱えている

#### 現状

`images/shared/egress-guard/scripts/init-project-firewall.sh:999〜1041` の `build_allowlist` は、allowlist を組み立てる（`PROFILE_DOMAINS`・`CFG_DOMAINS` を `add_domain` に通し、`CFG_CIDRS` を足す）のに加えて、anchor の生存確認を行っている。

- `:1000〜1015` で、ドメインを足すたびに anchor が解決できたかを `resolved_anchor` に記録する
- `:1021〜1033` で `$LAYER` を分岐する。l3 では anchor があって解決できなければ `die`、anchor が無ければ警告。l7 では `add_domain` が何も解決しない（`:903〜905` の早期 return）ので `resolved_anchor` は常に 0 であり、anchor が無いときの警告だけを出す
- l7 の生存確認の本体は別関数の `verify_anchor_reachable`（`:1338〜`）で、`main` が `apply_rules` の後に `$LAYER` を見て呼ぶ（`:1860〜1862`）
- `:1017〜1020` のコメントが、検査を両リストの後に置く理由と、l7 では何も解決されず `verify_anchor_reachable` が代わりを務めることを説明している。`:997` の関数見出しのコメントも l7 の事情に触れている

l7 で意味を持たない記録と分岐が allowlist の組み立ての中にあり、その事情をコメントで補っている。

#### 直すこと

- `build_allowlist` は allowlist の組み立てだけを行い、`$LAYER` の分岐と anchor の生存の判定を持たない形にする
- anchor の生存確認は実現層ごとの置き場所に分ける。l3 は「組み立ての中で anchor が解決できたか」を、l7 は今の `verify_anchor_reachable` を使う。分け方（l3 の判定を別関数にして `main` から呼ぶ、`build_allowlist` が解決の結果だけを返す、など）と、解決できたかの受け渡し方は実装者が決める
- 次の振る舞いを変えない
  - l3 で anchor があり解決できなければ、`apply_rules` より前に `the anchor domain did not resolve (<anchor>); the container has no working network` で非ゼロ終了する
  - anchor が無ければ、実現層を問わず `no domain to anchor on, so DNS liveness could not be checked` を 1 回出して先へ進む
  - l7 の `verify_anchor_reachable` の中身と、それを呼ぶ時機（`apply_rules` の後）
  - `add_domain` の l7 の早期 return と、先頭ドットの記法の `info` の出力
- 動かした判定に付いていたコメント（`:997` の後半、`:1017〜1020`、`:1026〜1028`）は、新しい形に合わせて要る分だけを置き直す。分岐を説明するためだけの文は落とす。`verify_anchor_reachable` の見出しのコメント（`:1329〜1333`）が `build_allowlist` を名指ししているので、移した先に合わせて直す

### 2. `verify-l7.sh` の自己解除する RETURN trap が 3 回書かれている

#### 現状

`images/shared/egress-guard/tests/verify-l7.sh` の 3 つの関数が、後始末を同じ形の trap で登録している。

- `check_acl_needs_rebuild`（`:360〜363`）: `trap 'rm -rf "$tmp_ctx"; trap - RETURN' RETURN`。直前の 3 行のコメントが、RETURN trap が関数を抜けても解除されず後続の return で再発火することと、自分で解除する理由を説明している
- `check_ptr_spoof`（`:526〜528`）: `trap 'rm -f "$overlay"; trap - RETURN' RETURN`。コメントは `check_acl_needs_rebuild` を参照するだけ
- `check_port_pairs`（`:630〜632`）: コンテナ・イメージ・一時ディレクトリを消す同じ形の trap。コメントは同じく参照だけ

同じ対処とその説明が 3 回出てきている。

#### 直すこと

- 「関数の後始末を、その関数のどの return でも一度だけ走らせ、後に trap を残さない」仕組みを 1 箇所にまとめ、3 つの関数はそれを使う。RETURN trap の落とし穴の説明は、その 1 箇所にだけ置く（3 箇所の参照のコメントは要らなくなる）
- 書き方は実装者が決める。下の「外部の道具の挙動について」の 2 点目のとおり、trap を登録するだけの補助関数は素直には働かない。後始末を明示的な関数呼び出しにする、`EXIT` trap と同じ場所で一括して消す、なども候補であり、どれでもよい
- 次を変えない
  - 各検査が作る一時ファイル・一時ディレクトリ・コンテナ・イメージが、その検査の終わり（どの return の経路でも）に消えること。後の検査まで残る形にはしない
  - `PASS` / `FAIL` / `SKIP` の数え方と、各検査の出力の文言。関数の本体をサブシェルにすると数が親に戻らないので使えない
  - 先頭の `ISOLATION_OVERLAY` の `EXIT` trap（`:23`）
- 本体の検査の手順と判定は変えない

#### 外部の道具の挙動について

起草の環境の GNU bash 5.2.37 で実測した。

- 関数の中で `trap '...' RETURN` を置き、解除しないまま return すると、trap は残り、呼び出し元（`main`）の return でもう一度発火する。`:360〜362` のコメントの主張は真である
- trap を登録するだけの補助関数（`reg() { trap "..." RETURN; }`）を関数の中から呼ぶと、trap は補助関数自身の return で即座に発火する（`set -o functrace` は無し）
- `verify-l7.sh` は Docker と外向きの到達性が要り、`pnpm test` に含まれない。起草の環境には docker が無い。実装の環境にも無ければ、確かめられるのは `pnpm lint:sh`（shellcheck）までであり、実際に走らせるのは検収で人間が `pnpm verify:l7` を打つときである

### やらないこと

- `init-project-firewall.sh` の、anchor の判定以外の `$LAYER` の分岐（`:646〜`・`:849`・`:903`・`:1106`・`:1474〜`・`:1612〜` など）は動かさない
- `anchor_domain` の選び方、`verify_anchor_reachable` の待ち方・判定・メッセージは変えない
- `firewall-rules.test.sh` に検査を足さない。anchor の振る舞いは台帳 §5 の既存の検査（下の「維持する保証」）が固定しており、それがそのまま通ることを確かめれば足りる。l3 の die が出る順序（`allowed <cidr>` の `info` より前か後か）は検査の対象にしない
- `verify-l7.sh` の、RETURN trap を使っていない一時ファイル（`:429`・`:435` など）の後始末の仕方は変えない
- PR #132 本文の「迷って残したブロック」「保留」に挙げたコメントには触れない

## 保証

### 新たに宣言する保証

- なし（関数の分け方と後始末の書き方を変えるだけで、外から観測できる振る舞いは変わらない）

### 維持する保証

- 台帳 §5（`images/shared/egress-guard/tests/firewall-rules.test.sh`）の anchor の各行: anchor が無い設定は 0 で終わり検査を飛ばした旨を述べること、L3 で anchor が解決できなければ非ゼロ終了し panic テーブルへ落ちること（"a dead network falls back to the panic table"）、L7 で先頭ドットの記法を解決せず anchor にも選ばないこと、L7 で proxy 経由の生存確認の成否と待ち方。`build_allowlist` の組み立て直しで変わらない
- 台帳 B-c・I-a・L-a（`verify-l7.sh` で常設化した未検証の約束）: 検査の手順と判定は変えず、後始末の書き方だけを変える。検収で `pnpm verify:l7` を走らせて確かめる

### 廃止する保証

- なし
