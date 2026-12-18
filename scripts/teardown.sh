#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

load_config "$ROOT_DIR"
require_cmds hcloud

echo "==> Deleting Hetzner server '$VM_NAME'..."
hcloud server delete "$VM_NAME"
echo "==> Deleted '$VM_NAME'."
