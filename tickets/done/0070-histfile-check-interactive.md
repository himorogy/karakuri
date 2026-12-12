---
status: close
type: docs
base: main
targets:
  - images/devcontainer-base/README.md
verify: []
---

# devcontainer-base の README の検査手順4（bash 履歴の永続化）を対話シェルで確かめる形にする

## 内容

`images/devcontainer-base/README.md` の手元の検査手順の4番目は、`docker run --rm "$IMAGE" bash -c 'echo $HISTFILE'` が `/commandhistory/.bash_history` を返すことを期待している。
実際には空を返す。
`HISTFILE` は Dockerfile が `/etc/bash.bashrc` に書く `export` で設定しており、bash がこのファイルを読むのは対話シェルのときだけだからである。
`bash -c` は非対話なので、イメージが正しくても空になり、検査が常に不合格に見える。

実測（bash 5.2.37、devcontainer-base の上）:

- `bash -c 'echo $HISTFILE'` は空
- `bash -ic 'echo $HISTFILE'` は `/commandhistory/.bash_history`。tty が無くても（stdin を `/dev/null` にしても）返る
- `bash -ic` は `/etc/bash.bashrc` の他の行も実行するため、`git-identity-setup` などの出力が先に出る。期待値は最後の行で見る

この枚では、検査手順4のコマンドを対話シェル（`bash -ic`）で打つ形に直し、期待値が最後の行に出ることがコメントから分かるようにする。

### やらないこと

- 検査手順のほかの項目の見直し。6番目（`bash -c 'echo $PS1'` が空）は非対話の経路を見る意図どおりの項目である
- Dockerfile の `HISTFILE` の設定場所を変えること

## 保証

### 新たに宣言する保証

- なし（検査手順の記述を実態に合わせるだけで、イメージの振る舞いは変わらない）

### 維持する保証

- なし（Dockerfile に触れない）

### 廃止する保証

- なし
