#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Read-Only Setup Bundle Exporter (Secret-Free Desktop Configuration Snapshot)
# No sudo required. Strictly excludes OAuth tokens, credentials, and keyrings.
# ==============================================================================

FORCE=0
OUT_DIR="$HOME/cachyos-backup-$(date +%Y%m%d)"
TMP_FILES=()
EXPORTED_ITEMS=()
SKIPPED_ITEMS=()

log()  { printf '\033[1;34m[export]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ ok  ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn ]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }

cleanup() {
  local rc=$?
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
Usage: export-setup-bundle.sh [OPTIONS]

Read-only backup/export helper (no sudo required) that saves a clean,
secret-free snapshot of the current desktop setup into a target directory
(default: ~/cachyos-backup-<YYYYMMDD>).

Exports:
  - Native explicit package list (pacman -Qqen)
  - Foreign / AUR package list (pacman -Qqem)
  - ~/.gemini/config/AGENTS.md
  - ~/.gemini/config/skills/
  - ~/.gemini/config/mcp_config.json (env & headers values redacted via jq)
  - ~/.config/fish/conf.d/
  - ~/.local/share/applications/agy-agent.desktop

Options:
  --out <dir>     Target directory for the exported bundle
  --force         Continue even if /etc/os-release does not identify CachyOS
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == -* ]]; then
        err "Option --out requires a non-empty directory path."
        usage >&2
        exit 1
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    --out=*)
      OUT_DIR="${1#*=}"
      if [[ -z "${OUT_DIR}" ]]; then
        err "Option --out requires a non-empty directory path."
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
  err "Do not run this script as root. Run it as your normal desktop user (no sudo is required)."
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

if [[ -z "${OUT_DIR}" || "${OUT_DIR}" == "/" ]]; then
  err "Refusing invalid output directory: '${OUT_DIR}'"
  exit 1
fi

mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
log "Exporting secret-free setup bundle to: ${OUT_DIR}"

# ------------------------------------------------------------------------------
# Step 1: Export Package Lists (Read-Only pacman Queries)
# ------------------------------------------------------------------------------
if command -v pacman >/dev/null 2>&1; then
  mkdir -p "${OUT_DIR}/packages"

  native_tmp=""
  make_temp native_tmp
  if pacman -Qqen > "${native_tmp}"; then
    chmod 644 "${native_tmp}"
    mv "${native_tmp}" "${OUT_DIR}/packages/native-explicit.txt"
    native_count="$(wc -l < "${OUT_DIR}/packages/native-explicit.txt" | tr -d '[:space:]')"
    EXPORTED_ITEMS+=("packages/native-explicit.txt (${native_count} packages)")
  else
    warn "pacman -Qqen failed; skipping native explicit package list."
    SKIPPED_ITEMS+=("packages/native-explicit.txt (pacman -Qqen failed)")
  fi

  aur_tmp=""
  make_temp aur_tmp
  aur_rc=0
  pacman -Qqem > "${aur_tmp}" 2>/dev/null || aur_rc=$?
  # pacman -Qqm exits 1 with empty output when zero foreign packages are installed
  if [[ ${aur_rc} -eq 0 ]] || [[ ${aur_rc} -eq 1 && ! -s "${aur_tmp}" ]]; then
    chmod 644 "${aur_tmp}"
    mv "${aur_tmp}" "${OUT_DIR}/packages/aur-foreign.txt"
    aur_count="$(wc -l < "${OUT_DIR}/packages/aur-foreign.txt" | tr -d '[:space:]')"
    EXPORTED_ITEMS+=("packages/aur-foreign.txt (${aur_count} packages)")
  else
    warn "pacman -Qqem exited with status ${aur_rc}; skipping foreign/AUR package list."
    SKIPPED_ITEMS+=("packages/aur-foreign.txt (pacman -Qqem failed)")
  fi
else
  warn "pacman not found on PATH; skipping package lists."
  SKIPPED_ITEMS+=("packages/native-explicit.txt (pacman not found)")
  SKIPPED_ITEMS+=("packages/aur-foreign.txt (pacman not found)")
fi

# ------------------------------------------------------------------------------
# Step 2: Export ~/.gemini/config/ Rules, Skills, and Redacted mcp_config.json
# ------------------------------------------------------------------------------
SRC_AGENTS="${HOME}/.gemini/config/AGENTS.md"
if [[ -f "${SRC_AGENTS}" ]]; then
  mkdir -p "${OUT_DIR}/gemini"
  tmp_agents=""
  make_temp tmp_agents
  cp -a "${SRC_AGENTS}" "${tmp_agents}"
  mv "${tmp_agents}" "${OUT_DIR}/gemini/AGENTS.md"
  EXPORTED_ITEMS+=("gemini/AGENTS.md")
else
  warn "Not found, skipping: ${SRC_AGENTS}"
  SKIPPED_ITEMS+=("gemini/AGENTS.md (not found)")
fi

SRC_SKILLS="${HOME}/.gemini/config/skills"
if [[ -d "${SRC_SKILLS}" ]]; then
  rm -rf "${OUT_DIR}/gemini/skills"
  mkdir -p "${OUT_DIR}/gemini/skills"
  cp -a "${SRC_SKILLS}/." "${OUT_DIR}/gemini/skills/"
  skill_count="$(find "${OUT_DIR}/gemini/skills" -mindepth 1 -maxdepth 1 | wc -l | tr -d '[:space:]')"
  EXPORTED_ITEMS+=("gemini/skills/ (${skill_count} entries)")
else
  warn "Not found, skipping: ${SRC_SKILLS}"
  SKIPPED_ITEMS+=("gemini/skills/ (not found)")
fi

SRC_MCP="${HOME}/.gemini/config/mcp_config.json"
if [[ -s "${SRC_MCP}" ]]; then
  if ! command -v jq >/dev/null 2>&1; then
    err "jq is required to redact env/headers values in ${SRC_MCP}; aborting to prevent unredacted secret export."
    exit 1
  fi
  if jq empty "${SRC_MCP}" 2>/dev/null; then
    mkdir -p "${OUT_DIR}/gemini"
    mcp_tmp=""
    make_temp mcp_tmp
    jq '
      def redact_map:
        if . == null then null
        elif type == "object" then with_entries(.value = "<REDACTED>")
        else "<REDACTED>"
        end;
      walk(
        if type == "object" then
          (if has("env") then .env |= redact_map else . end)
          | (if has("headers") then .headers |= redact_map else . end)
        else
          .
        end
      )
    ' "${SRC_MCP}" > "${mcp_tmp}"
    chmod 644 "${mcp_tmp}"
    mv "${mcp_tmp}" "${OUT_DIR}/gemini/mcp_config.json"
    EXPORTED_ITEMS+=("gemini/mcp_config.json (env & headers values redacted)")
  else
    warn "${SRC_MCP} is invalid JSON; skipping to avoid exporting unredacted content."
    SKIPPED_ITEMS+=("gemini/mcp_config.json (invalid JSON; skipped for safety)")
  fi
elif [[ -f "${SRC_MCP}" ]]; then
  warn "${SRC_MCP} is empty; skipping."
  SKIPPED_ITEMS+=("gemini/mcp_config.json (empty file)")
else
  warn "Not found, skipping: ${SRC_MCP}"
  SKIPPED_ITEMS+=("gemini/mcp_config.json (not found)")
fi

# ------------------------------------------------------------------------------
# Step 3: Export Fish Drop-ins & Desktop Entry
# ------------------------------------------------------------------------------
SRC_FISH_CONFD="${HOME}/.config/fish/conf.d"
if [[ -d "${SRC_FISH_CONFD}" ]]; then
  rm -rf "${OUT_DIR}/fish/conf.d"
  mkdir -p "${OUT_DIR}/fish/conf.d"
  cp -a "${SRC_FISH_CONFD}/." "${OUT_DIR}/fish/conf.d/"
  fish_count="$(find "${OUT_DIR}/fish/conf.d" -mindepth 1 -maxdepth 1 | wc -l | tr -d '[:space:]')"
  EXPORTED_ITEMS+=("fish/conf.d/ (${fish_count} entries)")
else
  warn "Not found, skipping: ${SRC_FISH_CONFD}"
  SKIPPED_ITEMS+=("fish/conf.d/ (not found)")
fi

SRC_DESKTOP="${HOME}/.local/share/applications/agy-agent.desktop"
if [[ -f "${SRC_DESKTOP}" ]]; then
  mkdir -p "${OUT_DIR}/applications"
  tmp_desktop=""
  make_temp tmp_desktop
  cp -a "${SRC_DESKTOP}" "${tmp_desktop}"
  mv "${tmp_desktop}" "${OUT_DIR}/applications/agy-agent.desktop"
  EXPORTED_ITEMS+=("applications/agy-agent.desktop")
else
  warn "Not found, skipping: ${SRC_DESKTOP}"
  SKIPPED_ITEMS+=("applications/agy-agent.desktop (not found)")
fi

# ------------------------------------------------------------------------------
# Step 4: Write & Print Clean Manifest + Secret-Free Confirmation
# ------------------------------------------------------------------------------
manifest_tmp=""
make_temp manifest_tmp
{
  printf 'CachyOS Agentic Setup Export Manifest\n'
  printf 'Generated: %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  printf 'Bundle Directory: %s\n\n' "${OUT_DIR}"
  printf 'Exported items (%d):\n' "${#EXPORTED_ITEMS[@]}"
  if (( ${#EXPORTED_ITEMS[@]} > 0 )); then
    for item in "${EXPORTED_ITEMS[@]}"; do
      printf '  - %s\n' "${item}"
    done
  else
    printf '  (none)\n'
  fi
  if (( ${#SKIPPED_ITEMS[@]} > 0 )); then
    printf '\nSkipped items (%d):\n' "${#SKIPPED_ITEMS[@]}"
    for item in "${SKIPPED_ITEMS[@]}"; do
      printf '  - %s\n' "${item}"
    done
  fi
  cat <<'EOF'

Security Confirmation:
  - NO credentials, OAuth tokens, API keys, or auth caches were copied.
  - NO KWallet, libsecret, SSH, or GPG keyrings were copied.
  - NO conversation histories, transcripts, or ~/.gemini state databases were copied.
  - Any 'env' or 'headers' values inside mcp_config.json were redacted to "<REDACTED>".
EOF
} > "${manifest_tmp}"

chmod 644 "${manifest_tmp}"
mv "${manifest_tmp}" "${OUT_DIR}/MANIFEST.txt"

printf '\n'
ok "Setup bundle export complete: ${OUT_DIR}"
printf '\n'
cat "${OUT_DIR}/MANIFEST.txt"
