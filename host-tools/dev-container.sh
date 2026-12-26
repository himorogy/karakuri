#!/usr/bin/env bash
set -euo pipefail

# Git Bash(MSYS2) は先頭が `/` の引数（コンテナ内の絶対パス）を Windows パスへ
# 変換するので、docker exec に渡したパスがコンテナ内に存在しないものへ化ける
# （`check` / `stdio` の secret 判定の `test -f /run/secrets/...` が常に
# false になる）。呼び出しごとの前置きではなく冒頭で export するのは、このファイル
# が呼ぶ docker の全呼び出しに一律で効かせるため。このファイルは独立したプロセスなので、
# この export は呼び出し元のシェルへは漏れない。
export MSYS_NO_PATHCONV=1

# compose project 名・service 名・workspace はすべて引数で受け取り、コンテナ名や
# workspace のパスを組み立てない。規約の吸収（compose project 名の付け方・
# workspace のパス）は呼び出し側の仕事にし、karakuri の配布物には規約を仮定する
# 薄いラッパーは含めない。
#
# secret の判定は /run/secrets/SSH_AUTHORIZED_KEYS の有無で行い、root で実行する。
# /run/secrets の所有と mode を決めるのは注入側であり、既定ユーザーで読める保証を
# 判定側が前提にすると、注入側が権限を締めた瞬間に「注入済みなのに未注入と誤判定
# する」形で壊れる。/run が tmpfs である以上、SSH 鍵の有無は「この起動に対して注入
# を実行したか」と同義であり、同じ 1 回の注入で入る他の secret の有無とも一致する。
#
# ~/.ssh/config の ProxyCommand の書き方は
# images/devcontainer-base/PORT-FORWARDING.md「1. `~/.ssh/config`」。

# ---------------------------------------------------------------------------
# CONTRACT (stdio subcommand)
#
# In the stdio subcommand, fd 1 IS the SSH transport. ssh(1) feeds the SSH protocol
# through this process's stdin/stdout instead of a TCP socket, so the following
# are hard invariants. Violating any of them corrupts the stream and the
# connection fails with an opaque error such as
# "Bad packet length" or "kex_exchange_identification".
#
#   1. NOTHING but SSH protocol bytes may reach stdout.
#      Every diagnostic goes to stderr (>&2). Every command run before the
#      exec must have its stdout redirected (>/dev/null). This includes any
#      command added in the future -- docker start, docker inspect, echo,
#      set -x, a progress spinner, a shell prompt from a sourced rc file.
#
#   2. NEVER allocate a TTY. Use `docker exec -i`, never `-it`.
#      A pty applies line discipline (echo, CR/LF translation, ^C handling)
#      which mangles binary protocol data.
#
#   3. Do not read from stdin. It belongs to ssh(1).
#      No prompts, no `read`, no interactive confirmation. If a precondition
#      cannot be satisfied, fail with a stderr message and a non-zero exit.
#
#   4. Always `exec` into sshd. No wrapper process, no trailing commands.
#      This keeps EOF and signal propagation intact so the container-side
#      sshd exits when ssh(1) does, leaving no orphan processes.
#
#   5. Run sshd as root (-u root). It drops privileges after authenticating.
#
#   6. sshd must run with `-e`, which logs to stderr instead of syslog and so
#      surfaces auth failures directly in the ssh(1) client's output. The
#      sshd-inetd script in the image (images/devcontainer-base/Dockerfile)
#      passes it; keep it there.
#
#   7. Fail closed. Preconditions are checked before the exec, never after --
#      once a single byte is written to stdout, the stream is committed.
# ---------------------------------------------------------------------------

usage() {
    cat >&2 <<'EOF'
Usage:
  dev-container.sh stdio -p <compose-project> [-s <service>]

Options:
  -p <compose-project>  compose project label to match (required)
  -s <service>          compose service label to match (default: dev)

Subcommands:
  stdio             Run sshd over stdin/stdout for SSH ProxyCommand. Fails
                    closed (exit 1, no stdout) when the container is
                    stopped or secrets are not injected.

  The other subcommands, 'up', 'shell' (-w <workspace> optional), and 'check',
  are internal plumbing that 'kt-dev-up' and 'kt-dev-shell' use -- not meant
  to be run directly.
EOF
}

project=""
service=""
workspace=""
mode=""

case "${1:-}" in
    up|shell|stdio|check)
        mode="$1"
        shift
        ;;
    *)
        for arg in "$@"; do
            if [[ "$arg" == "-h" || "$arg" == "--help" ]]; then
                usage
                exit 0
            fi
        done
        if [[ "$#" -eq 0 ]]; then
            echo "dev-container: missing subcommand" >&2
        else
            echo "dev-container: unknown subcommand: $1" >&2
        fi
        usage
        exit 1
        ;;
esac

while [[ "$#" -gt 0 ]]; do
    case "$1" in
        -p)
            [[ "$#" -ge 2 ]] || { echo "dev-container: -p requires a value" >&2; usage; exit 1; }
            project="$2"
            shift 2
            ;;
        -s)
            [[ "$#" -ge 2 ]] || { echo "dev-container: -s requires a value" >&2; usage; exit 1; }
            service="$2"
            shift 2
            ;;
        -w)
            if [[ "$mode" != "shell" ]]; then
                echo "Unknown option: $1" >&2
                usage
                exit 1
            fi
            [[ "$#" -ge 2 ]] || { echo "dev-container: -w requires a value" >&2; usage; exit 1; }
            workspace="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage
            exit 1
            ;;
        *)
            echo "Unexpected argument: $1" >&2
            usage
            exit 1
            ;;
    esac
done

if [[ -z "$project" ]]; then
    echo "dev-container: -p <compose-project> is required" >&2
    usage
    exit 1
fi

service="${service:-dev}"

# -a を付けるのは、停止中のコンテナも引いて起動できるようにするため
# （devcontainer は使わないときコンテナを止めるのが普通の運用）。
cids="$(docker ps -a -q \
    --filter "label=com.docker.compose.project=${project}" \
    --filter "label=com.docker.compose.service=${service}")" || {
    echo "dev-container: 'docker ps' failed" >&2
    exit 1
}

if [[ -z "$cids" ]]; then
    echo "dev-container: no container for service '${service}' in compose project '${project}'. Create it first with 'kt-dev-rebuild <workspace>' on the host (or your devcontainer tool), then try again" >&2
    exit 1
fi

if [[ "$(printf '%s\n' "$cids" | wc -l)" -gt 1 ]]; then
    echo "dev-container: multiple containers match service '${service}' in compose project '${project}' — cannot decide which one to enter" >&2
    exit 1
fi

container="$cids"

running="$(docker inspect -f '{{.State.Running}}' "$container")" || {
    echo "dev-container: 'docker inspect' failed for '${container}'" >&2
    exit 1
}

case "$mode" in
    # コンテナの起動状態を変えない。停止中なら、この起動に対する注入は
    # 起きていないと確定するので、docker exec で問い合わせるまでもなく
    # 未注入として扱う（/run は tmpfs で、停止のたびに空になる）。
    check)
        if [[ "$running" != "true" ]]; then
            exit 1
        fi
        if docker exec -u root "$container" test -f /run/secrets/SSH_AUTHORIZED_KEYS >/dev/null 2>&1; then
            exit 0
        fi
        exit 1
        ;;

    up)
        # 対象サービスだけでなく、同じ compose project の全コンテナ
        # （サービスラベルを問わない）を見る。sidecar が落ちていれば、
        # 対象サービスだけ動いていても firewall 越しの経路が成立しない。
        all_cids="$(docker ps -a -q \
            --filter "label=com.docker.compose.project=${project}")" || {
            echo "dev-container: 'docker ps' failed" >&2
            exit 1
        }

        siblings=()
        while IFS= read -r cid; do
            [[ -n "$cid" && "$cid" != "$container" ]] || continue
            siblings+=("$cid")
        done <<<"$all_cids"

        ready=0
        if [[ "$running" == "true" ]]; then
            ready=1
            if [[ "${#siblings[@]}" -gt 0 ]]; then
                sibling_states="$(docker inspect -f '{{.State.Running}}' "${siblings[@]}")" || {
                    echo "dev-container: 'docker inspect' failed for the project's other containers" >&2
                    exit 1
                }
                while IFS= read -r state; do
                    [[ -n "$state" ]] || continue
                    if [[ "$state" != "true" ]]; then
                        ready=0
                        break
                    fi
                done <<<"$sibling_states"
            fi
        fi

        if [[ "$ready" -eq 1 ]]; then
            if ! docker exec -u root "$container" test -f /run/secrets/SSH_AUTHORIZED_KEYS >/dev/null 2>&1; then
                ready=0
            fi
        fi

        if [[ "$ready" -eq 1 ]]; then
            exit 0
        fi

        if ! command -v devcontainer >/dev/null 2>&1; then
            echo "dev-container: the devcontainer CLI is not on PATH; it is needed to run postStartCommand. Install it with 'npm install -g --ignore-scripts @devcontainers/cli@0.93.0' (needs Node 22.12 or later), then try again" >&2
            exit 1
        fi
        local_folder="$(docker inspect -f '{{index .Config.Labels "devcontainer.local_folder"}}' "$container")" || {
            echo "dev-container: 'docker inspect' failed for '${container}'" >&2
            exit 1
        }
        config_file="$(docker inspect -f '{{index .Config.Labels "devcontainer.config_file"}}' "$container")" || {
            echo "dev-container: 'docker inspect' failed for '${container}'" >&2
            exit 1
        }
        if [[ -z "$local_folder" || -z "$config_file" || ! -d "$local_folder" || ! -f "$config_file" ]]; then
            echo "dev-container: cannot find on this host the workspace that '${container}' was created from (devcontainer.local_folder='${local_folder}', devcontainer.config_file='${config_file}'). Recreate the dev container with 'kt-dev-rebuild <workspace>' (or your devcontainer tool), then try again" >&2
            exit 1
        fi

        # project 全体を止めてから作り直す。対象サービスを先に止めるのは、
        # sidecar 無しで対象サービスだけが動く時間を作らないため。
        docker stop "$container" >/dev/null || {
            echo "dev-container: 'docker stop' failed for '${container}'" >&2
            exit 1
        }
        if [[ "${#siblings[@]}" -gt 0 ]]; then
            docker stop "${siblings[@]}" >/dev/null || {
                echo "dev-container: 'docker stop' failed for the project's other containers" >&2
                exit 1
            }
        fi

        # 起動順はサービス名を決め打ちせず「対象サービス以外 → 対象
        # サービス」で決める（host-tools はコンテナ名・サービス名を組み立
        # てない方針）。
        if [[ "${#siblings[@]}" -gt 0 ]]; then
            docker start "${siblings[@]}" >/dev/null || {
                echo "dev-container: 'docker start' failed for the project's other containers" >&2
                exit 1
            }
        fi
        docker start "$container" >/dev/null || {
            echo "dev-container: 'docker start' failed for '${container}'" >&2
            exit 1
        }

        # `devcontainer up` を使わないのは、既にあるコンテナに対しても
        # initializeCommand をホストで実行するため（@devcontainers/cli
        # 0.93.0）。workspace はコンテナ内のエージェントが書き換えられる。
        # stderr へ回すのは、CLI が結果の JSON を stdout に出すため（同版）。
        if ! devcontainer run-user-commands \
            --container-id "$container" \
            --workspace-folder "$local_folder" \
            --config "$config_file" \
            --skip-post-attach >&2; then
            echo "dev-container: 'devcontainer run-user-commands' failed for '${container}'" >&2
            exit 1
        fi

        # OUTPUT でなく INPUT の方針を見るのは、OUTPUT は layer が l3 で mode が
        # audit のとき、適用後も ACCEPT になるため。
        input_rules="$(docker exec -u root "$container" iptables -S INPUT)" || input_rules=""
        if ! grep -qx -- '-P INPUT DROP' <<<"$input_rules"; then
            echo "dev-container: the egress-guard firewall is not in place in '${container}'. Add \"postStartCommand\": \"sudo /usr/local/bin/init-project-firewall.sh\" to devcontainer.json and recreate the dev container with 'kt-dev-rebuild <workspace>'" >&2
            exit 1
        fi

        exit 0
        ;;

    # fd 1 IS the SSH transport -- see CONTRACT at the top of this file.
    stdio)
        # 停止中のコンテナは起動しない。起動は up
        # （kt-dev-up から呼ばれる）の役目にする。ここで
        # `docker start` を呼ぶと、firewall 適用も secret 注入も伴わない
        # dev container が起きてしまう。
        if [[ "$running" != "true" ]]; then
            echo "dev-container: dev container for '${project}' is not running. Start it on the host with 'kt-dev-up -p ${project}' (plus your usual -b/-H), then reconnect" >&2
            exit 1
        fi

        # Fail closed: 素通しすると sshd がパスワード認証へフォールバック
        # し、原因（secret が無い）から遠い症状になる。認可を求め直す代行も
        # しない（非対話の ssh 接続の裏で黙って認可を求めると応答できない
        # まま固まる）。
        if ! docker exec -u root "$container" test -f /run/secrets/SSH_AUTHORIZED_KEYS >/dev/null 2>&1; then
            echo "dev-container: secrets are not injected into dev container for '${project}'. Run 'kt-dev-up -p ${project}' on the host (plus your usual -b/-H), then reconnect" >&2
            exit 1
        fi

        exec docker exec \
            -i \
            -u root \
            "$container" \
            /usr/local/sbin/sshd-inetd
        ;;

    shell)
        # 停止中のコンテナは起動しない（stdio と同じ理由。上のコメント
        # 参照）。
        if [[ "$running" != "true" ]]; then
            echo "dev-container: dev container for '${project}' is not running. Start it on the host with 'kt-dev-up -p ${project}' (plus your usual -b/-H), then reconnect" >&2
            exit 1
        fi

        if [[ -n "$workspace" ]]; then
            exec docker exec \
                -it \
                -w "$workspace" \
                "$container" \
                zsh
        fi

        exec docker exec \
            -it \
            "$container" \
            zsh
        ;;
esac
