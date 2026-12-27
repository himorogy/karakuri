---
status: close
type: docs
base: main
targets:
  - images/devcontainer-base/PORT-FORWARDING.md
  - host-tools/README.md
  - example/README.md
verify:
  - bash images/runtime-base/tests/shipped-symbols.test.sh
---

# 文書の例を実際の使い方に合わせる

## 内容

host-tools v3.0.0 へ移行した利用者の実際の使い方と、文書の例がずれている。例をそのまま写すと、パスワードが画面に出る、更新の手順が途中で失敗する、といったことが起きる。3つの文書の例と説明を、実機で通った形に直す。変えるのは文書だけで、`host-tools/` のスクリプトは変えない。

### 1. Mac から Windows 上のコンテナへ入る関数を2つに分ける（PORT-FORWARDING.md）

「転送は `kt-port-forward` で別に張る」の節にある `win-dock` を、次の2つに差し替える。起動と入室を分ける形は、Mac 上のコンテナで使う `dev-up` / `dev-shell` と同じである。

```sh
function win-dev-up() {
  if (( $# != 1 )) || [[ -z "$1" ]]; then
    print -u2 "usage: win-dev-up <project>"
    return 2
  fi
  # コマンド付きの ssh には端末が割り当たらず、向こうの bw は入力を隠せない。
  # マスターパスワードが画面に出ないよう、手元の端末の側で表示を止める。
  # ssh -t は使わない。Windows の OpenSSH ではコマンドが実行されず、対話シェルに入る。
  local tty_state=""
  [[ -t 0 ]] && tty_state="$(stty -g)"
  {
    [[ -n "$tty_state" ]] && stty -echo echonl
    ssh <windows-host> "bash -lc 'kt-dev-up -p $1-dev -b $1'" || return 1
  } always {
    [[ -n "$tty_state" ]] && stty "$tty_state"
  }
  # ここで張る接続が、ほかの ssh が相乗りする master になる。
  kt-port-forward "devc-win-$1"
}

function win-dev-shell() {
  if (( $# != 1 )) || [[ -z "$1" ]]; then
    print -u2 "usage: win-dev-shell <project>"
    return 2
  fi
  # master があれば相乗りし、無ければ転送なしの単独の接続で入る。
  # この接続を master にすると、次の win-dev-up が master を張り直すときに切れる。
  ssh -o ControlMaster=no -o ClearAllForwardings=yes -o RequestTTY=yes \
    -o RemoteCommand="cd /workspaces/$1 && exec zsh -l" "devc-win-$1"
}
```

この2つは `win-devup` / `win-devshell` の名前で、利用者が Mac から Windows のホストに対して使い、通ることを確かめた（2026-12-28 に報告を受けた）。文書に載せる名前は、ほかの例に合わせてハイフンを入れる。

周辺の説明は次のように直す。

- `always` は zsh の構文なので、この例が zsh 用であることを書く
- `stty` で表示を止める理由と、`ssh -t` を使えない理由を書く。後者は利用者の Windows の OpenSSH で観測したもので、版は未確認であることも書く
- `ControlMaster=no` で入る理由を書く。`kt-port-forward` は毎回 master を落としてから張り直すので、入室の接続が master になっていると作業中に切れる。`ControlMaster=no` でも、既にある master には相乗りする
- `win-dev-shell` は常に `ClearAllForwardings=yes` を付けるので、転送を張れない状態でも入れる。`win-dock` のフォールバックについての説明は、これに合わせて書き直す。`ExitOnForwardFailure` を `no` に緩めない注意は残す
- `bash -lc` で包む理由、`ProxyCommand` の中で注入を代行できない理由、配布物に入れないことの説明は残す
- 「作業ディレクトリを固定する」の節を無くし、中身を `win-dev-shell` の説明へ移す。移すのは、`-w` が使えず `RemoteCommand` で移動することと、`RemoteCommand` を `~/.ssh/config` の `Host` に書く形を勧めない理由である。この見出しを名指しする参照は、ほかに無い

### 2. ホスト鍵を検証するツールは master への相乗りで通す（PORT-FORWARDING.md）

「ホスト鍵はコンテナごとに変わる」の節に足す。

- `devc-*` は `UserKnownHostsFile /dev/null` でホスト鍵を記録しない。`StrictHostKeyChecking=yes` を付けて繋ぐツール（例: herdr）は、新しい接続を張ると必ずホスト鍵の検証で失敗する
- 同じ別名の master が既にあれば、相乗りになって検証が走らないので通る。先に `kt-dev-up -H <別名>` か `kt-port-forward <別名>` で master を張る
- `ControlPath` が `%n`（打った別名）を含むので、別の別名で張った master には相乗りできない

ツールごとの設定は書かない。

### 3. ssh の Host 別名の例を `devc-<project>` にする

`DEVCONTAINER.md` の例は既に `devc-<project>` で、このチケットで直す3つの文書が `devc-<project>-dev` のままである。`HostName` は `<project>-dev` のまま変えない。

- `host-tools/README.md` と `example/README.md` の `dev-up` 関数は `-H "devc-$1"` にする。`example/README.md` の `devc-app-dev` は `devc-app` にする
- PORT-FORWARDING.md の「1. `~/.ssh/config`」は、雛形の `Host` と、接続・転送のコマンド例を直す
- 同じ節の説明文は、置き換えただけでは誤りになるので書き直す
  - 別名と `HostName` の違いは、`devc-` の有無だけではなくなる
  - `-H` に渡す値は `devc-<compose-project>` ではなく `devc-<your-project>` になる
  - `%h` の組み合わせの前提は「別名を `HostName` と揃える」ではなく、「`HostName` に compose project 名を書く」である

### 4. host-tools の更新手順（host-tools/README.md「更新」）

`DEVCONTAINER.md` が案内する clone は `--depth 1 --branch <tag>` だが、「更新」の手順はこの clone では通らない。`origin/main` が無いので `git log HEAD..origin/main` が失敗する（git 2.47.3 で実測）。

次の形に直す。

```sh
git -C ~/.config/karakuri fetch --depth 1 origin tag host-tools-v<new>
git -C ~/.config/karakuri diff HEAD host-tools-v<new> -- host-tools/
git -C ~/.config/karakuri checkout host-tools-v<new>
```

- 履歴が無い clone では `git log` で変更を読めないので、切り替える前の確認は `git diff` にする
- 履歴ごと clone している場合は、`fetch` から `--depth 1` を外すことを書く。付けたまま打つと、その clone が shallow になる（git 2.47.3 で実測）
- 更新した後は新しいターミナルを開くことを書く。`source` し直すだけでは前の版の関数が残る。v2 から v3 への更新では、残った `karakuri-broker-command` / `karakuri-broker-env` が原因で `kt-dev-up` が止まる

### やらないこと

- 短い関数の名前の変更。`dev-up` / `dev-shell` / `dev-rebuild` のまま揃える
- `host-tools/` のスクリプトの変更
- bash 用の `win-dev-up` / `win-dev-shell`
- herdr などのツールの設定手順
- Node を切り替えると devcontainer CLI が見つからなくなることの説明
- 文書の全面的な見直し。上に挙げた例と、それに直接かかる説明だけを直す

## 保証

### 新たに宣言する保証

- なし（文書の例と説明だけを直し、配布するスクリプトの振る舞いは変えない。`win-dev-up` / `win-dev-shell` は利用者の側に置く関数で、配布物に入らない）

### 維持する保証

- なし（スクリプトにもテストにも触れないので、壊れるおそれのある行が無い）

### 廃止する保証

- なし（取り下げる約束が無い）
