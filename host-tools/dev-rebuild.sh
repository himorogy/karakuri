#!/usr/bin/env bash
set -euo pipefail

# `devcontainer up` はワークスペースの `initializeCommand` をホストで実行し、
# `--remove-existing-container` を付けても変わらない（@devcontainers/cli 0.93.0）。
# それでも `up` を使うのは、コンテナを作る処理がここにしか無いため。
# `initializeCommand` を検査しないのは、ホストのどこを mount するかも
# ワークスペースの内容で決まり、そこだけを見ても塞げないため。

usage() {
    cat >&2 <<'USAGE'
Usage:
  kt-dev-rebuild [--no-cache] [<workspace>]

Creates the dev container of <workspace> (default: the current directory),
removing the existing one first.

  --no-cache  build the image without the cache

Read the diff of .devcontainer/ first: rebuilding trusts what is in it now,
and it can run commands on this host. Running work in the container stops, and
files that are neither in a volume nor in the workspace are lost.
USAGE
}

no_cache=""
workspace="."
workspace_given=""

while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --no-cache)
            no_cache=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "dev-rebuild: unknown option: $1" >&2
            usage
            exit 1
            ;;
        *)
            if [[ -n "$workspace_given" ]]; then
                echo "dev-rebuild: unexpected argument: $1" >&2
                usage
                exit 1
            fi
            workspace="$1"
            workspace_given=1
            ;;
    esac
    shift
done

if [[ ! -d "$workspace" ]]; then
    echo "dev-rebuild: workspace directory not found: '${workspace}'" >&2
    exit 1
fi

if ! command -v devcontainer >/dev/null 2>&1; then
    echo "dev-rebuild: the devcontainer CLI is not on PATH. Install it with 'npm install -g --ignore-scripts @devcontainers/cli@0.93.0' (needs Node 22.12 or later), then try again" >&2
    exit 1
fi

if command -v cygpath >/dev/null 2>&1; then
    folder="$(cygpath -am "$workspace")"
else
    folder="$(CDPATH='' cd -- "$workspace" && pwd)"
fi

# macOS 標準の bash 3.2 は `set -u` のもとで空の配列の展開がエラーになるので、
# 配列は空にならない形で組み立てる。
cli_argv=(up --remove-existing-container --workspace-folder "$folder")
[[ -z "$no_cache" ]] || cli_argv+=(--build-no-cache)

if ! devcontainer "${cli_argv[@]}"; then
    echo "dev-rebuild: 'devcontainer up' failed for '${folder}'" >&2
    exit 1
fi

echo "dev-rebuild: the dev container was created without secrets. Run 'kt-dev-up -p <compose-project>' (plus your usual -b/-H/-s) next" >&2
