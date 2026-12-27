# source して使う関数ファイル。実行するファイルではない。
# 利用側の .zshrc / .bashrc に 1 行書く:
#
#   . ~/.config/karakuri/host-tools/karakuri.sh
#
# 置き場所の理由は host-tools/README.md「これは何か」。
# 関数の一覧と環境変数の説明・現在値は kt-help が出す。
#
# 関数ファイルにしてあるのは、broker の項目名・compose project 名・対話 prod の
# 二段構え・port forwarding の ControlPath の規約を決めた側が呼び出しも配れば、
# 利用者の .zshrc へ規約を写さずに済み、規約が変わったときの追随先が一箇所で
# 済むため。環境そのもの（bw の在処・org 名・compose ファイルの配置先）は
# karakuri からは決められないので、環境変数として利用側に残す。
#
# 公開する関数に `kt-`（karakuri tools の略）の接頭辞を付けるのは、source される
# 側が `pf` や `prod-run` のような一般的な名前を取ると利用者の既存の関数を黙って
# 覆ってしまうため。さらに短くしたければ利用者が alias で付ける（例は
# host-tools/README.md「alias と設定の例」）。
#
# --- 実装上の規律 ---------------------------------------------------------------
#
# トップレベルに `set -euo pipefail` を書かない。source される側がシェル
# オプションを触ると、利用者の対話シェルがそのまま巻き添えになる（例えば
# `set -e` が残ると、対話で打ったコマンドが 1 つ失敗しただけでシェルごと
# 終了する）。同じ理由で関数の内部でも `set -e` は使わず、戻り値を毎回
# 明示的に検査する。関数からの脱出は `exit` ではなく `return` で行う
# （`exit` は利用者のシェルを閉じてしまう）。
#
# bash と zsh の両方で動かす。配列は `arr+=(...)` と `"${arr[@]}"` だけを
# 使い、添字を直接書かない（zsh の配列は既定で 1 始まりで、bash と食い違う）。
# 文字列を語に割る必要がある箇所は、パラメータ展開の分割挙動が両者で違う
# （zsh は既定で分割しない）ため、`eval` による配列代入で揃える。
#
# --- broker の差し替え候補（未実装のメモ） --------------------------------------
# プロンプト回数を減らす案が2つある。どちらも未実装で、差し替え点は既存の
# kt-broker-command のままである。
#
#   - macOS Keychain を Bitwarden の前段キャッシュにする
#   - 秘密を自プロセスのメモリだけで保持する常駐 agent

# --- このファイル自身の場所を覚える -------------------------------------------
# prod-run.sh / dev-inject.sh / broker は既定でこのファイルの隣（配布物として
# 一式で来る）にあるとし、無ければ PATH を引く。「PATH へ追加する」
# 「~/.local/bin へ symlink する」のどちらの置き方でも動くようにするため。
#
# 自分自身のパスの取り方がシェルで違う。bash は BASH_SOURCE、zsh は source
# されたファイルのパスが $0 に入る。
if [ -z "${KARAKURI_TOOL_DIR:-}" ]; then
	if [ -n "${BASH_SOURCE:-}" ]; then
		_karakuri_self="${BASH_SOURCE[0]}"
	else
		_karakuri_self="$0"
	fi
	KARAKURI_TOOL_DIR="$(cd "$(dirname "$_karakuri_self")" 2>/dev/null && pwd)"
	unset _karakuri_self
fi

# --- shims ディレクトリを PATH へ追加 -------------------------------------------
# 末尾へ足す。_dotenvx は衝突しない名前なので前置きに利得が無く、利用者の
# コマンドを覆うリスクだけが増える。
if [ -n "${KARAKURI_TOOL_DIR:-}" ]; then
	_karakuri_shims_dir="${KARAKURI_TOOL_DIR}/shims"
	case ":${PATH}:" in
	*":${_karakuri_shims_dir}:"*) ;;
	*) PATH="${PATH}:${_karakuri_shims_dir}" ;;
	esac
	unset _karakuri_shims_dir
fi

# --- 内部ヘルパー ---------------------------------------------------------------
# 接頭辞 `_karakuri_` の関数と変数は内部用。利用者が呼ぶことは想定していない
# （公開する関数と見分けられるよう、区切りも `-` ではなく `_` にしてある）。

# _karakuri_tool <name> — 実行するスクリプトの在処を stdout に出す。
#
# 実行ビットが落ちた状態で届く経路は実在する（git が mode 100644 で記録していた、
# zip やコピーの途中で剥がれた、など）。置き場所の誤りとは対処が別なので、
# 探索で当たったファイルを名指しして chmod を示す。
# PATH 側でも実行可能かをこちらで確かめるのは、シェルによっては `command -v` が
# 実行ビットの無いファイルも拾うため。
_karakuri_tool() {
	local candidate="" found=""

	if [ -n "${KARAKURI_TOOL_DIR:-}" ]; then
		candidate="${KARAKURI_TOOL_DIR}/$1"
		if [ -x "$candidate" ]; then
			printf '%s\n' "$candidate"
			return 0
		fi
		if [ -f "$candidate" ]; then
			found="$candidate"
		fi
	fi

	# 関数やビルトインだと command -v はパスでない文字列を返すので、
	# `-f` を見てから候補にする。
	candidate="$(command -v "$1" 2>/dev/null)"
	if [ -n "$candidate" ]; then
		if [ -x "$candidate" ]; then
			printf '%s\n' "$candidate"
			return 0
		fi
		if [ -z "$found" ] && [ -f "$candidate" ]; then
			found="$candidate"
		fi
	fi

	if [ -n "$found" ]; then
		echo "karakuri: found '$1' at '$found', but it is not executable. Restore the mode with: chmod +x '$found'" >&2
	else
		echo "karakuri: cannot find '$1'. Put it next to karakuri.sh, or on PATH, or point KARAKURI_TOOL_DIR at the directory that holds it" >&2
	fi
	return 1
}

# _karakuri_parse_repo <spec> — 結果を _karakuri_org と _karakuri_repo に置く。
#
# 引数 1 個で受けるのは、`<org> <repo> <sha>` と `<repo> <sha>` を個数で見分ける
# 形にすると、引数の抜けがエラーではなく別の解釈になり、別のリポジトリを prod で
# 流すため。スラッシュの有無なら曖昧性がない。
_karakuri_parse_repo() {
	_karakuri_org=""
	_karakuri_repo=""
	case "$1" in
	*/*/*)
		echo "karakuri: '$1' contains more than one '/'. Pass <org>/<repo> (or just <repo> when KARAKURI_ORG is set)" >&2
		return 1
		;;
	*/*)
		_karakuri_org="${1%%/*}"
		_karakuri_repo="${1#*/}"
		;;
	*)
		if [ -z "${KARAKURI_ORG:-}" ]; then
			echo "karakuri: '$1' has no '/' and KARAKURI_ORG is not set, so the org cannot be filled in. Pass <org>/<repo>, or set KARAKURI_ORG to the org you use most" >&2
			return 1
		fi
		_karakuri_org="$KARAKURI_ORG"
		_karakuri_repo="$1"
		;;
	esac

	if [ -z "$_karakuri_org" ] || [ -z "$_karakuri_repo" ]; then
		echo "karakuri: '$1' is not a valid <org>/<repo> (one side of the '/' is empty)" >&2
		return 1
	fi
	return 0
}

# _karakuri_plain_name <label> <value> [why] — `/` を含む値をそのまま compose
# project 名やコンテナ名の一部にすると、別プロジェクトを指す名前が静かに出来上がる
# ので弾く。
_karakuri_plain_name() {
	local why="${3:-}"
	case "$2" in
	"")
		echo "karakuri: $1 is empty" >&2
		return 1
		;;
	*/*)
		if [ -n "$why" ]; then
			echo "karakuri: $1 '$2' must not contain '/' — pass just the plain name here (${why})" >&2
		else
			echo "karakuri: $1 '$2' must not contain '/' — pass just the plain name here" >&2
		fi
		return 1
		;;
	esac
	return 0
}

# _karakuri_split <string> — 文字列をシェルの語として割り、_karakuri_argv に
# 置く（`KARAKURI_PROD_RUN="npm run"` のような複数語の設定用）。
#
# eval を使うのは、bash と zsh でパラメータ展開の結果の分割の既定が違う（zsh は
# 分割しない）ため。割るのは利用者自身が設定した環境変数で、外から来る文字列では
# ない。
_karakuri_split() {
	_karakuri_argv=()
	[ -n "$1" ] || return 0
	eval "_karakuri_argv=($1)" || {
		echo "karakuri: could not parse '$1' as shell words" >&2
		return 1
	}
	return 0
}

_karakuri_shquote() {
	_karakuri_q_in="$1"
	_karakuri_q_out=""
	while [ -n "$_karakuri_q_in" ]; do
		case "$_karakuri_q_in" in
		*\'*)
			# シングルクォートは、いったん閉じて \' を挟んでから開き直す。
			_karakuri_q_out="${_karakuri_q_out}${_karakuri_q_in%%\'*}'\\''"
			_karakuri_q_in="${_karakuri_q_in#*\'}"
			;;
		*)
			_karakuri_q_out="${_karakuri_q_out}${_karakuri_q_in}"
			_karakuri_q_in=""
			;;
		esac
	done
	printf "'%s'" "$_karakuri_q_out"
	unset _karakuri_q_in _karakuri_q_out
}

# --- broker 依存部（差し替え点） ------------------------------------------------
# broker 固有の知識はこの 2 つの関数だけに閉じ込め、他の関数はここが返すものしか
# 見ない。
#
# 既定は Bitwarden broker。項目名の並べ方は「共有 → 全プロジェクト共通の個人 →
# プロジェクト個人」で、同名の鍵は後から来た値が勝つ（取込側の挙動）ので、右に
# あるものほど強い。

# kt-broker-command <dev|prod> <project> — 引数は、プロジェクトごとに別の
# broker を使う実装のために渡してある（既定の実装は使わない）。
kt-broker-command() {
	_karakuri_tool broker-bitwarden.sh
}

# kt-broker-env <dev|prod> <project> — `NAME=VALUE` を 1 行 1 変数で出す。
kt-broker-env() {
	if [ -n "${KARAKURI_BW_BIN:-}" ]; then
		printf 'BROKER_BW_BIN=%s\n' "$KARAKURI_BW_BIN"
	fi

	# 任意にするのは共有の項目だけ。固有の項目まで任意にすると、作り忘れや -b の
	# 打ち間違いが、鍵の欠けた起動として通る。
	case "$1" in
	dev)
		# 全プロジェクト共通の個人項目（SSH 公開鍵など）を挟むのは dev だけ。
		printf 'BROKER_BW_ITEM=env/%s/shared/dev,env/_common/dev,env/%s/dev\n' "$2" "$2"
		printf 'BROKER_BW_OPTIONAL_ITEM=env/%s/shared/dev\n' "$2"
		;;
	prod)
		printf 'BROKER_BW_ITEM=env/%s/shared/prod,env/%s/prod\n' "$2" "$2"
		printf 'BROKER_BW_OPTIONAL_ITEM=env/%s/shared/prod\n' "$2"
		;;
	*)
		echo "kt-broker-env: unknown kind '$1' (expected 'dev' or 'prod')" >&2
		return 1
		;;
	esac
	return 0
}

# 旧名で差し替えている利用者の関数は、呼ばないだけだと黙って無視され、既定の
# Bitwarden broker が使われる。
_karakuri_refuse_old_broker() {
	local pair old new found=0
	for pair in "karakuri-broker-command kt-broker-command" "karakuri-broker-env kt-broker-env"; do
		old="${pair% *}"
		new="${pair#* }"
		if typeset -f "$old" >/dev/null 2>&1; then
			echo "karakuri: your function '${old}' is not used any more. Rename it to '${new}', then unset the old one (unset -f ${old}) or open a new shell" >&2
			found=1
		fi
	done
	[ "$found" -eq 0 ]
}

# _karakuri_broker_env_into <dev|prod> <project> — 上の出力を、呼び出し元が
# 用意した配列 _karakuri_env へ追記する。
#
# export せずに配列へ溜めて `env` へ渡すのは、これが利用者の対話シェルの中で走り、
# export すると BROKER_BW_ITEM が以降ずっと残って、次に別プロジェクトを触ったとき
# に古い項目名が効いてしまうため。
_karakuri_broker_env_into() {
	_karakuri_be_out="$(kt-broker-env "$1" "$2")" || {
		unset _karakuri_be_out
		return 1
	}

	while IFS= read -r _karakuri_be_line; do
		[ -n "$_karakuri_be_line" ] || continue
		# `env` は `NAME=VALUE` に見えない語を実行するコマンドとして扱う。差し替えた
		# broker が形式を外すと別のコマンドの実行になるので、渡す前に形を確かめる。
		case "$_karakuri_be_line" in
		[A-Za-z_]*=*) ;;
		*)
			echo "karakuri: kt-broker-env produced a line that is not NAME=VALUE: '${_karakuri_be_line}'" >&2
			unset _karakuri_be_out _karakuri_be_line
			return 1
			;;
		esac
		_karakuri_env+=("$_karakuri_be_line")
	done <<EOF
${_karakuri_be_out}
EOF

	unset _karakuri_be_out _karakuri_be_line
	return 0
}

# --- port forwarding -----------------------------------------------------------
# ~/.ssh/config はプロジェクトごとに転送するポートが違うので、ここでは生成も
# 配布もしない。

# _karakuri_check_loopback <host> — その host の LocalForward が bind しようと
# している 127.x のアドレスが lo0 に載っているかを、ssh を起こす前に見る。
# 載っていないものがあれば、直し方（kt-loopback add）を添えて 1 を返す。
#
# macOS だけの問題である。Linux は 127.0.0.0/8 の全体が最初から bind できるが、
# macOS は 127.0.0.1 以外の loopback アドレスを `ifconfig lo0 alias` で有効化
# しないと bind できず、しかもそれは再起動で消える。ssh は ExitOnForwardFailure
# yes で正しく失敗するが、出るメッセージは `bind: Can't assign requested
# address` で、足りないのが alias 1 本だとはそこから分からない。
_karakuri_check_loopback() {
	[ "$(uname -s 2>/dev/null)" = "Darwin" ] || return 0

	# `ssh -G` は Host ブロックや Match を解決した後の実効設定を、小文字の
	# キーワードで出す。1 行は `localforward [127.0.1.1]:4519 [localhost]:4519` の形に
	# なる。config を自分で読むと Host の照合・Include・多重定義まで自前で持つことに
	# なるので、解決は ssh 自身にやらせる。
	local cfg
	cfg="$(ssh -G "$1" 2>/dev/null)" || return 0

	# bind 側（2 番目のフィールド）は角括弧で囲まれているので、`:` で切る前に取り除く。
	# IPv6（`[::1]:4519`）は角括弧を外すと先頭要素が空になり、unix socket のパスは
	# `127.` で始まらないので、どちらもここで自然に外れる。
	local addrs
	addrs="$(printf '%s\n' "$cfg" |
		awk '$1 == "localforward" { addr = $2; gsub(/[][]/, "", addr); split(addr, f, ":"); if (f[1] ~ /^127\./) print f[1] }' |
		sort -u)"
	[ -n "$addrs" ] || return 0

	# ifconfig が読めなかったときも検査を飛ばす。「読めない＝載っていない」と解釈
	# すると、全アドレスについて嘘の警告を出したうえで転送を止める。
	local lo
	lo="$(ifconfig lo0 2>/dev/null)" || return 0
	[ -n "$lo" ] || return 0

	local addr missing=0
	while IFS= read -r addr; do
		[ -n "$addr" ] || continue
		# 末尾の空白まで含めて照合する（`inet 127.0.1.1` だけで見ると、127.0.1.10 が
		# 載っているときに 127.0.1.1 も載っていることになる）。127.0.0.1 は lo0 に必ず
		# 出るので特別扱いは要らない。
		case "$lo" in
		*"inet $addr "*) continue ;;
		esac
		echo "kt-port-forward: loopback alias ${addr} is not on lo0, so the forward cannot bind. Run: kt-loopback add ${addr}" >&2
		missing=1
	done <<EOF
${addrs}
EOF

	[ "$missing" -eq 0 ] || return 1
	return 0
}

# kt-port-forward <host> — port forwarding を張り直す。
#
# 「張る」ではなく「張り直す」なのは、コンテナを作り直した後の再接続が主な用途
# で、古い master が残ったままだと新しいコンテナへ繋いだつもりで死んだセッション
# を使い続けることになるため。
kt-port-forward() {
	if [ "$#" -ne 1 ]; then
		echo "Usage: kt-port-forward <host>   (the full ssh host alias, as written in ~/.ssh/config)" >&2
		return 1
	fi

	local host
	host="$1"

	# loopback alias の検査を古い master を落とすより前に置くのは、落としてから
	# 失敗すると、それまで生きていた転送まで巻き添えで消えるため。
	_karakuri_check_loopback "$host" || return 1

	# 生きていなければ何も起きないので、失敗は無視する。-n は stdin を /dev/null に
	# する指定で、付けておけばループの中から呼ばれても、ループが読んでいる入力を
	# ssh が横取りしない。
	ssh -n -O exit "$host" >/dev/null 2>&1

	# ssh -fN は背面へ回った後も端末の stderr を掴み続ける。転送先の dev サーバが
	# 落ちている状態でブラウザが再接続を繰り返すと、`connect_to localhost port 4301:
	# failed.` が端末に出続け、`ssh -O exit <host>` で master を落とすまで止まらない。
	# 転送そのものは壊れておらず、dev サーバを起動し直せばそのまま復活するので、
	# 転送を畳むのは過剰である。黙らせるには出力先を端末から外すしかない。以後の
	# 転送エラーは host ごとのログに溜まる。
	local log_dir log
	log_dir="${XDG_STATE_HOME:-$HOME/.local/state}/karakuri"
	log="${log_dir}/port-forward-${host}.log"

	# ログが置けないなら、ログ分離だけをあきらめて端末へ出す。ここで止めると副次的な
	# 事情で port forwarding そのものが失敗し、代償が大きい。
	if ! mkdir -p "$log_dir" 2>/dev/null; then
		log=""
	fi

	if [ -z "$log" ]; then
		if ssh -fN "$host"; then
			return 0
		fi
	else
		if ssh -fN "$host" 2>>"$log"; then
			return 0
		fi
		# 失敗したときだけログの末尾を見せる。原因（コンテナ側 sshd が起動していない・
		# bind できない等）を書いているのは ssh 自身のメッセージで、ログへ回した結果それが
		# 見えなくなるのでは分離した意味が無い。
		tail -n 20 "$log" >&2 2>/dev/null
	fi

	echo "kt-port-forward: 'ssh -fN ${host}' failed. Check that the container is up and that ~/.ssh/config has a Host entry for '${host}'" >&2
	return 1
}

# kt-loopback <install|add|remove|list> [args...]
#
# sudo を要求するのはこの関数だけ（loopback-setup.sh が内部で使う）。他の関数は
# ssh を張る・docker を叩く・broker を呼ぶのいずれも利用者の権限で足りる。
#
# 例外を作ってでもこの形にしたのは、日常操作へ sudo を持ち込まないため。alias の
# 付与を kt-port-forward の中でやると転送を張るたびにパスワードを聞かれ、
# 聞かれ慣れた利用者は中身を読まずに通すようになる。特権が要るのは設定作業（一度
# やれば再起動を跨いで残る）だけなので、そこをこの関数に閉じ込めた。
#
# サブコマンド名や引数の個数は検査せずそのまま渡す。同じ規則を 2 箇所に持つと片方
# だけが古くなる（kt-prod-run が sha を検査しないのと同じ判断）。
kt-loopback() {
	local setup
	setup="$(_karakuri_tool loopback-setup.sh)" || return 1

	"$setup" "$@"
}

# --- dev ------------------------------------------------------------------------

# エラーメッセージの接頭辞を `kt-dev-up:` にそろえてある。利用者が打つのは
# 常に `kt-dev-up` で、ここで失敗しても打ったコマンド名で出すため。
_karakuri_dev_inject() {
	local usage="Usage: kt-dev-up -p <compose-project> [-b <broker-key>] [-H <ssh-host>] [-s <service>]"
	local project="" broker_key="" service=""

	while [ "$#" -gt 0 ]; do
		case "$1" in
		-p)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -p requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			project="$2"
			shift 2
			;;
		-b)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -b requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			broker_key="$2"
			shift 2
			;;
		-s)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -s requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			service="$2"
			shift 2
			;;
		-h | --help)
			echo "$usage" >&2
			return 0
			;;
		*)
			echo "kt-dev-up: unexpected argument: $1" >&2
			echo "$usage" >&2
			return 1
			;;
		esac
	done

	if [ -z "$project" ]; then
		echo "$usage" >&2
		return 1
	fi
	_karakuri_plain_name "project" "$project" "this name becomes the compose project name" || return 1
	[ -n "$broker_key" ] || broker_key="$project"
	_karakuri_plain_name "broker key" "$broker_key" || return 1
	if [ "$broker_key" = "_common" ]; then
		echo "kt-dev-up: broker key '_common' is reserved — env/_common/dev already holds the personal secrets shared by every project, so using it as a project-specific key would read the same item twice" >&2
		return 1
	fi

	local dev_inject broker
	dev_inject="$(_karakuri_tool dev-inject.sh)" || return 1
	_karakuri_refuse_old_broker || return 1
	broker="$(kt-broker-command dev "$broker_key")" || return 1

	local -a _karakuri_env
	_karakuri_env=()
	_karakuri_broker_env_into dev "$broker_key" || return 1

	local -a _karakuri_dev_env
	_karakuri_dev_env=("DEV_BROKER=${broker}" "DEV_COMPOSE_PROJECT=${project}")
	[ -z "$service" ] || _karakuri_dev_env+=("DEV_SERVICE=${service}")

	env "${_karakuri_env[@]}" "${_karakuri_dev_env[@]}" "$dev_inject"
}

# `-H` は ssh Host 別名（`ssh -G` の検査対象・失敗時のメッセージ・
# `kt-port-forward` の呼び出し先）を `-p` と独立に指定する。利用者の
# `~/.ssh/config` の Host 別名が compose project 名と違うとき、`-p` の値で
# `ssh -G` を引くと誤診断されるため（images/devcontainer-base/PORT-FORWARDING.md
# 「1. `~/.ssh/config`」）。
#
# `dev-container.sh` を 2 回呼ぶのは、コンテナの起動状態を変えずに secret の有無だけを
# 見る `check` と、project 全体の起動と起動時のコマンドの実行までを担う `up` の役目が
# 分かれているため。
#
# port forwarding を張るかどうかは `ssh -G <host>` の実効設定に `localforward` が
# あるかで決める。config を自分で読み直さないので、`Host *` や `Include` まで込み
# で ssh 自身の解決結果に従う。転送を持たないホストを黙って飛ばすと、`.ssh/config`
# への `LocalForward` の書き忘れに気づけないので、飛ばしたことを stderr に 1 行出す。
kt-dev-up() {
	local usage="Usage: kt-dev-up -p <compose-project> [-b <broker-key>] [-H <ssh-host>] [-s <service>]"
	local project="" broker_key="" ssh_host="" service=""

	while [ "$#" -gt 0 ]; do
		case "$1" in
		-p)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -p requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			project="$2"
			shift 2
			;;
		-b)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -b requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			broker_key="$2"
			shift 2
			;;
		-H)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -H requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			ssh_host="$2"
			shift 2
			;;
		-s)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-up: -s requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			service="$2"
			shift 2
			;;
		-h | --help)
			echo "$usage" >&2
			return 0
			;;
		*)
			echo "kt-dev-up: unexpected argument: $1" >&2
			echo "$usage" >&2
			return 1
			;;
		esac
	done

	if [ -z "$project" ]; then
		echo "$usage" >&2
		return 1
	fi
	_karakuri_plain_name "compose project" "$project" "this name becomes the compose project name" || return 1
	[ -n "$broker_key" ] || broker_key="$project"
	[ -n "$ssh_host" ] || ssh_host="$project"

	local dev_container
	dev_container="$(_karakuri_tool dev-container.sh)" || return 1

	local -a container_argv
	container_argv=(-p "$project")
	[ -z "$service" ] || container_argv+=(-s "$service")

	"$dev_container" up "${container_argv[@]}" || return 1

	if ! "$dev_container" check "${container_argv[@]}"; then
		local -a inject_argv
		inject_argv=(-p "$project" -b "$broker_key")
		[ -z "$service" ] || inject_argv+=(-s "$service")
		_karakuri_dev_inject "${inject_argv[@]}" || return 1
	fi

	if ssh -G "$ssh_host" 2>/dev/null | grep -q '^localforward '; then
		kt-port-forward "$ssh_host" || return 1
	else
		echo "kt-dev-up: '${ssh_host}' has no LocalForward in ~/.ssh/config — skipping port forwarding" >&2
	fi

	return 0
}

kt-dev-shell() {
	local usage="Usage: kt-dev-shell -p <compose-project> [-s <service>] [-w <workspace>]"
	local project="" service="" workspace=""

	while [ "$#" -gt 0 ]; do
		case "$1" in
		-p)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-shell: -p requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			project="$2"
			shift 2
			;;
		-s)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-shell: -s requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			service="$2"
			shift 2
			;;
		-w)
			if [ "$#" -lt 2 ]; then
				echo "kt-dev-shell: -w requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			workspace="$2"
			shift 2
			;;
		-h | --help)
			echo "$usage" >&2
			return 0
			;;
		*)
			echo "kt-dev-shell: unexpected argument: $1" >&2
			echo "$usage" >&2
			return 1
			;;
		esac
	done

	if [ -z "$project" ]; then
		echo "$usage" >&2
		return 1
	fi
	_karakuri_plain_name "compose project" "$project" "this name becomes the compose project name" || return 1

	local dev_container
	dev_container="$(_karakuri_tool dev-container.sh)" || return 1

	local -a container_argv
	container_argv=(-p "$project")
	[ -z "$service" ] || container_argv+=(-s "$service")

	if ! "$dev_container" check "${container_argv[@]}"; then
		echo "kt-dev-shell: dev container for '${project}' is not running or has no secrets injected. Run 'kt-dev-up -p ${project}' (plus your usual -b/-H/-s), then try again" >&2
		return 1
	fi

	[ -z "$workspace" ] || container_argv+=(-w "$workspace")
	"$dev_container" shell "${container_argv[@]}"
}

kt-dev-rebuild() {
	local rebuild
	rebuild="$(_karakuri_tool dev-rebuild.sh)" || return 1

	"$rebuild" "$@"
}

# --- host ------------------------------------------------------------------------

# `-b` が必須なのは、この関数に compose プロジェクトが無く、`kt-dev-up` の
# `-p` のような既定の供給元へ落ちる先が無いため。
kt-run() {
	local usage="Usage: kt-run -b <broker-key> [-e dev|prod] -- <cmd> [args...]"
	local broker_key="" env_kind="dev"
	local -a cmd_argv
	cmd_argv=()

	while [ "$#" -gt 0 ]; do
		case "$1" in
		-b)
			if [ "$#" -lt 2 ]; then
				echo "kt-run: -b requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			broker_key="$2"
			shift 2
			;;
		-e)
			if [ "$#" -lt 2 ]; then
				echo "kt-run: -e requires a value" >&2
				echo "$usage" >&2
				return 1
			fi
			env_kind="$2"
			shift 2
			;;
		--)
			shift
			cmd_argv=("$@")
			break
			;;
		-h | --help)
			echo "$usage" >&2
			return 0
			;;
		*)
			echo "kt-run: unexpected argument before '--': $1 (pass the command after '--')" >&2
			echo "$usage" >&2
			return 1
			;;
		esac
	done

	if [ -z "$broker_key" ]; then
		echo "$usage" >&2
		return 1
	fi
	_karakuri_plain_name "broker key" "$broker_key" || return 1
	if [ "$broker_key" = "_common" ]; then
		echo "kt-run: broker key '_common' is reserved — env/_common/dev already holds the personal secrets shared by every project, so using it as a project-specific key would read the same item twice" >&2
		return 1
	fi

	case "$env_kind" in
	dev | prod) ;;
	*)
		echo "kt-run: unknown -e '${env_kind}' (expected 'dev' or 'prod')" >&2
		return 1
		;;
	esac

	local host_run broker
	host_run="$(_karakuri_tool host-run.sh)" || return 1
	_karakuri_refuse_old_broker || return 1
	broker="$(kt-broker-command "$env_kind" "$broker_key")" || return 1

	local -a _karakuri_env
	_karakuri_env=()
	_karakuri_broker_env_into "$env_kind" "$broker_key" || return 1

	env "${_karakuri_env[@]}" "HOST_BROKER=${broker}" "$host_run" "${cmd_argv[@]}"
}

# --- compose ファイルの解決 --------------------------------------------------------
# 置き場所の理由は host-tools/README.md「compose ファイルの置き場所と digest」。
# git で持つのは改竄検知のためではなく（到達できないなら検知は要らない）、digest を
# いつ上げたかの履歴を残すため。
#
# 全プロジェクトで 1 枚を共有する旧来の運用（KARAKURI_PROD_COMPOSE）も残してあるの
# は、共有できる構成の利用者にディレクトリを作らせる理由が無く、切り替えを環境変数
# の張り替えだけで済ませたいため。両方設定されているときにディレクトリを勝たせる
# のは、後から入った、より具体的な指定だから（どちらも明示的な設定なので警告は出さ
# ない）。
#
# 解決規則はこの 2 つの関数に集約して、呼ぶ側には「どのファイルか」だけを渡す。
# 規則が散ると、片方だけが新しい運用に追随した状態が作れてしまう。

_karakuri_compose_mode() {
	if [ -n "${KARAKURI_PROD_COMPOSE_DIR:-}" ]; then
		printf 'dir\n'
		return 0
	fi
	if [ -n "${KARAKURI_PROD_COMPOSE:-}" ]; then
		printf 'file\n'
		return 0
	fi
	echo "karakuri: neither KARAKURI_PROD_COMPOSE_DIR nor KARAKURI_PROD_COMPOSE is set. Set KARAKURI_PROD_COMPOSE_DIR to the directory that holds one compose file per project (named <repo>.yaml), or set KARAKURI_PROD_COMPOSE to a single shared compose.prod.yaml. Keep either one outside every dev workspace" >&2
	return 1
}

# _karakuri_compose_for <repo> — その repo で使う compose ファイルのパスを
# stdout に出す。
#
# 拡張子を 2 つ見るのは、compose 自身が compose.yaml と compose.yml のどちらも
# 受けるため。両方あったらどちらかを選ばずに止めるのは、片方を編集したつもりで
# もう片方が使われる取り違えが、このファイルが宣言しているものの性質上そのまま
# 防御の抜けになるため。
_karakuri_compose_for() {
	local repo="$1" mode
	mode="$(_karakuri_compose_mode)" || return 1

	if [ "$mode" = "file" ]; then
		printf '%s\n' "$KARAKURI_PROD_COMPOSE"
		return 0
	fi

	local yaml="${KARAKURI_PROD_COMPOSE_DIR}/${repo}.yaml"
	local yml="${KARAKURI_PROD_COMPOSE_DIR}/${repo}.yml"

	if [ -f "$yaml" ] && [ -f "$yml" ]; then
		echo "karakuri: both '${yaml}' and '${yml}' exist, so there is no way to tell which one is the compose file for '${repo}'. Remove or rename one of them" >&2
		return 1
	fi
	if [ -f "$yaml" ]; then
		printf '%s\n' "$yaml"
		return 0
	fi
	if [ -f "$yml" ]; then
		printf '%s\n' "$yml"
		return 0
	fi

	echo "karakuri: no compose file for '${repo}' under KARAKURI_PROD_COMPOSE_DIR — looked for '${yaml}' and '${yml}'. Add one there, or check the repository name you passed" >&2
	return 1
}

# --- prod -----------------------------------------------------------------------

# _karakuri_prod_call <org/repo> <sha> <argv...> — prod-run.sh を呼ぶ。
#
# COMPOSE_PROJECT_NAME をプロジェクトごとに振る理由: 指定しないと compose はファイル
# の所在から名前を導く。単一ファイル運用ではどのプロジェクトの prod を起動しても
# 同じ名前になり、ディレクトリ運用でも導かれるのは置き場所の名前であってプロジェ
# クト名ではない。そうなると、起動済みコンテナを名前で引く操作（kt-prod-shell）
# が別プロジェクトのコンテナに一致する。入った先には別プロジェクトの鍵が注入済み
# で、/src には別プロジェクトのコードが clone されている。
_karakuri_prod_call() {
	local spec="$1" sha="$2"
	shift 2

	# 呼ばれる側が置く 2 つをここで local にしておく（bash も zsh も動的
	# スコープなので、呼び出し先の代入はこの local に当たる）。利用者の
	# 対話シェルに変数を残さないため。
	local _karakuri_org _karakuri_repo
	_karakuri_parse_repo "$spec" || return 1
	local org="$_karakuri_org" repo="$_karakuri_repo"

	local compose
	compose="$(_karakuri_compose_for "$repo")" || return 1

	local prod_run broker
	prod_run="$(_karakuri_tool prod-run.sh)" || return 1
	_karakuri_refuse_old_broker || return 1
	broker="$(kt-broker-command prod "$repo")" || return 1

	local -a _karakuri_env
	_karakuri_env=()
	_karakuri_broker_env_into prod "$repo" || return 1

	env "${_karakuri_env[@]}" \
		"PROD_COMPOSE_FILE=${compose}" \
		"PROD_BROKER=${broker}" \
		"GIT_REPO=https://github.com/${org}/${repo}.git" \
		"GIT_REF=${sha}" \
		"COMPOSE_PROJECT_NAME=prod-${repo}" \
		"$prod_run" "$@"
}

# kt-prod-run <org/repo> <sha> <task> [task-args...]
#
# /src は tmpfs で毎回 clone し直すため node_modules が存在せず、install を毎回
# 連結する。省くには KARAKURI_PROD_INSTALL に空文字を設定する。
kt-prod-run() {
	if [ "$#" -lt 3 ]; then
		echo "Usage: kt-prod-run <org/repo> <40-char sha> <task> [task-args...]" >&2
		return 1
	fi

	local spec="$1" sha="$2"
	shift 2

	local install runner
	install="${KARAKURI_PROD_INSTALL-pnpm install --frozen-lockfile}"
	runner="${KARAKURI_PROD_RUN-pnpm}"

	if [ -z "$install" ]; then
		# 連結する相手が無いなら文字列にする理由も無い。配列のまま渡せば、
		# 空白を含む引数がコンテナの中で別の語に割れることが原理的に起きない。
		local -a _karakuri_argv
		_karakuri_split "$runner" || return 1
		_karakuri_prod_call "$spec" "$sha" "${_karakuri_argv[@]}" "$@"
		return
	fi

	# install 段とタスクを `&&` で繋ぐにはシェルに解釈させるしかなく、ここだけが文字列
	# 連結の面になる。各語をシングルクォートで包んでから連結し、空白やメタ文字を含む
	# 引数が prod 側で別のコマンドに化けないようにする。install と runner は利用者が
	# 設定したシェルの語なのでそのまま置く（`npm run` のような複数語の設定を壊さない
	# ため）。
	local script="${install} && ${runner}"
	local arg
	for arg in "$@"; do
		script="${script} $(_karakuri_shquote "$arg")"
	done

	_karakuri_prod_call "$spec" "$sha" sh -c "$script"
}

# kt-prod-up <org/repo> <sha> — 対話 prod 作業の土台を起動する。
# 端末 2 枚の手順は host-tools/README.md「prod でコマンドを実行する」。
#
# 鍵の搬送路が stdin なので、`docker compose run` に対話 TTY は付けられず、
# detach もできない。detach すると stdin を中継している compose クライアントごと
# 消えて搬送路が失われる（broker は Broken pipe で死に、コンテナ側は取込の行で
# 停止する）。退出後は端末 1 を Ctrl-C で終了させれば、コンテナは --rm で回収
# される。
#
# sleep に時間を切ってあるのは、止め忘れがそのまま放置されないようにするため。
kt-prod-up() {
	if [ "$#" -ne 2 ]; then
		echo "Usage: kt-prod-up <org/repo> <40-char sha>   (then: kt-prod-shell <repo> from another terminal)" >&2
		return 1
	fi
	_karakuri_prod_call "$1" "$2" sleep 8h
}

# kt-prod-shell <repo> — 起動済みの土台へ入る。
#
# 該当が 0 件でも複数件でも止めるのは、「とりあえず 1 つ選ぶ」だと選んだことが
# 利用者に見えないまま別プロジェクトの prod へ入ってしまうため。入った先には別
# プロジェクトの鍵が注入済みで、/src には別プロジェクトのコードがある。鍵を持つ
# コンテナの特定を推測で行わない、というのがこの構成全体の規律である。
#
# `docker compose -p <project> -f <file> ps` を使わないのは、compose ファイルを
# 読む操作が `environment:` の `${GIT_REPO:?...}` / `${GIT_REF:?...}` の展開の対象
# になるため。土台を起動した端末と違い、後から shell を取りに来る別の端末にはそれ
# らが渡っておらず、未設定のまま `ps` を打つと interpolation error になって、
# コンテナが動いていても引けない。代わりに、compose 自身がコンテナへ付けるラベル
# （`com.docker.compose.project` / `.service`）で `docker ps` を絞る。
kt-prod-shell() {
	if [ "$#" -ne 1 ]; then
		echo "Usage: kt-prod-shell <repo>   (the same repo name you passed to kt-prod-up)" >&2
		return 1
	fi

	local repo="$1"
	_karakuri_plain_name "repo" "$repo" "this name becomes the compose project name" || return 1

	local project="prod-${repo}"
	local cid
	cid="$(docker ps -q \
		--filter "label=com.docker.compose.project=${project}" \
		--filter "label=com.docker.compose.service=prod")" || {
		echo "kt-prod-shell: 'docker ps' failed" >&2
		return 1
	}

	if [ -z "$cid" ]; then
		echo "kt-prod-shell: no running container for service 'prod' in compose project '${project}'. The base is not up — start it in another terminal with 'kt-prod-up <org>/${repo} <sha>' and wait for the clone to finish" >&2
		return 1
	fi

	if [ "$(printf '%s\n' "$cid" | wc -l)" -gt 1 ]; then
		echo "kt-prod-shell: multiple containers match service 'prod' in compose project '${project}' — cannot decide which one to enter. Stop the extras (each base you start for '${repo}' adds one) and try again" >&2
		return 1
	fi

	# ここだけ `env MSYS_NO_PATHCONV=1` を前置きで残すのは、karakuri.sh が .zshrc /
	# .bashrc から source される側で、export すると kt-prod-shell を抜けたあとも
	# 利用者の対話シェルに残るため。Git Bash(MSYS2) は先頭が `/` の引数を Windows パス
	# へ変換するので、これが無いと `-w /src` がコンテナ内に存在しないパスへ化ける。
	env MSYS_NO_PATHCONV=1 docker exec -it -w /src "$cid" bash
}

# --- ヘルプ -----------------------------------------------------------------------

# _karakuri_help_env <name> <必須/任意> <現在値> <説明> — kt-help の
# 環境変数 1 行を stdout に出す。
_karakuri_help_env() {
	printf '  %s (%s): %s\n' "$1" "$2" "${3:-(unset)}"
	printf '      %s\n' "$4"
}

# 現在値を出してよいのは、ここに出すのが bw の在処・org 名・compose ファイルの
# 配置先で、どれも秘密ではないため。この関数が見るのは karakuri.sh 自身が読む
# 環境変数だけである。
kt-help() {
	cat <<'FUNCS'
karakuri.sh が提供する関数:

  kt-port-forward <host>
      port forwarding を張り直す
  kt-loopback <install|add|remove|list> [args...]
      /etc/hosts と loopback alias を設定する（alias は macOS のみ。この関数だけ sudo が要る）
  kt-dev-up -p <compose-project> [-b <broker-key>] [-H <ssh-host>] [-s <service>]
      dev container を使える状態にする（起動 → 未注入なら注入 → port forwarding）
  kt-dev-shell -p <compose-project> [-s <service>] [-w <workspace>]
      起動・注入済みの dev container へ入る（起動も注入もしない）
      ssh の ProxyCommand には dev-container.sh の絶対パスが要る（同じファイルの stdio サブコマンド）
  kt-dev-rebuild [--no-cache] [<workspace>]
      dev container を作り直す（無ければ作る。省略時はカレント。secret は注入しない）
      ホストでコマンドが走りうるので、打つ前に .devcontainer/ の差分を読む
  kt-run -b <broker-key> [-e dev|prod] -- <cmd> [args...]
      ホストで実行するコマンドへ broker の鍵を渡す（既定は dev。項目の並びは既存の dev 注入・prod 起動と同一）
  kt-prod-run <org/repo> <sha> <task> [task-args...]
      install を挟んでタスクランナー経由で prod のタスクを実行する
  kt-prod-up <org/repo> <sha>
      対話 prod 作業の土台を起動する（kt-dev-up と違い前面で動き続ける。別端末から kt-prod-shell で入る）
  kt-prod-shell <repo>
      起動済みの土台へ入る
  kt-broker-command <dev|prod> <project>
      broker 実行ファイルのパスを出す（差し替え点。既定は Bitwarden broker）
  kt-broker-env <dev|prod> <project>
      broker へ渡す環境変数を出す（差し替え点）
  kt-help
      この一覧を出す

FUNCS

	printf '環境変数（bw の在処・org 名・compose ファイルの配置先。秘密は含まない）:\n\n'

	_karakuri_help_env "KARAKURI_BW_BIN" "任意" "${KARAKURI_BW_BIN:-}" \
		"bw 実行ファイルの絶対パス。未設定なら broker 側の既定（PATH 解決）に任せる"

	_karakuri_help_env "KARAKURI_ORG" "任意" "${KARAKURI_ORG:-}" \
		"<org>/<repo> の org を省いたときに補う。org を複数横断して扱うなら設定しないこと（設定すると、別 org のつもりで打った bare <repo> が黙って KARAKURI_ORG 側の org へ解決される）"

	# この 2 つは「どちらか一方が要る」関係なので、必須/任意の欄にその条件を書く。
	# 片方だけを見て「未設定だから壊れている」と読む誤りを避けるため。
	_karakuri_help_env "KARAKURI_PROD_COMPOSE" "KARAKURI_PROD_COMPOSE_DIR が無いとき prod 系の関数で必須" "${KARAKURI_PROD_COMPOSE:-}" \
		"全プロジェクトで 1 枚を共有する compose.prod.yaml の配置先。KARAKURI_PROD_COMPOSE_DIR が設定されていれば、そちらが優先されこの値は使われない"

	_karakuri_help_env "KARAKURI_PROD_COMPOSE_DIR" "KARAKURI_PROD_COMPOSE が無いとき prod 系の関数で必須" "${KARAKURI_PROD_COMPOSE_DIR:-}" \
		"プロジェクトごとの compose ファイルを集めたディレクトリ。使うのは <repo>.yaml（無ければ <repo>.yml、両方あればエラー）。KARAKURI_PROD_COMPOSE より優先される"

	if [ "${KARAKURI_PROD_INSTALL+set}" = "set" ]; then
		if [ -z "$KARAKURI_PROD_INSTALL" ]; then
			printf '  KARAKURI_PROD_INSTALL (任意): (empty — install 段を省く設定)\n'
		else
			printf '  KARAKURI_PROD_INSTALL (任意): %s\n' "$KARAKURI_PROD_INSTALL"
		fi
	else
		printf '  KARAKURI_PROD_INSTALL (任意): (unset — 既定 "pnpm install --frozen-lockfile" を使う)\n'
	fi
	printf '      タスクの前に走らせる install コマンド。空文字を設定すると install 段を省く\n'

	if [ "${KARAKURI_PROD_RUN+set}" = "set" ]; then
		printf '  KARAKURI_PROD_RUN (任意): %s\n' "$KARAKURI_PROD_RUN"
	else
		printf '  KARAKURI_PROD_RUN (任意): (unset — 既定 "pnpm" を使う)\n'
	fi
	printf '      タスク名の前に置くコマンド（"npm run" 等の複数語も設定できる）\n'

	_karakuri_help_env "KARAKURI_TOOL_DIR" "任意" "${KARAKURI_TOOL_DIR:-}" \
		"prod-run.sh / dev-inject.sh / broker を探すディレクトリ。通常は設定しなくてよい"

	return 0
}

# --- 旧名 -------------------------------------------------------------------------
# 新しい名前の別名として動かさないのは、動くと旧名が使われ続けるため。
# broker の 2 つはここに定義しない（定義すると _karakuri_refuse_old_broker が
# 利用者の再定義と区別できない）。
_karakuri_renamed() {
	echo "$1: this command was renamed. Use $2 instead" >&2
	return 1
}

karakuri-dock() { _karakuri_renamed karakuri-dock "'kt-dev-up' (start) and then 'kt-dev-shell' (enter)"; }
karakuri-prod-base() { _karakuri_renamed karakuri-prod-base "'kt-prod-up'"; }
karakuri-prod-run() { _karakuri_renamed karakuri-prod-run "'kt-prod-run'"; }
karakuri-prod-shell() { _karakuri_renamed karakuri-prod-shell "'kt-prod-shell'"; }
karakuri-run() { _karakuri_renamed karakuri-run "'kt-run'"; }
karakuri-port-forward() { _karakuri_renamed karakuri-port-forward "'kt-port-forward'"; }
karakuri-loopback() { _karakuri_renamed karakuri-loopback "'kt-loopback'"; }
karakuri-help() { _karakuri_renamed karakuri-help "'kt-help'"; }
