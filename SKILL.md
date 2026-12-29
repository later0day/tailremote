---
name: tailremote
description: Build, configure and troubleshoot the later0day TailRemote fork, with Tailscale, LAN/VPN and optional Mac-only Cloudflare Direct access.
---

# TailRemote fork Agent skill

This guide targets **[later0day/tailremote](https://github.com/later0day/tailremote)**, an AGPL-3.0 community fork of [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote). Use the fork's current `main` source and [update policy](docs/UPDATING-FORK.md). Native hosts run on macOS Apple Silicon, Windows x64 and Linux Wayland; the viewer is a browser.

**Publication boundary:** no eligible **2.5.3+** fork package has been published as of the documented 2026-12-29 check. Historical fork v2.5.2 and upstream packages do not contain this source generation. Use a source build; do not replace it with an upstream release or R2 mirror to bypass an update error. Fork builds do not acquire the upstream's Developer ID, Authenticode or notarization identity.

## 1. Establish scope and build the fork

- Reply in the user's language. Identify the host OS/architecture, existing App path and requested connection mode before changing anything. Linux hosts require Wayland; consult the [support matrix](linux/README.md#support-matrix) rather than promising every compositor works. Do not promise an untested architecture or silently install another product.
- Follow the user's authorization and applicable project instructions. Source inspection, isolated builds and fixes are allowed within that scope; the upstream's clean-room bug-report policy is not a prohibition on authorized work in this fork. Preserve local edits and existing settings, credentials and signing identity.
- Start with the [source-build guide](README.md#build-this-fork):

  ```sh
  git clone --branch main --single-branch https://github.com/later0day/tailremote.git
  cd tailremote
  # macOS Apple Silicon; Xcode/Swift, CMake and Ninja prerequisites are in the guide
  ./tailrtc/scripts/build_mbedtls_min.sh
  ./macos/build.sh --release
  ```

  The executable is `macos/.build/TailRemote.app/Contents/MacOS/TailRemote`; use it in place of `tailremote` if no CLI is installed. Windows and Linux source commands are in the [Windows](windows/README.md#command-line-build) and [Linux](linux/README.md#build-from-source) guides. Building a candidate is separate from replacing a running App or installing a service. Coordinate authorized replacements with active viewers, use normal exit/start and retain a rollback copy; do not re-sign an existing App with a new identity just to install it.
- Discover commands with `tailremote --help`. Inspect `tailremote status` or `tailremote cloudflare status` as appropriate. Raw status can contain sharing credentials/private addresses: filter in memory before reporting, never attach the full output to an issue, and do not hand-edit live settings or read unrelated credentials.
- If an eligible package is published later, require the correct fork repository/channel, version >=2.5.3 and newer than installed, canonical versioned asset URL, SHA-256 and applicable OS signature checks. Verify real metadata; do not guess URLs or treat a manifest error as “already up to date”.

## 2. Choose a connection mode

Offer the modes relevant to the user's network; reuse an existing choice. **Tailscale is not mandatory.** The connection mode is independent of the software update channel (`fork`).

| Mode | Native host | Viewer requirement | Entry |
|---|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | Authorized access to the host's tailnet | Select **Tailscale**, enable Tailscale HTTPS certificates and use the displayed HTTPS link, normally port 7443. |
| LAN / VPN | macOS / Windows / Linux Wayland | Trusted LAN or existing private VPN reachability | Select **LAN / VPN**, or `tailremote direct on`; authenticated HTTP defaults to port 7444. |
| Cloudflare Direct | **macOS only** | Browser, Worker HTTPS entry and viewer key; no Tailscale login | Follow the [deployment and use guide](docs/CLOUDFLARE-DEPLOYMENT.md), then configure the Mac's **Cloudflare** mode. |

Windows/Linux can be **browser viewers** of a Cloudflare-connected Mac. Their native hosts do not implement this Cloudflare mode.

### Tailscale and LAN / VPN

- Tailscale host and viewer need authorized tailnet access. Use the App's link and keep tailnet access rules restricted. Its VPN layer may use DERP; a loaded HTTPS page does not prove a direct media path.
- For LAN/VPN, `tailremote direct on` enables authenticated HTTP; `--port 7444` is optional. `tailremote direct off` disables the listener and `tailremote direct rotate-token` replaces the sharing credential. The URL/QR contains that credential: share privately, not in public logs/screenshots. Plain HTTP does not protect page authentication or SDP. Use a trusted LAN/encrypted VPN, never public port forwarding or disabled authentication. Browser clipboard APIs may require HTTPS or a manual fallback.
- Both modes require peer UDP reachability for WebRTC as well as the web TCP port. Diagnose restrictive grants/firewalls read-only first; do not change global proxy/TUN, router or firewall settings without task authorization.

### Cloudflare Direct

- Worker + SQLite Durable Object serves assets and handles authentication, limited API and SDP. The Mac connects outbound WSS; **video, audio and input use direct UDP WebRTC**, with no TURN, SFU or media WebSocket relay. No resident `cloudflared` is required.
- Use normal Cloudflare OAuth and the locked Bun/Wrangler workflow in the guide. Creating/upgrading a service, changing routes or rotating secrets requires the corresponding user authorization; never overwrite an unrelated Worker. Keep normal TLS verification.
- Host and viewer secrets are distinct random 64-character lowercase hex values. Supply the host secret only through the hidden prompt or secure stdin:

  ```sh
  tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
  tailremote cloudflare status
  ```

  Never put a secret in command arguments, a URL, log, screenshot or localStorage. The host secret has separate private storage; the App tab does not display it. The viewer enters its key through the HTTPS login form/password manager. Do not log in or log out on behalf of another active viewer.
- This does not enable LAN. Preserve an explicit existing LAN setting; for requested cloud-only access, use `tailremote direct off` if it is already enabled. `tailremote cloudflare off` ends cloud access and deletes the local host key, so retain the owner's secure recovery copy first.
- IPv6 has a bounded preference. IPv4 STUN mappings are gathered on the same media UDP socket; the browser ultimately nominates the pair. Neither a candidate nor an IPv6 website score proves connectivity. Symmetric NAT/blocked UDP can defeat both families; there is no relay fallback. An HTTP/SOCKS proxy carrying HTTPS/WSS does not establish that WebRTC UDP uses the proxy or an external network.

## 3. Start, permissions and handoff

- Start the exact built/installed App, not another copy. On Mac grant **Screen & System Audio Recording** and **Accessibility** through normal system prompts. Never write TCC or borrow another process's permissions. A screen-recording flag alone does not prove system audio is decoded. Linux GNOME/KDE portal approval may need the local user; use the platform guide.
- Keep the host running. Show the selected mode's status/browser entry. Cloudflare `connected` means WSS hello/ready, not ICE/DTLS/media success; a Tailscale device-list error is not a reason to install Tailscale for cloud-only use.
- Remote Unlock is optional and separate. On Mac it uses SMAppService approval and the matching App executable as helper. Do not enable/replace it just to clear a diagnostic; fixture ACK results do not prove live root-helper installation. Windows unattended/lock-screen setup also needs its documented service/UAC flow and explicit user intent.
- Share the appropriate connection instructions. Cloudflare uses a public entry plus a separately handled viewer secret; LAN sharing links are private credentials. Browser viewers do not need the TailRemote viewer app. Never publish access tokens or URLs containing them.

## 4. Verify and troubleshoot the actual stage

- Distinguish page/authentication, host WSS, offer/ICE, DTLS, RTP/decode, audio and input. Copy-for-AI/status diagnostics must be redacted to phases, counts and address-family/candidate types; do not attach full SDP, addresses, keys, Cookies, clipboard or desktop contents.
- Use actual selected-pair and receive/decode/frame counters. A connected native encoder, live audio track, GUA or STUN response alone does not prove viewer media reception. Local/loopback fixtures and UI example images are not external-network acceptance.
- Test input only in a disposable harmless target. Release held keys/buttons and clean up only sessions created by the authorized test. Do not adjust system volume/mute, send external content or operate user files to create evidence.
- Logout/expiry/eviction revokes that viewer's cloud transports/input. Normal revoke waits for Mac ACK (up to 5s); failure closes the host connection. Lost signaling is bounded by the last native lease (at most 60s under the documented clock/scheduling assumptions), not guaranteed instantaneous. Already-sent/playback-buffered data cannot be recalled. See the [protocol and failure boundaries](docs/CLOUDFLARE-DIRECT.md).
- For a concrete fork bug, record exact source/runtime versions, stage, reproducible steps and original failures. Inspect/fix within the user's authorized scope; do not widen timeouts, skip checks, disable certificate verification or silently rerun until green. No eligible update is a publication/channel condition, not a reason to install an upstream fallback.

## 5. Feedback and private diagnostics

Use [this fork's issues](https://github.com/later0day/tailremote/issues) for nonsensitive fork bugs, with redacted text and source/platform details. Use the [security policy](SECURITY.md#reporting-a-vulnerability) for private reports. Never publish raw dumps or send fork diagnostics automatically to the upstream maintainer. The upstream repository, websites and historical policy are references, not the fork's default installation or support destination.
