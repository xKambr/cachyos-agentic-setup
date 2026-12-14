# CachyOS + KDE Plasma 6 Agentic Workstation Setup

Idempotent post-install provisioning script for a **CachyOS + KDE Plasma 6** desktop, tailored for an **AMD Ryzen 5 3600**, **Intel Arc B580 (12 GB)**, **16 GB RAM**, and a **Google AI Pro** subscription (using Google Antigravity CLI + KDE Plasma MCP control, with no local LLM/Ollama bloat).

## What It Sets Up

- **Intel Arc B580 Vulkan & Gaming Stack:** Installs `vulkan-intel`, `vulkan-tools`, and `lib32-vulkan-intel` first (before gaming metapackages so `--noconfirm` selects Intel Mesa ANV), plus `cachyos-gaming-meta` and `cachyos-gaming-applications`.
- **Google Antigravity CLI (`agy`):** Installs the native Linux CLI binary into `~/.local/bin/agy` for use with Google AI Pro (`Gemini 4 Neon`, `Carbon`, `Hydrogen`, and `Orchestrator`).
- **KDE Plasma 6 MCP Control (`plasma-mcp`):** Installs `plasma-mcp` (and optional `kde-customizer`) via `uv` and registers it in `~/.gemini/config/mcp_config.json` so `agy` can inspect/modify windows, panels, shortcuts, displays, audio, power profiles, and themes via KDE's native D-Bus/KConfig APIs with dry-run previews and undo.
- **Global Agent Rules & Skills (`~/.gemini/config/`):**
  - `AGENTS.md`: Hardware-aware CachyOS (`x86_64_v3`), KDE Plasma 6 Wayland, Arc B580 (`xe` + ANV), `pacman`, and Snapper safety rules.
  - Core skills (embedded): `skills/diagnose-crash/SKILL.md` and `skills/cachyos-maintenance/SKILL.md`.
  - Extra modular skills (`skills/`): `gaming-triage`, `cachyos-security`, and `dotfiles-sync` are installed automatically (from local `skills/` when running from a cloned repo, or fetched via `curl` during standalone runs; skip with `--no-extra-skills`).
- **Shell Integration & Hotkey:**
  - `~/Work` default workspace + `~/.local/bin/agy-launch` wrapper.
  - `~/.config/fish/conf.d/90-agentic.fish` helper functions: `a`, `ap`, `ask`, `diagnose-crash`, `snap-now`.
  - `~/.bashrc` `PATH` drop-in for `~/.local/bin`.
  - `~/.local/share/applications/agy-agent.desktop` + **`Meta+Ctrl+A`** global shortcut in KDE Plasma 6 (`kglobalshortcutsrc`).
- **Snapper Baseline:** Creates a `cachyos-agentic-clean-baseline` Btrfs snapshot at the end so you can roll back cleanly at boot.

## Pre-Install Checklist

1. **BIOS (AM4 + Intel Arc B580):**
   - Enable **Resizable BAR (ReBAR)** and **Above 4G Decoding**.
   - Disable **CSM** (pure UEFI boot).
2. **CachyOS Calamares Installer:**
   - **Desktop:** KDE Plasma
   - **Filesystem:** Btrfs (enables Snapper, `snap-pac`, and zram)
   - **Bootloader:** **Limine** or **GRUB** (for bootable snapshot entries)

## Fresh-Install Usage

Standalone single-file run (downloads extra modular skills automatically if online):

```bash
curl -fsSLO https://raw.githubusercontent.com/xKambr/cachyos-agentic-setup/main/cachyos-agentic-setup.sh
chmod +x cachyos-agentic-setup.sh
./cachyos-agentic-setup.sh
```

Or clone the full repository (uses local `skills/` and gives access to `addons/` and `tests/`):

```bash
git clone https://github.com/xKambr/cachyos-agentic-setup.git
cd cachyos-agentic-setup
./cachyos-agentic-setup.sh
```

### CLI Options

| Flag | Effect |
| :--- | :--- |
| `--no-gaming` | Skip `cachyos-gaming-meta`, `cachyos-gaming-applications`, and `lib32-vulkan-intel` |
| `--no-theming` | Skip optional `kde-customizer` install (`plasma-mcp` theme tools) |
| `--no-snapshot` | Skip creating the baseline Snapper snapshot at the end |
| `--no-extra-skills` | Skip installing extra modular skills (`gaming-triage`, `cachyos-security`, `dotfiles-sync`) |
| `--force` | Continue even if `/etc/os-release` does not identify CachyOS |
| `-h`, `--help` | Show help and exit |

## Post-Run Verification

1. **Log out and log back in (or reboot)** so Plasma 6 Wayland activates `Meta+Ctrl+A` and your updated `PATH`.
2. Press **`Meta+Ctrl+A`** (or run `agy` in Konsole) and sign in with **Continue with Google** (Google AI Pro).
3. Inside `agy`:
   - Run `/model` and choose **Orchestrator** or **Gemini 4 Neon**.
   - Run `/mcp` and verify **`plasma`** shows as connected.

## Modular Skills (`skills/`)

Installed automatically into `~/.gemini/config/skills/` (unless `--no-extra-skills` is passed):

- [`skills/gaming-triage/SKILL.md`](skills/gaming-triage/SKILL.md) — Troubleshoot Steam/Proton/Lutris/Heroic/Gamescope/MangoHud on Intel Arc B580 (`xe` + Mesa ANV), ReBAR, `lib32-vulkan-intel`, DXVK/`vkd3d-proton`, shader caches, PipeWire audio crackle, and kernel `xe`/OOM resets.
- [`skills/cachyos-security/SKILL.md`](skills/cachyos-security/SKILL.md) — Audit open ports (`ss -tulpn`), configure `ufw`, conditionally harden `sshd`, review AUR PKGBUILDs (`shelly` or manual), check `libsecret`/KWallet hygiene, and snapshot before changes.
- [`skills/dotfiles-sync/SKILL.md`](skills/dotfiles-sync/SKILL.md) — Sync `~/.gemini/config/`, `fish` drop-ins, selective KDE Plasma 6 configs, and `pacman -Qqen`/`-Qqm` package lists cleanly while excluding OAuth tokens, keyrings, transcripts, and caches.

## Optional Add-Ons (`addons/`)

Run any add-on directly from a cloned repo or fetch it standalone via `curl`:

- [`addons/install-local-ai.sh`](addons/install-local-ai.sh) — Installs `ollama`, `ollama-vulkan`, and `opencode`, tunes Ollama for Arc B580 (12 GB VRAM, 64K context, 2-minute `OLLAMA_KEEP_ALIVE` auto-unload for gaming), pulls `gemma4:12b` (override with `--model <tag>`, `--no-pull`, `--no-opencode`), and adds `al` / `game-ready` fish helpers in `91-local-ai.fish`.
- [`addons/install-kwin-gui-mcp.sh`](addons/install-kwin-gui-mcp.sh) — Installs `kwin-mcp` via `uv` (supports `--from <url>`) and safely merges `.mcpServers.kwin` into `~/.gemini/config/mcp_config.json` without clobbering `plasma`.
- [`addons/export-setup-bundle.sh`](addons/export-setup-bundle.sh) — Read-only, zero-sudo backup helper that exports `pacman -Qqen`/`-Qqem` lists, `AGENTS.md`, `skills/`, `fish/conf.d/`, `agy-agent.desktop`, and `mcp_config.json` (redacting all `env`/`headers` values via `jq`) to `~/cachyos-backup-<YYYYMMDD>` (or `--out <dir>`).

```bash
# Example: run an add-on from a cloned repo
./addons/export-setup-bundle.sh --out ~/cachyos-backup

# Example: fetch and run an add-on standalone
curl -fsSLO https://raw.githubusercontent.com/xKambr/cachyos-agentic-setup/main/addons/install-kwin-gui-mcp.sh
chmod +x install-kwin-gui-mcp.sh
./install-kwin-gui-mcp.sh
```

## Automated Test Suite (`tests/`)

Run the Dockerized test suite (`tests/Dockerfile`, `tests/run-tests.sh`, and `tests/mocks/`) to validate syntax, linting, and end-to-end execution as a non-root user without modifying your host system:

```bash
./tests/run-tests.sh
```

The suite verifies `bash -n` and `shellcheck` across `cachyos-agentic-setup.sh`, `tests/run-tests.sh`, `tests/mocks/*`, and `addons/*.sh`; `fish -n` and interactive loading on `90-agentic.fish`; `desktop-file-validate` on `agy-agent.desktop`; Vulkan-before-gaming `pacman` order; `jq` `mcp_config.json` merging/recovery; idempotent re-runs and `.bak` handling; local vs. standalone/offline `curl` extra-skill installs; CLI flags; and root/non-CachyOS refusals.
