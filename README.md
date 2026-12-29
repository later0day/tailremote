> **Community fork: [later0day/tailremote](https://github.com/later0day/tailremote). Fork builds are unsigned / ad-hoc signed and are not the official TailRemote distribution.** Downloads, update checks and release notes use [this fork's releases](https://github.com/later0day/tailremote/releases). Historical v2.5.2 predates the current fixes; do not use it to replace a newer source build. The updater requires an eligible fork release **2.5.3+**, which is not published by this change. See [fork update policy](docs/UPDATING-FORK.md).
>
> **Cloudflare Direct in this fork targets a macOS host and a browser viewer** (including Windows browsers). IPv6 is preferred with IPv4 STUN fallback; direct UDP reachability still depends on both networks. This does not add Cloudflare host support to the Windows or Linux native hosts. The website, native apps, comparisons and benchmarks below describe the upstream project and are retained as upstream references.

<div align="center">

<br />

<img src="docs/assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Community fork with optional Cloudflare Direct browser access for a Mac host, plus the existing Tailscale and LAN modes.**

[Fork CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [Build this fork](#build-this-fork) · [Cloudflare deployment & use](docs/CLOUDFLARE-DEPLOYMENT.md) · [Fork update channel](docs/UPDATING-FORK.md)

**[Upstream native apps: iPad, Android, Desktop & Steam Deck (via Steam)](https://tailremote.com/apps)**

**[Upstream website](https://tailremote.com)** &nbsp;·&nbsp; **[Fork docs](docs/CLOUDFLARE-DEPLOYMENT.md)** &nbsp;·&nbsp; **[Upstream benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac benchmark](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Support upstream](https://buymeacoffee.com/lewisorton)**

<sub>
<b>English</b> ·
<a href="docs/i18n/README.zh-CN.md">简体中文</a> ·
<a href="docs/i18n/README.zh-TW.md">繁體中文</a> ·
<a href="docs/i18n/README.ja.md">日本語</a> ·
<a href="docs/i18n/README.ko.md">한국어</a> ·
<a href="docs/i18n/README.de.md">Deutsch</a> ·
<a href="docs/i18n/README.fr.md">Français</a> ·
<a href="docs/i18n/README.es.md">Español</a> ·
<a href="docs/i18n/README.pt.md">Português</a>
</sub>

<br /><br />

<table>
<tr><th>Mac host · Cloudflare tab</th><th>Browser · access-key login</th></tr>
<tr>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/cloudflare-preview/cloudflare-mac-en-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/cloudflare-preview/cloudflare-mac-en-light.png" />
  <img src="docs/assets/cloudflare-preview/cloudflare-mac-en-dark.png" width="440" alt="Current native Cloudflare tab preview with example Mac and placeholder Worker URL" title="Current native Cloudflare tab preview with example Mac and placeholder Worker URL" />
</picture></td>
<td><img src="docs/assets/cloudflare-preview/cloudflare-viewer-en.png" width="440" alt="Current Cloudflare browser login preview with an empty access-key field" title="Current Cloudflare browser login preview with an empty access-key field" /></td>
</tr>
</table>
<sub>UI previews from this branch, with example data and an empty access key. The native preview includes the corrected IPv4 fallback hint. These are not screenshots of a live media session.</sub>

<p><img src="docs/assets/cloudflare-preview/cloudflare-steps.gif" width="900" alt="Cloudflare Direct UI steps for a Mac host and browser: example Cloudflare tab, example Worker link, and blank access-key form" title="Example: Mac Cloudflare tab, copy the example Worker link, then open browser login" /></p>
<sub>UI steps example (English/Chinese): Mac Cloudflare tab → copy an example Worker URL → browser access-key form. The key is blank and the connected label is sample data, not a live network or media result.</sub>

</div>

<br />

> **Cloudflare Direct: keep the Mac running, then open the Worker URL in a browser.** The Cloudflare tab shows the signaling connection and browser entry. Video, audio and input use direct UDP WebRTC, with a bounded IPv6 preference and IPv4 STUN candidates; browser nomination and UDP reachability determine the path.

<br />

## Upstream Real-World Benchmark

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/bench-apps-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bench-apps-light.svg" />
  <img src="docs/assets/bench-apps-dark.svg" width="900" alt="TailRemote 9-App Benchmark (240 ms RTT)" />
</picture>

<sub>**[▶ 4K60 Video](https://www.youtube.com/watch?v=Bq3B-bukrRM)** · **[Full Report](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** · **[Mac Benchmark](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** · **[Benchmark Repo](https://github.com/LewisOrton/remote-desktop-benchmark)**</sub>
</div>

<br />

## Quick Start

There are two separate choices: a **connection mode** (Cloudflare Direct, Tailscale, or LAN / VPN) and the **software update channel** (`later0day/tailremote`, channel `fork`). Changing connection mode does not change the update channel.

### Build this fork

The feature currently lives on `feature/cloudflare-ipv6-direct`. Historical fork **v2.5.2 does not contain these fixes**; no eligible 2.5.3+ package is published by this change. Start from this branch's source rather than installing an official package or old fork release:

```sh
git clone --branch feature/cloudflare-ipv6-direct --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon: Xcode/Swift, CMake and Ninja required
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

The App is `macos/.build/TailRemote.app`; its executable is also the CLI. Use that executable in place of `tailremote` below if you have not installed the CLI. Keep the same signing identity when replacing an existing App; see [source builds](docs/DEVELOPMENT.md) and [update policy](docs/UPDATING-FORK.md).

### Cloudflare Direct: Mac host → browser

1. Deploy your own Worker, SQLite Durable Object and web assets using the [deployment guide](docs/CLOUDFLARE-DEPLOYMENT.md). It uses locked Wrangler via Bun and normal Cloudflare OAuth. Configure independent `HOST_SECRET` and `VIEWER_SECRET`; do not put them in a URL, shell argument, log or repository.
2. Configure the Mac, preferably before the first App launch:

   ```sh
   tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
   # Enter HOST_SECRET at the hidden prompt, or supply it on secure stdin.
   open macos/.build/TailRemote.app
   tailremote cloudflare status
   ```

   Grant this App **Screen & System Audio Recording** and **Accessibility** in macOS when requested. The **Cloudflare** tab shows the live relay status and public browser link. Existing explicit LAN settings are preserved; for Cloudflare-only use, disable an already-enabled LAN listener with `tailremote direct off`. Cloudflare configuration itself does not enable LAN or require Tailscale.
3. Open your Worker's HTTPS link in a browser and enter `VIEWER_SECRET` in the login form, then connect to the Mac. Keep the App running. After a host reconnect invalidates the login, log in again and create a new connection. Use the viewer's logout to revoke its sessions, or `tailremote cloudflare off` on the Mac to stop all cloud sessions.

The Mac opens outbound **WSS for authentication/signaling and limited API traffic**. Picture, system audio and input use direct **UDP WebRTC**; no TURN, SFU, media WebSocket relay, Tailscale login or resident `cloudflared` process is required. Public IPv6 candidates receive a bounded preference; real IPv4 STUN mappings come from the same media socket. The browser ultimately nominates the pair: IPv6 is not guaranteed to win, and symmetric NAT or blocked UDP can still prevent both families. An IPv6 website score of zero does not establish whether IPv4 WebRTC works. An HTTPS proxy can carry signaling while media remains direct.

**Remote Unlock** is optional and uses the App's normal SMAppService background-service flow. It needs the matching App/helper build and normal system approval. It was not enabled in the current production acceptance; helper ACK fixtures do not prove a live root-helper installation. See [permissions and recovery](docs/CLOUDFLARE-DEPLOYMENT.md#mac-app-and-browser).

### Existing Tailscale / LAN modes

These modes retain their original endpoints and authentication. The upstream-derived platform packages below are listed on **our fork's** release page; the historical v2.5.2 is not a substitute for the source branch above.

| Platform | Download |
| :--- | :--- |
| **macOS** · 13.0+ (Apple Silicon) | [Fork releases: DMG / ZIP](https://github.com/later0day/tailremote/releases) · unsigned / ad-hoc signed |
| **Windows** · 10 / 11 (x64) | [Fork releases: setup / portable ZIP](https://github.com/later0day/tailremote/releases) · unsigned |
| **Linux** · Wayland ([Support Matrix](linux/README.md)) | [Fork releases: Arch / Debian packages](https://github.com/later0day/tailremote/releases) |

1. **Install the host** on the machine you want to control - on macOS, drag **TailRemote.app** to `/Applications` and grant **Screen Recording** & **Accessibility**; on Windows, run the single-file installer (see [windows/README.md](windows/README.md)); on Linux (Wayland), install the `.pkg.tar.zst` or `.deb` package and enable `tailremote-host.service` (see [linux/README.md](linux/README.md) for the full support matrix).
2. **Enable HTTPS Certificates** in your [Tailscale Admin Console](https://login.tailscale.com/admin/dns) - or switch TailRemote to **LAN / VPN** mode for local networks, Headscale, NetBird, ZeroTier, or custom WireGuard.
3. **Connect** by opening `https://<your-machine>.ts.net:7443` in any browser or scanning the QR code in TailRemote - no TailRemote viewer app needed (in Tailscale mode, your viewing device needs tailnet access; in LAN / VPN mode, open directly).

> **Restrictive Tailscale grants / firewalls:** the web UI uses `tcp:7443`, while WebRTC media uses ephemeral peer-to-peer UDP (`udp:*`). Allow both from viewer to host so ICE does not stall at `checking`.

### Updating this fork

App update checks, package URLs and release notes use **later0day/tailremote**, channel **fork**, with canonical versioned packages and mandatory SHA-256. There is no official repository/CDN fallback. Eligible releases must be **2.5.3+** and newer than the installed version; a development App may still show **2.0.0**. The old v2.5.2 manifest is rejected, rather than offered over newer source fixes. Until a reviewed eligible fork release exists, use the source build. [Full update policy and release preparation](docs/UPDATING-FORK.md).

The [validation record](docs/CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline) separates local fixtures from native-platform and real-network acceptance. Local passing tests do not prove Windows/Linux native builds or successful media on a separate external client; the Linux terminal-fallback historical failure remains open.

<br />

## How It Compares

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/compare-light.svg" />
  <img src="docs/assets/compare-dark.svg" width="800" alt="TailRemote feature comparison matrix against TeamViewer, RustDesk, Parsec, and Moonlight + Sunshine: 0.5 MB native host, any browser viewer without an app, no vendor account or paywall, 120fps hardware HEVC, built-in virtual display and screen match, remote unlock, agent-friendly CLI and SKILL.md, Linux Wayland host, and 3-OS HDR10" />
</picture>
</div>

<details>
<summary>View full text comparison table</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Browser viewer (no viewer app)** | **Any browser** | Paid / account | Pro / preview | Chromium (Windows hosts) | No |
| **Host size** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 50–120 MB installed (3–5 MB downloader) | 10–43 MB (Sunshine) |
| **No account / paywall** | **Yes** (AGPL-3.0, P2P) | Paid / popups | **Yes** (self-host) | Account / Warp paid | **Yes** |
| **120fps hardware HEVC** | **Yes** | No (60fps max) | **Yes** | **Yes** | **Yes** |
| **Virtual display + Match** | **Yes** (macOS / Win / Linux) | Paid / limited | Windows only | Windows (extras paid) | External VDD |
| **Remote unlock (Lock / UAC)** | **Yes** | **Yes** | **Yes** | **Yes** | **Yes** |
| **Agent-friendly** | **Yes** (CLI + `SKILL.md`) | No | No | No | No |
| **Linux host** | **Yes** (Wayland · [matrix](linux/README.md)) | **Yes** | **Yes** | Client only | **Yes** |
| **HDR10 streaming** | **Yes** | No | No | No | **Yes** |
| **Ad-hoc support (no VPN)** | No | **Yes** | **Yes** | Account | No |
| **4:4:4 chroma** | Planned | No | **Yes** | Paid (Warp) | **Yes** |
| **Gamepad** | Planned | No | No | **Yes** | **Yes** |

</details>

<br />

## Under the Hood

Cloudflare mode for a macOS host. The Worker/SQLite DO serves the web UI and handles authentication, limited API traffic and SDP; media, audio and input stay P2P. IPv6 candidates receive a bounded preference; IPv4 STUN candidates use the same media socket. The browser nominates the path, and neither family is guaranteed reachable. No TURN/SFU/media relay is added. Existing Tailscale and LAN modes are separate options.

```mermaid
flowchart LR
    Mac["Mac host"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["Browser viewer"]
    Mac -->|Outbound WSS: auth, status, limited API, SDP| Relay
    Browser <-->|HTTPS: web assets, login, limited API, SDP| Relay
    Mac <-->|Direct UDP WebRTC: video, audio, input| Browser
```

The native-stack and performance graphics below are retained upstream references, not measurements of this Cloudflare deployment.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/stack-light.svg" />
  <img src="docs/assets/stack-dark.svg" width="900" alt="TailRemote zero-framework native stack: ScreenCaptureKit, DXGI, and Wayland/PipeWire capture; VideoToolbox, NVENC/AMF/QSV, and VA-API HEVC encoding; and custom TailRTC without Electron or Qt" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://tailremote.com/api/size-history.svg?theme=dark" />
  <source media="(prefers-color-scheme: light)" srcset="https://tailremote.com/api/size-history.svg?theme=light" />
  <img src="https://tailremote.com/api/size-history.svg?theme=dark" width="900" alt="TailRemote release binary size history chart: signed macOS .dmg, Windows setup.exe, and Linux packages tracked against the 500 KB ceiling across releases" />
</picture>
</div>

<br />

- **Custom pure-C WebRTC engine (`TailRTC`)** - Replaces Google's multi-megabyte `libwebrtc` with a small C11 stack ([`tailrtc/`](tailrtc/README.md)) supporting hardware HEVC/H.264 video (`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), Opus audio (Apple `AudioToolbox` on macOS, in-tree `TailOpus` on Windows & Linux), congestion control, and data channels. Brings the signed macOS `.dmg` down to **`0.51 MB`**.
- **Zero-framework native hosts** - Written directly against OS APIs: pure AppKit and `Network.framework` on macOS, pure Win32/Direct2D and Winsock2 on Windows (`0.53 MB` installer), and pure C11 Wayland Hub UI, PipeWire audio, Wayland/portal capture & input, clipboard, automatic display wake & sleep inhibit, and Wake-on-LAN on Linux ([linux/README.md](linux/README.md)). No WebView, no FFmpeg, and no bundled runtime DLLs.
- **Built for desktop and touch** - Opens as a frameless desktop app window on macOS and Windows, or a native Wayland Hub UI on Linux; on phones and tablets, adds a smooth local cursor, floating touch controls with one-handed hold-and-slide drag, OS-aware modifier keys (`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), **`Maxxing`** / **`Data Saver`** stream modes, and drag-and-drop file transfer (**Downloads**, **Desktop**, **Clipboard**).
- **Virtual displays & remote unlock** - Creates native HiDPI virtual displays on headless Macs, offers a 1-click signed virtual display driver on Windows, supports native virtual displays on Linux (Hyprland, Sway, GNOME, and KDE Plasma 6), and includes an optional local background helper so you can unlock the Lock Screen (Ctrl+Alt+Del), answer UAC prompts, and control elevated apps like Task Manager remotely.
- **Built for real-world edge cases** - Bidirectional clipboard and streaming drag-and-drop file transfer directly over P2P with no cloud relay, mixed-DPI multi-monitor coordinate mapping, full CJK IME and cross-OS modifier/keymap support, automatic software H.264 fallback on legacy or GPU-less hosts, and TWCC congestion adaptation with automatic reconnection on lossy Wi-Fi and cellular networks.

### `TailRTC` vs. Google `libwebrtc` Benchmark

Measured on Apple M3 Pro (`macOS 27.2`, `swift test -c release`, commit `55cca6c`) on a high-entropy modern desktop workload (`1440p120 HEVC`, `4K60 HEVC`, and impaired `1440p60`), driving both Google `libwebrtc` and `TailRTC` into the same black-box `libwebrtc` receiver through a seeded UDP network-impairment proxy (full details in [tailrtc/README.md](tailrtc/README.md)):

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/bench-tailrtc-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bench-tailrtc-light.svg" />
  <img src="docs/assets/bench-tailrtc-dark.svg" width="900" alt="TailRTC vs. Google libwebrtc Release benchmark on Apple M3 Pro: -87% 1440p120 HEVC steady p99 latency (11.7 vs 87.3 ms, 120.3 fps, 0 drops), -84% 4K60 HEVC full p99 (23.9 vs 151.2 ms, 60.0 fps, 0 drops), -92% congestion step p95 latency (126 vs 1,723 ms), 8.2x FPS under 3% loss + 80 ms RTT, and -96% binary footprint (0.49 MB vs 12.1 MiB)" />
</picture>
</div>

<details>
<summary>View exact TailRTC vs. libwebrtc benchmark numbers</summary>

| Workload (Apple M3 Pro, Release) | TailRTC | Google libwebrtc M158 | Delta |
| --- | ---: | ---: | ---: |
| 1440p120 HEVC · Steady p99 (120.3 fps, 0 vs 20 drops) | **11.7 ms** | 87.3 ms | **-87%** |
| 1440p120 HEVC · Full p99 (351/351 vs 341/361 decoded) | **33.4 ms** | 159.8 ms | **-79%** |
| 4K60 HEVC · Full p99 (60.0 fps, 0 vs 11 drops) | **23.9 ms** | 151.2 ms | **-84%** |
| 1440p60 Step 20→4→15 Mbps · p95 (139 vs 2,930 drops) | **126 ms** | 1,723 ms | **-92%** |
| 1440p60 · 3% Loss + 80 ms RTT (0 queue drops) | **39.6 fps** | 4.8 fps | **8.2×** |
| 79.8 KiB DataChannel Ordered Delivery (SCTP) | **24.9 ms** | 27.0 ms | **-8%** |
| Binary Footprint (compressed signed `.dmg` vs uncompressed arm64 `WebRTC.framework`) | **0.49 MB** | 12.1 MiB | **-96%** |

</details>

### `TailHTTP` Benchmark (macOS, Windows & Linux)

All three hosts replace third-party HTTP libraries (`FlyingFox 0.27.1` on macOS, `cpp-httplib 0.20.1` on Windows, and `GNU libmicrohttpd 1.0.11` on Linux) with purpose-built RFC 9112 HTTP/1.1 servers (`TailHTTP`, zero external HTTP dependencies) verified against black-box contract tests:

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/bench-tailhttp-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bench-tailhttp-light.svg" />
  <img src="docs/assets/bench-tailhttp-dark.svg" width="900" alt="TailHTTP 3-OS loopback benchmark: macOS vs FlyingFox 0.27.1 (1,901 MiB/s download, 4.25x faster chunked upload, -97% peak RAM), Windows vs cpp-httplib 0.20.1 (715 MiB/s download, 6.46x faster concurrent API, -89% peak RAM), and Linux vs GNU libmicrohttpd 1.0.11 (3,750 MiB/s download, 325.6k req/s 32-client keep-alive, -57% peak RAM, -90% binary size)" />
</picture>
</div>

<details>
<summary>View exact TailHTTP loopback benchmark numbers (macOS · Windows · Linux)</summary>

| Platform & Baseline | Metric | TailHTTP | Baseline | Delta |
| --- | --- | ---: | ---: | ---: |
| **macOS** (M3 Pro, vs. FlyingFox 0.27.1) | 256 MiB Download | **1,901 MiB/s** | 1,163 MiB/s | **1.63×** |
| **macOS** | 256 MiB Upload | **1,025 MiB/s** | 528 MiB/s | **1.94×** |
| **macOS** | 64 MiB Chunked Upload | **513 MiB/s** | 121 MiB/s | **4.25×** |
| **macOS** | 256 MiB Peak RAM | **8.3 MiB** | 267.8 MiB | **-97%** |
| **macOS** | Stripped Binary | **1.47 MiB** | 2.28 MiB | **-35%** |
| **Windows** (i9-14900K, vs. cpp-httplib 0.20.1) | 256 MiB Download | **715 MiB/s** | 388 MiB/s | **1.84×** |
| **Windows** | 256 MiB Upload | **697 MiB/s** | 568 MiB/s | **1.23×** |
| **Windows** | Concurrent API + 256 MiB | **10.2k req/s** | 1.57k req/s | **6.46×** |
| **Windows** | 256 MiB Peak RAM | **30.8 MiB** | 283.4 MiB | **-89%** |
| **Windows** | 32-Client Keep-Alive | **16.8k req/s** | 14.7k req/s | **+15%** |
| **Linux** (Ryzen 5 4600H, vs. libmicrohttpd 1.0.11) | 256 MiB Download | **3,750 MiB/s** | 3,281 MiB/s | **+14%** |
| **Linux** | 256 MiB Upload | **2,929 MiB/s** | 2,561 MiB/s | **+14%** |
| **Linux** | 64 MiB Chunked Upload | **2,189 MiB/s** | 1,791 MiB/s | **+22%** |
| **Linux** | Concurrent API + 256 MiB | **216.9k req/s** | 181.7k req/s | **+19%** |
| **Linux** | 32-Client Keep-Alive (p99 0.35 vs 0.43 ms) | **325.6k req/s** | 277.7k req/s | **+17%** |
| **Linux** | 256 MiB Peak RAM | **2.62 MiB** | 6.14 MiB | **-57%** |
| **Linux** | Stripped Binary | **26.4 KiB** | 260.2 KiB | **-90%** |

</details>

<br />

## CLI & AI Agents

macOS, Windows, and Linux ship a clean `tailremote` CLI with plain-text output for humans and AI agents (see [SKILL.md](SKILL.md)):

```sh
tailremote start                                           # Start host silently & print URL (Linux: tailremote up)
tailremote status                                          # URL, displays, permissions, active sessions & peers
tailremote wake <peer|mac>                                 # Wake a sleeping peer over LAN or Tailnet relay (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # Create a 2x HiDPI virtual display (macOS)
tailremote stop                                            # Stop host (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>Build from source &amp; development</b></summary>

<br />

```sh
# macOS (Swift 5.10+ / Xcode Command Line Tools)
./macos/install.sh
open ~/Applications/TailRemote.app

# Windows (CMake 3.24+ / Visual Studio 2022 Build Tools)
.\windows\build.ps1 -Architecture x64

# Linux (CMake + Ninja + Wayland + PipeWire + OpenSSL)
cmake -S linux -B linux/build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build linux/build
```

See **[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)** for Apple notarization (`macos/release.sh`), benchmark harness, and E2E test instructions.

</details>

<br />

## Upstream Philosophy

The upstream project describes its policy as follows (fork reports belong in [later0day/tailremote issues](https://github.com/later0day/tailremote/issues)):

TailRemote is an **opinionated, open-source** (not open-contribution) project maintained clean-room, so external pull requests and suggested code patches or implementations are not needed or accepted (PRs are closed automatically). What genuinely helps is opening an [Issue](https://github.com/LewisOrton/tailremote/issues) with clear bug reports and reproduction steps, test cases, real-world diagnostics (including `tailremote status`), or feature and design directions.

<br />

## Star History

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://tailremote.com/api/stars.svg?theme=dark" />
  <source media="(prefers-color-scheme: light)" srcset="https://tailremote.com/api/stars.svg?theme=light" />
  <img src="https://tailremote.com/api/stars.svg?theme=dark" width="900" alt="TailRemote GitHub Star History chart" />
</picture>
</div>

<br />

## Support

If TailRemote replaced a paid remote desktop subscription or saved you a headache, consider supporting ongoing development:

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
Licensed under <a href="LICENSE">AGPL-3.0</a> · <a href="SECURITY.md">Security</a> · <a href="THIRD_PARTY_LICENSES.md">Third-Party Licenses</a> · Not affiliated with Tailscale Inc.<br />
Built by <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://x.com/mumblinglewis">X (@mumblinglewis)</a> · <a href="https://buymeacoffee.com/lewisorton">Support</a>
</sub>

</div>
