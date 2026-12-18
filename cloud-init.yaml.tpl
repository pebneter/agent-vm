#cloud-config
# Rendered at deploy time by scripts/deploy.sh.
# Placeholders: __VM_USER__, __VM_HOSTNAME__, __SSH_PUBLIC_KEY__, __TAILSCALE_AUTH_KEY__

hostname: __VM_HOSTNAME__
manage_etc_hosts: true

users:
  - name: __VM_USER__
    groups: [sudo, docker]
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    ssh_authorized_keys:
      - __SSH_PUBLIC_KEY__

ssh_pwauth: false
disable_root: true

package_update: true
package_upgrade: true

packages:
  - ca-certificates
  - curl
  - gnupg
  - git
  - unzip
  - jq
  - ripgrep
  - fd-find
  - tmux
  - ufw
  - fail2ban
  - build-essential
  - libpq-dev
  - libyaml-dev
  - libssl-dev
  - libreadline-dev
  - zlib1g-dev
  - libffi-dev
  - pkg-config

write_files:
  - path: /etc/ssh/sshd_config.d/99-hardening.conf
    permissions: "0644"
    content: |
      PermitRootLogin no
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      PubkeyAuthentication yes

  - path: /etc/sysctl.d/99-swap.conf
    permissions: "0644"
    content: |
      vm.swappiness=10

  - path: /usr/local/sbin/bootstrap-dev-user.sh
    permissions: "0755"
    content: |
__BOOTSTRAP_DEV_USER_SH__

runcmd:
  # 1. Configure 4 GB swapfile
  - |
    if [ ! -f /swapfile ]; then
      fallocate -l 4G /swapfile
      chmod 600 /swapfile
      mkswap /swapfile
      swapon /swapfile
      echo '/swapfile none swap sw 0 0' >> /etc/fstab
      sysctl -p /etc/sysctl.d/99-swap.conf
    fi

  # 2. Reload SSH hardening
  - systemctl reload ssh || systemctl restart ssh

  # 3. Install Docker Engine + Compose plugin
  - |
    if ! command -v docker >/dev/null 2>&1; then
      curl -fsSL https://get.docker.com | sh
      usermod -aG docker __VM_USER__
    fi

  # 4. Install GitHub CLI (gh)
  - |
    if ! command -v gh >/dev/null 2>&1; then
      mkdir -p -m 755 /etc/apt/keyrings
      curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
      chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
      echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | tee /etc/apt/sources.list.d/github-cli.list >/dev/null
      apt-get update
      apt-get install -y gh
    fi

  # 5. Install Heroku CLI
  - |
    if ! command -v heroku >/dev/null 2>&1; then
      curl -fsSL https://cli-assets.heroku.com/install.sh | sh
    fi

  # 6. Install and join Tailscale
  - |
    if ! command -v tailscale >/dev/null 2>&1; then
      curl -fsSL https://tailscale.com/install.sh | sh
    fi
    tailscale up --auth-key="__TAILSCALE_AUTH_KEY__" --hostname="__VM_HOSTNAME__"
    tailscale set --auto-update

  # 7. Enable UFW: allow Tailscale traffic only (Hetzner firewall also blocks public ports)
  - ufw --force reset
  - ufw default deny incoming
  - ufw default allow outgoing
  - ufw allow in on tailscale0
  - ufw allow 41641/udp
  - ufw --force enable

  # 7. Run per-user dev tooling bootstrap as __VM_USER__ and expose CLIs in /usr/local/bin
  - su - __VM_USER__ -c "/usr/local/sbin/bootstrap-dev-user.sh '__VM_USER__'"
  - |
    for b in herdr herdr-core hc claude agy; do
      [ -e "/home/__VM_USER__/.local/bin/${b}" ] && ln -sf "/home/__VM_USER__/.local/bin/${b}" "/usr/local/bin/${b}" || true
    done
