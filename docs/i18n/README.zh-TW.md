> **這是 [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote) 的社群分支 [later0day/tailremote](https://github.com/later0day/tailremote)。** 目前功能請使用[原始碼建置](#原始碼建置)。合格的 **2.5.3+** fork 套件尚未發布，歷史 v2.5.2 早於目前修正；fork 原始碼建置使用自己的本機簽章，不繼承上游官方發行身分。[更新管道說明](../UPDATING-FORK.md)。

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**macOS、Windows 與 Linux Wayland 原生遠端桌面主機端，用瀏覽器即可控制。**

[本分支 CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [快速開始](#快速開始) · [連線方式](#選擇連線方式) · [本倉庫更新管道](../UPDATING-FORK.md)

**[上游原生用戶端：iPad、Android、桌面端與 Steam Deck（透過 Steam）· 報名 TestFlight →](https://tailremote.com/zh-tw/apps)**

**[上游官網](https://tailremote.com/zh-tw)** &nbsp;·&nbsp; **[上游文件](https://tailremote.com/zh-tw/docs)** &nbsp;·&nbsp; **[上游評測](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac 實測](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[贊助](https://buymeacoffee.com/lewisorton)**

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

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="TailRemote 三模式介面動畫：Tailscale、區域網路/VPN 與 Cloudflare；Cloudflare 主機端僅限 Mac" />
</picture>
<sub>介面示意與佔位位址，非實網媒體。三種模式各展示六秒，初始及減少動態效果時顯示 Cloudflare。Cloudflare 原生主機端僅限 Mac，Windows/Linux 可用瀏覽器控制。</sub>

</div>

## TailRemote 能做什麼

在需要控制的電腦安裝原生主機端，在另一台電腦、平板或手機的瀏覽器開啟連線位址，無須安裝 TailRemote 檢視端。可以選擇 Tailscale、既有區域網路/VPN，或本分支新增的可選 Cloudflare Direct。

- **畫面與聲音**：硬體 HEVC/H.264 視訊、系統音訊、顯示器選擇與畫質調整，取決於主機硬體及瀏覽器解碼能力。
- **桌面操作**：鍵盤、滑鼠、觸控、雙向剪貼簿，以及透過 WebRTC 資料通道拖放傳輸檔案。
- **顯示與自動化**：虛擬顯示器、解析度匹配、多顯示器支援、CLI，以及可選的遠端解鎖輔助服務。

實際能力因系統、瀏覽器、權限和連線模式而異，見 [Windows 主機端說明](../../windows/README.md)、[Linux Wayland 支援矩陣](../../linux/README.md#support-matrix)與 [Cloudflare API 範圍](../CLOUDFLARE-DIRECT.md)。下文上游官網、用戶端、比較與評測作為參考保留，不代表本分支重新實測。

## 選擇連線方式

| 方式 | 適用網路 | 原生主機端 | 瀏覽器控制端前提 | 設定入口 |
| :--- | :--- | :--- | :--- | :--- |
| **Tailscale** | 私有 tailnet，可跨網路 | macOS / Windows / Linux Wayland | 已加入同一授權 tailnet，使用主機 HTTPS 位址 | 主機 **Tailscale** 模式 + Tailscale HTTPS 憑證 |
| **區域網路 / VPN** | 可信區域網路或既有私有 VPN/組網 | macOS / Windows / Linux Wayland | 可存取主機所在網路，持有含驗證的分享連結 | 主機 **LAN / VPN** 模式或 `tailremote direct on` |
| **Cloudflare Direct** · 可選 | 公網 HTTPS 信令 + 雙方可達的 P2P UDP | **僅 macOS** | 瀏覽器和 viewer 密鑰，無須 Tailscale 用戶端 | 部署自己的 Worker，再設定 Mac **Cloudflare** 模式 |

Windows、Linux 可以作為 Cloudflare 的**瀏覽器控制端**，不代表其原生主機端已實作 Cloudflare 接入。「連線方式」和「更新管道」獨立；軟體更新固定使用本倉庫的 `fork` 管道。

## 快速開始

### 原始碼建置

目前原始碼已合併至 `main`；`feature/cloudflare-ipv6-direct` 保留為歷史快照。此次沒有發布合格的 2.5.3+ fork 安裝套件，請勿用歷史 v2.5.2 或官方上游套件取代本分支原始碼。

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon：需要 Xcode/Swift、CMake 和 Ninja
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Mac App 位於 `macos/.build/TailRemote.app`，其中的執行檔也提供 CLI。未安裝 CLI 時，以下 `tailremote` 請替換為對應建置的執行檔。替換既有 App 時保持原簽章身分。其他平台依各自文件建置：

| 主機端 | 要求與建置說明 | 本倉庫安裝套件 |
| :--- | :--- | :--- |
| **macOS** | Apple Silicon、macOS 13+ · [原始碼說明](../DEVELOPMENT.md#macos) | [DMG / ZIP](https://github.com/later0day/tailremote/releases) · 未簽章 / ad-hoc |
| **Windows** | Windows 10 / 11 x64 · [建置說明](../../windows/README.md#command-line-build) | [安裝程式 / 可攜 ZIP](https://github.com/later0day/tailremote/releases) · 未簽章 |
| **Linux** | Wayland · [建置與桌面支援](../../linux/README.md) | [Arch / Debian 套件](https://github.com/later0day/tailremote/releases) |

### 啟動主機端與授予權限

1. 在要控制的電腦啟動建置的 App。Mac：`open macos/.build/TailRemote.app`；Windows：在已登入桌面執行建置的 `TailRemote.exe`；Linux 依[主機/使用者服務說明](../../linux/README.md)啟動。
2. macOS 依系統提示為同一個 App 授予**螢幕與系統音訊錄製**、**輔助使用**權限。Linux GNOME/KDE 可能需要本人批准 portal；Windows 擷取和音訊能力取決於顯示卡驅動與系統媒體元件。保持主機端執行。
3. 選擇下面一種連線方式，在瀏覽器開啟其位址，完成驗證後選擇顯示器並連線。剪貼簿 API 可能要求 HTTPS、瀏覽器權限和使用者手勢；一般 HTTP 區網頁面不屬於安全情境。

### Tailscale：透過私有 tailnet 連線

1. 在主機安裝並登入 Tailscale，讓控制裝置加入同一授權 tailnet。
2. 在 [Tailscale 管理主控台](https://login.tailscale.com/admin/dns)開啟 **HTTPS Certificates**，在主機選擇 **Tailscale** 模式。
3. 開啟 TailRemote 顯示的 HTTPS 位址或 QR Code，通常為 `https://<your-machine>.ts.net:7443`。存取邊界由 tailnet 身分與存取規則提供，請只授權預期控制裝置。

網頁使用 TCP **7443**，WebRTC 使用暫時 P2P UDP 連接埠。嚴格的 tailnet 規則/防火牆需允許授權控制端存取這兩條路徑；頁面能開啟不代表媒體已通。

### 區域網路 / VPN：使用既有網路直連

1. 讓主機與控制裝置位於同一可信區網，或透過 Headscale、NetBird、ZeroTier、WireGuard 等私有網路互通。
2. 在主機視窗選擇 **LAN / VPN**，或啟用既有 Direct Network 監聽：

   ```sh
   tailremote direct on
   # 可選指定連接埠：tailremote direct on --port 7444
   ```

3. 開啟主機介面提供的分享連結/QR Code。預設為 **HTTP 7444**，需要存取碼/token；分享連結含驗證資料，只能私下交付，勿放在截圖或公開日誌。HTTP 不加密網頁和驗證資料，應限於可信區網或加密私有 VPN，不應開放至公網。HTTP 上部分剪貼簿功能受瀏覽器限制，可依介面提示使用手動複製/貼上。
4. `tailremote direct off` 關閉監聽，`tailremote direct rotate-token` 更換分享憑證。不要關閉驗證或將此 HTTP 連接埠轉發至公網。主機與控制端還需要可達的 WebRTC UDP 路徑。

### Cloudflare Direct：可選 Mac → 瀏覽器

主機端**僅限 macOS**，Windows、Linux、Mac 和手機瀏覽器均可作為控制端。預設關閉，無須 Tailscale 或常駐 `cloudflared`。

1. 依[部署指南](../CLOUDFLARE-DEPLOYMENT.md)使用鎖定的 Wrangler/Bun 和正常 Cloudflare OAuth 部署自己的 Worker、SQLite Durable Object 與 web assets。安全設定不同的 `HOST_SECRET`、`VIEWER_SECRET`，不要放入 URL、命令參數、日誌或倉庫。
2. 在 Mac 隱藏提示中輸入 host 密鑰，或透過安全 stdin 提供：

   ```sh
   tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
   tailremote cloudflare status
   ```

   保持具備上述權限的 Mac App 執行，**Cloudflare** 頁籤顯示信令狀態和公開網頁入口。它不會隱式開啟 LAN，既有明確 LAN 設定保留；若只使用 Cloudflare，可用 `tailremote direct off` 關閉已啟用的 LAN 監聽。
3. 在瀏覽器開啟自己的 Worker HTTPS 位址，在登入表單輸入 `VIEWER_SECRET` 後連線。host 重連使登入失效時，重新登入並新建連線。viewer 登出撤銷其 cloud 工作階段；Mac 上 `tailremote cloudflare off` 停止雲端接入。

Mac 出站 **WSS 僅用於驗證、有限 API 和 SDP 信令**，畫面、系統音訊和輸入走 **UDP WebRTC P2P**，無 TURN/SFU/媒體 WebSocket 中繼。IPv6 有界偏好，IPv4 在**同一媒體 UDP socket** 收集真實 STUN 映射；最終由瀏覽器 nomination，不保證 IPv6 必勝或所有 NAT/UDP 網路可通。IPv6 網站 0 分不等於 IPv4 WebRTC 不可用；HTTP/HTTPS 代理能轉發信令，也不代表它承載媒體或證明異網直連。

Cloudflare 只開放[協定中的有限 API](../CLOUDFLARE-DIRECT.md)，不公開原生管理、更新、喚醒或 HTTP 剪貼簿介面。實際操作以主機公布的能力為準，不應假設所有原生管理功能都能透過此模式使用。

<div align="center">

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

**Cloudflare 控制路徑：** Worker 提供網頁與驗證/信令，媒體不經 Worker 中繼。

```mermaid
flowchart LR
    Mac["Mac 主機端"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["瀏覽器控制端"]
    Mac -->|出站 WSS：驗證、狀態、有限 API、SDP| Relay
    Browser <-->|HTTPS：網頁、登入、有限 API、SDP| Relay
    Mac <-->|UDP WebRTC 直連：畫面、聲音、輸入| Browser
```

**遠端解鎖**是可選的輔助服務。macOS 使用正常 SMAppService 批准流程，需要匹配的 App/helper；目前生產驗收未啟用，helper ACK fixture 不代表真實 root helper 已安裝驗證。[權限與恢復說明](../CLOUDFLARE-DEPLOYMENT.md#mac-app-and-browser)。

### 本倉庫更新管道

更新檢查、發行說明與下載固定 **later0day/tailremote**、**fork** 管道，校驗版本、套件名稱、SHA-256，並保留原簽章與回滾保護，無官方倉庫/CDN fallback。合格版本須 **2.5.3+** 且新於已安裝版本；開發 App 仍可能顯示 **2.0.0**。歷史 v2.5.2 不是合格更新；新發行版發布前請使用原始碼建置。[更新政策](../UPDATING-FORK.md)。

[驗證紀錄](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)區分本機測試、原生平台與外部用戶端媒體驗收；不宣稱異網 Windows 畫面/聲音/鍵鼠或真實 root helper 已通過。Linux 終端 fallback 的原歷史失敗及未定位原因繼續保留，後續原生目標的通過範圍另見同一索引。

<br />

## 比較

下表保留上游比較，原「臨時遠端協助」一項描述上游模式；本分支另有上方可選、自行部署且僅 Mac 主機端支援的 Cloudflare 路徑。套件大小和效能數字為上游測量。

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

三種連線方式共用原生主機端的系統擷取/輸入 API、可用的硬體 HEVC/H.264 編碼，以及內建 **TailRTC** 的 WebRTC 視訊、音訊和資料通道。瀏覽器解碼畫面，透過 peer connection 回傳操作。

- **Tailscale**：瀏覽器透過授權 tailnet 存取主機 HTTPS 信令/API，媒體走該網路的 peer 路徑。
- **區域網路 / VPN**：瀏覽器直接存取主機含驗證的 HTTP Direct Network 介面，媒體走可達的 LAN/VPN 路徑。
- **Cloudflare Direct（Mac）**：網頁/控制面經 Worker/DO 和主機出站 WSS，見上方對應小節；媒體仍為 UDP 直連，不加 TURN/SFU/媒體中繼。

下方原生技術堆疊和效能圖作為**上游參考**保留，不是本分支或此次 Cloudflare 部署的實測結果。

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
