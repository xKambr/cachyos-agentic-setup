#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# CachyOS + KDE Plasma 6 Agentic Workstation Setup
# Tailored for: AMD Ryzen 5 3600 | Intel Arc B580 (12 GB) | 16 GB RAM
# Primary AI: Google Antigravity CLI (agy) + Google AI Pro + plasma-mcp
# ==============================================================================

NO_GAMING=0
NO_THEMING=0
NO_SNAPSHOT=0
NO_EXTRA_SKILLS=0
FORCE=0
SUDO_KEEPALIVE_PID=""
TMP_FILES=()

EXTRA_SKILLS=(gaming-triage cachyos-security dotfiles-sync)
EXTRA_SKILLS_BASE_URL="https://raw.githubusercontent.com/xKambr/cachyos-agentic-setup/main/skills"

MANAGED_MARKER="<!-- managed-by: cachyos-agentic-setup -->"
BASHRC_START_MARKER="# >>> cachyos-agentic-setup PATH >>>"
BASHRC_END_MARKER="# <<< cachyos-agentic-setup PATH <<<"

SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -e "${BASH_SOURCE[0]}" ]]; then
  if command -v readlink >/dev/null 2>&1; then
    _script_path="$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")"
  else
    _script_path="${BASH_SOURCE[0]}"
  fi
  if _script_dir="$(cd -- "$(dirname -- "$_script_path")" 2>/dev/null && pwd -P)"; then
    SCRIPT_DIR="$_script_dir"
  fi
  unset _script_path _script_dir
fi

log()  { printf '\033[1;34m[setup]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ ok  ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn ]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }

cleanup() {
  local rc=$?
  if [[ -n "${SUDO_KEEPALIVE_PID:-}" ]] && kill -0 "${SUDO_KEEPALIVE_PID}" 2>/dev/null; then
    kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
    wait "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
  fi
  local f
  if [[ ${#TMP_FILES[@]} -gt 0 ]]; then
    for f in "${TMP_FILES[@]}"; do
      if [[ -n "$f" && -e "$f" ]]; then
        rm -f -- "$f" || true
      fi
    done
  fi
  return "$rc"
}
trap 'exit 130' INT
trap 'exit 143' TERM
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: cachyos-agentic-setup.sh [OPTIONS]

Idempotent post-install provisioning script for CachyOS + KDE Plasma 6.
Installs Google Antigravity CLI (agy), KDE Plasma MCP control (plasma-mcp),
global rules/skills, fish shell helpers, Meta+Ctrl+A hotkey, and Intel Arc
B580 + gaming packages.

Options:
  --no-gaming        Skip cachyos-gaming-meta, cachyos-gaming-applications, and lib32-vulkan-intel
  --no-theming       Skip optional kde-customizer install (plasma-mcp theme tools)
  --no-snapshot      Skip creating a baseline Snapper snapshot at the end
  --no-extra-skills  Skip installing extra modular skills (gaming-triage, cachyos-security, dotfiles-sync)
  --force            Continue even if /etc/os-release does not identify CachyOS
  -h, --help         Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-gaming)       NO_GAMING=1 ;;
    --no-theming)      NO_THEMING=1 ;;
    --no-snapshot)     NO_SNAPSHOT=1 ;;
    --no-extra-skills) NO_EXTRA_SKILLS=1 ;;
    --force)           FORCE=1 ;;
    -h|--help)         usage; exit 0 ;;
    *)
      err "Unknown option: $1"
      usage >&2
      exit 1
      ;;
  esac
  shift
done

make_temp() {
  local _mt_out="$1"
  local _mt_dir="${2:-}"
  local _mt_t
  if [[ -n "$_mt_dir" ]]; then
    _mt_t="$(mktemp "${_mt_dir%/}/.cachyos-agentic.tmp.XXXXXX")"
  else
    _mt_t="$(mktemp)"
  fi
  TMP_FILES+=("$_mt_t")
  printf -v "$_mt_out" '%s' "$_mt_t"
}

write_managed_file() {
  local target="$1"
  local mode="${2:-644}"
  local target_dir tmp
  target_dir="$(dirname -- "$target")"
  mkdir -p -- "$target_dir"

  make_temp tmp "$target_dir"
  cat > "$tmp"
  chmod "$mode" "$tmp"

  if [[ -f "$target" || -L "$target" ]] && ! grep -qF "$MANAGED_MARKER" "$target" 2>/dev/null; then
    local backup="${target}.bak"
    if [[ -e "$backup" || -L "$backup" ]]; then
      backup="${target}.bak.$(date +%Y%m%d%H%M%S)"
      if [[ -e "$backup" || -L "$backup" ]]; then
        backup="$(mktemp -u "${target}.bak.$(date +%Y%m%d%H%M%S).XXXXXX")"
      fi
    fi
    cp -a -- "$target" "$backup"
    warn "Backed up existing unmanaged file to $backup"
  fi

  mv -f -- "$tmp" "$target"
}

# ------------------------------------------------------------------------------
# Preflight Checks
# ------------------------------------------------------------------------------
if [[ ${EUID} -eq 0 ]]; then
  err "Do not run this script as root. Run it as your normal desktop user (it will prompt for sudo)."
  exit 1
fi

if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
  err "HOME is unset or does not point to an existing directory."
  exit 1
fi

if ! command -v sudo >/dev/null 2>&1; then
  err "sudo is required but was not found on PATH."
  exit 1
fi

if [[ -r /etc/os-release ]]; then
  if ! grep -qi 'cachyos' /etc/os-release; then
    if [[ ${FORCE} -eq 1 ]]; then
      warn "/etc/os-release does not identify CachyOS, continuing due to --force."
    else
      err "This script is designed for CachyOS (/etc/os-release did not match CachyOS). Pass --force to override."
      exit 1
    fi
  fi
else
  if [[ ${FORCE} -eq 1 ]]; then
    warn "/etc/os-release not readable, continuing due to --force."
  else
    err "Cannot read /etc/os-release. Pass --force to override."
    exit 1
  fi
fi

log "Requesting sudo credentials upfront..."
sudo -v
(
  sleep_pid=""
  trap '[[ -n "$sleep_pid" ]] && kill "$sleep_pid" 2>/dev/null || true; exit 0' TERM INT HUP
  while true; do
    sleep 50 &
    sleep_pid=$!
    wait "$sleep_pid" 2>/dev/null || exit 0
    sleep_pid=""
    sudo -n true 2>/dev/null || exit 0
  done
) </dev/null >/dev/null 2>&1 &
SUDO_KEEPALIVE_PID=$!

# Non-fatal hardware sanity check for Arc B580 (xe driver + ReBAR reminder)
log "Checking Intel Arc B580 / xe driver status (non-fatal)..."
if command -v lsmod >/dev/null 2>&1 && lsmod | awk '$1 == "xe" {found=1} END {exit !found}'; then
  ok "Intel 'xe' kernel driver is loaded."
else
  warn "Intel 'xe' kernel module not detected in lsmod (ignore if running inside a VM or before reboot)."
fi

if command -v lspci >/dev/null 2>&1; then
  gpu_info="$(lspci -k | grep -A 4 -Ei 'VGA|Display|3D' || true)"
  if [[ -n "$gpu_info" ]] && grep -qi 'Intel' <<< "$gpu_info"; then
    ok "Detected Intel GPU via lspci."
  else
    warn "No Intel GPU detected via lspci."
  fi
fi
log "Reminder: Verify BIOS 'Resizable BAR' + 'Above 4G Decoding' are ENABLED (and CSM disabled) for full Arc B580 gaming performance."

# ------------------------------------------------------------------------------
# Step 1: System Update & Packages (pacman)
# ------------------------------------------------------------------------------
log "Updating system packages with pacman..."
sudo pacman -Syu --noconfirm

log "Installing Intel Mesa ANV Vulkan drivers first (prevents --noconfirm picking wrong vulkan-driver)..."
sudo pacman -S --needed --noconfirm vulkan-intel vulkan-tools

if [[ ${NO_GAMING} -eq 0 ]]; then
  if [[ -r /etc/pacman.conf ]] && grep -Eq '^[[:space:]]*\[multilib\]([[:space:]]*(#.*)?)?$' /etc/pacman.conf; then
    sudo pacman -S --needed --noconfirm lib32-vulkan-intel
  else
    warn "[multilib] repo is not enabled in /etc/pacman.conf; skipping lib32-vulkan-intel."
  fi
fi

log "Installing core CLI, KDE Plasma helper, and MCP runtime packages..."
sudo pacman -S --needed --noconfirm \
  git curl jq ripgrep fd fzf tmux uv python yakuake libsecret

if [[ ${NO_GAMING} -eq 0 ]]; then
  log "Installing CachyOS gaming metapackages..."
  sudo pacman -S --needed --noconfirm cachyos-gaming-meta cachyos-gaming-applications
else
  log "Skipping gaming packages (--no-gaming)."
fi

# ------------------------------------------------------------------------------
# Step 2: Install Google Antigravity CLI (agy)
# ------------------------------------------------------------------------------
mkdir -p "$HOME/.local/bin"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

if command -v agy >/dev/null 2>&1; then
  ok "Antigravity CLI already installed: $(agy --version 2>/dev/null || command -v agy)"
else
  log "Installing Google Antigravity CLI (agy)..."
  agy_installer=""
  make_temp agy_installer
  if ! curl -fsSL "https://antigravity.google/cli/install.sh" -o "$agy_installer" || [[ ! -s "$agy_installer" ]]; then
    err "Failed to download Google Antigravity CLI installer."
    exit 1
  fi
  bash "$agy_installer"
  hash -r
  if ! command -v agy >/dev/null 2>&1; then
    err "agy installation completed, but 'agy' was not found in $HOME/.local/bin or on PATH."
    exit 1
  fi
  ok "Installed Antigravity CLI: $(agy --version 2>/dev/null || command -v agy)"
fi

# ------------------------------------------------------------------------------
# Step 3: Install KDE Plasma 6 MCP Control (plasma-mcp + optional kde-customizer)
# ------------------------------------------------------------------------------
log "Installing/upgrading plasma-mcp via uv..."
uv tool install --upgrade plasma-mcp

if [[ ${NO_THEMING} -eq 0 ]]; then
  log "Installing/upgrading kde-customizer (for plasma-mcp theme tools)..."
  if ! uv tool install --upgrade git+https://github.com/RJCogburn/kde-customizer; then
    warn "Optional kde-customizer install failed (offline or build error); continuing without theme tools."
  fi
else
  log "Skipping kde-customizer (--no-theming)."
fi
hash -r

PLASMA_MCP_BIN="$HOME/.local/bin/plasma-mcp"
if [[ ! -x "$PLASMA_MCP_BIN" ]]; then
  PLASMA_MCP_BIN="$(command -v plasma-mcp || true)"
fi
if [[ -z "$PLASMA_MCP_BIN" || ! -x "$PLASMA_MCP_BIN" ]]; then
  err "Could not find executable plasma-mcp binary after uv tool install."
  exit 1
fi
ok "Resolved plasma-mcp binary: $PLASMA_MCP_BIN"

MCP_CONFIG_DIR="$HOME/.gemini/config"
MCP_CONFIG="$MCP_CONFIG_DIR/mcp_config.json"
mkdir -p "$MCP_CONFIG_DIR"

log "Configuring $MCP_CONFIG with plasma MCP server..."
mcp_tmp=""
make_temp mcp_tmp "$MCP_CONFIG_DIR"
if [[ -s "$MCP_CONFIG" ]]; then
  if jq -e 'type == "object"' "$MCP_CONFIG" >/dev/null 2>&1; then
    jq --arg bin "$PLASMA_MCP_BIN" '
      .mcpServers = (if (.mcpServers | type) == "object" then .mcpServers else {} end)
      | .mcpServers.plasma = (
          (if (.mcpServers.plasma | type) == "object" then .mcpServers.plasma else {} end)
          + {command: $bin, args: []}
        )
    ' "$MCP_CONFIG" > "$mcp_tmp"
  else
    mcp_bak="${MCP_CONFIG}.bak"
    if [[ -e "$mcp_bak" || -L "$mcp_bak" ]]; then
      mcp_bak="${MCP_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
    fi
    cp -a -- "$MCP_CONFIG" "$mcp_bak"
    warn "Existing $MCP_CONFIG was invalid or non-object JSON; backed up to $mcp_bak and recreating."
    jq -n --arg bin "$PLASMA_MCP_BIN" \
      '{mcpServers: {plasma: {command: $bin, args: []}}}' > "$mcp_tmp"
  fi
else
  jq -n --arg bin "$PLASMA_MCP_BIN" \
    '{mcpServers: {plasma: {command: $bin, args: []}}}' > "$mcp_tmp"
fi
chmod 600 "$mcp_tmp"
mv -f -- "$mcp_tmp" "$MCP_CONFIG"
ok "Updated $MCP_CONFIG"

# ------------------------------------------------------------------------------
# Step 4: Global Rules & Global Skills under ~/.gemini/config/
# ------------------------------------------------------------------------------
log "Writing global Antigravity rules ($HOME/.gemini/config/AGENTS.md)..."
write_managed_file "$HOME/.gemini/config/AGENTS.md" <<'EOF'
<!-- managed-by: cachyos-agentic-setup -->
# CachyOS + KDE Plasma 6 Workstation Rules

## Environment & Hardware Profile
- **OS:** CachyOS (Arch Linux derivative, rolling release, `x86_64_v3` optimized repositories)
- **Desktop:** KDE Plasma 6 on Wayland (`kwin_wayland`)
- **CPU / RAM:** AMD Ryzen 5 3600 (6C/12T), 16 GB system RAM + zram
- **GPU:** Intel Arc B580 (12 GB VRAM) using kernel `xe` driver and Mesa ANV Vulkan (`vulkan-intel` / `lib32-vulkan-intel`)
- **Default Interactive Shell:** `fish` (scripts and subshells use POSIX `sh`/`bash`)

## Package Management Conventions
- Always prefer official repository packages via `pacman`.
- **Never** perform partial upgrades (never run `pacman -Sy <pkg>` without `u`); update with `sudo pacman -Syu` before installing new packages.
- For AUR packages, check whether `shelly` or `paru` is installed and use the available helper rather than cloning manually unless requested.
- Do **not** install conflicting GPU vendor stacks (`nvidia*`, `ollama-cuda`, `rocm*`) or legacy Intel `i915` overrides for Battlemage (`xe` is required for Arc B580).

## KDE Plasma 6 Control
- Prefer the connected `plasma` MCP server tools (`plasma-mcp`) to inspect or modify windows, panels, shortcuts, displays, audio, power profiles, or themes—they provide dry-run previews and snapshot undo.
- Fall back to KDE 6 CLI utilities (`kreadconfig6`, `kwriteconfig6`, `qdbus6`, `kscreen-doctor`, `plasma-apply-*`) only when `plasma-mcp` does not expose a setting.

## Safety & Snapshot Guardrails
- Always explain what will change and confirm with the user before running `sudo`, modifying `/etc`, `/boot`, bootloader configs (Limine/GRUB/systemd-boot), or kernel parameters.
- Before risky system-wide edits or major upgrades, recommend or create a Snapper snapshot first:
  `sudo snapper -c root create --description "pre-agent: <short reason>"`
- Keep changes minimal, reversible, and logged clearly.
EOF

log "Writing global skill: diagnose-crash..."
write_managed_file "$HOME/.gemini/config/skills/diagnose-crash/SKILL.md" <<'EOF'
---
name: diagnose-crash
description: Diagnose application crashes, segmentation faults, Proton/game hangs, or Mesa/Xe GPU errors on CachyOS using coredumpctl, journalctl, and dmesg.
---
<!-- managed-by: cachyos-agentic-setup -->

# Crash & System Error Diagnosis Runbook

Use this workflow when investigating an application crash, core dump, game/Proton freeze, or KDE/Wayland error on this CachyOS machine.

## Steps

1. **List recent core dumps:**
   ```bash
   coredumpctl list --reverse -n 15
   ```
   If a target PID or binary is relevant, inspect its metadata and backtrace:
   ```bash
   coredumpctl info <PID_OR_NAME>
   ```

2. **Check system and user journal errors for the current boot:**
   ```bash
   journalctl -b -p err..alert --no-pager -n 100
   journalctl --user -b -p err..alert --no-pager -n 80
   ```

3. **Check kernel ring buffer for Intel Arc B580 (`xe`), Vulkan, or OOM events:**
   ```bash
   sudo dmesg -T --level=err,warn | tail -n 80
   ```
   Pay special attention to `xe` forcewake/hang messages, `Out of memory` / `oom-killer` events (16 GB RAM), or `btrfs` I/O notices.

4. **For game / Proton / Vulkan crashes:**
   - Verify Vulkan ICD and driver visibility: `vulkaninfo --summary`
   - Check which Proton version / launch flags are active if Steam logs exist (`~/.steam/steam/logs/`).

5. **Synthesize findings cleanly:**
   - Identify the failing binary/module, root cause hypothesis, and whether it is a config issue, missing `lib32` library, kernel/Mesa regression, or upstream bug.
   - Propose concrete next steps (and if modifying system files or downgrading a package, recommend a Snapper snapshot first).
EOF

log "Writing global skill: cachyos-maintenance..."
write_managed_file "$HOME/.gemini/config/skills/cachyos-maintenance/SKILL.md" <<'EOF'
---
name: cachyos-maintenance
description: Perform safe CachyOS rolling updates, manage Btrfs/Snapper snapshots, clean pacman cache, and verify Intel Arc B580 Vulkan/driver health.
---
<!-- managed-by: cachyos-agentic-setup -->

# CachyOS Maintenance & Arc B580 Health Runbook

Use this workflow for system updates, snapshot rollbacks, disk cleanup, and GPU/driver checks on CachyOS.

## 1. Snapper Snapshots (Before Risky Changes)
- List existing root snapshots:
  ```bash
  sudo snapper -c root list
  ```
- Create a manual snapshot before risky edits:
  ```bash
  sudo snapper -c root create --description "manual: <reason>"
  ```
- Note: CachyOS uses `snap-pac` for automatic pre/post `pacman` snapshots and `btrfs-assistant` for GUI recovery. For full root rollback, prefer booting into a snapshot via Limine/GRUB or using `btrfs-assistant`.

## 2. Safe System Updates & Cleanup
- Always do full synced updates (never partial upgrades):
  ```bash
  sudo pacman -Syu
  ```
- Refresh mirrors if downloads fail or lag:
  ```bash
  sudo cachyos-rate-mirrors
  ```
- Clean old package caches safely (keep 2 recent versions):
  ```bash
  paccache -rk2
  ```
- Check failed systemd units:
  ```bash
  systemctl --failed
  systemctl --user --failed
  ```

## 3. Intel Arc B580 (`xe` + Mesa ANV) Verification
- Confirm active GPU kernel driver (`xe`) and ReBAR allocation:
  ```bash
  lspci -k -s "$(lspci | awk '/VGA|Display|3D/{print $1; exit}')"
  ```
- Confirm Mesa Intel Vulkan ICD is healthy:
  ```bash
  vulkaninfo --summary
  ```
- Confirm zram swap status (important on 16 GB RAM):
  ```bash
  zramctl
  free -h
  ```
EOF

if [[ ${NO_EXTRA_SKILLS} -eq 0 ]]; then
  log "Installing extra modular skills..."
  for skill in "${EXTRA_SKILLS[@]}"; do
    local_skill_src=""
    if [[ -n "${SCRIPT_DIR}" ]]; then
      local_skill_src="${SCRIPT_DIR}/skills/${skill}/SKILL.md"
    fi
    skill_dest="$HOME/.gemini/config/skills/${skill}/SKILL.md"

    if [[ -n "$local_skill_src" && -f "$local_skill_src" ]]; then
      log "Installing extra skill from local repo: ${skill}..."
      write_managed_file "$skill_dest" < "$local_skill_src"
      ok "Installed extra skill: ${skill}"
    else
      skill_url="${EXTRA_SKILLS_BASE_URL}/${skill}/SKILL.md"
      log "Downloading extra skill: ${skill}..."
      skill_tmp=""
      make_temp skill_tmp
      if curl -fsSL "$skill_url" -o "$skill_tmp" && [[ -s "$skill_tmp" ]]; then
        write_managed_file "$skill_dest" < "$skill_tmp"
        ok "Installed extra skill: ${skill}"
      else
        warn "Could not download extra skill '${skill}' from ${skill_url} (offline or unavailable); skipping."
      fi
    fi
  done
else
  log "Skipping extra modular skills (--no-extra-skills)."
fi

# ------------------------------------------------------------------------------
# Step 5: Launcher Wrapper & Shell Integration (fish + bash)
# ------------------------------------------------------------------------------
log "Creating ~/Work workspace and ~/.local/bin/agy-launch wrapper..."
mkdir -p "$HOME/Work" "$HOME/.local/bin"

write_managed_file "$HOME/.local/bin/agy-launch" 755 <<'EOF'
#!/usr/bin/env bash
# <!-- managed-by: cachyos-agentic-setup -->
set -euo pipefail
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
mkdir -p "$HOME/Work"
cd "$HOME/Work"
if [[ -x "$HOME/.local/bin/agy" ]]; then
  exec "$HOME/.local/bin/agy" "$@"
fi
if command -v agy >/dev/null 2>&1; then
  exec agy "$@"
fi
printf 'Error: agy binary not found in %s or on PATH.\n' "$HOME/.local/bin" >&2
exit 127
EOF

log "Writing fish drop-in configuration ($HOME/.config/fish/conf.d/90-agentic.fish)..."
write_managed_file "$HOME/.config/fish/conf.d/90-agentic.fish" 644 <<'EOF'
# <!-- managed-by: cachyos-agentic-setup -->
if status is-interactive
    fish_add_path -g "$HOME/.local/bin"

    function a --description "Launch Antigravity CLI (agy)"
        agy $argv
    end

    function ap --description "Launch interactive agy session with an initial prompt"
        if test (count $argv) -gt 0
            agy -i (string join " " -- $argv)
        else
            agy
        end
    end

    function ask --description "Run a one-shot non-interactive agy prompt"
        if test (count $argv) -eq 0
            echo "Usage: ask <prompt>"
            return 1
        end
        agy -p (string join " " -- $argv)
    end

    function diagnose-crash --description "Launch agy to diagnose recent crashes with diagnose-crash skill"
        if test (count $argv) -gt 0
            set -l query (string join " " -- $argv)
            agy -i "Use the diagnose-crash skill to investigate: $query"
        else
            agy -i "Use the diagnose-crash skill to inspect recent crashes, coredumps, and journal errors on this system."
        end
    end

    function snap-now --description "Create a manual Snapper Btrfs snapshot of root"
        set -l desc "manual ("(date "+%Y-%m-%d %H:%M")")"
        if test (count $argv) -gt 0
            set desc (string join " " -- $argv)
        end
        sudo snapper -c root create --description "$desc"
    end
end
EOF

log "Ensuring ~/.local/bin is added to ~/.bashrc for bash sessions..."
touch "$HOME/.bashrc"
if ! grep -qF "$BASHRC_START_MARKER" "$HOME/.bashrc"; then
  cat >> "$HOME/.bashrc" <<EOF

$BASHRC_START_MARKER
case ":\$PATH:" in
  *:"\$HOME/.local/bin":*) ;;
  *) export PATH="\$HOME/.local/bin:\$PATH" ;;
esac
$BASHRC_END_MARKER
EOF
  ok "Added PATH block to ~/.bashrc"
else
  ok "$HOME/.bashrc already contains cachyos-agentic-setup PATH block"
fi

# ------------------------------------------------------------------------------
# Step 6: KDE Plasma 6 App Launcher & Global Hotkey (Meta+Ctrl+A)
# ------------------------------------------------------------------------------
log "Creating KDE Plasma application entry and Meta+Ctrl+A global shortcut..."
APPS_DIR="$HOME/.local/share/applications"
mkdir -p "$APPS_DIR"

if ! command -v konsole >/dev/null 2>&1; then
  warn "konsole not found on PATH; agy-agent.desktop expects Konsole unless customized."
fi

escaped_home="${HOME//\\/\\\\}"
escaped_home="${escaped_home//\"/\\\"}"
escaped_home="${escaped_home//\$/\\\$}"
escaped_home="${escaped_home//\`/\\\`}"
DESKTOP_EXEC="konsole -e \"${escaped_home}/.local/bin/agy-launch\""

DESKTOP_FILE="$APPS_DIR/agy-agent.desktop"
write_managed_file "$DESKTOP_FILE" 644 <<EOF
[Desktop Entry]
# ${MANAGED_MARKER}
Type=Application
Name=Antigravity Agent
GenericName=Agentic AI Terminal
Comment=Launch Google Antigravity CLI in Konsole
Exec=${DESKTOP_EXEC}
Icon=utilities-terminal
Terminal=false
Categories=Development;System;
StartupNotify=true
EOF

mkdir -p "$HOME/.config"
if command -v kwriteconfig6 >/dev/null 2>&1; then
  existing_shortcut=""
  if command -v kreadconfig6 >/dev/null 2>&1; then
    existing_shortcut="$(kreadconfig6 --file kglobalshortcutsrc --group services --group agy-agent.desktop --key _launch 2>/dev/null || true)"
  fi
  if [[ -n "$existing_shortcut" && "$existing_shortcut" != "none" ]]; then
    ok "Preserving existing shortcut '$existing_shortcut' in ~/.config/kglobalshortcutsrc"
  elif kwriteconfig6 --file kglobalshortcutsrc \
    --group services \
    --group agy-agent.desktop \
    --key _launch "Meta+Ctrl+A"; then
    ok "Registered Meta+Ctrl+A shortcut in ~/.config/kglobalshortcutsrc"
  else
    warn "kwriteconfig6 failed to register Meta+Ctrl+A shortcut; continuing."
  fi
else
  warn "kwriteconfig6 not found; skipping automatic Meta+Ctrl+A registration."
fi

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
fi
if command -v kbuildsycoca6 >/dev/null 2>&1; then
  kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
fi

# ------------------------------------------------------------------------------
# Step 7: Baseline Snapper Snapshot
# ------------------------------------------------------------------------------
if [[ ${NO_SNAPSHOT} -eq 0 ]]; then
  if command -v snapper >/dev/null 2>&1 && sudo snapper -c root list >/dev/null 2>&1; then
    SNAP_DESC="cachyos-agentic-clean-baseline ($(date '+%Y-%m-%d %H:%M'))"
    log "Creating baseline Snapper snapshot: $SNAP_DESC"
    if sudo snapper -c root create --description "$SNAP_DESC"; then
      ok "Baseline snapshot created."
    else
      warn "Failed to create baseline Snapper snapshot; continuing."
    fi
  else
    warn "Snapper root config not active or snapper not installed; skipping baseline snapshot."
  fi
else
  log "Skipping baseline snapshot (--no-snapshot)."
fi

# ------------------------------------------------------------------------------
# Step 8: Final Summary
# ------------------------------------------------------------------------------
printf '\n'
ok "CachyOS + KDE Plasma 6 Agentic Setup Complete!"
cat <<EOF

Next steps:
  1. Log out and log back in (or reboot) so KDE Plasma 6 Wayland loads the
     new Meta+Ctrl+A shortcut and updated PATH.
  2. Open a terminal (or press Meta+Ctrl+A) and run:
       agy
     Choose "Continue with Google" and sign in with your Google AI Pro account.
  3. Inside agy:
     - Run /model and pick Orchestrator or Gemini 4 Neon.
     - Run /mcp and confirm the 'plasma' MCP server shows as connected.
  4. Helpful fish shell commands installed:
     - a               -> launch agy in current directory
     - ap "<prompt>"   -> start interactive agy session with prompt
     - ask "<prompt>"  -> quick one-shot non-interactive answer
     - diagnose-crash  -> investigate recent coredumps/journal/GPU errors
     - snap-now        -> create a quick manual Snapper Btrfs snapshot

Re-run this script anytime; it is safe and idempotent.
EOF
