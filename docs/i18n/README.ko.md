> **[LewisOrton/tailremote](https://github.com/LewisOrton/tailremote)의 커뮤니티 fork인 [later0day/tailremote](https://github.com/later0day/tailremote)입니다.** 현재는 `main` 소스를 빌드하세요. 적격 **2.5.3+** fork 패키지는 아직 출시되지 않았으며 v2.5.2는 이전 버전입니다. 공식 패키지나 R2 미러로 대체하지 마세요. [업데이트 채널](../UPDATING-FORK.md).

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**macOS, Windows, Linux Wayland의 네이티브 호스트를 브라우저에서 제어하는 원격 데스크톱.**

**[원본 프로젝트 참고 · 네이티브 앱: iPad · Android · 데스크톱 & Steam Deck(Steam) · TestFlight 신청 →](https://tailremote.com/ko/apps)**

**[원본 프로젝트 참고 · 웹사이트](https://tailremote.com/ko)** &nbsp;·&nbsp; **[문서](https://tailremote.com/ko/docs)** &nbsp;·&nbsp; **[벤치마크 1위](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac 벤치마크](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[후원](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<a href="README.ja.md">日本語</a> ·
<b>한국어</b> ·
<a href="README.de.md">Deutsch</a> ·
<a href="README.fr.md">Français</a> ·
<a href="README.es.md">Español</a> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="가상 URL을 사용한 UI 예시이며 실제 미디어 수신 화면이 아닙니다. 세 탭은 항상 보이고 각 모드는 6초 동안 표시됩니다. 초기 화면과 동작 줄이기 설정은 Mac 호스트의 Cloudflare를 표시합니다." />
</picture>
<sub>가상 URL을 사용한 UI 예시이며 실제 미디어 수신 화면이 아닙니다. 세 탭은 항상 보이고 각 모드는 6초 동안 표시됩니다. 초기 화면과 동작 줄이기 설정은 Mac 호스트의 Cloudflare를 표시합니다.</sub>

</div>

<br />

영상, 시스템 소리와 키보드·마우스 입력을 제공합니다. 클립보드, 파일 전송, 가상 화면 기능은 OS와 브라우저에 따라 다릅니다. Tailscale, 기존 LAN/VPN, 선택적인 Cloudflare 모드를 나란히 지원합니다. Cloudflare 네이티브 호스트는 Mac 전용입니다.

<br />

## 빠른 시작

이 fork의 소스를 빌드하세요. [에이전트 안내](../../SKILL.md)는 이 저장소의 문서이며 공식 사이트의 설치 안내와 다릅니다. 소스 빌드는 자체 로컬 서명 신원을 사용하며 공식 게시자 신원을 상속하지 않습니다.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Apple Silicon Mac에는 Xcode/Swift, CMake, Ninja가 필요합니다. 빌드한 동일 App에 화면·시스템 오디오 녹화와 손쉬운 사용 권한을 부여하세요. 교체할 때 기존 서명 신원과 설정을 보존하세요. [빌드 안내](../DEVELOPMENT.md), [Windows 소스](../../windows/README.md#command-line-build), [Linux 소스](../../linux/README.md#build-from-source).

### 연결 모드

| 모드 | 네이티브 호스트 | 브라우저 조건 |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | 같은 tailnet에 대한 허용된 접근 |
| LAN / VPN | macOS / Windows / Linux Wayland | 신뢰하는 LAN 또는 접근 가능한 사설 VPN |
| Cloudflare Direct | **Mac 전용** | Worker HTTPS 페이지와 viewer 키, Tailscale 불필요 |

1. **Tailscale:** 호스트와 viewer를 허용된 tailnet에 연결하고 HTTPS 인증서를 켠 다음 App의 HTTPS 링크를 여세요(보통 포트7443).
2. **LAN / VPN:** App에서 선택하거나 `tailremote direct on`을 실행하세요. 기본 HTTP 포트7444에는 비공개 코드/링크가 필요합니다. 신뢰하는 LAN이나 암호화 VPN에서만 쓰고 공개 포트 전달은 하지 마세요. HTTP에서는 브라우저 클립보드가 제한될 수 있습니다. `tailremote direct off`로 끕니다.
3. **Cloudflare:** [배포 안내](../CLOUDFLARE-DEPLOYMENT.md)로 본인의 Worker를 준비하세요. Mac에서 `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev`를 실행하고 host secret은 숨김 입력/안전한 stdin으로만 전달하세요. App을 유지한 채 브라우저로 Worker를 열고 별도 viewer 키를 입력합니다. 비밀을 인수·URL·로그에 넣지 마세요.

Windows와 Linux는 Cloudflare Mac의 **브라우저 viewer**가 될 수 있지만 네이티브 Cloudflare 호스트를 구현하지 않습니다. Worker와 Mac의 아웃바운드 WSS는 인증·제한된 API·SDP만 처리하며 영상·오디오·입력은 UDP WebRTC로 직접 전송합니다. IPv6를 유한 시간 우선하고 IPv4 STUN은 동일 미디어 UDP socket을 사용합니다. 최종 nomination은 브라우저가 하며 NAT/UDP 제한으로 양쪽이 실패할 수 있습니다. TURN, SFU, 미디어 WebSocket 중계는 없습니다. [계약과 제한](../CLOUDFLARE-DIRECT.md).

아래 비교·성능 수치는 **원본 프로젝트의 참고 자료**로, 이 fork의 새 측정이나 플랫폼 검증을 뜻하지 않습니다. [검증 색인과 미확인 범위](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline).

<br />

## 비교

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="TailRemote와 TeamViewer, RustDesk, Parsec, Moonlight + Sunshine의 기능 비교" />
</picture>
</div>

<details>
<summary>전체 텍스트 비교표 보기</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **브라우저 뷰어（앱 설치 불필요）** | **모든 브라우저** | 유료 / 계정 | Pro / 미리 보기 | Chromium（Windows 호스트） | 미지원 |
| **호스트 크기** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 설치 후 50–120 MB（다운로더 3–5 MB） | 10–43 MB (Sunshine) |
| **계정 불필요 / 유료 제한 없음** | **지원** (AGPL-3.0, P2P) | 유료 / 팝업 | **지원** (자체 호스팅) | 계정 / Warp 유료 | **지원** |
| **120fps 하드웨어 HEVC** | **지원** | 미지원 (최대 60fps) | **지원** | **지원** | **지원** |
| **가상 디스플레이 + 해상도 맞춤** | **지원** (macOS / Win / Linux) | 유료 / 제한적 | Windows만 | Windows（추가 기능 유료） | 외부 VDD |
| **원격 잠금 해제（잠금 / UAC）** | **지원** | **지원** | **지원** | **지원** | **지원** |
| **에이전트 친화적** | **지원** (CLI + `SKILL.md`) | 미지원 | 미지원 | 미지원 | 미지원 |
| **Linux 호스트** | **지원** (Wayland · [지원 표](../../linux/README.md)) | **지원** | **지원** | 클라이언트만 | **지원** |
| **HDR10 스트리밍** | **지원** (Windows) | 미지원 | 미지원 | 미지원 | **지원** |
| **임시 원격 지원（VPN 불필요）** | 미지원 | **지원** | **지원** | 계정 | 미지원 |
| **4:4:4 크로마** | 미지원 (4:2:0) | 미지원 | **지원** | 유료（Warp） | **지원** |
| **게임패드** | 미지원 | 미지원 | 미지원 | **지원** | **지원** |

</details>

<br />

## 아키텍처 및 내부 구조

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="TailRemote 제로 릴레이 P2P 아키텍처: 별도 클라우드 서버 없이 모든 브라우저가 Tailscale WireGuard 또는 LAN을 통해 macOS·Windows·Linux 호스트에 WebRTC DTLS/SRTP로 직접 연결" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="TailRemote 제로 프레임워크 네이티브 스택: ScreenCaptureKit·DXGI·Wayland/PipeWire 캡처, VideoToolbox·NVENC/AMF/QSV·VA-API 하드웨어 HEVC 인코딩, 자체 TailRTC로 Electron·Qt 없이 동작" />
</picture>
</div>

<br />

- **자체 순수 C WebRTC 엔진(`TailRTC`)** - 거대한 Google `libwebrtc`를 경량 C11 스택([`tailrtc/`](../../tailrtc/README.md))으로 대체하여 하드웨어 HEVC/H.264(`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), Opus 오디오(macOS는 Apple `AudioToolbox`, Windows·Linux는 내장 `TailOpus`), 혼잡 제어, 데이터 채널을 지원합니다. 서명된 macOS `.dmg`는 단 **`0.51 MB`**입니다.
- **제로 프레임워크 네이티브 호스트** - OS 네이티브 API로 직접 구현했습니다. macOS는 순수 AppKit + `Network.framework`, Windows는 순수 Win32/Direct2D + Winsock2(`0.53 MB` 설치 파일), Linux는 순수 C11 네이티브 Wayland Hub UI, PipeWire 오디오, Wayland/포털 캡처 및 입력, 클립보드, 자동 디스플레이 깨우기 및 절전 방지, Wake-on-LAN을 지원합니다([linux/README.md](../../linux/README.md)). WebView, FFmpeg, 외부 DLL이 없습니다.
- **데스크톱과 터치 모두에 최적화** - macOS·Windows에서는 프레임 없는 독립 앱 창으로, Linux에서는 네이티브 Wayland Hub UI로 열리며, 모바일·태블릿에서는 부드러운 로컬 커서, 한 손으로 길게 눌러 드래그하는 플로팅 터치 컨트롤, OS 맞춤 보조키(`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), **`Maxxing`** / **`Data Saver`** 스트림 모드, 3영역 드래그 앤 드롭 파일 전송(**다운로드**, **바탕 화면**, **클립보드**)을 제공합니다.
- **가상 디스플레이 및 원격 잠금 해제** - 헤드리스 Mac에서 네이티브 HiDPI Retina 가상 디스플레이를 생성하고, Windows에서는 SHA-256 검증이 포함된 오픈소스 VDD를 원클릭 설치하며, Linux에서는 네이티브 가상 디스플레이(Hyprland, Sway, GNOME, KDE Plasma 6)를 지원합니다. 잠금 화면(Ctrl+Alt+Del), UAC 프롬프트, 작업 관리자 같은 관리자 권한 앱 제어는 로컬 전용 초소형 `SMAppService` LaunchDaemon / Windows 서비스로 안전하게 처리합니다.
- **실전 엣지 케이스 대응** - 클라우드 중계 없는 P2P 양방향 클립보드 및 스트리밍 드래그 앤 드롭 파일 전송, 혼합 DPI·다중 모니터 정밀 좌표 매핑, 한·중·일 IME 및 크로스 OS 키맵/보조키 지원, 구형·GPU 없는 호스트용 자동 소프트웨어 H.264 폴백, 손실이 큰 Wi-Fi 및 셀룰러 환경에서의 TWCC 혼잡 제어와 자동 재연결을 지원합니다.

<br />

## CLI 및 AI 에이전트 자동화

macOS, Windows, Linux 모두 사람과 AI 에이전트가 바로 읽을 수 있는 일반 텍스트 출력의 `tailremote` CLI를 제공합니다(자세한 내용은 [SKILL.md](../../SKILL.md)):

```sh
tailremote start                                           # 호스트를 조용히 시작하고 URL 출력 (Linux: tailremote up)
tailremote status                                          # URL, 디스플레이, 권한, 세션 및 온라인 피어 조회
tailremote wake <peer|mac>                                 # LAN 또는 Tailnet 릴레이로 절전 중인 피어 깨우기 (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # 2x HiDPI 가상 디스플레이 생성 (macOS)
tailremote stop                                            # 호스트 중지 (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>소스에서 빌드 및 개발</b></summary>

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

Apple 공증(`macos/release.sh`), 벤치마크, E2E 테스트 방법은 **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)**를 참고하세요.

</details>

<br />

## 철학

이 fork의 민감하지 않은 문제는 [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues)에 보고하세요. 소스 작업은 사용자 승인과 프로젝트 규칙을 따릅니다. 원본의 clean-room 기여 정책이 이 fork에서 승인된 작업을 일괄 금지하는 것은 아닙니다. 보안 내용은 [보안 정책](../../SECURITY.md#reporting-a-vulnerability)에 따라 공지된 비공개 연락 경로만 쓰세요.

<br />

## 후원하기

TailRemote가 유료 원격 데스크톱 구독을 대체하거나 도움이 되었다면 앞으로의 개발을 응원해 주세요:

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
<a href="../../LICENSE">AGPL-3.0</a> 라이선스 · <a href="../../SECURITY.md">보안</a> · <a href="../../THIRD_PARTY_LICENSES.md">서드파티 라이선스</a> · Tailscale Inc.와 제휴 관계가 아닙니다<br />
Built by <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">후원하기</a>
</sub>

</div>
