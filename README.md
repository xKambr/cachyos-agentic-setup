# CachyOS + KDE Plasma 6 Agentic Workstation Setup

Idempotent post-install provisioning script for a **CachyOS + KDE Plasma 6** desktop, tailored for an **AMD Ryzen 5 3600**, **Intel Arc B580 (12 GB)**, **16 GB RAM**, and a **Google AI Pro** subscription (using Google Antigravity CLI + KDE Plasma MCP control, with no local LLM/Ollama bloat).

## What It Sets Up

- **Intel Arc B580 Vulkan & Gaming Stack:** Installs `vulkan-intel`, `vulkan-tools`, and `lib32-vulkan-intel` first (before gaming metapackages so `--noconfirm` selects Intel Mesa ANV), plus `cachyos-gaming-meta` and `cachyos-gaming-applications`.
- **Google Antigravity CLI (`agy`):** Installs the native Linux CLI binary into `~/.local/bin/agy` for use with Google AI Pro (`Gemini 4 Neon`, `Carbon`, `Hydrogen`, and `Orchestrator`).
- **KDE Plasma 6 MCP Control (`plasma-mcp`):** Installs `plasma-mcp` (and optional `kde-customizer`) via `uv` and registers it in `~/.gemini/config/mcp_config.json` so `agy` can inspect/modify windows, panels, shortcuts, displays, audio, power profiles, and themes via KDE's native D-Bus/KConfig APIs with dry-run previews and undo.
- **Global Agent Rules & Skills (`~/.gemini/config/`):**
  - `AGENTS.md`: Hardware-aware CachyOS (`x86_64_v3`), KDE Plasma 6 Wayland, Arc B580 (`xe` + ANV), `pacman`, and Snapper safety rules.
  - `skills/diagnose-crash/SKILL.md`: Crash/coredump/journal/GPU triage workflow.
  - `skills/cachyos-maintenance/SKILL.md`: Safe rolling update, Snapper snapshot, cache cleanup, and Arc B580 health check workflow.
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

## Fresh-Install Usage (Private Repository)

Because this repository is **private**, authenticate with `gh` (or SSH) rather than an unauthenticated `curl`:

```bash
sudo pacman -S --needed github-cli
gh auth login
gh repo clone xKambr/cachyos-agentic-setup
cd cachyos-agentic-setup
./cachyos-agentic-setup.sh
```

### CLI Options

| Flag | Effect |
| :--- | :--- |
| `--no-gaming` | Skip `cachyos-gaming-meta`, `cachyos-gaming-applications`, and `lib32-vulkan-intel` |
| `--no-theming` | Skip optional `kde-customizer` install (`plasma-mcp` theme tools) |
| `--no-snapshot` | Skip creating the baseline Snapper snapshot at the end |
| `--force` | Continue even if `/etc/os-release` does not identify CachyOS |
| `-h`, `--help` | Show help and exit |

## Post-Run Verification

1. **Log out and log back in (or reboot)** so Plasma 6 Wayland activates `Meta+Ctrl+A` and your updated `PATH`.
2. Press **`Meta+Ctrl+A`** (or run `agy` in Konsole) and sign in with **Continue with Google** (Google AI Pro).
3. Inside `agy`:
   - Run `/model` and choose **Orchestrator** or **Gemini 4 Neon**.
   - Run `/mcp` and verify **`plasma`** shows as connected.
