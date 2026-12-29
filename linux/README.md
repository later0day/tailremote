# Linux host

This is the **later0day/tailremote** fork. Use current `main` and the [source-build instructions](#build-from-source): no eligible **2.5.3+** fork packages are published as of the documented 2026-12-29 check. Historical v2.5.2 and upstream packages do not include the current source; no official/R2 updater fallback is used. See the [fork update policy](../docs/UPDATING-FORK.md).

The Linux **native host** uses Tailscale or LAN/VPN. Linux can be a **browser viewer** of a Cloudflare-connected Mac; native Cloudflare hosting is Mac-only. See the [three-mode overview](../README.md#choose-a-connection-mode).

Native C11 Wayland host with PipeWire audio, Wayland/portal capture and input, hardware HEVC/H.264 encoding (NVENC, VA-API, and x264/OpenH264 software fallback), native Wayland Hub UI, clipboard sync (`wl-clipboard`), sleep inhibit, Wake-on-LAN, and in-app updates.

## Install

Until an eligible fork release exists, build from source below. The package commands here are for a future reviewed package whose version, repository/channel, canonical URL and SHA-256 satisfy the update policy; they are not instructions to install an old or upstream binary.

- **Arch Linux / Omarchy (x86_64):**
  ```sh
  sudo pacman -U tailremote-*.pkg.tar.zst
  systemctl --user enable --now tailremote-host.service
  ```
- **Ubuntu 24.04+ / Debian (amd64 / arm64):**
  ```sh
  sudo apt install ./tailremote*amd64.deb   # or tailremote*arm64.deb
  systemctl --user enable --now tailremote-host.service
  ```

Enable HTTPS Certificates in your [Tailscale Admin Console](https://login.tailscale.com/admin/dns) (or switch TailRemote to **LAN / VPN** mode), then run `tailremote status` or open the Hub UI (`tailremote`) to connect.

## Support Matrix

### Tested & Supported

The following environments and feature matrix are retained from the **upstream support reference**. They describe intended platform capability, not fresh full Wayland/desktop acceptance of this fork. Source-level/native contract results and remaining gaps are listed in the [validation index](../docs/CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline):

| Environment | Packaging | Capture & Input | Audio | Virtual Display | Hardware Video |
| :--- | :--- | :--- | :---: | :---: | :--- |
| **Hyprland** (Omarchy / Arch) | `.pkg.tar.zst` | Native Wayland / wlroots | **Yes** | **Yes** | NVENC / VA-API / SW |
| **Sway** (Arch / Ubuntu / Debian) | `.pkg.tar.zst` / `.deb` | Native Wayland / wlroots | **Yes** | **Yes** | NVENC / VA-API / SW |
| **GNOME Wayland** (Ubuntu 24.04+ / Arch) | `.deb` / `.pkg.tar.zst` | `xdg-desktop-portal` + PipeWire | **Yes** | **Yes**¹ | NVENC / VA-API / SW |
| **KDE Plasma 6 Wayland** (Arch / Ubuntu / Debian) | `.pkg.tar.zst` / `.deb` | `xdg-desktop-portal` + PipeWire | **Yes** | **Yes**² | NVENC / VA-API / SW |

<sub>¹ GNOME virtual displays use `xdg-desktop-portal` with live Match Screen resize; requires a one-time local approval (remembered automatically) and an active unlocked session.</sub><br />
<sub>² KDE virtual displays require Plasma 6.5+ (live Match Screen resize requires Plasma 6.8+) and a one-time local approval (remembered automatically).</sub><br />
<sub>System audio uses PipeWire across all supported sessions. Display wake (DPMS) works on Hyprland and Sway; sleep inhibit works everywhere.</sub>

### Best-Effort

May work via standard Wayland protocols, without per-compositor guarantees:

- Other Wayland compositors implementing `xdg-desktop-portal` (`ScreenCast` + `RemoteDesktop`) + PipeWire, or standard `wlroots` screencopy / virtual-pointer / virtual-keyboard protocols (e.g. Niri, River, COSMIC).
- Other Linux distributions (e.g. Fedora, NixOS, openSUSE) built from source with CMake + Ninja.

### Not Supported

- **X11 sessions** (Wayland only; if you need X11, there is an unofficial community fork at [iamcheyan/tailremotex11](https://github.com/iamcheyan/tailremotex11), which is third-party and not maintained or endorsed by TailRemote).
- Legacy distributions without PipeWire and `xdg-desktop-portal`.

## Requesting New Distros or Compositors

For fork-specific problems, use [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues), with redacted diagnostics; security reports follow the [private-report policy](../SECURITY.md#reporting-a-vulnerability). For the upstream project’s platform roadmap, the retained reference is **[Linux Support Tracking Issue (#1)](https://github.com/LewisOrton/tailremote/issues/1)** for additional distributions, package formats (`.rpm`, Nix, Flatpak), Wayland compositors, or architectures. Open a separate issue only for concrete bugs on **Tested & Supported** setups above.

## Build from source

Requires CMake 3.20+, Ninja, pkg-config, a C11 compiler, Wayland development headers (`wayland-protocols`), DRM headers (`libdrm-dev` / `libdrm`), OpenSSL (`libssl-dev` / `openssl`), and PAM headers (`libpam0g-dev` / `pam`). Install PipeWire (`libpipewire-0.3-dev`) for audio/portal capture and `libsystemd` (`libsystemd-dev`) for `xdg-desktop-portal` support, plus `libei` (`libei-dev`) for virtual display input (`libxkbcommon` and `wl-clipboard` are runtime dependencies):

```sh
cmake -S linux -B linux/build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build linux/build
```

Run the C contract test suite with:

```sh
ctest --test-dir linux/build --output-on-failure
```
