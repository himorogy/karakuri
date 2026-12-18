---
status: close
type: docs
base: main
targets:
  - docs/archive/egress-guard-design.md
  - docs/archive/egress-guard-spec.md
  - docs/archive/egress-guard-known-issues.md
  - docs/archive/egress-guard-measuring-egress.md
  - docs/archive/egress-guard-verification-record.md
  - docs/archive/egress-guard-web-search-fetch.md
  - images/shared/egress-guard/README.md
  - README.md
  - SECURITY.md
  - docs/secure-publish.md
bundle:
  - 0083-egress-guard-archive
  - 0084-egress-guard-comments
---

# egress-guard の archive 6 本を削除し、文書からの参照を現在形の節へ付け替える

## 内容

記述整理をアプリの単位ごとに進める束のうち、egress-guard + egress-proxy 束の 1 枚目。
家族は 0083（この枚。`docs/archive/egress-guard-*.md` 6 本の削除と、それを指す文書側の参照の付け替え）→ 0084（`images/shared/egress-guard/` と `images/egress-proxy/` のコード内コメントの整理）。
0084 がコメントを畳むときの畳み先に egress-guard の README を使うので、README の参照を先に片付ける。

### archive の扱い

6 本（design 962 行・spec 853 行・known-issues 155 行・measuring-egress 287 行・verification-record 948 行・web-search-fetch 341 行）は、L3 時代の設計・仕様・検証の記録である。
起草時の精読の結果、大半は次のどれかに当たる。

- 現在形に既にある。不変条件 I1〜I7 の中身、処理順序、拒否される値、ホストゲートウェイ、`sshdPort`、バンドルの一覧は、egress-guard の README と台帳 §4・§5 が持つ
- 偽か古い。L3 から始めて L7 へ移る過渡期の記述（design §1.4）、`anthropic` バンドルが `api.anthropic.com` だけという記述（spec §3.3、measuring-egress の実測記録）、パッケージ内のパス（`packages/egress-guard/`、`templates/proxy/`）、spec §8 のオプション一覧（`--print-proxy-acl` 系が無い）、spec §11 の受け入れ基準
- 経緯だけ。実測ログ、却下した案、版付きの実測値

**現在形に無く今も成り立つ記述のうち、移すのは、リンクを落とした README の文が自足するのに要る分だけにする**（起草の場で人間が決めた）。
それ以外（dnsmasq を採らない理由、`chattr +i` を使わない理由、nat に触れないこと、spec §10.2〜§10.5 の未着手の提案など）は移さずに捨てる。
移すものは下の「付け替え」に参照元ごとに挙げた。

known-issues の各項目は、#2・#3・#5 が README「未検証の環境」の 3 項目に既にあり、#4・#7 は解決済みである。
#6（Dev Container Feature 化の保留）は着手の予定が無いので捨てる（起草の場で人間が決めた）。

archive のパスを指す文書は、egress-guard の README 35 箇所、`SECURITY.md:40〜42`、`docs/secure-publish.md:9`・`:10`・`:41`、root `README.md:147` である（行番号は base `dd63b6d`。`tickets/done/` とコード内コメントを除く。起草時に `git grep 'egress-guard-\(design\|spec\|known-issues\|measuring-egress\|verification-record\|web-search-fetch\)'` で確認した）。
archive の他の文書（runtime-base 系）から 6 本への参照は 0 件である。

### 付け替え

移す内容は、実装者が削除の前に archive の該当節を読んで書き、現行のスクリプト・テスト・台帳と食い違わないことを確かめる。
確かめられない内容は移さず、文の側を自足する形に書き直す。

egress-guard の README（`images/shared/egress-guard/README.md`）:

- `:7` の「先に読むと速いもの」: spec §1・design §1 への誘導を、同じ README の「できること」「できないこと（設計上の非目標）」の節への誘導に替える
- `:10〜19` の文書表: archive の 6 行を落とす。残るのは README と `docs/agent-brief.md` の 2 行になるので、表を残すか 1 文にするかは実装者が決める
- `:70`（L7 でも TLS を終端しない）: リンクを落とし、design §2.23 の TLS を終端しない理由（実益が乏しい・平文の集積点になる・証明書のピン留めで壊れる）を 1 文で足す
- `:72`: 各非目標を受容した理由の誘導を、同じ README の「既知の課題・制限」へ替えるか落とす
- `:85`（強制終了時に何が保たれるか）: リンクを落とし、「適用はテーブル単位の一括の入れ替えで、途中で止まっても閉じた側に残る」趣旨の 1 文に替える
- `:89`（処理順序の詳細と根拠）: 文ごと落とす。`:80〜83` の 4 段の要約で足りる
- `:105`・`:756`（DNS トンネリングの受容）: design §3.1 へのリンクを落とす。単一ネットワークでは L3/L4 で原理的に防げないことは `:69` が既に書いている
- `:184`（ネットワーク構成の判断の根拠）: 文ごと落とす
- `:320`（スキーマの正確な定義）: spec §3.1 へのリンクを落とす。`:283〜316` の記入例が表を兼ねる
- `:419`（`pnpm verify:l7` の結果を記録する）: 「実行結果と環境は verification-record に記録します」を落とす。L7 の実機検収の記録（verification-record §6.25）は未実施のまま空で、記録の先が無い
- `:446`（バンドルの判断基準と測り方）: リンクを落とし、次の 3 つを短く足す。
  バンドル方式を選んだ理由（全プロジェクトに全部は要らない、既定では何も選ばない）。
  入れるか入れないかの判断基準（失敗しても製品が動く通信は入れない、載せた宛先は漏洩先になる、という性質による区別。measuring-egress「何を許可し何を許可しないか」）。
  測り直すきっかけ（「入れたのに通らない」、利用する製品のメジャー更新、定期の見直し。measuring-egress「バンドルを測り直すとき」）
- `:460`・`:462`・`:470`: archive へのリンクだけを落とす。本文が既に自足している
- `:486`（`sshdPort` の口）: design §4.4 へのリンクを落とし、同居するすべてのコンテナから届く口になることを文の中で言い切る
- `:504`（`fw-audit:` が出ない理由）: リンクを落とし、理由を 1 文で書く（コンテナにカーネルログを読む権限が無く、`nf_log_all_netns` が既定で無効）。`init-project-firewall.sh` の該当コメント（base で `:59` 付近）と食い違わないことを確かめる
- `:510`（収集を `audit` で行う理由）: リンクを落とし、理由を書く。`enforce` では依存の連鎖が途中で切れ、後段の宛先が記録に現れない。動いて見えても、記録に現れなかった宛先が不要だという証明にならない
- `:512`（`audit` でも遮断される 3 件）: spec §6.2 へのリンクを落とし、DNS 固定・IPv6・INPUT の理由を各 1 句で足す
- `:524`（`l3` の記録の読み方）: リンクを落とし、同じ「遮断された宛先を調べる（`l3`）」の節に要点だけを足す。`timeout` の残量で新旧を読むこと、IP から名前へは DNS の突き合わせを先に、証明書の SAN を後に当たること、CDN 上では名前を確定しきれないこと、`openssl` などで確かめに行くとその接続が記録を汚すこと。何を足して何を足さないかは `:446` に足した判断基準への内部リンクにする
- `:610`（切り分けの 3・4 の `l3` での手順）: 外部リンクを「遮断された宛先を調べる（`l3`）」の節への内部リンクに替える
- `:616`（既知の課題・制限の冒頭）: archive への誘導を落とす。制限と課題は同じ節の下に並んでいる
- `:671`（Fastly の制限の位置づけ）: spec §9.7・§10.1 への言及を落とし、構造的な解決が既定の `layer: "l7"` であることを「実現層（`layer`）」の節への内部リンクで書く
- `:748`（`audit` で窓を開ける運用）: design §3.5 へのリンクだけを落とす
- `:764`・`:766`（WebFetch と事前承認ドメイン）: 「91」に観測した版と日付（Claude Code v2.1.220、2026-08-03 の実測。web-search-fetch の冒頭）を添える。要約の緩衝材が外れる条件と、事前承認ドメインを `allowDomains` に足すときに勘定に入れること（web-search-fetch §2）を 1〜2 文で足す。`:766` の「実測の結果と再確認手順」の文は落とす
- `:770`（実機検証の範囲）: archive へのリンクを落とし、検証した環境（verification-record §1 のホスト OS・カーネル・ネットワーク構成）と、その検証がどの実現層を対象にしたものかを書く。L7 の実機検収は未実施である（verification-record §6.25）
- `:776`: 文ごと落とす。#2・#3・#5 の要点は `:772〜774` にある
- `:795`（devcontainer の中で 10 件が SKIP になる）: verification-record §3 へのリンクを落とし、期待値を書き換えて緑にしてはいけない理由を 1〜2 文で足す（観測できない項目は SKIP にする。期待値を環境で分岐させると、検査が何も確かめずに通ることを変異で確かめている）
- `:799`（開発用オプション）: spec §8 へのリンクを `docs/agent-brief.md` の該当節か、スクリプトの `--help` に替える。`--help` が各オプションを説明していることを確かめてから選ぶ

ほかの文書:

- `SECURITY.md:40〜42`（既知の制限として文書化されているもの）: 3 行を、egress-guard の README の「できないこと（設計上の非目標）」「既知の課題・制限」「未検証の環境」への参照に替える。SECURITY.md のほかの行は触らない
- `docs/secure-publish.md:9`・`:10`: 文書表の archive の 2 行を落とす
- `docs/secure-publish.md:41`: design §1 へのリンクを、egress-guard の README の「想定している敵はコンテナ内で動くエージェント自身」を述べる節への参照に替える
- root `README.md:146〜147`: 手順の指し先を、egress-guard の README の「特定の通信だけが通らない」の節に替える

アンカーは見出しの文言から作られるので、内部リンクを書いたら見出しと一致することを確かめる。

### 書き方

Markdown は 1 文 1 行で書く（kuda 同梱 `docs/writing-rules.md`「並べ方」）。
直すのは上に挙げた行だけで、周辺の段落の改行は揃えない。
足す文は「何が起きるか・何が危ないか」までを書き、機構の詳細はスクリプトと台帳に任せる。

### やらないこと

- コード内コメントの archive 参照と旧パス参照（`init-project-firewall.sh:5`・`:60`・`:517`・`:870`・`:1359`、`tests/ptr-spoof-harness.py:2`、`tests/verify-l7.sh:9`・`:520`・`:525`、`tests/firewall-rules.test.sh:36`、`images/egress-proxy/Dockerfile:6`）の付け替え（0084）
- `images/egress-proxy/CHANGELOG.md` の旧パス（`:107` の `docs/measuring-egress.md` など）。履歴なので触らない
- 上に挙げた行以外の egress-guard の README・`SECURITY.md`・`docs/secure-publish.md` の棚卸し。`SECURITY.md` と `docs/secure-publish.md` の全体は最終束で扱う
- archive にしか無く、参照元の文が要らない記述の移設（上の「archive の扱い」）。known-issues #6 の Issue 化
- L7 の実機検収（verification-record §6.25）の実施と記録
- 検査の深さ: 移す記述の真偽は、archive の該当節を現行のスクリプト・テスト・台帳・README と読み合わせるところまでとする。Claude Code の新しい版での WebFetch の再実測、`l3` の手順の実機での再実測、Linux ホストでの実測はしない

## 保証

### 新たに宣言する保証

- なし。履歴層の文書の削除と、README の参照の付け替え・説明の補足だけで、外から観測可能な振る舞いは変わらない

### 維持する保証

- なし。台帳のどの行もこの 10 ファイルを対象にしていない（台帳 L-a が焼き込みを約束する `docs/agent-brief.md` には触らない）

### 廃止する保証

- なし。約束を取り下げる変更ではない
