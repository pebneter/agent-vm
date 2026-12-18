#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

load_config "$ROOT_DIR"
require_cmds op ssh

TARGET="${VM_USER}@${VM_NAME}"

AGENT_TPL="${ROOT_DIR}/env/agent.env.tpl"
if [[ -f "$AGENT_TPL" ]]; then
  echo "==> Injecting agent environment into ${TARGET}:~/.config/agent-vm/env..."
  op inject -i "$AGENT_TPL" | ssh "$TARGET" "mkdir -p ~/.config/agent-vm && cat > ~/.config/agent-vm/env && chmod 600 ~/.config/agent-vm/env"

  echo "==> Configuring gh CLI & Heroku auth if tokens are present..."
  ssh "$TARGET" 'bash -lc "
    set -a
    source ~/.config/agent-vm/env
    set +a
    if [ -n \"\${GH_TOKEN:-}\" ]; then
      token=\"\$GH_TOKEN\"
      printf \"%s\" \"\$token\" | env -u GH_TOKEN gh auth login --with-token
      gh auth setup-git
      gh auth status
    fi
    if [ -n \"\${HEROKU_API_KEY:-}\" ]; then
      heroku_user=\"app\"
      if command -v heroku >/dev/null 2>&1; then
        heroku_user=\"\$(heroku auth:whoami 2>/dev/null || echo app)\"
      fi
      cat > ~/.netrc <<NETRC
machine api.heroku.com
  login \${heroku_user}
  password \${HEROKU_API_KEY}
machine git.heroku.com
  login \${heroku_user}
  password \${HEROKU_API_KEY}
NETRC
      chmod 600 ~/.netrc
      echo \"Configured Heroku .netrc for \${heroku_user}\"
    fi
  "'
else
  echo "Skipping env/agent.env.tpl (not found)."
fi

shopt -s nullglob
for tpl in "${ROOT_DIR}"/env/projects/*.tpl; do
  base="$(basename "$tpl" .tpl)"
  # Supports <project>.env or <project>.env.dev
  project="${base%%.*}"
  env_filename=".${base#*.}"

  echo "==> Injecting ${base} into ${TARGET}:~/projects/${project}/${env_filename}..."
  op inject -i "$tpl" | ssh "$TARGET" "mkdir -p ~/projects/${project} && cat > ~/projects/${project}/${env_filename} && chmod 600 ~/projects/${project}/${env_filename}"
done
shopt -u nullglob

echo "==> Done syncing secrets."
