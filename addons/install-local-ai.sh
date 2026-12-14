#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Optional Local AI Add-on (Ollama + Vulkan + OpenCode) for CachyOS + KDE Plasma 6
# Tailored for: Intel Arc B580 (12 GB VRAM) | 16 GB RAM | Gaming Coexistence
# ==============================================================================

NO_OPENCODE=0
NO_PULL=0
FORCE=0
MODEL="gemma4:12b"
SUDO_KEEPALIVE_PID=""
TMP_FILES=()

MANAGED_MARKER="# managed-by: cachyos-agentic-setup"
DROPIN_DIR="/etc/systemd/system/ollama.service.d"
DROPIN_FILE="${DROPIN_DIR}/10-b580-gaming.conf"

log()  { printf '\033[1;34m[local-ai]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ ok  ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn ]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }

cleanup() {
  local rc=$?
  if [[ -n "${SUDO_KEEPALIVE_PID}" ]] && kill -0 "${SUDO_KEEPALIVE_PID}" 2>/dev/null; then
    kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
    wait "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
  fi
  if (( ${#TMP_FILES[@]} > 0 )); then
    local f
    for f in "${TMP_FILES[@]}"; do
      if [[ -n "$f" && -e "$f" ]]; then
        rm -f "$f" || true
      fi
    done
  fi
  return "$rc"
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: install-local-ai.sh [OPTIONS]

Optional add-on for CachyOS + KDE Plasma 6 + Intel Arc B580 (12 GB VRAM) +
16 GB RAM with gaming coexistence.

Installs Ollama (Vulkan backend) and OpenCode, configures an Ollama systemd
drop-in tuned for 64K context + 2-minute VRAM auto-unload, pulls a model, and
installs fish helpers (al, game-ready) in ~/.config/fish/conf.d/91-local-ai.fish.

Options:
  --no-opencode   Skip installing the opencode package
  --model <tag>   Model tag to pull with Ollama (default: gemma4:12b)
  --no-pull       Skip pulling the Ollama model
  --force         Continue even if /etc/os-release does not identify CachyOS
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-opencode)
      NO_OPENCODE=1
      shift
      ;;
    --no-pull)
      NO_PULL=1
      shift
      ;;
    --model)
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == -* ]]; then
        err "Option --model requires a non-empty model tag."
        usage >&2
        exit 1
      fi
      MODEL="$2"
      shift 2
      ;;
    --model=*)
      MODEL="${1#*=}"
      if [[ -z "${MODEL}" ]]; then
        err "Option --model requires a non-empty model tag."
        usage >&2
        exit 1
      fi
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      err "Unknown option: $1"
      usage >&2
      exit 1
      ;;
  esac
done

make_temp() {
  local _make_temp_var="$1"
  local _make_temp_file
  _make_temp_file="$(mktemp)"
  TMP_FILES+=("${_make_temp_file}")
  printf -v "${_make_temp_var}" '%s' "${_make_temp_file}"
}

write_managed_file() {
  local target="$1"
  local tmp=""
  make_temp tmp
  cat > "$tmp"
  chmod 644 "$tmp"

  mkdir -p "$(dirname "$target")"

  if [[ -f "$target" ]] && ! grep -qF "$MANAGED_MARKER" "$target"; then
    local backup="${target}.bak"
    if [[ -e "$backup" ]]; then
      backup="${target}.bak.$(date +%Y%m%d%H%M%S)"
    fi
    cp -a "$target" "$backup"
    warn "Backed up existing unmanaged file to $backup"
  fi

  mv "$tmp" "$target"
}

write_managed_root_file() {
  local target="$1"
  local tmp=""
  make_temp tmp
  cat > "$tmp"

  sudo mkdir -p "$(dirname "$target")"

  if sudo test -f "$target" && ! sudo grep -qF "$MANAGED_MARKER" "$target"; then
    local backup="${target}.bak"
    if sudo test -e "$backup"; then
      backup="${target}.bak.$(date +%Y%m%d%H%M%S)"
    fi
    sudo cp -a "$target" "$backup"
    warn "Backed up existing unmanaged system file to $backup"
  fi

  sudo install -m 0644 "$tmp" "$target"
}

# ------------------------------------------------------------------------------
# Preflight Checks
# ------------------------------------------------------------------------------
if [[ ${EUID} -eq 0 ]]; then
  err "Do not run this script as root. Run it as your normal desktop user (it will prompt for sudo)."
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
  trap 'kill "${sleep_pid:-}" 2>/dev/null || true; exit 0' TERM INT
  while true; do
    sleep 50 &
    sleep_pid=$!
    wait "$sleep_pid" 2>/dev/null || exit 0
    sudo -n true 2>/dev/null || exit 0
  done
) </dev/null >/dev/null 2>&1 &
SUDO_KEEPALIVE_PID=$!

# Non-fatal hardware check for Intel Arc B580 xe driver
if command -v lsmod >/dev/null 2>&1 && lsmod | awk '$1 == "xe" {found=1} END {exit !found}'; then
  ok "Intel 'xe' kernel driver is loaded."
else
  warn "Intel 'xe' kernel module not detected in lsmod (ignore if running inside a VM or before reboot)."
fi

# ------------------------------------------------------------------------------
# Step 1: Install Ollama (Vulkan) and OpenCode
# ------------------------------------------------------------------------------
PKGS=(ollama ollama-vulkan)
if [[ ${NO_OPENCODE} -eq 0 ]]; then
  PKGS+=(opencode)
else
  log "Skipping opencode installation (--no-opencode)."
fi

log "Installing packages via pacman: ${PKGS[*]}..."
sudo pacman -S --needed --noconfirm "${PKGS[@]}"
ok "Packages installed: ${PKGS[*]}"

# ------------------------------------------------------------------------------
# Step 2: Configure Ollama Systemd Drop-in for Arc B580 + Gaming Coexistence
# ------------------------------------------------------------------------------
log "Writing Ollama systemd drop-in ($DROPIN_FILE)..."
write_managed_root_file "$DROPIN_FILE" <<'EOF'
# managed-by: cachyos-agentic-setup
# Tuned for Intel Arc B580 (12 GB VRAM) + 16 GB RAM + gaming coexistence:
# - Flash Attention + Q8_0 KV cache fits 64K agent context cleanly in 12 GB VRAM
# - 2m keep-alive & max 1 loaded model ensure VRAM auto-frees quickly for games
[Service]
Environment="OLLAMA_FLASH_ATTENTION=1"
Environment="OLLAMA_KV_CACHE_TYPE=q8_0"
Environment="OLLAMA_CONTEXT_LENGTH=65536"
Environment="OLLAMA_KEEP_ALIVE=2m"
Environment="OLLAMA_MAX_LOADED_MODELS=1"
EOF
ok "Installed $DROPIN_FILE"

log "Reloading systemd and enabling/restarting ollama.service..."
sudo systemctl daemon-reload
sudo systemctl enable ollama.service
sudo systemctl restart ollama.service
ok "ollama.service enabled and restarted."

# ------------------------------------------------------------------------------
# Step 3: Pull Selected Model
# ------------------------------------------------------------------------------
if [[ ${NO_PULL} -eq 0 ]]; then
  if ! command -v ollama >/dev/null 2>&1; then
    err "'ollama' binary not found on PATH after installation."
    exit 1
  fi

  log "Waiting for Ollama daemon to accept requests..."
  ollama_ready=0
  for _ in $(seq 1 10); do
    if ollama list >/dev/null 2>&1; then
      ollama_ready=1
      break
    fi
    sleep 0.5
  done
  if [[ ${ollama_ready} -eq 0 ]]; then
    warn "Ollama daemon did not respond promptly to 'ollama list'; attempting pull anyway..."
  fi

  log "Pulling Ollama model '${MODEL}'..."
  ollama pull "${MODEL}"
  ok "Pulled Ollama model '${MODEL}'."
else
  log "Skipping model pull (--no-pull)."
fi

# ------------------------------------------------------------------------------
# Step 4: Fish Drop-in Helpers (Separate from 90-agentic.fish)
# ------------------------------------------------------------------------------
FISH_DROPIN="$HOME/.config/fish/conf.d/91-local-ai.fish"
log "Writing fish drop-in configuration ($FISH_DROPIN)..."
write_managed_file "$FISH_DROPIN" <<'EOF'
# managed-by: cachyos-agentic-setup
if status is-interactive
    function al --description "Launch OpenCode backed by local Ollama"
        if not type -q ollama
            echo "ollama is not installed." >&2
            return 1
        end
        ollama launch opencode $argv
    end

    function game-ready --description "Unload all loaded Ollama models so all 12 GB VRAM is free for gaming"
        if not type -q ollama
            echo "ollama is not installed." >&2
            return 1
        end
        if not ollama ps >/dev/null 2>&1
            echo "Ollama daemon is not running; VRAM is free for gaming."
            return 0
        end

        set -l models (ollama ps | awk 'NR > 1 && $1 != "" { print $1 }')
        if test (count $models) -eq 0
            echo "No Ollama models loaded; all 12 GB VRAM is already free for gaming."
            return 0
        end

        for m in $models
            echo "Stopping Ollama model: $m"
            ollama stop $m
        end
        echo "All Ollama models unloaded; 12 GB VRAM is ready for gaming."
    end
end
EOF
ok "Installed $FISH_DROPIN"

# ------------------------------------------------------------------------------
# Step 5: Summary
# ------------------------------------------------------------------------------
printf '\n'
ok "Local AI add-on setup complete!"
cat <<EOF

Summary:
  - Systemd drop-in: ${DROPIN_FILE}
      OLLAMA_FLASH_ATTENTION=1
      OLLAMA_KV_CACHE_TYPE=q8_0
      OLLAMA_CONTEXT_LENGTH=65536
      OLLAMA_KEEP_ALIVE=2m
      OLLAMA_MAX_LOADED_MODELS=1
  - Fish helpers:    ${FISH_DROPIN}
      al          -> run 'ollama launch opencode'
      game-ready  -> immediately stop loaded Ollama models to free all 12 GB VRAM

Open a new fish terminal (or run 'exec fish') to activate 'al' and 'game-ready'.
EOF
