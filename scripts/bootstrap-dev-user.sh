#!/usr/bin/env bash
set -euo pipefail

VM_USER="${1:?usage: bootstrap-dev-user.sh <vm-user>}"
export HOME="/home/${VM_USER}"
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"

mkdir -p "$HOME/.local/bin" "$HOME/.config/agent-vm" "$HOME/projects"
touch "$HOME/.config/agent-vm/env"
chmod 600 "$HOME/.config/agent-vm/env"

if ! grep -q "agent-vm bootstrap" "$HOME/.bashrc"; then
  cat <<'EOF' >> "$HOME/.bashrc"

# >>> agent-vm bootstrap >>>
export PATH="$HOME/.local/bin:$PATH"
if command -v mise >/dev/null 2>&1; then
  eval "$(mise activate bash)"
fi
if [ -f "$HOME/.config/agent-vm/env" ]; then
  set -a
  source "$HOME/.config/agent-vm/env"
  set +a
fi
# <<< agent-vm bootstrap <<<
EOF
fi

if [ ! -x "$HOME/.local/bin/mise" ]; then
  curl -fsSL https://mise.run | sh
fi

"$HOME/.local/bin/mise" use --global node@lts

if ! command -v herdr >/dev/null 2>&1; then
  curl -fsSL https://herdr.dev/install.sh | sh
fi

if ! command -v claude >/dev/null 2>&1; then
  curl -fsSL https://claude.ai/install.sh | bash
fi

if ! command -v agy >/dev/null 2>&1; then
  curl -fsSL https://antigravity.google/cli/install.sh | bash
fi
