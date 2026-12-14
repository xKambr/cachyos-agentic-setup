#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Optional KWin GUI Automation MCP Add-on (kwin-mcp)
# Upstream: https://github.com/isac322/kwin-mcp
# ==============================================================================

FORCE=0
FROM_URL=""
SUDO_KEEPALIVE_PID=""
TMP_FILES=()

log()  { printf '\033[1;34m[kwin-mcp]\033[0m %s\n' "$*"; }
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
Usage: install-kwin-gui-mcp.sh [OPTIONS]

Optional add-on for isolated KDE Plasma 6 Wayland GUI automation using kwin-mcp
(https://github.com/isac322/kwin-mcp).

Ensures uv and jq are installed, installs/upgrades kwin-mcp via uv, resolves the
executable path, and safely merges .mcpServers.kwin into
~/.gemini/config/mcp_config.json without clobbering plasma or other servers.

Options:
  --from <url>    Install kwin-mcp from a custom git/package URL instead of PyPI
  --force         Continue even if /etc/os-release does not identify CachyOS
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from)
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == -* ]]; then
        err "Option --from requires a non-empty package URL or spec."
        usage >&2
        exit 1
      fi
      FROM_URL="$2"
      shift 2
      ;;
    --from=*)
      FROM_URL="${1#*=}"
      if [[ -z "${FROM_URL}" ]]; then
        err "Option --from requires a non-empty package URL or spec."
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

# ------------------------------------------------------------------------------
# Step 1: Ensure uv and jq Are Installed
# ------------------------------------------------------------------------------
log "Ensuring uv and jq are installed via pacman..."
sudo pacman -S --needed --noconfirm uv jq

mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

if ! command -v uv >/dev/null 2>&1; then
  err "'uv' was not found on PATH after pacman installation."
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  err "'jq' was not found on PATH after pacman installation."
  exit 1
fi
ok "uv and jq are available."

# ------------------------------------------------------------------------------
# Step 2: Install / Upgrade kwin-mcp via uv
# ------------------------------------------------------------------------------
if [[ -n "$FROM_URL" ]]; then
  install_source="$FROM_URL"
  if [[ "$install_source" =~ ^https?://(github|gitlab|codeberg)\.[^/]+/[^/]+/[^/]+(\.git)?/?$ ]] \
    && [[ ! "$install_source" =~ \.(whl|tar\.gz|tgz|tar\.xz|tar\.bz2|zip)$ ]]; then
    install_source="git+${install_source}"
  fi
  log "Installing/upgrading kwin-mcp via uv from: ${install_source}..."
  uv tool install --upgrade --from "$install_source" kwin-mcp
else
  log "Installing/upgrading kwin-mcp via uv..."
  uv tool install --upgrade kwin-mcp
fi

hash -r
KWIN_MCP_BIN="$HOME/.local/bin/kwin-mcp"
if [[ ! -x "$KWIN_MCP_BIN" ]]; then
  KWIN_MCP_BIN="$(command -v kwin-mcp || true)"
fi
if [[ -z "$KWIN_MCP_BIN" || ! -x "$KWIN_MCP_BIN" ]]; then
  err "Could not find executable kwin-mcp binary after uv tool install."
  exit 1
fi
ok "Resolved kwin-mcp binary: $KWIN_MCP_BIN"

# ------------------------------------------------------------------------------
# Step 3: Safely Merge kwin Server into ~/.gemini/config/mcp_config.json
# ------------------------------------------------------------------------------
MCP_CONFIG_DIR="$HOME/.gemini/config"
MCP_CONFIG="$MCP_CONFIG_DIR/mcp_config.json"
mkdir -p "$MCP_CONFIG_DIR"

log "Merging 'kwin' MCP server into $MCP_CONFIG..."
mcp_tmp=""
make_temp mcp_tmp
if [[ -s "$MCP_CONFIG" ]]; then
  if jq -e 'type == "object"' "$MCP_CONFIG" >/dev/null 2>&1; then
    jq --arg bin "$KWIN_MCP_BIN" \
      '(.mcpServers //= {}) | .mcpServers.kwin = ((if (.mcpServers.kwin | type) == "object" then .mcpServers.kwin else {} end) + {command: $bin, args: []})' \
      "$MCP_CONFIG" > "$mcp_tmp"
  else
    mcp_bak="${MCP_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$MCP_CONFIG" "$mcp_bak"
    warn "Existing $MCP_CONFIG was invalid JSON (or not a JSON object); backed up to $mcp_bak and recreating."
    jq -n --arg bin "$KWIN_MCP_BIN" \
      '{mcpServers: {kwin: {command: $bin, args: []}}}' > "$mcp_tmp"
  fi
else
  jq -n --arg bin "$KWIN_MCP_BIN" \
    '{mcpServers: {kwin: {command: $bin, args: []}}}' > "$mcp_tmp"
fi
chmod 600 "$mcp_tmp"
mv "$mcp_tmp" "$MCP_CONFIG"
ok "Updated $MCP_CONFIG without clobbering existing MCP servers."

# ------------------------------------------------------------------------------
# Step 4: Summary
# ------------------------------------------------------------------------------
printf '\n'
ok "kwin-mcp add-on setup complete!"
cat <<EOF

Summary:
  - Binary:     ${KWIN_MCP_BIN}
  - MCP config: ${MCP_CONFIG} (.mcpServers.kwin)

Run 'agy' and check '/mcp' to confirm both 'plasma' and 'kwin' are connected.
EOF
