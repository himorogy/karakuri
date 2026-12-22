#!/usr/bin/env bash
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

bash "$SCRIPT_DIR/shim.test.sh"
bash "$SCRIPT_DIR/entrypoint.test.sh"
bash "$SCRIPT_DIR/secrets-ingest.test.sh"
bash "$SCRIPT_DIR/karakuri-context.test.sh"
bash "$SCRIPT_DIR/git-credential.test.sh"

# スキャナと pre-commit hook の実体は packages/env-guard にあるが、焼き込まれた
# hook がこのイメージの一部として動くため、テストもここに並べる。
bash "$SCRIPT_DIR/env-guard.test.sh"
bash "$SCRIPT_DIR/hook.test.sh"

# 出荷物の記号検査。棚卸しを一度やっても次に書けば戻るので、検査として置いている。
bash "$SCRIPT_DIR/shipped-symbols.test.sh"

bash "$SCRIPT_DIR/distributed-file-modes.test.sh"

bash "$SCRIPT_DIR/prod-compose-template.test.sh"
