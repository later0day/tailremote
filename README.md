> **Community fork of [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote), maintained at [later0day/tailremote](https://github.com/later0day/tailremote).** Use this fork’s [source build](#build-this-fork) for the current changes. Eligible **2.5.3+** fork packages have not been published; historical v2.5.2 is older. Fork source builds use their own local signing identity, not the upstream publisher’s identity. [Update policy](docs/UPDATING-FORK.md).

<div align="center">

<br />

<img src="docs/assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Native remote desktop hosts for macOS, Windows and Linux Wayland — controlled from a browser.**

[Fork CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [Quick start](#quick-start) · [Connection modes](#choose-a-connection-mode) · [Fork update channel](docs/UPDATING-FORK.md)

**[Upstream native apps: iPad, Android, Desktop & Steam Deck (via Steam)](https://tailremote.com/apps)**

**[Upstream website](https://tailremote.com)** &nbsp;·&nbsp; **[Build & development docs](docs/DEVELOPMENT.md)** &nbsp;·&nbsp; **[Upstream benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac benchmark](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Support upstream](https://buymeacoffee.com/lewisorton)**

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

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-modes-light.svg" />
  <img src="docs/assets/hero-modes-dark.svg" width="900" alt="TailRemote animated UI illustration: Tailscale, LAN / VPN and Cloudflare; Cloudflare host is Mac only" />
</picture>
<sub>UI illustration with example URLs, not live media. Each mode is shown for six seconds; Cloudflare is also the initial and reduced-motion view. Cloudflare native host: Mac only; Windows/Linux can use the browser viewer.</sub>

</div>

## What TailRemote Does

Install the native host on the computer you want to control; open its connection link on a desktop, tablet or phone browser. No TailRemote viewer installation is required. Choose Tailscale, an existing LAN/VPN, or this fork’s optional Cloudflare Direct mode.

- **Picture and sound:** hardware HEVC/H.264 streaming, system audio, display selection and adjustable stream quality, subject to host hardware and browser codec support.
- **Desktop interaction:** keyboard, mouse and touch controls, bidirectional clipboard and drag-and-drop file transfer over WebRTC data channels.
- **Displays and automation:** virtual displays, resolution matching, multi-monitor support, a CLI and optional remote-unlock helpers.

Capabilities depend on the OS, browser, permissions and connection mode. See the [Windows host guide](windows/README.md), [Linux Wayland support matrix](linux/README.md#support-matrix) and [Cloudflare API scope](docs/CLOUDFLARE-DIRECT.md). Upstream comparisons and benchmarks below are references, not new measurements of this fork.

## Choose a Connection Mode

| Mode | Suitable network | Native host | Browser viewer needs | Setup entry |
| :--- | :--- | :--- | :--- | :--- |
| **Tailscale** | Your private tailnet, including remote networks | macOS / Windows / Linux Wayland | Access to the same tailnet; host’s HTTPS link | Host’s **Tailscale** mode + Tailscale HTTPS certificates |
| **LAN / VPN** | Trusted LAN or an existing private mesh/VPN | macOS / Windows / Linux Wayland | Reachability to the host on that network; authenticated share link | Host’s **LAN / VPN** mode or `tailremote direct on` |
| **Cloudflare Direct** · optional | Public HTTPS signaling plus reachable peer-to-peer UDP | **macOS only** | Browser + viewer key; no Tailscale client required | Deploy your Worker, then configure the Mac’s **Cloudflare** mode |

Windows and Linux can be **browser viewers** for a Cloudflare-connected Mac; their native hosts do not implement this Cloudflare mode. A connection mode is separate from the software update channel, which remains this repository’s `fork` channel.

## Quick Start

### Build this fork

The maintained sources are now on `main`; `feature/cloudflare-ipv6-direct` remains a retained historical snapshot. No eligible 2.5.3+ fork package is published by this change; do not replace these sources with historical v2.5.2 or an official upstream package.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon: Xcode/Swift, CMake and Ninja required
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

The Mac App is `macos/.build/TailRemote.app`; its executable is also the CLI. Use that executable in place of `tailremote` below if the CLI is not installed. Keep the same signing identity when replacing an existing App. For Windows and Linux, follow their source-build instructions:

| Host | Requirements and build instructions | Fork packages |
| :--- | :--- | :--- |
| **macOS** | Apple Silicon, macOS 13+ · [source builds](docs/DEVELOPMENT.md#macos) | [DMG / ZIP](https://github.com/later0day/tailremote/releases) · unsigned / ad-hoc signed |
| **Windows** | Windows 10 / 11 x64 · [build guide](windows/README.md#command-line-build) | [Setup / portable ZIP](https://github.com/later0day/tailremote/releases) · unsigned |
| **Linux** | Wayland · [build and compositor support](linux/README.md) | [Arch / Debian packages](https://github.com/later0day/tailremote/releases) |

### Start the host and grant permissions

1. Start the built App on the computer to be controlled. On Mac: `open macos/.build/TailRemote.app`. On Windows, run the built `TailRemote.exe` in the signed-in desktop. On Linux, follow the host/service steps in the [Linux guide](linux/README.md).
2. On macOS, grant this App **Screen & System Audio Recording** and **Accessibility** when requested. Linux GNOME/KDE may require local portal approval; Windows capture/audio capabilities depend on the GPU driver and installed media components. Keep the host running.
3. Choose one connection mode below. Open that mode’s link in the viewer browser, authenticate, choose a display and connect. Clipboard APIs may need HTTPS, browser permission and a user gesture; a plain HTTP LAN page is not a secure context.

### Tailscale: private tailnet access

1. Install and sign in to Tailscale on the host and join the viewing device to the same authorized tailnet.
2. Enable **HTTPS Certificates** in the [Tailscale Admin Console](https://login.tailscale.com/admin/dns), then select the host’s **Tailscale** mode.
3. Open the HTTPS address or QR code shown by TailRemote, normally `https://<your-machine>.ts.net:7443`. Tailnet membership and access rules provide the network access boundary; keep them restricted to intended viewers.

The web endpoint uses TCP **7443** and WebRTC uses peer-to-peer ephemeral UDP. Restrictive tailnet grants/firewalls must allow both for intended viewers; a loading page alone does not prove the media path works.

### LAN / VPN: direct access on your existing network

1. Put host and viewer on the same trusted LAN or a mutually reachable private VPN such as Headscale, NetBird, ZeroTier or WireGuard.
2. Select **LAN / VPN** in the host window, or enable the existing Direct Network listener:

   ```sh
   tailremote direct on
   # Optional explicit port: tailremote direct on --port 7444
   ```

3. Open the share link/QR shown in the host UI. Direct Network uses **HTTP on port 7444 by default** and requires its access code/token. The share link contains that credential: share it privately, not in screenshots or public logs. HTTP does not encrypt the page or its credential, so use a trusted LAN or an encrypted private VPN, not an exposed public listener. Browser clipboard features can be restricted on HTTP; use the viewer’s manual copy/paste controls where available.
4. Use `tailremote direct off` to disable this listener, or `tailremote direct rotate-token` to replace its sharing credential. Do not disable authentication or forward this HTTP listener to the public Internet. WebRTC also needs UDP reachability between viewer and host.

### Cloudflare Direct: optional Mac host → browser

This mode is for a **macOS host**, with browsers on Windows, Linux, Mac or mobile as viewers. It is disabled by default and does not require Tailscale or a resident `cloudflared` process.

1. Use the [deployment guide](docs/CLOUDFLARE-DEPLOYMENT.md) to deploy your own Worker, SQLite Durable Object and web assets with locked Wrangler/Bun and normal Cloudflare OAuth. Configure distinct `HOST_SECRET` and `VIEWER_SECRET`; never put them in a URL, shell argument, log or repository.
2. Configure the Mac using the host secret at the hidden prompt or secure stdin:

   ```sh
   tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
   tailremote cloudflare status
   ```

   Keep the Mac App running with the permissions above. Its **Cloudflare** tab shows the signaling status and public browser entry. This does not enable LAN; existing explicit LAN settings are preserved. For Cloudflare-only use, disable an already-enabled LAN listener with `tailremote direct off`.
3. Open your Worker’s HTTPS link in the viewer browser, enter `VIEWER_SECRET` in the login form and connect. If a host reconnect invalidates the login, log in again and create a new connection. Viewer logout revokes its cloud sessions; `tailremote cloudflare off` stops cloud access on the Mac.

The Mac opens outbound **WSS for authentication, limited API traffic and SDP signaling**. Video, system audio and input use direct **UDP WebRTC**. There is no TURN, SFU or media WebSocket relay. IPv6 candidates receive a bounded preference; real IPv4 STUN mappings are gathered on the **same media UDP socket**. The browser ultimately nominates the pair: IPv6 is not guaranteed to win, and symmetric NAT or blocked UDP can prevent both families. A zero score on an IPv6 website does not establish IPv4 WebRTC availability; an HTTP/HTTPS proxy carrying signaling is not a media relay or proof of an external media path.

Cloudflare exposes only the [documented API allowlist](docs/CLOUDFLARE-DIRECT.md): it does not make the native management, update, wake or HTTP clipboard endpoints public. Available controls depend on the advertised host capabilities; do not assume every native-management feature is available through this mode.

<div align="center">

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

**Cloudflare control path:** the Worker serves the viewer and handles authentication/signaling; the media path bypasses it.

```mermaid
flowchart LR
    Mac["Mac host"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["Browser viewer"]
    Mac -->|Outbound WSS: auth, status, limited API, SDP| Relay
    Browser <-->|HTTPS: web assets, login, limited API, SDP| Relay
    Mac <-->|Direct UDP WebRTC: video, audio, input| Browser
```

**Remote Unlock** is an optional helper/service feature. On macOS it uses the normal SMAppService approval flow and needs a matching App/helper build. It was not enabled in the production acceptance; helper ACK fixtures do not prove a live root-helper installation. [Permissions and recovery](docs/CLOUDFLARE-DEPLOYMENT.md#mac-app-and-browser).

### Updating this fork

Update checks, release notes and package URLs use **later0day/tailremote**, channel **fork**, with versioned package names, mandatory SHA-256, and the existing signature/rollback checks. There is no official repository/CDN fallback. Eligible releases must be **2.5.3+** and newer than the installed version; a development App may show **2.0.0**. Historical v2.5.2 is not an eligible update. Until a reviewed eligible release exists, use the source build. [Update policy](docs/UPDATING-FORK.md).

The [validation record](docs/CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline) distinguishes local tests from native-platform and external-client media acceptance. It does not claim external Windows picture/sound/input or live root-helper installation passed. The historical Linux terminal-fallback failure and its unexplained cause are retained; newer native-target evidence is indexed separately.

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

## How It Compares

This upstream comparison is retained for reference. Its original “ad-hoc support” row describes the upstream modes; this fork additionally offers the optional, self-deployed Mac-only Cloudflare path above. Package sizes and performance numbers are upstream measurements.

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

All three connection modes use the native host’s OS capture/input APIs, hardware HEVC/H.264 encoding where available, and the in-tree **TailRTC** engine for WebRTC video, audio and data channels. The browser decodes the stream and sends interaction back over the peer connection.

- **Tailscale:** the browser reaches the host’s HTTPS signaling/API endpoint over the authorized tailnet; media traverses that network’s peer path.
- **LAN / VPN:** the browser reaches the host’s authenticated HTTP Direct Network endpoint; media uses the reachable LAN/VPN path.
- **Cloudflare Direct (Mac):** only the web/control plane goes through the Worker/DO and outbound host WSS, as shown in its quick-start section above. Media remains direct UDP, with no TURN/SFU/media relay.

The native-stack and performance graphics below are retained **upstream references**, not measurements of this fork or its Cloudflare deployment.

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
