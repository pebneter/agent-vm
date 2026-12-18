#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <vm-public-ip>" >&2
  exit 1
fi

VM_HOST="$1"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

load_config "$ROOT_DIR"
require_cmds op ssh scp

echo "==> Reading Tailscale auth key from 1Password..."
TAILSCALE_AUTH_KEY="$(op read "$OP_TAILSCALE_AUTHKEY_REF")"

echo "==> Copying user bootstrap script to root@${VM_HOST}..."
scp -o StrictHostKeyChecking=accept-new \
  "${ROOT_DIR}/scripts/bootstrap-dev-user.sh" \
  "root@${VM_HOST}:/tmp/bootstrap-dev-user.sh"

echo "==> Provisioning Ubuntu server (this may take 2-3 minutes)..."
ssh -o StrictHostKeyChecking=accept-new "root@${VM_HOST}" \
  "VM_USER=$(printf '%q' "$VM_USER") VM_NAME=$(printf '%q' "$VM_NAME") TAILSCALE_AUTH_KEY=$(printf '%q' "$TAILSCALE_AUTH_KEY") bash -s" <<'REMOTE'
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
hostnamectl set-hostname "$VM_NAME"

# 1. System packages
apt-get update
apt-get upgrade -y
apt-get install -y \
  ca-certificates curl gnupg git unzip jq ripgrep fd-find tmux ufw fail2ban \
  build-essential libpq-dev libyaml-dev libssl-dev libreadline-dev zlib1g-dev \
  libffi-dev pkg-config

# 2. 4 GB swapfile
if [ ! -f /swapfile ]; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
  printf 'vm.swappiness=10\n' > /etc/sysctl.d/99-swap.conf
  sysctl -p /etc/sysctl.d/99-swap.conf
fi

# 3. Docker Engine + Compose plugin
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi

# 4. Create dev user and copy authorized SSH keys from root
if ! id "$VM_USER" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G sudo,docker "$VM_USER"
else
  usermod -aG sudo,docker "$VM_USER"
fi
passwd -l "$VM_USER" >/dev/null 2>&1 || true
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$VM_USER" > "/etc/sudoers.d/90-${VM_USER}"
chmod 440 "/etc/sudoers.d/90-${VM_USER}"

mkdir -p "/home/${VM_USER}/.ssh"
cp /root/.ssh/authorized_keys "/home/${VM_USER}/.ssh/authorized_keys"
chown -R "${VM_USER}:${VM_USER}" "/home/${VM_USER}/.ssh"
chmod 700 "/home/${VM_USER}/.ssh"
chmod 600 "/home/${VM_USER}/.ssh/authorized_keys"

# 5. GitHub CLI (gh)
if ! command -v gh >/dev/null 2>&1; then
  mkdir -p -m 755 /etc/apt/keyrings
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
  chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  apt-get update
  apt-get install -y gh
fi

# 6. Heroku CLI
if ! command -v heroku >/dev/null 2>&1; then
  curl -fsSL https://cli-assets.heroku.com/install.sh | sh
fi

# 7. Tailscale
if ! command -v tailscale >/dev/null 2>&1; then
  curl -fsSL https://tailscale.com/install.sh | sh
fi
tailscale up --auth-key="$TAILSCALE_AUTH_KEY" --hostname="$VM_NAME"
tailscale set --auto-update

# 8. Per-user dev tools (mise, Node LTS, herdr, claude, agy)
install -m 0755 /tmp/bootstrap-dev-user.sh /usr/local/sbin/bootstrap-dev-user.sh
rm -f /tmp/bootstrap-dev-user.sh
su - "$VM_USER" -c "/usr/local/sbin/bootstrap-dev-user.sh '$VM_USER'"
for b in herdr herdr-core hc claude agy; do
  [ -e "/home/${VM_USER}/.local/bin/${b}" ] && ln -sf "/home/${VM_USER}/.local/bin/${b}" "/usr/local/bin/${b}" || true
done

# 8. Harden SSH and lock down firewall to Tailscale only
cat <<'SSHD' > /etc/ssh/sshd_config.d/99-hardening.conf
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
SSHD
systemctl reload ssh || systemctl restart ssh

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow in on tailscale0
ufw allow 41641/udp
ufw --force enable
REMOTE

echo "==> Done! Verify Tailscale SSH with: ssh ${VM_USER}@${VM_NAME}"
echo "==> Then run: ./scripts/sync-secrets.sh"
