> **這是社群分支 [later0day/tailremote](https://github.com/later0day/tailremote)，不是官方發行管道。Fork 建置未簽章或使用 ad-hoc 簽章。** 下載、檢查更新與發行說明統一使用[本倉庫 Releases](https://github.com/later0day/tailremote/releases)。歷史 v2.5.2 早於目前修正，請勿用它覆蓋較新的原始碼建置。更新器要求具備完整校驗資料的 **2.5.3+** fork 發行版；此次修改尚未發布該版本。詳見[更新管道說明](../UPDATING-FORK.md)。
>
> **本分支 Cloudflare Direct 的主機端範圍是 macOS，檢視端為瀏覽器（含 Windows 瀏覽器）。** 優先 IPv6，並提供 IPv4 STUN 候選回退；實際直連仍取決於雙方網路的 UDP 可達性。不代表 Windows / Linux 原生主機端已接入 Cloudflare。下文官網、原生應用程式、比較與評測保留為上游專案資料。

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**社群分支：macOS 主機端可選 Cloudflare Direct 瀏覽器接入，並保留 Tailscale 與區域網路模式。**

[本分支 CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [原始碼建置](../../README.md#build-this-fork) · [Cloudflare 部署與使用](../CLOUDFLARE-DEPLOYMENT.md) · [本倉庫更新管道](../UPDATING-FORK.md)

**[原生用戶端：iPad、Android、桌面端與 Steam Deck（透過 Steam）· 報名 TestFlight →](https://tailremote.com/zh-tw/apps)**

**[官網](https://tailremote.com/zh-tw)** &nbsp;·&nbsp; **[文件](https://tailremote.com/zh-tw/docs)** &nbsp;·&nbsp; **[實測第一](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac 實測](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[贊助](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<b>繁體中文</b> ·
<a href="README.ja.md">日本語</a> ·
<a href="README.ko.md">한국어</a> ·
<a href="README.de.md">Deutsch</a> ·
<a href="README.fr.md">Français</a> ·
<a href="README.es.md">Español</a> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<table>
<tr><th>Mac 主機端 · Cloudflare 頁籤</th><th>瀏覽器 · 存取密鑰登入</th></tr>
<tr>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/cloudflare-preview/cloudflare-mac-zh-Hant-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/cloudflare-preview/cloudflare-mac-zh-Hant-light.png" />
  <img src="../assets/cloudflare-preview/cloudflare-mac-zh-Hant-dark.png" width="440" alt="目前原生 Cloudflare 頁籤預覽，使用範例 Mac 與佔位 Worker 位址" title="目前原生 Cloudflare 頁籤預覽，使用範例 Mac 與佔位 Worker 位址" />
</picture></td>
<td><img src="../assets/cloudflare-preview/cloudflare-viewer-zh-Hant.png" width="440" alt="目前 Cloudflare 瀏覽器登入介面預覽，存取密鑰欄為空" title="目前 Cloudflare 瀏覽器登入介面預覽，存取密鑰欄為空" /></td>
</tr>
</table>
<sub>介面來自本分支程式碼，使用範例資料與空密鑰。原生預覽包含已修正的 IPv4 備援提示；這些圖片不是進行中真實媒體工作階段的截圖。</sub>

<p><img src="../assets/cloudflare-preview/cloudflare-steps.gif" width="900" alt="Mac 主機端與瀏覽器的 Cloudflare Direct 步驟範例：Cloudflare 頁籤、範例 Worker 位址及空密碼登入表單" title="範例：Mac Cloudflare 頁籤、複製範例 Worker 入口、瀏覽器登入表單" /></p>
<sub>步驟介面範例（中英字幕）：Mac Cloudflare 頁籤 → 複製範例 Worker 位址 → 瀏覽器登入表單。密鑰留空，connected 僅為範例狀態，不代表實網連線或媒體成功。</sub>

</div>

<br />

> **Cloudflare Direct：保持 Mac App 執行，在瀏覽器開啟 Worker 位址。** Cloudflare 頁籤顯示信令連線與網頁入口；畫面、聲音和輸入走 UDP WebRTC 直連，對 IPv6 候選有界偏好，並提供 IPv4 STUN 候選；最終由瀏覽器選擇，仍取決於雙方 UDP 可達性。

<br />

## 快速開始

### Cloudflare Direct：Mac → 瀏覽器

連線模式和軟體更新管道不同：Cloudflare/Tailscale/LAN 決定如何連線；更新器固定 `later0day/tailremote`、`fork` 管道，不回退官方套件或鏡像。

先依[原始碼步驟](../../README.md#build-this-fork)建置 `feature/cloudflare-ipv6-direct`；歷史v2.5.2不含目前修正，尚未發布合格2.5.3+套件。依[部署指南](../CLOUDFLARE-DEPLOYMENT.md)用鎖定Wrangler/Bun與OAuth部署自己的Worker、SQLite DO及web assets，安全保存不同的host/viewer密鑰。Mac執行 `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev`，在隱藏提示輸入host密鑰，再正常開啟建置的App並授予錄屏/系統音訊及輔助使用權限。

**Cloudflare**頁籤顯示即時狀態與網頁入口；瀏覽器開啟該HTTPS網址，在密碼框輸入viewer密鑰後連線。host重連使登入失效時重新登入。無須Tailscale或常駐cloudflared；不隱式開LAN，既有明確LAN設定保留。媒體/輸入為UDP WebRTC P2P，IPv6有界優先並以同socket真實STUN映射回退IPv4，最終由瀏覽器nomination；無TURN/SFU/媒體WSS，也不保證所有NAT/UDP環境可通。HTTPS代理不等於媒體異網驗收。

遠端解鎖是SMAppService可選項，目前生產驗收未啟用。開發App仍可顯示2.0.0；更新下限2.5.3、合法套件/SHA與原簽章檢查保留，舊v2.5.2應拒絕。詳見[更新政策](../UPDATING-FORK.md)與[驗證邊界](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)。

### 原有 Tailscale / 區域網路方式

請 Agent 先核對本分支的建置與更新說明：

```text
請閱讀 https://github.com/later0day/tailremote 和 docs/UPDATING-FORK.md。
僅使用本分支，先核對目前發行說明及原始碼建置要求，再決定安裝。
```

請先閱讀本分支發行說明和校驗檔案。目前公開 v2.5.2 屬於歷史版本；目前原始碼修正需等待新的審核後發行。

| 平台 | 系統需求 | 直接下載 |
| :--- | :--- | :--- |
| **macOS** | macOS 13.0+ (Apple Silicon) | [本倉庫 DMG / ZIP](https://github.com/later0day/tailremote/releases) · 未簽章 / ad-hoc |
| **Windows** | Windows 10 / 11 (x64) | [本倉庫安裝程式 / 可攜 ZIP](https://github.com/later0day/tailremote/releases) · 未簽章 |
| **Linux** | Wayland · Arch (x86_64) · Ubuntu / Debian (amd64 / arm64) | [本倉庫 Arch / deb 套件](https://github.com/later0day/tailremote/releases) · [支援矩陣](../../linux/README.md) |

1. **安裝主機端** - macOS 將 **TailRemote.app** 拖入 `/Applications` 並授予**螢幕錄製**與**輔助使用**權限；Windows 執行單檔安裝程式（詳見 [windows/README.md](../../windows/README.md)）；Linux (Wayland) 安裝 `.pkg.tar.zst` 或 `.deb` 套件並啟用 `tailremote-host.service`（完整支援矩陣見 [linux/README.md](../../linux/README.md)）。
2. **啟用 HTTPS Certificates** - 在 [Tailscale 管理主控台](https://login.tailscale.com/admin/dns) 啟用 HTTPS 憑證；或切換為**區域網路 / VPN** 模式，相容本機區網、Headscale、NetBird、ZeroTier 或自建 WireGuard。
3. **開啟即連** - 在任意瀏覽器開啟 `https://<你的主機名稱>.ts.net:7443`，或掃描 TailRemote 視窗中的 QR Code；無需安裝 TailRemote 檢視端（Tailscale 模式需裝置已加入 tailnet，區域網路 / VPN 模式可直接開啟）。

> **嚴格的 Tailscale 權限 / 防火牆：** 網頁介面使用 `tcp:7443`，WebRTC 媒體使用暫時點對點 UDP（`udp:*`）。請同時允許檢視端連往主機端的這兩條通道，避免 ICE 停在 `checking`。

<br />

## 比較

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="TailRemote 與 TeamViewer、RustDesk、Parsec 和 Moonlight + Sunshine 的功能比較" />
</picture>
</div>

<details>
<summary>查看完整文字比較表</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **瀏覽器控制端（免裝應用程式）** | **任意瀏覽器** | 付費 / 需帳號 | Pro / 預覽 | Chromium（Windows 被控端） | 不支援 |
| **被控端大小** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 安裝後 50–120 MB（下載器 3–5 MB） | 10–43 MB (Sunshine) |
| **無需帳號 / 無付費牆** | **支援** (AGPL-3.0, P2P) | 付費 / 彈出視窗 | **支援** (自行架設) | 需帳號 / Warp 付費 | **支援** |
| **120fps 硬體 HEVC** | **支援** | 不支援 (最高 60fps) | **支援** | **支援** | **支援** |
| **虛擬顯示器 + 解析度匹配** | **支援** (macOS / Win / Linux) | 付費 / 受限 | 僅 Windows | Windows（額外功能付費） | 外部 VDD |
| **遠端解鎖（鎖定畫面 / UAC）** | **支援** | **支援** | **支援** | **支援** | **支援** |
| **Agent 友善** | **支援** (CLI + `SKILL.md`) | 不支援 | 不支援 | 不支援 | 不支援 |
| **Linux 被控端** | **支援** (Wayland · [支援矩陣](../../linux/README.md)) | **支援** | **支援** | 僅用戶端 | **支援** |
| **HDR10 串流** | **支援** (Windows) | 不支援 | 不支援 | 不支援 | **支援** |
| **臨時遠端協助（無需 VPN）** | 不支援 | **支援** | **支援** | 需帳號 | 不支援 |
| **4:4:4 色度** | 不支援 (4:2:0) | 不支援 | **支援** | 付費（Warp） | **支援** |
| **遊戲控制器** | 不支援 | 不支援 | 不支援 | **支援** | **支援** |

</details>

<br />

## 技術架構

此圖描述 macOS 主機端的 Cloudflare 模式：Worker/SQLite DO 提供網頁、驗證、有限 API 與 SDP；畫面、音訊和輸入保持 P2P。IPv6 候選有界偏好，IPv4 STUN 候選與媒體使用同一 UDP socket，最終由瀏覽器選擇；兩個位址族都不保證可達。不增加 TURN/SFU/媒體中繼。原有 Tailscale、LAN 是另外的連線方式。

```mermaid
flowchart LR
    Mac["Mac 主機端"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["瀏覽器控制端"]
    Mac -->|出站 WSS：驗證、狀態、有限 API、SDP| Relay
    Browser <-->|HTTPS：網頁、登入、有限 API、SDP| Relay
    Mac <-->|UDP WebRTC 直連：畫面、聲音、輸入| Browser
```

下方原生技術堆疊與效能圖保留為上游參考，不是本次 Cloudflare 部署的實測結果。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="TailRemote 無框架原生軟體架構：採用 ScreenCaptureKit、DXGI 與 Wayland/PipeWire 擷取畫面，VideoToolbox、NVENC/AMF/QSV 與 VA-API 硬體 HEVC 編碼及自製 TailRTC，不依賴 Electron 或 Qt" />
</picture>
</div>

<br />

- **自製純 C WebRTC 引擎（`TailRTC`）** - 以精巧的 C11 協定堆疊（[`tailrtc/`](../../tailrtc/README.md)）取代龐大的 Google `libwebrtc`，支援硬體 HEVC/H.264 視訊（`VideoToolbox`、NVENC、AMF、QuickSync、VA-API）、Opus 音訊（macOS 使用 Apple `AudioToolbox`，Windows 與 Linux 使用內建 `TailOpus`）、壅塞控制與資料通道，將簽章後的 macOS `.dmg` 壓縮至 **`0.51 MB`**。
- **零框架原生主機端** - 直接針對作業系統 API 撰寫：macOS 採用純 AppKit + `Network.framework`，Windows 採用純 Win32/Direct2D + Winsock2（`0.53 MB` 安裝程式），Linux 採用純 C11 原生 Wayland Hub 介面、PipeWire 音訊、Wayland/Portal 擷取與輸入、剪貼簿、自動喚醒螢幕與防止休眠以及網路喚醒（Wake-on-LAN，詳見 [linux/README.md](../../linux/README.md)）。無 WebView、無 FFmpeg、無第三方執行期 DLL。
- **專為桌面與觸控打造** - macOS 與 Windows 自動以無邊框獨立應用程式視窗開啟，Linux 提供原生 Wayland Hub 介面；手機與平板端提供流暢本機游標、支援單手按住滑動拖曳的浮動觸控列、隨系統切換的修飾鍵（`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`）、**`Maxxing`** / **`Data Saver`** 串流模式以及三區拖曳檔案傳輸（**下載**、**桌面**、**剪貼簿**）。
- **虛擬顯示器與遠端解鎖** - 無螢幕 Mac 原生建立 HiDPI Retina 虛擬顯示器，Windows 一鍵安裝開源虛擬顯示器驅動程式（含 SHA-256 驗證），Linux 原生支援虛擬顯示器（Hyprland、Sway、GNOME 與 KDE Plasma 6），並透過極簡僅限本機的 `SMAppService` LaunchDaemon / Windows Service 支援鎖定畫面（Ctrl+Alt+Del）、UAC 提示與工作管理員等系統管理員權限視窗的遠端控制。
- **針對真實邊緣場景打磨** - P2P 直連雙向剪貼簿與串流拖放檔案傳輸（無雲端中轉）、混合 DPI 與多螢幕異構精確座標映射、完整中日韓 IME 輸入法與跨系統鍵位／修飾鍵支援、舊款或無 GPU 主機自動軟體 H.264 備援，以及高封包遺失 Wi-Fi／行動弱網下的 TWCC 壅塞自適應與自動重連。

<br />

## CLI 與 AI Agent 自動化

macOS、Windows 與 Linux 均內建純文字輸出的 `tailremote` CLI，方便人與 AI Agent 直接讀取（完整 Agent 說明見 [SKILL.md](../../SKILL.md)）：

```sh
tailremote start                                           # 背景啟動主機端並輸出網址 (Linux: tailremote up)
tailremote status                                          # 查詢網址、顯示器、權限、連線與線上節點
tailremote wake <peer|mac>                                 # 透過區域網路或 Tailnet 中繼喚醒休眠節點 (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # 建立 2x HiDPI 虛擬顯示器 (macOS)
tailremote stop                                            # 停止主機端 (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>從原始碼建置與開發</b></summary>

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

Apple 公證（`macos/release.sh`）、基準測試與端對端測試指南請參閱 **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)**。

</details>

<br />

## 理念

以下為上游維護政策；本分支問題請提交到 [later0day/tailremote](https://github.com/later0day/tailremote/issues)。

TailRemote 是一個**有主見的開源（非開放貢獻）專案**，程式碼以潔淨室方式維護，因此不需要也不接受外部 Pull Request 與程式碼修補或實作建議（外部 PR 會自動關閉）。真正有幫助的參與方式是建立 [Issue](https://github.com/LewisOrton/tailremote/issues)，提供清楚的 Bug 回報與重現步驟、測試案例、實際環境診斷資訊（如 `tailremote status`）或功能與設計方向建議。

<br />

## 贊助支持

如果 TailRemote 幫你省下了遠端桌面訂閱費或解決了麻煩，歡迎請作者喝杯咖啡，支持後續開發：

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
依 <a href="../../LICENSE">AGPL-3.0</a> 授權開源 · <a href="../../SECURITY.md">安全性</a> · <a href="../../THIRD_PARTY_LICENSES.md">第三方授權</a> · 與 Tailscale Inc. 無隸屬關係<br />
由 <a href="https://lewiso.com/about">Lewis Orton</a> 打造 · <a href="https://buymeacoffee.com/lewisorton">贊助支持</a>
</sub>

</div>
