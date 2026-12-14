---
name: cachyos-security
description: Audits and hardens CachyOS safely before network or security changes. Use when checking open listening ports (ss -tulpn), configuring ufw firewall rules, hardening sshd, inspecting AUR PKGBUILDs with shelly or manually, verifying libsecret/KWallet keyring hygiene, or taking pre-change Snapper snapshots.
---
<!-- managed-by: cachyos-agentic-setup -->

# CachyOS Security & Hardening Runbook

Use this workflow to audit network exposure, firewall rules, SSH configuration, AUR packages, and local credential hygiene on CachyOS + KDE Plasma 6 without breaking workstation workflows.

## Safety Guardrail: Snapshot Before Changes

- Always explain what will change and confirm with the user **before** running `sudo` edits or modifying `/etc/ufw`, `/etc/ssh`, PAM, or firewall/service units.
- Take a Snapper root snapshot before applying security or network configuration changes:
  ```bash
  sudo snapper -c root create --description "pre-security: <short reason>"
  ```

## 1. Audit Open Listening Ports & Active Services

1. Inspect all TCP/UDP listening sockets and owning processes:
   ```bash
   sudo ss -tulpn
   ```
2. List enabled system services and check for unintended daemons:
   ```bash
   systemctl list-unit-files --state=enabled --type=service
   ```
3. Verify workstation posture:
   - Loopback-only listeners (`127.0.0.1` / `[::1]`) are expected for local tools.
   - Flag unexpected `0.0.0.0:*` or `[::]:*` binds and confirm whether LAN services (`kdeconnect`, `avahi-daemon`, `cups`, `sshd`) are intentionally enabled.

## 2. Review & Configure `ufw` Firewall

1. Check installed firewall tools and avoid running `ufw` and `firewalld` simultaneously:
   ```bash
   pacman -Q ufw firewalld 2>/dev/null || true
   sudo ufw status verbose
   systemctl is-active ufw firewalld 2>/dev/null || true
   ```
2. Apply a safe workstation baseline (deny unsolicited inbound, allow outbound; **add required SSH/LAN rules before enabling** if working remotely):
   ```bash
   sudo pacman -Syu --needed ufw
   sudo ufw default deny incoming
   sudo ufw default allow outgoing
   # Optional: only if SSH is intentionally enabled:
   # sudo ufw limit 22/tcp comment 'SSH rate-limit'
   # Optional: only if using KDE Connect on a trusted LAN:
   # sudo ufw allow 1714:1764/tcp comment 'KDE Connect'
   # sudo ufw allow 1714:1764/udp comment 'KDE Connect'
   sudo ufw enable
   sudo systemctl enable --now ufw
   ```

## 3. Harden SSH (Only If `sshd` Is Enabled)

1. Check whether OpenSSH server is enabled or running:
   ```bash
   systemctl is-enabled sshd 2>/dev/null || true
   systemctl is-active sshd 2>/dev/null || true
   ```
   If remote shell access is not needed on this desktop, leave `sshd.service` disabled and stopped.
2. If `sshd` is active, audit its effective configuration:
   ```bash
   sudo sshd -T | grep -E 'permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|x11forwarding|allowusers'
   ```
3. Write hardened overrides in a drop-in `/etc/ssh/sshd_config.d/90-hardening.conf`:
   ```text
   PermitRootLogin no
   PubkeyAuthentication yes
   PasswordAuthentication no
   KbdInteractiveAuthentication no
   X11Forwarding no
   ```
   - **Critical:** Verify key-based login (`ssh-ed25519`) works in a second session **before** disabling `PasswordAuthentication`.
   - Validate syntax before reloading: `sudo sshd -t && sudo systemctl reload sshd`.

## 4. Review AUR PKGBUILDs Before Building

Prefer official CachyOS/Arch repository packages (`pacman -Ss <pkg>`) over AUR whenever possible. When an AUR package is required:

1. **With `shelly` (CachyOS default):**
   - Inspect the PKGBUILD first:
     ```bash
     shelly search aur <pkg> --pkgbuild
     ```
   - Install interactively (`shelly install aur <pkg>`) so Shelly runs static security checks (obfuscation, risky `curl`/`wget`/`eval` scriptlets, privilege elevation, local ELF/binary sources, Unicode homographs) and locks the reviewed SHA-256 digest.
   - For local untrusted recipes, run `shelly build --review-only ./PKGBUILD` first and build isolated with `shelly build --isolated` (`-i`).
2. **Manual inspection (or `paru`):**
   ```bash
   git clone https://aur.archlinux.org/<pkg>.git && cd <pkg>
   ls -la && less PKGBUILD .SRCINFO
   ```
   Also inspect any `.install` scriptlets or local patch scripts listed in `source=()` before building (`makepkg -sri`).
3. **Red flags to reject immediately:**
   - Obfuscated payloads, `base64 -d | sh`, `eval`, or `curl`/`wget` piped to a shell in `prepare()`, `build()`, `package()`, or `.install` scripts.
   - `sudo`, `doas`, `pkexec`, or `su` inside PKGBUILD functions.
   - Unverified prebuilt binaries, `'SKIP'` checksums on static release tarballs, or suspicious maintainer/URL changes and lookalike names.

## 5. Verify `libsecret` / KWallet Keyring Hygiene

1. Confirm `libsecret`, `kwallet`, and `kwallet-pam` are installed and `org.freedesktop.secrets` is active in the user session:
   ```bash
   pacman -Q libsecret kwallet kwallet-pam 2>/dev/null
   busctl --user list | grep -iE 'secret|kwallet' || true
   ```
2. Verify KWallet is encrypted with a non-empty password (ideally synced with login via `kwallet-pam`) and check permissions (`700` dirs / `600` private files) on secret stores:
   ```bash
   stat -c '%a %U:%G %n' ~/.local/share/kwalletd ~/.ssh ~/.gnupg ~/.gemini 2>/dev/null || true
   ls -la ~/.ssh ~/.local/share/kwalletd 2>/dev/null || true
   ```
3. Check `~/.config/fish/`, `~/.bashrc`, and `~/.gemini/config/mcp_config.json` for accidental plaintext API keys or bearer tokens; store secrets in KWallet/`libsecret` or excluded local env files rather than tracked configs.

## 6. Report Findings Cleanly

Present audit findings grouped by severity (**Open Listeners**, **Firewall**, **SSH**, **AUR Packages**, **Keyring & Permissions**) with exact commands to verify each remediation.
