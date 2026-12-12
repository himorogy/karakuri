---
status: close
type: feat
base: main
targets:
  - .github/scripts/base-major-check.sh
  - .github/scripts/tests/base-major-check.test.sh
  - .github/workflows/runtime-base.yml
  - .github/workflows/devcontainer-base.yml
  - package.json
  - images/runtime-base/README.md
  - images/devcontainer-base/README.md
  - docs/guarantees.md
verify:
  - pnpm lint:sh
  - pnpm test
---

# 土台の major が変わったのにイメージの major が上がっていないリリースタグを publish 前に止める

## 内容

base イメージ（runtime-base / devcontainer-base）の README は「浮動タグ `:N` の中では土台の Node と Debian のメジャー版を変えない。変えるときはイメージのメジャー版を上げる」と約束しているが、同じ箇所で「この約束を機械では検査していない。タグを打つ人が守る」と書いている（`images/runtime-base/README.md` の「リリース」節、`images/devcontainer-base/README.md` の浮動タグ表の直後）。
Node 24→26 では人間が runtime-base v2→v3、devcontainer-base v3→v4 と手で上げた。上げ忘れると、`:2` のような浮動タグの追従者に Node の major 変更が黙って届く。
このチケットでは、リリースタグの push で走る publish ワークフローに検査を入れ、約束を破るタグではイメージを push せずに失敗させる。

### 判定の定義

- **土台**: イメージごとに次の文字列とする
  - runtime-base: `images/runtime-base/Dockerfile` の最初の `FROM node:<タグ>` の `<タグ>` 全体（現行は `26-trixie`）。Node の major と Debian の codename を1つの文字列で持つので、どちらが変わっても「土台が変わった」と判定する
  - devcontainer-base: `images/devcontainer-base/Dockerfile` の `ARG RUNTIME_BASE_VERSION=<値>` の `<値>`（現行は `3`）。devcontainer-base は Node を自分で持たず、runtime-base の浮動タグを `FROM` している。runtime-base の major が変わること自体が破壊的変更の継承なので、これを土台とする
- **前のリリース**: 同じ接頭辞（`runtime-base-v` / `devcontainer-base-v`）のタグのうち、版が今回より小さいものの最大。版の比較は MAJOR.MINOR.PATCH の数値比較とする
  - 旧系統への patch（例: `runtime-base-v3.0.0` がある状態で `runtime-base-v2.2.2` を打つ）は `runtime-base-v2.2.1` と比べる。最新タグと比べると誤って止まる
  - 今回のタグ自身はタグ一覧に含まれるので、除いて選ぶ
- **判定**:
  - 前のリリースが無い → 通す
  - 土台が前のリリースと同じ → 通す（major を上げる自由は残す）
  - 土台が違い、今回の major が前のリリースの major より大きい → 通す
  - 土台が違い、今回の major が前のリリースの major 以下 → 止める。何が変わったか（前後の土台の文字列と両タグ名）と「major を上げてタグを打ち直す」旨を stderr に出す
  - 今回・前のリリースのどちらかで土台を読み出せない（行が消えた・名前が変わった） → 止める。通過に化けさせない

### 変えるもの

- `.github/scripts/base-major-check.sh` を新設する。判定に要る次の3つをこのスクリプトに置き、ネットワークも git も使わない純粋な入出力にする（`.github/scripts/pin-lag.sh` と同じ分担。取得は呼び出し側が行う）
  - Dockerfile の本文（stdin）とイメージ名から土台の文字列を取り出す
  - 今回の版とタグ一覧から前のリリースを選ぶ
  - 前後の版と前後の土台から通す・止めるを返す（終了コードで表す）
  - サブコマンドの分け方・引数の形は実装者が決めてよい
- `.github/scripts/tests/base-major-check.test.sh` を新設し、上の「判定」の全分岐と前のリリースの選び方（旧系統への patch を含む）を検査する。書き方は `.github/scripts/tests/pin-lag.test.sh` に合わせる。ルートの `package.json` の `test` に呼び出しを足す（`lint:sh:images` のグロブには既に入っている）
- `.github/workflows/runtime-base.yml` と `.github/workflows/devcontainer-base.yml` に、タグ push のときだけ走るステップを「Resolve version from tag」の直後、ビルドより前に足す
  - 前のリリースのタグと Dockerfile を読むため、`actions/checkout` に `fetch-depth: 0` を足す（`monitor.yml` と `release.yml` が既にそうしている）
  - ステップがするのは `git tag -l` と `git show <tag>:<Dockerfile>` での取得とスクリプトの呼び出しだけにする
  - `pull_request` と `workflow_dispatch` では走らせない
- 2つの README の「この約束を機械では検査していない。タグを打つ人が守る。」を、タグの push 時に検査し、破っていればイメージを push せずに失敗する旨へ書き換える。失敗したときの直し方（major を上げたタグを打ち直す。止められたタグは消してよい）も1文で添える

### やらないこと

- 逆向きの検査（土台が同じなのに major が上がっている）はしない。major は土台以外の破壊的変更でも上がる
- 土台以外の破壊的変更（焼き込むツールの major・削除したコマンドなど）の検出はしない
- 実際に焼かれたイメージの `node --version` を前のリリースのイメージと比べる方式は採らない。Dockerfile の文字列で判定する
- PR の段階での警告はしない。タグの版は PR の時点で決まっていない
- タグが main に入っているか・タグ署名の検査はしない（タグ署名の束で扱う）
- 検査の深さ: プレリリース接尾辞（`-rc1` 等）は既存のタグ形式検査が既に弾くので扱わない。`FROM` 行が `--platform` 付き・複数行継続・`ARG` 経由の node タグになる書き方は対象外とし、現行の書き方で読めなければ「読み出せない」で止まることだけを保証する
- 旧タグの全履歴で土台が読めることは保証しない。比較するのは前のリリース1つだけである

### 並走

- open の 0070 も `images/devcontainer-base/README.md` に触れるが、こちらは浮動タグの約束の段落、0070 は検査手順4で、箇所は重ならない
- `.github/workflows/` に触れるので、PR は CODEOWNERS のコードオーナー承認が要る

## 保証

### 新たに宣言する保証

台帳の Guarantees の末尾に節を新設する（見出しは `.github/scripts/tests/base-major-check.test.sh` — `.github/scripts/base-major-check.sh`、起源 `0071-base-major-tag-check`）。

- 土台が前のリリースと異なり、今回の major が前のリリースの major 以下のとき、判定は止める（テスト: "土台が変わったのに major が上がっていない -> 止める"）
- 土台が前のリリースと同じなら、major を上げていなくても止めない
- 前のリリースは、同じ接頭辞のタグのうち今回より小さい版の最大である。旧系統への patch は、その系統の直前の版と比べる（テスト: "旧系統への patch は最新タグでなく同系統の直前と比べる"）
- 前のリリースが無いとき、判定は止めない
- **否定対照:** 今回・前のリリースのどちらかで土台を読み出せないとき、判定は通過を返さず止める（テスト: "否定対照: 土台を読み出せないとき通さない"）

台帳の Unverified Promises の末尾に節を新設する（`未検証の約束 (テスト困難: タグの push でしか走らない。次の runtime-base / devcontainer-base のリリースで、検査のステップが走ったことを Actions のログで確かめる)`、起源 `0071-base-major-tag-check`）。

- runtime-base / devcontainer-base のリリースタグの push で、土台が前のリリースから変わったのにイメージの major が上がっていなければ、イメージを GHCR へ push せずにワークフローが失敗する

### 維持する保証

- 台帳 21（pin-lag）。`.github/scripts/pin-lag.sh` とそのテストに触れないこと
- 台帳 C-2a（runtime-base ワークフローの smoke test）。ステップの追加でビルド・push・smoke test の順と条件を変えないこと

### 廃止する保証

- なし
