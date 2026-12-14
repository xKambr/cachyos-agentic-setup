---
name: dotfiles-sync
description: Manages and syncs CachyOS, KDE Plasma 6, fish, package lists, and Antigravity customizations cleanly across reinstalls. Use when setting up dotfiles tracking, writing .gitignore rules, exporting pacman -Qqe/-Qqm lists, or restoring configs while strictly excluding OAuth tokens, KWallet databases, conversation transcripts, caches, and API keys.
---
<!-- managed-by: cachyos-agentic-setup -->

# Dotfiles & Customization Sync Runbook

Use this workflow to version-control and restore CachyOS, KDE Plasma 6, `fish`, package manifests, and Antigravity (`agy`) customizations safely across fresh installs without ever leaking credentials, keyrings, or conversation logs.

## 1. What to Track (Allowlist Strategy)

Never track all of `$HOME`, `~/.config/`, or `~/.gemini/`. Track only curated, declarative config files:

- **Antigravity customizations:**
  - `~/.gemini/config/AGENTS.md`
  - `~/.gemini/config/skills/` (custom skills; files with `<!-- managed-by: cachyos-agentic-setup -->` are also re-created by `cachyos-agentic-setup.sh`)
  - `~/.gemini/config/hooks.json` (if present and secret-free)
  - `~/.gemini/antigravity-cli/settings.json` and `~/.gemini/antigravity-cli/keybindings.json` (verify no org/auth secrets before adding)
  - For `~/.gemini/config/mcp_config.json`, track only a sanitized template (`env` and `headers` redacted via `jq`) or let `cachyos-agentic-setup.sh` regenerate `plasma`.
- **`fish` shell config:**
  - `~/.config/fish/conf.d/` (including `90-agentic.fish` and custom drop-ins)
  - `~/.config/fish/functions/` and `~/.config/fish/config.fish`
  - Inspect `~/.config/fish/fish_variables` separately; do **not** track it blindly if universal variables hold tokens.
- **Selective KDE Plasma 6 configs (`~/.config/`):**
  - `~/.config/kdeglobals`
  - `~/.config/kglobalshortcutsrc`
  - `~/.config/kwinrc`
  - `~/.config/kcminputrc`
  - `~/.config/konsolerc`
  - `~/.config/yakuakerc`
  - Optionally `~/.config/plasma-org.kde.plasma.desktop-appletsrc` (review diffs carefully; skip noisy history/geometry files like `dolphinrc`, `katerc`, and `plasmashellrc`).
- **`pacman` package lists:**
  ```bash
  pacman -Qqen > pkglist-native.txt    # Explicit official repo packages (safe for pacman -S)
  pacman -Qqe  > pkglist-explicit.txt  # All explicit packages (native + foreign)
  pacman -Qqm  > pkglist-aur.txt       # Foreign / AUR packages
  ```

## 2. Mandatory `.gitignore` Exclusions

Ensure your dotfiles repo `.gitignore` strictly blocks OAuth tokens, KWallet databases, conversation transcripts, caches, and API keys:

```gitignore
# Antigravity OAuth, sessions, transcripts, sidecars, and logs
**/.gemini/jetski/
**/.gemini/antigravity-cli/conversations/
**/.gemini/**/transcript*
**/.gemini/**/*oauth*
**/.gemini/**/*auth*
**/.gemini/**/*credentials*
**/.gemini/**/*token*
**/.gemini/config/mcp_config.json
**/*.jsonl
**/*.log

# Keyrings, KWallet, SSH/GPG private keys, and CLI auth
**/.local/share/kwalletd/
**/.local/share/keyrings/
**/.gnupg/
**/.ssh/id_*
**/.ssh/*.key
**/.ssh/*.pem
**/.config/gh/hosts.yml

# Caches, shader stores, backups, and volatile runtime state
**/.cache/
**/mesa_shader_cache*
**/.local/share/Trash/
**/.local/share/Steam/
**/.config/fish/fish_variables
**/*.bak
**/*.bak.*

# Environment secrets and API keys
**/.env
**/.env.*
**/*secret*
**/*apikey*
**/*api_key*
```

## 3. Recommended Repo Setup (GNU `stow` or Bare Git)

- **GNU `stow` (cleanest separation):** Store allowlisted files under `~/dotfiles/{antigravity,fish,kde}/...` and symlink into `$HOME` with `stow -t ~ antigravity fish kde`.
- **Bare Git repo (in-place):**
  ```bash
  git init --bare "$HOME/.dotfiles"
  alias dot='git --git-dir="$HOME/.dotfiles" --work-tree="$HOME"'
  dot config --local status.showUntrackedFiles no
  ```
  Add only explicit files (`dot add -f` is never needed for ignored secrets—if Git says a file is ignored, stop and keep it excluded).

## 4. Pre-Commit Secret & Leak Check

Run this audit before every commit or push (especially to a public repo):

```bash
git diff --cached --stat
git diff --cached | grep -iE 'token|api[_-]?key|secret|bearer|password|BEGIN .* PRIVATE KEY' || true
git status --ignored --short
```

If `mcp_config.json` needs an exportable backup without secrets, redact `env` and `headers` first:
```bash
jq '(.mcpServers // {}) |= with_entries(.value |= (if has("env") then .env |= map_values("REDACTED") else . end | if has("headers") then .headers |= map_values("REDACTED") else . end))' ~/.gemini/config/mcp_config.json > mcp_config.redacted.json
```

## 5. Clean Reinstall & Restore Sequence

1. Install CachyOS (KDE Plasma + Btrfs/Snapper) and run `cachyos-agentic-setup.sh`.
2. Take a baseline snapshot before bulk restores:
   `sudo snapper -c root create --description "pre-dotfiles-restore"`
3. Sync and restore native official packages first:
   ```bash
   sudo pacman -Syu --needed - < pkglist-native.txt
   ```
4. Review `pkglist-aur.txt` and rebuild only still-needed AUR packages via `shelly install aur <pkg>` (inspecting each PKGBUILD).
5. Apply tracked `fish`, selective KDE configs, and `~/.gemini/config/` files (`stow` or selective copy without overwriting live `mcp_config.json` binary paths), then rebuild KDE service cache and reload session:
   ```bash
   kbuildsycoca6 --noincremental
   ```
6. Log out and back in, then launch `agy` to re-authenticate interactively with **Continue with Google** (never copy OAuth tokens or KWallet files across hosts unless intentionally migrating an encrypted local store).
