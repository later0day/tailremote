# Windows host

This guide is for **later0day/tailremote**. Build current `main` from source below: no eligible **2.5.3+** fork packages are published as of the documented 2026-12-29 check, and historical v2.5.2/upstream installers do not contain the current source. Follow the [fork update policy](../docs/UPDATING-FORK.md); do not guess a download URL or use an official mirror as fallback.

The Windows **native host** supports Tailscale and LAN/VPN. Windows can also be a **browser viewer** of a Cloudflare-connected Mac; Cloudflare native hosting is Mac-only. [Three-mode overview](../README.md#choose-a-connection-mode) and [Cloudflare guide](../docs/CLOUDFLARE-DEPLOYMENT.md).

Run the source-built `TailRemote.exe` in the signed-in desktop session. When a reviewed eligible fork release becomes available, use only its matching versioned setup/portable package according to the update policy. Install Tailscale, connect it to the tailnet and enable HTTPS (or switch to LAN / VPN mode). The native Win32 panel uses the Windows system libraries. The tray menu opens the panel or quits the host. Use the HTTPS address shown in the panel on another tailnet device.

## Command-line build

Use PowerShell, CMake 3.24+, Visual Studio 2022 C++ Build Tools with the target architecture and a recent Windows 10/11 SDK. The IDE is optional. The build script verifies downloaded SDKs and headers and writes intermediate files under LocalAppData/TailRemoteBuild.

```powershell
.\windows\build.ps1 -Architecture x64
```

No MSYS2, MinGW, or FFmpeg toolchain is required - hardware encoding uses native Windows Media Foundation directly with zero third-party DLLs, and media transport uses the in-tree C TailRTC core.

The host advertises hardware H.265 (HEVC Main Level 5.2) alongside H.264 when a low-latency hardware HEVC encoder is verified at startup, and selects the requested or preferred codec at session startup. It samples encoders available on the capture adapter, tests other adapters when the local choices miss the frame deadline, and falls back to H.264 (with software Media Foundation as last resort) when hardware HEVC is unavailable. The browser can receive WASAPI loopback audio via TailOpus (in-tree RFC 6716 CELT encoder). Encoder availability depends on the GPU driver and installed media components. Windows N editions require the appropriate media components. Desktop Duplication provides the main capture path. The optional monitor/window capture fallback uses Windows Graphics Capture interop available from Windows 10 version 1903. In Display, choose a supported physical resolution or match the viewer's pixel dimensions. Windows keeps the current DPI scaling. Restore returns to the original mode, and closing the last viewer restores temporary changes after a three-second grace period. Virtual displays are supported via 1-click guided installation of the open-source Windows Virtual Display Driver (with Cloudflare R2 mirror and SHA-256 verification).

The optional Virtual Display Driver R2 mirror mentioned above is a separate driver resource, not a TailRemote software-update fallback.

## Tests

Pass `-UnitTests` (or `-Tests`) when building to compile the Windows CTest unit test suite, then run `ctest` from the build directory:

```powershell
.\windows\build.ps1 -Architecture x64 -UnitTests
ctest --test-dir "$env:LOCALAPPDATA\TailRemoteBuild\build-x64" -C Release --output-on-failure
```

Pass `-HttpTests` to build `tailremote-http-test.exe` for the raw TCP HTTP contract suite in `tests/windows/test_http_contract.py`.

To run the native Win32 panel UI smoke test in an interactive Windows session, run `tests/gui/windows_ui_smoke.ps1`.
