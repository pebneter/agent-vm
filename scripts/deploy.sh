#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

load_config "$ROOT_DIR"
require_cmds hcloud op python3 ssh

SSH_PUBLIC_KEY="$(resolve_ssh_pubkey)"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PUBKEY_FILE="${TMP_DIR}/id.pub"
printf '%s\n' "$SSH_PUBLIC_KEY" > "$PUBKEY_FILE"

echo "==> Ensuring Hetzner SSH key '$HCLOUD_SSH_KEY_NAME' exists..."
if ! hcloud ssh-key describe "$HCLOUD_SSH_KEY_NAME" >/dev/null 2>&1; then
  hcloud ssh-key create --name "$HCLOUD_SSH_KEY_NAME" --public-key-from-file "$PUBKEY_FILE"
fi

echo "==> Ensuring Hetzner firewall '$HCLOUD_FIREWALL_NAME' exists..."
if ! hcloud firewall describe "$HCLOUD_FIREWALL_NAME" >/dev/null 2>&1; then
  hcloud firewall create --name "$HCLOUD_FIREWALL_NAME"
  hcloud firewall add-rule "$HCLOUD_FIREWALL_NAME" \
    --direction in \
    --protocol udp \
    --port 41641 \
    --source-ips 0.0.0.0/0 \
    --source-ips ::/0 \
    --description "Tailscale WireGuard"
fi

echo "==> Reading Tailscale auth key from 1Password..."
TAILSCALE_AUTH_KEY="$(op read "$OP_TAILSCALE_AUTHKEY_REF")"

RENDERED_CLOUD_INIT="${TMP_DIR}/cloud-init.yaml"
export VM_USER VM_NAME SSH_PUBLIC_KEY TAILSCALE_AUTH_KEY
python3 - <<'PY' "${ROOT_DIR}/cloud-init.yaml.tpl" "${ROOT_DIR}/scripts/bootstrap-dev-user.sh" "$RENDERED_CLOUD_INIT"
import os, sys

src, user_script, dst = sys.argv[1], sys.argv[2], sys.argv[3]
with open(src, "r", encoding="utf-8") as f:
    content = f.read()
with open(user_script, "r", encoding="utf-8") as f:
    indented_user_script = "\n".join(
        ("      " + line) if line else ""
        for line in f.read().splitlines()
    )

replacements = {
    "__BOOTSTRAP_DEV_USER_SH__": indented_user_script,
    "__VM_USER__": os.environ["VM_USER"],
    "__VM_HOSTNAME__": os.environ["VM_NAME"],
    "__SSH_PUBLIC_KEY__": os.environ["SSH_PUBLIC_KEY"].strip(),
    "__TAILSCALE_AUTH_KEY__": os.environ["TAILSCALE_AUTH_KEY"].strip(),
}
for k, v in replacements.items():
    content = content.replace(k, v)

with open(dst, "w", encoding="utf-8") as f:
    f.write(content)
PY

echo "==> Creating Hetzner server '$VM_NAME' ($SERVER_TYPE in $LOCATION)..."
hcloud server create \
  --name "$VM_NAME" \
  --type "$SERVER_TYPE" \
  --image "$IMAGE" \
  --location "$LOCATION" \
  --ssh-key "$HCLOUD_SSH_KEY_NAME" \
  --firewall "$HCLOUD_FIREWALL_NAME" \
  --user-data-from-file "$RENDERED_CLOUD_INIT"

echo "==> Waiting for '$VM_NAME' to become reachable via Tailscale SSH..."
for _ in $(seq 1 60); do
  if ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "${VM_USER}@${VM_NAME}" "true" >/dev/null 2>&1; then
    echo "==> Connected! Waiting for cloud-init to complete..."
    ssh "${VM_USER}@${VM_NAME}" "cloud-init status --wait"
    echo "==> VM '$VM_NAME' is ready. Next, run: ./scripts/sync-secrets.sh"
    exit 0
  fi
  sleep 5
done

echo "Error: timed out waiting for Tailscale SSH on '${VM_USER}@${VM_NAME}'." >&2
echo "Check Tailscale status or Hetzner Console VNC (/var/log/cloud-init-output.log)." >&2
exit 1
