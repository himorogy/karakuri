#!/usr/bin/env bash
set -euo pipefail

# ~/.ssh/config の ProxyCommand に書かれた `dock.sh ... --stdio` を切らさないための
# 旧名の受け口。host-tools-v3.0.0 の次のメジャー版で消す。
# fd 1 と stdin は SSH の通信そのもの（dev-container.sh の CONTRACT）。

stdio=0
args=(stdio)
for arg in "$@"; do
    if [[ "$arg" == "--stdio" ]]; then
        stdio=1
    else
        args+=("$arg")
    fi
done

if [[ "$stdio" -eq 0 ]]; then
    echo "dock.sh: this was renamed to dev-container.sh and only relays '--stdio'. Use 'kt-dev-up' (start) and 'kt-dev-shell' (enter)" >&2
    exit 1
fi

# `readlink -f` を持たない環境でも動くよう、symlink は1段ずつ辿る。
self="${BASH_SOURCE[0]}"
while [[ -L "$self" ]]; do
    link="$(readlink "$self")"
    case "$link" in
        /*) self="$link" ;;
        *) self="$(dirname "$self")/${link}" ;;
    esac
done
target="$(dirname "$self")/dev-container.sh"

# dock.sh が複製されていると、元の場所は辿れない。
if [[ ! -f "$target" ]]; then
    echo "dock.sh: dev-container.sh is not next to this file. In ~/.ssh/config, change ProxyCommand to '<path to host-tools>/dev-container.sh stdio -p %h' (keep your own -p value if it is not %h, and -s if you use it)" >&2
    exit 1
fi

echo "dock.sh: this was renamed. In ~/.ssh/config, change ProxyCommand to '${target} stdio -p %h' (keep your own -p value if it is not %h, and -s if you use it)" >&2

exec "$target" "${args[@]}"
