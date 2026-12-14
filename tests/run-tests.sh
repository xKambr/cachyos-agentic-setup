#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
TESTS_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)"
REPO_ROOT="$(cd -- "$TESTS_DIR/.." && pwd -P)"
IMAGE_NAME="${DOCKER_TEST_IMAGE:-cachyos-agentic-test}"

if [[ "${1:-}" != "--inside-container" ]]; then
  if ! command -v docker >/dev/null 2>&1; then
    echo "[error] docker is required to run the test suite." >&2
    exit 1
  fi
  echo "[test] Building Docker image '${IMAGE_NAME}'..."
  docker build -t "$IMAGE_NAME" -f "$TESTS_DIR/Dockerfile" "$TESTS_DIR"
  echo "[test] Running automated test suite inside Docker..."
  exec docker run --rm \
    -v "${REPO_ROOT}:/repo:ro" \
    "$IMAGE_NAME" \
    bash /repo/tests/run-tests.sh --inside-container
fi

# ==============================================================================
# Inside-container test suite
# ==============================================================================
PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '\033[1;32m[PASS]\033[0m %s\n' "$*"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$msg"
  else
    fail "$msg (expected: '$expected', actual: '$actual')"
  fi
}

assert_file_exists() {
  local path="$1"
  local msg="${2:-File exists: $path}"
  if [[ -f "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (missing: $path)"
  fi
}

assert_not_exists() {
  local path="$1"
  local msg="${2:-Path does not exist: $path}"
  if [[ ! -e "$path" && ! -L "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (unexpectedly exists: $path)"
  fi
}

WORK_ROOT="$(mktemp -d /tmp/cachyos-test-work.XXXXXX)"
ORIG_OS_RELEASE=""
if [[ -f /etc/os-release ]]; then
  ORIG_OS_RELEASE="${WORK_ROOT}/orig-os-release"
  cp -a /etc/os-release "$ORIG_OS_RELEASE"
fi

restore_system_files() {
  if [[ -n "${ORIG_OS_RELEASE}" && -f "${ORIG_OS_RELEASE}" ]]; then
    sudo cp -a "$ORIG_OS_RELEASE" /etc/os-release >/dev/null 2>&1 || true
  fi
  sudo rm -f /etc/pacman.conf >/dev/null 2>&1 || true
  rm -rf "$WORK_ROOT" >/dev/null 2>&1 || true
}
trap restore_system_files EXIT

cp -a /repo "$WORK_ROOT/repo"
WORK_REPO="$WORK_ROOT/repo"
chmod +x "$WORK_REPO/cachyos-agentic-setup.sh" "$WORK_REPO/tests/run-tests.sh" "$WORK_REPO/tests/mocks/"*

# ------------------------------------------------------------------------------
# (a) Static checks: bash -n and shellcheck
# ------------------------------------------------------------------------------
echo "[test] Section (a): bash -n and shellcheck..."
if bash -n "$WORK_REPO/cachyos-agentic-setup.sh"; then
  pass "bash -n cachyos-agentic-setup.sh"
else
  fail "bash -n cachyos-agentic-setup.sh"
fi

if shellcheck "$WORK_REPO/cachyos-agentic-setup.sh"; then
  pass "shellcheck cachyos-agentic-setup.sh"
else
  fail "shellcheck cachyos-agentic-setup.sh"
fi

if bash -n "$WORK_REPO/tests/run-tests.sh" && shellcheck "$WORK_REPO/tests/run-tests.sh"; then
  pass "bash -n & shellcheck tests/run-tests.sh"
else
  fail "bash -n & shellcheck tests/run-tests.sh"
fi

for mock_script in "$WORK_REPO/tests/mocks/"*; do
  if bash -n "$mock_script" && shellcheck "$mock_script"; then
    pass "bash -n & shellcheck $(basename "$mock_script")"
  else
    fail "bash -n & shellcheck $(basename "$mock_script")"
  fi
done

shopt -s nullglob
addon_scripts=("$WORK_REPO/addons/"*.sh)
shopt -u nullglob
if [[ ${#addon_scripts[@]} -gt 0 ]]; then
  for addon_script in "${addon_scripts[@]}"; do
    if bash -n "$addon_script" && shellcheck "$addon_script"; then
      pass "bash -n & shellcheck addons/$(basename "$addon_script")"
    else
      fail "bash -n & shellcheck addons/$(basename "$addon_script")"
    fi
  done
else
  pass "addons/*.sh not present yet (skipped optional addon lint)"
fi

# ------------------------------------------------------------------------------
# Fake /etc/os-release (CachyOS) & /etc/pacman.conf ([multilib]) + PATH mocks
# ------------------------------------------------------------------------------
sudo tee /etc/os-release >/dev/null <<'EOF'
NAME="CachyOS Linux"
PRETTY_NAME="CachyOS"
ID=cachyos
BUILD_ID=rolling
EOF

sudo tee /etc/pacman.conf >/dev/null <<'EOF'
[options]
Architecture = auto

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF

export PATH="${WORK_REPO}/tests/mocks:${PATH}"

# ------------------------------------------------------------------------------
# (c1) Fresh run
# ------------------------------------------------------------------------------
echo "[test] Section (c1) & (b): Fresh end-to-end run..."
HOME_FRESH="${WORK_ROOT}/home-fresh"
mkdir -p "$HOME_FRESH"
LOG_FRESH="${WORK_ROOT}/mock-fresh.log"
: > "$LOG_FRESH"

if HOME="$HOME_FRESH" MOCK_LOG_FILE="$LOG_FRESH" bash "$WORK_REPO/cachyos-agentic-setup.sh" >"${WORK_ROOT}/fresh.out" 2>"${WORK_ROOT}/fresh.err"; then
  pass "Fresh run exited 0"
else
  fail "Fresh run exited non-zero"
  cat "${WORK_ROOT}/fresh.out"
  cat "${WORK_ROOT}/fresh.err" >&2
fi

# Verify package install order: vulkan-intel + lib32-vulkan-intel before cachyos-gaming-meta
line_vulkan="$(grep -n 'pacman -S --needed --noconfirm vulkan-intel vulkan-tools' "$LOG_FRESH" | head -n1 | cut -d: -f1 || true)"
line_lib32="$(grep -n 'pacman -S --needed --noconfirm lib32-vulkan-intel' "$LOG_FRESH" | head -n1 | cut -d: -f1 || true)"
line_gaming="$(grep -n 'pacman -S --needed --noconfirm cachyos-gaming-meta' "$LOG_FRESH" | head -n1 | cut -d: -f1 || true)"

if [[ -n "$line_vulkan" && -n "$line_lib32" && -n "$line_gaming" ]] \
   && (( line_vulkan < line_gaming && line_lib32 < line_gaming )); then
  pass "Package order puts vulkan-intel ($line_vulkan) & lib32-vulkan-intel ($line_lib32) before cachyos-gaming-meta ($line_gaming)"
else
  fail "Package install order invalid (vulkan=$line_vulkan, lib32=$line_lib32, gaming=$line_gaming)"
fi

# Verify mcp_config.json valid JSON with plasma
MCP_FRESH="${HOME_FRESH}/.gemini/config/mcp_config.json"
assert_file_exists "$MCP_FRESH" "mcp_config.json created"
if jq -e --arg bin "${HOME_FRESH}/.local/bin/plasma-mcp" \
  'type == "object" and .mcpServers.plasma.command == $bin and .mcpServers.plasma.args == []' \
  "$MCP_FRESH" >/dev/null 2>&1; then
  pass "mcp_config.json valid JSON with plasma command and empty args"
else
  fail "mcp_config.json validation failed"
fi

# Verify AGENTS.md + core & extra skills
assert_file_exists "${HOME_FRESH}/.gemini/config/AGENTS.md" "AGENTS.md created"
for skill in diagnose-crash cachyos-maintenance gaming-triage cachyos-security dotfiles-sync; do
  assert_file_exists "${HOME_FRESH}/.gemini/config/skills/${skill}/SKILL.md" "Skill installed: ${skill}"
done

# Verify agy-launch executable & runnable
if [[ -x "${HOME_FRESH}/.local/bin/agy-launch" ]] \
   && HOME="$HOME_FRESH" "${HOME_FRESH}/.local/bin/agy-launch" --version | grep -q 'agy 1.0.0-mock'; then
  pass "agy-launch is executable and runs mock agy"
else
  fail "agy-launch missing, not executable, or failed execution"
fi

# Verify agy-agent.desktop valid with expanded $HOME
DESKTOP_FRESH="${HOME_FRESH}/.local/share/applications/agy-agent.desktop"
assert_file_exists "$DESKTOP_FRESH" "agy-agent.desktop created"
if desktop-file-validate "$DESKTOP_FRESH"; then
  pass "agy-agent.desktop passes desktop-file-validate"
else
  fail "agy-agent.desktop failed desktop-file-validate"
fi
if grep -qF "${HOME_FRESH}/.local/bin/agy-launch" "$DESKTOP_FRESH" \
   && ! grep -qF "\${HOME}" "$DESKTOP_FRESH" \
   && ! grep -qF "\$HOME" "$DESKTOP_FRESH"; then
  pass "agy-agent.desktop Exec path has expanded HOME"
else
  fail "agy-agent.desktop Exec path does not have expanded HOME"
fi

# Verify kwriteconfig6 & Snapper baseline called
if grep -qF "kwriteconfig6 --file kglobalshortcutsrc --group services --group agy-agent.desktop --key _launch Meta+Ctrl+A" "$LOG_FRESH" \
   && grep -qF "Meta+Ctrl+A" "${HOME_FRESH}/.config/kglobalshortcutsrc"; then
  pass "kwriteconfig6 registered Meta+Ctrl+A shortcut"
else
  fail "kwriteconfig6 registration check failed"
fi

if grep -qF "snapper -c root create --description cachyos-agentic-clean-baseline" "$LOG_FRESH"; then
  pass "Snapper baseline snapshot called"
else
  fail "Snapper baseline snapshot was not called"
fi

# (b) Fish syntax check on generated 90-agentic.fish
FISH_FRESH="${HOME_FRESH}/.config/fish/conf.d/90-agentic.fish"
assert_file_exists "$FISH_FRESH" "90-agentic.fish created"
if fish -n "$FISH_FRESH"; then
  pass "fish -n passes on 90-agentic.fish"
else
  fail "fish -n failed on 90-agentic.fish"
fi
if HOME="$HOME_FRESH" fish -i -c "source '$FISH_FRESH'; functions -q a ap ask diagnose-crash snap-now" >/dev/null 2>&1; then
  pass "fish functions (a, ap, ask, diagnose-crash, snap-now) load cleanly"
else
  fail "fish functions failed to load cleanly"
fi

# Verify .bashrc updated once
bashrc_count="$(grep -cF '# >>> cachyos-agentic-setup PATH >>>' "${HOME_FRESH}/.bashrc" || true)"
assert_eq "1" "$bashrc_count" ".bashrc PATH block added once on fresh run"

# ------------------------------------------------------------------------------
# (c2) Second idempotent re-run
# ------------------------------------------------------------------------------
echo "[test] Section (c2): Idempotent re-run, mcp_config preservation, and .bak handling..."
jq '.mcpServers.plasma.env = {"KEEP_VAR": "preserved"} | .mcpServers.extra = {"command": "/usr/bin/extra", "args": ["--flag"]}' \
  "$MCP_FRESH" > "${MCP_FRESH}.tmp"
mv "${MCP_FRESH}.tmp" "$MCP_FRESH"

printf 'custom unmanaged rules\n' > "${HOME_FRESH}/.gemini/config/AGENTS.md"

LOG_RERUN="${WORK_ROOT}/mock-rerun.log"
: > "$LOG_RERUN"
if HOME="$HOME_FRESH" MOCK_LOG_FILE="$LOG_RERUN" bash "$WORK_REPO/cachyos-agentic-setup.sh" >"${WORK_ROOT}/rerun.out" 2>"${WORK_ROOT}/rerun.err"; then
  pass "Second idempotent run exited 0"
else
  fail "Second idempotent run exited non-zero"
  cat "${WORK_ROOT}/rerun.err" >&2
fi

bashrc_count_2="$(grep -cF '# >>> cachyos-agentic-setup PATH >>>' "${HOME_FRESH}/.bashrc" || true)"
assert_eq "1" "$bashrc_count_2" ".bashrc PATH block still appears only once after re-run"

if jq -e --arg bin "${HOME_FRESH}/.local/bin/plasma-mcp" \
  '.mcpServers.extra.command == "/usr/bin/extra" and .mcpServers.extra.args == ["--flag"] and .mcpServers.plasma.command == $bin and .mcpServers.plasma.env.KEEP_VAR == "preserved"' \
  "$MCP_FRESH" >/dev/null 2>&1; then
  pass "mcp_config.json preserved existing servers and plasma env across re-run"
else
  fail "mcp_config.json lost existing servers or plasma env on re-run"
fi

assert_file_exists "${HOME_FRESH}/.gemini/config/AGENTS.md.bak" "Unmanaged AGENTS.md backed up to .bak on first overwrite"
if grep -qF "custom unmanaged rules" "${HOME_FRESH}/.gemini/config/AGENTS.md.bak" \
   && grep -qF "<!-- managed-by: cachyos-agentic-setup -->" "${HOME_FRESH}/.gemini/config/AGENTS.md"; then
  pass "Unmanaged AGENTS.md.bak preserved original content and AGENTS.md updated with managed content"
else
  fail "Unmanaged AGENTS.md backup/overwrite verification failed"
fi

assert_not_exists "${HOME_FRESH}/.gemini/config/skills/diagnose-crash/SKILL.md.bak" "Managed diagnose-crash SKILL.md updated without .bak"
assert_not_exists "${HOME_FRESH}/.gemini/config/skills/cachyos-maintenance/SKILL.md.bak" "Managed cachyos-maintenance SKILL.md updated without .bak"
assert_not_exists "${HOME_FRESH}/.config/fish/conf.d/90-agentic.fish.bak" "Managed 90-agentic.fish updated without .bak"
assert_not_exists "${HOME_FRESH}/.local/bin/agy-launch.bak" "Managed agy-launch updated without .bak"
assert_not_exists "${HOME_FRESH}/.local/share/applications/agy-agent.desktop.bak" "Managed agy-agent.desktop updated without .bak"

# Third run must NOT create a timestamped backup of AGENTS.md now that it is managed
if HOME="$HOME_FRESH" MOCK_LOG_FILE="$LOG_RERUN" bash "$WORK_REPO/cachyos-agentic-setup.sh" >/dev/null 2>&1; then
  shopt -s nullglob
  agents_baks=("${HOME_FRESH}/.gemini/config/AGENTS.md.bak"*)
  shopt -u nullglob
  assert_eq "1" "${#agents_baks[@]}" "Managed AGENTS.md does not create additional .bak files on subsequent re-runs"
else
  fail "Third run exited non-zero"
fi

# Non-object JSON recovery in mcp_config.json
HOME_BADJSON="${WORK_ROOT}/home-badjson"
mkdir -p "${HOME_BADJSON}/.gemini/config"
printf '[]\n' > "${HOME_BADJSON}/.gemini/config/mcp_config.json"
if HOME="$HOME_BADJSON" MOCK_LOG_FILE="${WORK_ROOT}/mock-badjson.log" bash "$WORK_REPO/cachyos-agentic-setup.sh" --no-gaming --no-theming --no-snapshot --no-extra-skills >/dev/null 2>&1 \
   && jq -e 'type == "object" and (.mcpServers.plasma.command | length > 0)' "${HOME_BADJSON}/.gemini/config/mcp_config.json" >/dev/null 2>&1 \
   && [[ -f "${HOME_BADJSON}/.gemini/config/mcp_config.json.bak" ]]; then
  pass "Non-object mcp_config.json backed up and replaced with valid JSON object"
else
  fail "Non-object mcp_config.json recovery failed"
fi

# ------------------------------------------------------------------------------
# (c3) Extra skills: cloned-repo vs standalone curl vs offline curl
# ------------------------------------------------------------------------------
echo "[test] Section (c3): Extra skills local-repo vs standalone curl & offline fallback..."
CLONED_DIR="${WORK_ROOT}/cloned-fixture"
mkdir -p "$CLONED_DIR"
cp "$WORK_REPO/cachyos-agentic-setup.sh" "$CLONED_DIR/cachyos-agentic-setup.sh"
for skill in gaming-triage cachyos-security dotfiles-sync; do
  mkdir -p "$CLONED_DIR/skills/$skill"
  if [[ -f "$WORK_REPO/skills/$skill/SKILL.md" ]]; then
    cp "$WORK_REPO/skills/$skill/SKILL.md" "$CLONED_DIR/skills/$skill/SKILL.md"
  else
    cat > "$CLONED_DIR/skills/$skill/SKILL.md" <<EOF
---
name: ${skill}
description: Fixture skill ${skill}.
---
<!-- managed-by: cachyos-agentic-setup -->
# ${skill}
EOF
  fi
done
HOME_CLONED="${WORK_ROOT}/home-cloned"
mkdir -p "$HOME_CLONED"
LOG_CLONED="${WORK_ROOT}/mock-cloned.log"
: > "$LOG_CLONED"
if HOME="$HOME_CLONED" MOCK_LOG_FILE="$LOG_CLONED" bash "$CLONED_DIR/cachyos-agentic-setup.sh" --no-gaming --no-theming --no-snapshot >/dev/null 2>&1 \
   && ! grep -qF "raw.githubusercontent.com" "$LOG_CLONED" \
   && [[ -f "${HOME_CLONED}/.gemini/config/skills/gaming-triage/SKILL.md" ]] \
   && [[ -f "${HOME_CLONED}/.gemini/config/skills/cachyos-security/SKILL.md" ]] \
   && [[ -f "${HOME_CLONED}/.gemini/config/skills/dotfiles-sync/SKILL.md" ]]; then
  pass "Cloned-repo mode installs local extra skills without curling GitHub"
else
  fail "Cloned-repo extra skills check failed"
fi

STANDALONE_DIR="${WORK_ROOT}/standalone-fixture"
mkdir -p "$STANDALONE_DIR"
cp "$WORK_REPO/cachyos-agentic-setup.sh" "$STANDALONE_DIR/cachyos-agentic-setup.sh"

HOME_STANDALONE="${WORK_ROOT}/home-standalone"
mkdir -p "$HOME_STANDALONE"
LOG_STANDALONE="${WORK_ROOT}/mock-standalone.log"
: > "$LOG_STANDALONE"
if HOME="$HOME_STANDALONE" MOCK_LOG_FILE="$LOG_STANDALONE" bash "$STANDALONE_DIR/cachyos-agentic-setup.sh" --no-gaming --no-theming --no-snapshot >/dev/null 2>&1 \
   && grep -qF "raw.githubusercontent.com/xKambr/cachyos-agentic-setup/main/skills/gaming-triage/SKILL.md" "$LOG_STANDALONE" \
   && [[ -f "${HOME_STANDALONE}/.gemini/config/skills/gaming-triage/SKILL.md" ]] \
   && [[ -f "${HOME_STANDALONE}/.gemini/config/skills/cachyos-security/SKILL.md" ]] \
   && [[ -f "${HOME_STANDALONE}/.gemini/config/skills/dotfiles-sync/SKILL.md" ]]; then
  pass "Standalone curl mode downloads and installs all extra skills"
else
  fail "Standalone curl extra skills check failed"
fi

HOME_OFFLINE="${WORK_ROOT}/home-offline"
mkdir -p "$HOME_OFFLINE"
LOG_OFFLINE="${WORK_ROOT}/mock-offline.log"
: > "$LOG_OFFLINE"
if HOME="$HOME_OFFLINE" MOCK_LOG_FILE="$LOG_OFFLINE" MOCK_CURL_MODE="offline-skills" \
   bash "$STANDALONE_DIR/cachyos-agentic-setup.sh" --no-gaming --no-theming --no-snapshot >/dev/null 2>"${WORK_ROOT}/offline.err" \
   && grep -qi 'could not download extra skill' "${WORK_ROOT}/offline.err" \
   && [[ ! -e "${HOME_OFFLINE}/.gemini/config/skills/gaming-triage/SKILL.md" ]]; then
  pass "Standalone offline mode warns non-fatally when extra skills are unavailable"
else
  fail "Standalone offline mode check failed"
fi

# ------------------------------------------------------------------------------
# (c4) Flag runs & refusals
# ------------------------------------------------------------------------------
echo "[test] Section (c4): CLI flags, unknown flag failure, and root refusal..."
help_out="$(bash "$WORK_REPO/cachyos-agentic-setup.sh" --help)"
if grep -qF -- "--no-extra-skills" <<< "$help_out" \
   && grep -qF -- "--no-gaming" <<< "$help_out" \
   && grep -qF -- "--no-theming" <<< "$help_out" \
   && grep -qF -- "--no-snapshot" <<< "$help_out" \
   && grep -qF -- "--force" <<< "$help_out"; then
  pass "--help exits 0 and documents all flags including --no-extra-skills"
else
  fail "--help output missing expected flags"
fi

# --no-gaming
HOME_NOGAMING="${WORK_ROOT}/home-nogaming"
mkdir -p "$HOME_NOGAMING"
LOG_NOGAMING="${WORK_ROOT}/mock-nogaming.log"
: > "$LOG_NOGAMING"
if HOME="$HOME_NOGAMING" MOCK_LOG_FILE="$LOG_NOGAMING" bash "$WORK_REPO/cachyos-agentic-setup.sh" --no-gaming >/dev/null 2>&1 \
   && grep -qF "pacman -S --needed --noconfirm vulkan-intel" "$LOG_NOGAMING" \
   && ! grep -qE "cachyos-gaming-meta|cachyos-gaming-applications|lib32-vulkan-intel" "$LOG_NOGAMING"; then
  pass "--no-gaming skips gaming metapackages and lib32-vulkan-intel"
else
  fail "--no-gaming flag check failed"
fi

# --no-theming
HOME_NOTHEME="${WORK_ROOT}/home-notheme"
mkdir -p "$HOME_NOTHEME"
LOG_NOTHEME="${WORK_ROOT}/mock-notheme.log"
: > "$LOG_NOTHEME"
if HOME="$HOME_NOTHEME" MOCK_LOG_FILE="$LOG_NOTHEME" bash "$WORK_REPO/cachyos-agentic-setup.sh" --no-theming >/dev/null 2>&1 \
   && grep -qF "uv tool install --upgrade plasma-mcp" "$LOG_NOTHEME" \
   && ! grep -qF "kde-customizer" "$LOG_NOTHEME"; then
  pass "--no-theming skips kde-customizer while installing plasma-mcp"
else
  fail "--no-theming flag check failed"
fi

# --no-snapshot
HOME_NOSNAP="${WORK_ROOT}/home-nosnap"
mkdir -p "$HOME_NOSNAP"
LOG_NOSNAP="${WORK_ROOT}/mock-nosnap.log"
: > "$LOG_NOSNAP"
if HOME="$HOME_NOSNAP" MOCK_LOG_FILE="$LOG_NOSNAP" bash "$WORK_REPO/cachyos-agentic-setup.sh" --no-snapshot >/dev/null 2>&1 \
   && ! grep -qF "snapper -c root create" "$LOG_NOSNAP"; then
  pass "--no-snapshot skips baseline Snapper snapshot"
else
  fail "--no-snapshot flag check failed"
fi

# --no-extra-skills
HOME_NOSKILLS="${WORK_ROOT}/home-noskills"
mkdir -p "$HOME_NOSKILLS"
LOG_NOSKILLS="${WORK_ROOT}/mock-noskills.log"
: > "$LOG_NOSKILLS"
if HOME="$HOME_NOSKILLS" MOCK_LOG_FILE="$LOG_NOSKILLS" bash "$WORK_REPO/cachyos-agentic-setup.sh" --no-extra-skills >/dev/null 2>&1 \
   && [[ -f "${HOME_NOSKILLS}/.gemini/config/skills/diagnose-crash/SKILL.md" ]] \
   && [[ -f "${HOME_NOSKILLS}/.gemini/config/skills/cachyos-maintenance/SKILL.md" ]] \
   && [[ ! -e "${HOME_NOSKILLS}/.gemini/config/skills/gaming-triage/SKILL.md" ]] \
   && [[ ! -e "${HOME_NOSKILLS}/.gemini/config/skills/cachyos-security/SKILL.md" ]] \
   && [[ ! -e "${HOME_NOSKILLS}/.gemini/config/skills/dotfiles-sync/SKILL.md" ]]; then
  pass "--no-extra-skills installs core skills only and skips extra modular skills"
else
  fail "--no-extra-skills flag check failed"
fi

# Unknown flag failure
if bash "$WORK_REPO/cachyos-agentic-setup.sh" --unknown-flag-xyz >/dev/null 2>&1; then
  fail "Unknown flag unexpectedly succeeded"
else
  pass "Unknown flag exits non-zero"
fi

# Root-user refusal
if sudo bash "$WORK_REPO/cachyos-agentic-setup.sh" >/dev/null 2>"${WORK_ROOT}/root.err"; then
  fail "Root execution unexpectedly succeeded"
else
  if grep -qi "root" "${WORK_ROOT}/root.err"; then
    pass "Root execution refused with clear error"
  else
    fail "Root execution failed without root refusal message"
  fi
fi

# Non-CachyOS OS refusal and --force override
if [[ -f "$ORIG_OS_RELEASE" ]]; then
  sudo cp -a "$ORIG_OS_RELEASE" /etc/os-release
else
  sudo tee /etc/os-release >/dev/null <<< 'ID=ubuntu'
fi
if HOME="$HOME_NOSKILLS" bash "$WORK_REPO/cachyos-agentic-setup.sh" >/dev/null 2>&1; then
  fail "Non-CachyOS OS unexpectedly succeeded without --force"
else
  pass "Non-CachyOS OS refused without --force"
fi

HOME_FORCE="${WORK_ROOT}/home-force"
mkdir -p "$HOME_FORCE"
if HOME="$HOME_FORCE" MOCK_LOG_FILE="${WORK_ROOT}/mock-force.log" \
   bash "$WORK_REPO/cachyos-agentic-setup.sh" --force --no-gaming --no-theming --no-snapshot --no-extra-skills >/dev/null 2>&1; then
  pass "--force allows continuing on non-CachyOS /etc/os-release"
else
  fail "--force flag check failed"
fi

# Optional tool resilience: kde-customizer failure and kwriteconfig6 failure are non-fatal
HOME_RESILIENCE="${WORK_ROOT}/home-resilience"
mkdir -p "$HOME_RESILIENCE"
ALT_AGY_DIR="${WORK_ROOT}/alt-agy-bin"
mkdir -p "$ALT_AGY_DIR"
cat > "${ALT_AGY_DIR}/agy" <<'EOF'
#!/usr/bin/env bash
echo "agy alt-path 1.0"
EOF
chmod +x "${ALT_AGY_DIR}/agy"
if PATH="${ALT_AGY_DIR}:${PATH}" HOME="$HOME_RESILIENCE" MOCK_LOG_FILE="${WORK_ROOT}/mock-resilience.log" \
   MOCK_UV_FAIL_THEMING=1 MOCK_KWRITE_FAIL=1 \
   bash "$WORK_REPO/cachyos-agentic-setup.sh" --force --no-gaming --no-snapshot --no-extra-skills >/dev/null 2>"${WORK_ROOT}/resilience.err" \
   && grep -qi 'kde-customizer install failed' "${WORK_ROOT}/resilience.err" \
   && grep -qi 'kwriteconfig6 failed' "${WORK_ROOT}/resilience.err" \
   && PATH="${ALT_AGY_DIR}:${PATH}" HOME="$HOME_RESILIENCE" "${HOME_RESILIENCE}/.local/bin/agy-launch" --version | grep -q 'agy alt-path 1.0'; then
  pass "Optional kde-customizer/kwriteconfig6 failures warn non-fatally and agy-launch resolves agy on PATH"
else
  fail "Resilience or agy-launch PATH fallback check failed"
fi

# Verify no leaked .cachyos-agentic.tmp.* temp files remain
shopt -s nullglob dotglob
leaked_tmps=("${HOME_FRESH}/.gemini/config/.cachyos-agentic.tmp."* "${HOME_FRESH}/.local/bin/.cachyos-agentic.tmp."* "${HOME_FRESH}/.config/fish/conf.d/.cachyos-agentic.tmp."*)
shopt -u nullglob dotglob
assert_eq "0" "${#leaked_tmps[@]}" "No leaked temporary files remain after runs"

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
printf '\n[test] Results: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [[ "$FAIL_COUNT" -ne 0 ]]; then
  exit 1
fi
