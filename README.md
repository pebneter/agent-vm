# agent-vm

Scripted, disposable Hetzner Cloud development VM for running **Herdr (`herdr-core` / `hc`)**, **Claude Code**, **Antigravity CLI (`agy`)**, and personal project workloads (Docker, `mise`, Postgres/Redis, etc.) from your Mac or iPhone over **Tailscale**.

## Architecture

```mermaid
flowchart LR
    subgraph Devices["Your Devices (Anywhere)"]
        Mac["MacBook (Herdr App / hc CLI / 1Password)"]
        Phone["iPhone (Herdr iOS App)"]
    end

    subgraph Setup["Local Setup Scripts (Mac)"]
        Deploy["deploy.sh (hcloud + cloud-init)"]
        Secrets["sync-secrets.sh (op inject via Touch ID)"]
    end

    subgraph Hetzner["Hetzner Cloud VM (Ubuntu 24.04)"]
        FW["Hetzner Firewall + UFW (Block Public Ports, Tailscale Only)"]
        TS["Tailscale (tailscale0)"]
        Core["herdr-core / hc (Persistent Sessions)"]
        Agents["AI CLIs (Claude Code + agy)"]
        Stack["Dev Stack (Docker + mise + Projects)"]
    end

    Mac -- "Tailscale Mesh + SSH" --> FW
    Phone -- "Tailscale Mesh + SSH" --> FW
    FW --> TS
    TS --> Core
    Core --> Agents
    Agents --> Stack

    Deploy -- "Provision VM" --> Hetzner
    Secrets -- "Push Scoped .env & Tokens over Tailscale" --> Core
```

## Prerequisites (on your Mac)

```bash
brew install hcloud 1password-cli
```

Also install:
- **Tailscale** (macOS app or CLI)
- **Herdr** (`curl -fsSL https://herdr.dev/install.sh | sh`)

## One-Time Setup

1. **Hetzner Cloud CLI**
   Create a Read & Write API token in the Hetzner Cloud Console, then run:
   ```bash
   hcloud context create agent-vm
   ```

2. **1Password Vault (`Agent VM`)**
   Create a dedicated vault named **`Agent VM`** in your existing 1Password account with:
   - `Agent VM SSH` item (SSH Key) → used automatically by 1Password's SSH Agent locally and read via `OP_SSH_PUBKEY_REF` during deploys
   - `Tailscale` item → `auth-key` field (a **single-use** Tailscale auth key from Tailscale Admin → Settings → Keys: Reusable off, Ephemeral off, Pre-approved on if you use device approval, 1 day expiration)
   - `GitHub` item → `token` *(optional fine-grained PAT if agents should push/PR autonomously)*
   - Per-project items (e.g., `My App Dev` for `.env.dev` values)

3. **Local Config & Secret Templates**
   ```bash
   cp config.env.example config.env
   cp env/agent.env.tpl.example env/agent.env.tpl
   cp env/projects/my-app.env.dev.tpl.example env/projects/my-app.env.dev.tpl
   ```
   Edit `config.env` and the `.tpl` files with your exact `op://Agent VM/...` references (these `.env.tpl` files are gitignored).

## Usage

Each new VM needs a fresh Tailscale auth key. Generate one and update the `Tailscale` item in 1Password before running `deploy.sh` or `bootstrap-existing.sh`.

### Create / Boot the VM (new server via `hcloud`)
```bash
./scripts/deploy.sh
```
This ensures the `tailscale-only` Hetzner firewall (blocking all inbound TCP except Tailscale UDP `41641`) and SSH key exist, renders `cloud-init.yaml.tpl` with your Tailscale auth key from 1Password, creates the VM, and waits for `cloud-init` to finish over Tailscale SSH.

### Or Bootstrap an Already-Created Plain Ubuntu Server
If you already created a plain Ubuntu server in the Hetzner Cloud Console with your SSH public key:
```bash
./scripts/bootstrap-existing.sh <VM_PUBLIC_IP>
```
This provisions `dev`, 4 GB swap, Docker, `gh`, Tailscale, `mise`, Node LTS, `herdr`, Claude Code, Antigravity CLI (`agy`), SSH hardening, and UFW over your initial `root` SSH session. Afterwards, attach the `tailscale-only` firewall in Hetzner Console (or via `hcloud`).

### Sync Secrets & Agent Credentials
```bash
./scripts/sync-secrets.sh
```
Uses `op inject` locally on your Mac (via Touch ID) to stream your rendered env files over Tailscale SSH to the VM—no 1Password credentials ever live on the VM.

For **Claude Code** (`claude`) and **Antigravity CLI** (`agy`), authenticate via interactive login directly on the VM (rather than `CLAUDE_CODE_OAUTH_TOKEN` or API keys) so they use your subscriptions and Claude Code supports remote-control from the Claude app.

### Connect with Herdr
```bash
# Add the VM to your local herdr-core (hc) & Herdr Desktop / iOS stack:
hc machine add dev@agent-vm
hc ls --table
hc attach agent-vm/<terminal-id>
```
Or add `agent-vm` in the **Herdr Desktop** / **Herdr iOS** apps over Tailscale SSH.

### Tear Down / Re-deploy
```bash
./scripts/teardown.sh
```
Remove the old `agent-vm` device in Tailscale Admin → Machines so the new VM can reuse its hostname, and store a fresh auth key in 1Password. Then run:
```bash
./scripts/deploy.sh
./scripts/sync-secrets.sh
```

## Notes
- **Why a single-use Tailscale key:** `deploy.sh` passes the key to the VM through Hetzner user data, which stays readable from inside the VM. A used single-use key can't add more devices to your tailnet.
- **Tailscale isolation (recommended):** Tag the VM (`tag:agent-vm`) in Tailscale Admin and restrict ACLs so `autogroup:member` can reach `tag:agent-vm:22,3000`, preventing the VM from initiating connections back to your Mac or phone. Enable **Device approval** in Tailscale Settings and generate pre-authorized single-use auth keys with `tag:agent-vm` attached.
- **Sizing:** `config.env.example` defaults to `cx23` (2 vCPU, 4 GB RAM, 40 GB NVMe, plus 4 GB swap). Change `SERVER_TYPE="cx33"` in `config.env` if you run heavy parallel test suites across multiple worktrees.
- **Public SSH is disabled:** Both Hetzner's firewall and UFW block inbound port 22 on the public interface; SSH is only reachable over `tailscale0`. If Tailscale ever fails to join during boot, use the Hetzner Console web VNC to inspect `/var/log/cloud-init-output.log`.
