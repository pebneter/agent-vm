#!/usr/bin/env bash
# Shared helpers for agent-vm scripts.

load_config() {
  local root_dir="$1"
  local config_file="${root_dir}/config.env"
  if [[ -f "$config_file" ]]; then
    # shellcheck disable=SC1090
    source "$config_file"
  else
    # shellcheck disable=SC1091
    source "${root_dir}/config.env.example"
  fi
}

require_cmds() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "Error: required command '$cmd' not found." >&2
      exit 1
    fi
  done
}

resolve_ssh_pubkey() {
  if [[ -n "${OP_SSH_PUBKEY_REF:-}" ]]; then
    op read "$OP_SSH_PUBKEY_REF"
    return 0
  fi

  if [[ -n "${LOCAL_SSH_PUBKEY:-}" && -f "$LOCAL_SSH_PUBKEY" ]]; then
    cat "$LOCAL_SSH_PUBKEY"
    return 0
  fi

  echo "Error: set OP_SSH_PUBKEY_REF or provide a valid LOCAL_SSH_PUBKEY file." >&2
  exit 1
}
