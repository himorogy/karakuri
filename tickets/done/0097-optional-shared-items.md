---
status: close
type: feat
base: main
targets:
  - host-tools/broker-bitwarden.sh
  - host-tools/karakuri.sh
  - host-tools/README.md
  - host-tools/tests/broker-bitwarden.test.sh
  - host-tools/tests/karakuri.test.sh
  - example/README.md
  - DEVCONTAINER.md
  - docs/guarantees.md
verify:
  - pnpm lint
  - pnpm lint:sh
  - pnpm test
---

# 共有の鍵束が無いプロジェクトでも Bitwarden から注入できるようにする

## 内容

`kt-broker-env` は、dev で `env/<project>/shared/dev` → `env/_common/dev` → `env/<project>/dev`、prod で `env/<project>/shared/prod` → `env/<project>/prod` の項目を並べる。`broker-bitwarden.sh` は1つでも取得できなければ全体を止め、内容が空の項目も拒む。そのため、チームで共有する鍵が無いプロジェクトでも、ダミー値を入れた `shared` の項目を作らないと起動できない。

`shared` の項目だけを任意にし、存在しなければ飛ばして続ける。`env/_common/dev` と `env/<project>/{dev,prod}` は必須のままにする。固有の項目まで任意にすると、作り忘れや `-b` の打ち間違いが、鍵の欠けた起動として通ってしまうためである。

### 任意の項目の渡し方

- `broker-bitwarden.sh` は環境変数 `BROKER_BW_OPTIONAL_ITEM` を新たに受け取る。値は `BROKER_BW_ITEM` に並べた名前のうち、存在しなくてもよいもので、カンマ区切りで複数書ける
- 取得する項目と順序は、これまでどおり `BROKER_BW_ITEM` だけが決める。`BROKER_BW_OPTIONAL_ITEM` にだけある名前は取得しない
- 未設定なら全項目が必須で、今と同じ動作になる。`BROKER_BW_ITEM` を自分で並べているラッパーはそのまま動く
- `kt-broker-env` は、dev で `BROKER_BW_OPTIONAL_ITEM=env/<project>/shared/dev`、prod で `BROKER_BW_OPTIONAL_ITEM=env/<project>/shared/prod` を1行足して出す。`BROKER_BW_ITEM` の行は変えない。`kt-dev-up`・`kt-run`・prod 系のコマンドはどれもこの関数を通るので、全部に効く

### 「存在しない」の判定

`bw get notes` は、項目が無いときも複数該当したときも終了コード 1 で、違いは stderr の文言にしか出ない。文言には依存せず、任意の項目に限って、取得の前に `bw list items --search <項目名>` を呼ぶ。

- 終了コードが 0 で、stdout がちょうど `[]` のときだけ「存在しない」とみなす。項目名を示す1行を stderr に出し、`get` を呼ばずに次の項目へ進む
- 終了コードが非ゼロなら、項目名を示して非ゼロで終わる
- それ以外は、必須の項目と同じく `bw get notes` へ進む。取得の失敗も空の内容も、今と同じく全体を止める。stdout が空のまま 0 で終わった場合もここに入る
- `list` の stdout には該当した項目の中身が含まれる。変数で受け、stdout にも stderr にも出さない
- 必須の項目では `list` を呼ばない

根拠は次の実測である（bw 2026.7.0、macOS）。

- 無い項目に対する `bw get notes` は、stderr に `Not found.` を出して 1 で終わる
- 無い項目に対する `bw list items --search` の stdout は 2 バイトである。終了コードは測っておらず未確認で、2 バイトの中身が `[]` であることは JSON の空配列としての推定である。検収の最初の項目で確かめる
- 複数該当した `bw get notes` は、stderr に `More than one result was found.` で始まる文言を出して 1 で終わる
- ロック中に stdin を `/dev/null` にして `bw get notes` を呼ぶと、マスターパスワードを求める表示を出し、0 で終わる。終了コード 0 だけでは成功とみなせない

### 同期に失敗したとき

`bw sync` が失敗すると手元のキャッシュで続行するので、最近作られた項目が「存在しない」と見えることがある。同期に失敗していて、かつ任意の項目が存在しないと判定したときは、飛ばさずに非ゼロで終わる。エラーには項目名と、キャッシュのまま進めるなら `BROKER_BW_SYNC=0` を付けることを書く。

`BROKER_BW_SYNC=0` は利用者がキャッシュで進めると明示した指定なので、存在しなければ通常どおり飛ばす。

### すべての項目を飛ばしたとき

`BROKER_BW_ITEM` の全項目が任意で、どれも存在しなければ、出力するものが無いことを示して非ゼロで終わる。`kt-broker-env` の並びには必須の項目が必ず入るので、起きるのは broker を直接使ったときだけである。

### 文書

- `broker-bitwarden.sh` の冒頭のコメントに `BROKER_BW_OPTIONAL_ITEM` を書く
- `host-tools/README.md` の「bw 本体を用意する」で項目名に触れている箇所に、`shared` の項目は無ければ飛ばされ、ほかは必須であることを書く
- `example/README.md` の項目名の規約（prod）と dev 鍵束の用意の手順、`DEVCONTAINER.md` の B-3 の `env/<project>/shared/dev` に、共有する鍵が無ければ作らなくてよいことを書く

### 検収

ホストの実物の `bw` で次を確かめる。

1. 解錠した状態で `bw list items --search <無い項目名>` が `[]` を出し、0 で終わる
2. `shared` の項目が無いプロジェクトで、ダミー値を置かずに `kt-dev-up` が通り、飛ばした項目名が表示される
3. `shared` の項目があるプロジェクトで、共有の鍵がこれまでどおり入る

### やらないこと

- `env/_common/dev`、`env/<project>/dev`、`env/<project>/prod` を任意にすること
- 内容が空の項目を受け入れること。存在するのに空なのは書きかけや誤操作とみなし、任意の項目でも止める
- 既にあるダミー値の項目の削除。存在する項目は今までどおり読まれるので、消すかどうかと時期は利用者が決める
- 項目名の部分一致への対処。`bw get notes` は名前の一部でも一致し（`env/_common/de` で成功することを同じ版で実測）、`list --search` も部分一致とみられる。`shared` の項目が無く、その名前を含む別の項目（`env/<project>/shared/dev-old` など）があると、別の項目を読みうる。必須の項目にも既にある問題で、この変更では扱わない
- `broker-macos-keychain.sh` への同じ機能の追加。1項目しか扱わず、並びを持たない
- 検査の深さ: `BROKER_BW_OPTIONAL_ITEM` の空の要素、重複、`BROKER_BW_ITEM` に無い名前は検査しない。書き損じた名前は任意と扱われず、必須として止まる側に倒れる。`list` の出力は `[]` との一致だけを見て、JSON としては解釈しない

## 保証

### 新たに宣言する保証

載せる先はすべて `docs/guarantees.md`。1〜4 行目と 6 行目は §17、5 行目は §13 に足す。

- 任意と指定した項目が存在しないとき、その項目名を stderr に示して飛ばし、残りの項目を並び順のまま出力して 0 で終わる（テスト: "任意の項目が存在しなければ、名指しして飛ばす"）
- 任意と指定していない項目が1つでも存在しなければ、全体を非ゼロ終了させ、その項目名を名指しする。stdout には何も出さない（テスト: "存在しない項目: 非ゼロ終了し、どの項目かを名指しし、lock は呼ばれる"）
- 任意の項目を飛ばすのは、存在しないと確かめられたときだけである。存在の確認の失敗、取得の失敗、空の内容、同期に失敗した状態での不在は、任意の項目でも非ゼロ終了し、その項目名を名指しする（テスト: "任意の項目でも、不在と確かめられない失敗では止まる"）
- 指定した項目がすべて任意で、どれも存在しなければ非ゼロで終わる（テスト: "全項目を飛ばしたら失敗する"）
- 既定の broker 項目のうち任意なのは、プロジェクトの共有の項目（`env/<project>/shared/dev` と `env/<project>/shared/prod`）だけである（テスト: "only the shared item is optional"）
- 複数項目でも施錠は1回で、取得は飛ばさなかった項目の数だけ呼ばれる（テスト: "複数項目でも unlock/lock は 1 回ずつ（プロンプトは増えない）"）

### 維持する保証

- `docs/guarantees.md` §17: 単一項目・複数項目の出力の内容と順序、施錠が1回で失敗時にも呼ばれること、セッション鍵が stdout に現れないこと、空の内容を名指しして止めること
- `docs/guarantees.md` §17: 同期が失敗しても取得は続行し 0 を返すこと。任意の項目を指定しない限り変わらない。任意の項目が不在のときの例外は、上の3行目で宣言する
- `docs/guarantees.md` §13: 既定の項目の並び、`kt-run` の `-e` による並びの選択、broker の2関数を再定義すると既定の broker 固有の環境変数が渡らなくなること

### 廃止する保証

- `docs/guarantees.md` §17「存在しない項目が1つでもあれば全体を非ゼロ終了させ、その項目名を名指しする。部分的な鍵束のまま先へ進まない。」の行。任意の項目を認めるので、「1つでも」は成り立たなくなる。上の2行目に置き換える
- `docs/guarantees.md` §17「複数項目でも施錠は1回で、取得だけが項目数ぶん呼ばれる」の行。任意の項目を飛ばすと取得の回数が項目数より減る。上の6行目に置き換える
