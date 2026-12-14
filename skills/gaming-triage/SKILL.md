---
name: gaming-triage
description: Troubleshoots Steam, Proton, Lutris, Heroic, Gamescope, and MangoHud gaming issues on CachyOS with Intel Arc B580 (xe and Mesa ANV Vulkan) and 16 GB RAM. Use when diagnosing ReBAR, Vulkan ICDs, lib32-vulkan-intel, DXVK/vkd3d-proton flags, PipeWire audio crackle, shader caches, or xe/OOM kernel errors.
---
<!-- managed-by: cachyos-agentic-setup -->

# Gaming Triage Runbook (CachyOS + Intel Arc B580)

Use this workflow when a game fails to launch, stutters, crackles, crashes, or drops frames on this CachyOS + KDE Plasma 6 Wayland rig (Intel Arc B580 12 GB on `xe` + Mesa ANV Vulkan, 16 GB RAM + zram).

## 1. Verify `xe` Driver, ReBAR, and Vulkan ICDs (64-bit + 32-bit)

1. Confirm the active GPU driver is `xe` (not legacy `i915` or fallback software rendering):
   ```bash
   lsmod | awk '$1 == "xe" || $1 == "i915" {print $1}'
   gpu_bdf="$(lspci -D | awk '/VGA|Display|3D/{print $1; exit}')"
   lspci -k -s "$gpu_bdf"
   ```
2. Verify **Resizable BAR (ReBAR)** is active (expect a 12G/16G memory window; `256M` means BIOS ReBAR or Above 4G Decoding is disabled):
   ```bash
   sudo lspci -vv -s "$gpu_bdf" | grep -E 'Region|Resizable BAR|BAR [0-9]:|Memory at'
   ```
   If ReBAR is capped at 256 MB, instruct the user to enable **Resizable BAR** + **Above 4G Decoding** and disable **CSM** in UEFI/BIOS.
3. Confirm Mesa ANV (`vulkan-intel`) and 32-bit (`lib32-vulkan-intel`) Vulkan support:
   ```bash
   vulkaninfo --summary
   pacman -Q vulkan-intel lib32-vulkan-intel vulkan-tools
   ls -1 /usr/share/vulkan/icd.d/
   ```
   - `deviceName` must list the Intel Arc B580 / Battlemage device, **never** `llvmpipe`.
   - Many Steam/Proton/Wine launchers are 32-bit and fail silently if `lib32-vulkan-intel` is missing (requires `[multilib]` enabled in `/etc/pacman.conf`).
   - If multiple ICDs conflict, test forcing Intel ANV:
     `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/intel_icd.x86_64.json:/usr/share/vulkan/icd.d/intel_icd.i686.json %command%`

## 2. Capture Proton, Wine, and Launcher Logs

- **Steam:** Set launch options to `PROTON_LOG=1 %command%` (writes `~/steam-<AppID>.log`) and inspect recent client logs in `~/.local/share/Steam/logs/`.
- **Lutris / Heroic:** Enable Wine/runner debug logging in game settings, or launch from terminal (`lutris -d` / `heroic`) with `PROTON_LOG=1` or `WINEDEBUG=+err,+seh`.
- **Proton & Sync Triage:**
  - Compare `proton-cachyos`, `Proton Experimental`, and `GE-Proton`.
  - Test `PROTON_NO_ESYNC=1` or `PROTON_NO_FSYNC=1` if a title freezes on startup or trips anti-cheat.
  - Test `PROTON_ENABLE_WAYLAND=1` for native Wayland cursor/focus bugs (omit if it causes black-screen issues).

## 3. DXVK, `vkd3d-proton`, Gamescope, and MangoHud Flags

- **Isolate overlay/layer hooks first:** Remove extra wrappers (`mangohud`, `gamescope`, `vkbasalt`) if a game crashes on init, then re-add one at a time.
- **DX9–DX11 (DXVK):**
  - Verify backend and VRAM usage: `DXVK_HUD=fps,devinfo,api,memory %command%`
  - Capture translation warnings: `DXVK_LOG_LEVEL=info`
- **DX12 (`vkd3d-proton`):**
  - Capture D3D12 errors: `VKD3D_DEBUG=warn PROTON_LOG=1 %command%`
  - Only add `VKD3D_CONFIG=dxr11` when explicitly testing ray tracing; disable in-game RT if hitting hangs or frame-time cliffs.
- **MangoHud & Gamescope:**
  - `MANGOHUD=1 %command%` (or `mangohud %command%`) to check GPU/CPU bottlenecks, frame-time spikes, and RAM/VRAM pressure.
  - For Wayland scaling, fullscreen lock, or HDR swapchain glitches, test:
    `gamescope -W 1920 -H 1080 -f -- %command%`

## 4. Shader Cache Stutter vs. Corruption

- **Mesa ANV global cache:** `~/.cache/mesa_shader_cache/` or `~/.cache/mesa_shader_cache_db/`.
- **Steam per-game cache:** `~/.local/share/Steam/steamapps/shadercache/<AppID>/` (DXVK, `vkd3d-proton`, and Fossilize caches).
- After a Mesa or Proton update, test once with `MESA_SHADER_CACHE_DISABLE=true %command%` to confirm cache corruption before clearing only the affected game's `shadercache/<AppID>/` folder (avoid wiping all caches indiscriminately).

## 5. PipeWire Audio Crackle & XRUN Checks

1. Reproduce the audio crackle while watching `pw-top` (look for low `QUANT` like `64`/`128` paired with climbing `ERR` xruns) and check current settings:
   ```bash
   pw-top
   pw-metadata -n settings
   ```
2. Test a larger runtime buffer (resets on reboot; pass `0` to revert):
   ```bash
   pw-metadata -n settings 0 clock.force-quantum 1024
   ```
   For 44.1 kHz Wine/Proton resampling glitches, also test `pw-metadata -n settings 0 clock.force-rate 48000` or launch with `PULSE_LATENCY_MSEC=60 %command%`.
3. To persist a safe minimum quantum, create `~/.config/pipewire/pipewire.conf.d/99-gaming-quantum.conf` (`context.properties = { default.clock.min-quantum = 512 }`) and run `systemctl --user restart pipewire pipewire-pulse wireplumber`.

## 6. Kernel `xe` GPU Resets and 16 GB RAM / OOM Events

1. Immediately after a hang, device lost error, or sudden exit, check kernel logs:
   ```bash
   sudo dmesg -T --level=err,warn | grep -iE 'xe|drm|gpu|hang|reset|oom|killed|memory' | tail -n 80
   journalctl -b -k -p warning..emerg --no-pager -n 80
   ```
2. Check 16 GB RAM + zram pressure:
   ```bash
   free -h && zramctl
   ```
   If `oom-killer` or `systemd-oomd` fired—or if VRAM/RAM is tight—close heavy browsers/background apps, confirm zram is active, and verify no local AI runner (`ollama ps`) is holding GPU memory.

## 7. Reporting & Guardrails

- Summarize the exact failing layer (ReBAR/BIOS, missing `lib32-vulkan-intel`, Proton/DXVK/`vkd3d-proton`, shader cache, PipeWire xruns, `xe` reset, or OOM) and the verified fix or launch options.
- Before editing `/etc`, kernel parameters, or downgrading Mesa/kernel packages, confirm with the user and take a Snapper snapshot first:
  `sudo snapper -c root create --description "pre-gaming-fix: <short reason>"`
