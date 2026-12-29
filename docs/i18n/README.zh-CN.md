> **这是 [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote) 的社区分支 [later0day/tailremote](https://github.com/later0day/tailremote)。** 当前功能请使用[源码构建](#源码构建)。合格的 **2.5.3+** fork 包尚未发布，历史 v2.5.2 早于当前修复；fork 源码构建使用自己的本机签名，不继承上游官方发行身份。[更新渠道说明](../UPDATING-FORK.md)。

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**macOS、Windows 与 Linux Wayland 原生远程桌面被控端，用浏览器即可控制。**

[本分支 CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [快速开始](#快速开始) · [连接方式](#选择连接方式) · [本仓库更新渠道](../UPDATING-FORK.md)

**[上游原生客户端：iPad、Android、桌面端与 Steam Deck（经由 Steam）· 报名 TestFlight →](https://tailremote.com/zh/apps)**

**[上游官网](https://tailremote.com/zh)** &nbsp;·&nbsp; **[上游文档](https://tailremote.com/zh/docs)** &nbsp;·&nbsp; **[对比 UU 远程](https://tailremote.com/zh/compare/uu-remote)** &nbsp;·&nbsp; **[上游评测](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac 评测](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[赞助](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<b>简体中文</b> ·
<a href="README.zh-TW.md">繁體中文</a> ·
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
  <img src="../assets/hero-modes-dark.svg" width="900" alt="TailRemote 三模式界面动画：Tailscale、局域网/VPN 与 Cloudflare；Cloudflare 被控端仅限 Mac" />
</picture>
<sub>界面示意与占位地址，非实网媒体。三种模式各展示六秒，初始及减少动态效果时显示 Cloudflare。Cloudflare 原生被控端仅限 Mac，Windows/Linux 可用浏览器控制。</sub>

</div>

## TailRemote 能做什么

在需要控制的电脑安装原生被控端，在另一台电脑、平板或手机的浏览器打开连接地址，无需安装 TailRemote 控制端。可以选择 Tailscale、已有局域网/VPN，或本分支新增的可选 Cloudflare Direct。

- **画面与声音**：硬件 HEVC/H.264 视频、系统音频、显示器选择与画质调节，取决于主机硬件和浏览器解码能力。
- **桌面操作**：键盘、鼠标、触控，双向剪贴板，以及通过 WebRTC 数据通道拖放传输文件。
- **显示与自动化**：虚拟显示器、分辨率匹配、多显示器支持、CLI，以及可选的远程解锁辅助服务。

具体能力因系统、浏览器、权限和连接模式而异，见 [Windows 被控端说明](../../windows/README.md)、[Linux Wayland 支持矩阵](../../linux/README.md#support-matrix)与 [Cloudflare API 范围](../CLOUDFLARE-DIRECT.md)。下文上游官网、客户端、对比与评测作为参考保留，不代表本分支重新实测。

## 选择连接方式

| 方式 | 适用网络 | 原生被控端 | 浏览器控制端前提 | 设置入口 |
| :--- | :--- | :--- | :--- | :--- |
| **Tailscale** | 私有 tailnet，可跨网络 | macOS / Windows / Linux Wayland | 已接入同一授权 tailnet，使用主机 HTTPS 地址 | 主机 **Tailscale** 模式 + Tailscale HTTPS 证书 |
| **局域网 / VPN** | 可信局域网或已有私有 VPN/组网 | macOS / Windows / Linux Wayland | 能访问主机所在网络，持有带认证的分享链接 | 主机 **LAN / VPN** 模式或 `tailremote direct on` |
| **Cloudflare Direct** · 可选 | 公网 HTTPS 信令 + 双方可达的 P2P UDP | **仅 macOS** | 浏览器和 viewer 密钥，无需 Tailscale 客户端 | 部署自己的 Worker，再配置 Mac **Cloudflare** 模式 |

Windows、Linux 可以作为 Cloudflare 的**浏览器控制端**，不代表其原生被控端已实现 Cloudflare 接入。“连接方式”和“更新渠道”独立；软件更新固定使用本仓库的 `fork` 渠道。

## 快速开始

### 源码构建

当前源码已合并到 `main`；`feature/cloudflare-ipv6-direct` 保留为历史快照。本次没有发布合格的 2.5.3+ fork 安装包，不要用历史 v2.5.2 或官方上游包替代本分支源码。

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon：需要 Xcode/Swift、CMake 和 Ninja
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Mac App 位于 `macos/.build/TailRemote.app`，其中的可执行文件也提供 CLI。未安装 CLI 时，以下 `tailremote` 请替换为对应构建的可执行文件。替换已有 App 时保持原签名身份。其他平台按各自文档构建：

| 被控端 | 要求与构建说明 | 本仓库安装包 |
| :--- | :--- | :--- |
| **macOS** | Apple Silicon、macOS 13+ · [源码说明](../DEVELOPMENT.md#macos) | [DMG / ZIP](https://github.com/later0day/tailremote/releases) · 未签名 / ad-hoc |
| **Windows** | Windows 10 / 11 x64 · [构建说明](../../windows/README.md#command-line-build) | [安装程序 / 便携 ZIP](https://github.com/later0day/tailremote/releases) · 未签名 |
| **Linux** | Wayland · [构建与桌面支持](../../linux/README.md) | [Arch / Debian 包](https://github.com/later0day/tailremote/releases) |

### 启动被控端与授予权限

1. 在要控制的电脑启动构建的 App。Mac：`open macos/.build/TailRemote.app`；Windows：在已登录桌面运行构建的 `TailRemote.exe`；Linux 按[主机/用户服务说明](../../linux/README.md)启动。
2. macOS 按系统提示为同一个 App 授予**屏幕与系统音频录制**、**辅助功能**权限。Linux GNOME/KDE 可能需要本人批准 portal；Windows 采集和声音能力取决于显卡驱动与系统媒体组件。保持被控端运行。
3. 选择下面一种连接方式，在浏览器打开其地址，完成认证后选择显示器并连接。剪贴板 API 可能要求 HTTPS、浏览器权限和用户手势；普通 HTTP 局域网页面不属于安全上下文。

### Tailscale：通过私有 tailnet 连接

1. 在主机安装并登录 Tailscale，让控制设备加入同一授权 tailnet。
2. 在 [Tailscale 控制台](https://login.tailscale.com/admin/dns)开启 **HTTPS Certificates**，在主机选择 **Tailscale** 模式。
3. 打开 TailRemote 显示的 HTTPS 地址或二维码，通常为 `https://<your-machine>.ts.net:7443`。访问边界由 tailnet 身份与访问规则提供，请只授权预期控制设备。

网页使用 TCP **7443**，WebRTC 使用临时 P2P UDP 端口。严格的 tailnet 规则/防火墙需允许授权控制端访问这两条路径；页面能打开不代表媒体已通。

### 局域网 / VPN：使用已有网络直连

1. 让主机与控制设备位于同一可信局域网，或通过 Headscale、NetBird、ZeroTier、WireGuard 等私有网络互通。
2. 在主机窗口选择 **LAN / VPN**，或启用现有 Direct Network 监听：

   ```sh
   tailremote direct on
   # 可选指定端口：tailremote direct on --port 7444
   ```

3. 打开主机界面提供的分享链接/二维码。默认是 **HTTP 7444**，需要访问码/token；分享链接包含认证信息，只能私下交付，不要放在截图或公开日志。HTTP 不加密网页和认证信息，应限于可信局域网或加密私有 VPN，不应开放到公网。HTTP 上部分剪贴板功能受浏览器限制，可按界面提示使用手动复制/粘贴。
4. `tailremote direct off` 关闭监听，`tailremote direct rotate-token` 更换分享凭据。不要关闭认证或把此 HTTP 端口转发到公网。主机与控制端还需要可达的 WebRTC UDP 路径。

### Cloudflare Direct：可选 Mac → 浏览器

被控端**仅限 macOS**，Windows、Linux、Mac 和手机浏览器均可作为控制端。默认关闭，无需 Tailscale 或常驻 `cloudflared`。

1. 按[部署指南](../CLOUDFLARE-DEPLOYMENT.md)使用锁定的 Wrangler/Bun 和正常 Cloudflare OAuth 部署自己的 Worker、SQLite Durable Object 与 web assets。安全配置不同的 `HOST_SECRET`、`VIEWER_SECRET`，不要放入 URL、命令参数、日志或仓库。
2. 在 Mac 隐藏提示中输入 host 密钥，或通过安全 stdin 提供：

   ```sh
   tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
   tailremote cloudflare status
   ```

   保持具备上述权限的 Mac App 运行，**Cloudflare** 页签显示信令状态和公开网页入口。它不会隐式开启 LAN，已有显式 LAN 设置保留；若只使用 Cloudflare，可用 `tailremote direct off` 关闭已开启的 LAN 监听。
3. 在浏览器打开自己的 Worker HTTPS 地址，在登录表单输入 `VIEWER_SECRET` 后连接。host 重连使登录失效时，重新登录并新建连接。viewer 注销撤销其 cloud 会话；Mac 上 `tailremote cloudflare off` 停止云接入。

Mac 出站 **WSS 只用于鉴权、有限 API 和 SDP 信令**，画面、系统音频和输入走 **UDP WebRTC P2P**，无 TURN/SFU/媒体 WebSocket 中继。IPv6 有界偏好，IPv4 在**同一媒体 UDP socket** 收集真实 STUN 映射；最终由浏览器 nomination，不保证 IPv6 必胜或所有 NAT/UDP 网络可通。IPv6 网站 0 分不等于 IPv4 WebRTC 不可用；HTTP/HTTPS 代理能转发信令，也不代表它承载媒体或证明异网直连。

Cloudflare 只开放[协议中的有限 API](../CLOUDFLARE-DIRECT.md)，不公开原生管理、更新、唤醒或 HTTP 剪贴板接口。具体操作以主机公布的能力为准，不应假设所有原生管理功能都能通过此模式使用。

<div align="center">

<table>
<tr><th>Mac 被控端 · Cloudflare 页签</th><th>浏览器 · 访问密钥登录</th></tr>
<tr>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/cloudflare-preview/cloudflare-mac-zh-Hans-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/cloudflare-preview/cloudflare-mac-zh-Hans-light.png" />
  <img src="../assets/cloudflare-preview/cloudflare-mac-zh-Hans-dark.png" width="440" alt="当前原生 Cloudflare 页签预览，使用示例 Mac 和占位 Worker 地址" title="当前原生 Cloudflare 页签预览，使用示例 Mac 和占位 Worker 地址" />
</picture></td>
<td><img src="../assets/cloudflare-preview/cloudflare-viewer-zh-Hans.png" width="440" alt="当前 Cloudflare 浏览器登录界面预览，访问密钥框为空" title="当前 Cloudflare 浏览器登录界面预览，访问密钥框为空" /></td>
</tr>
</table>
<sub>界面来自本分支代码，使用示例数据与空密钥。原生预览包含已修正的 IPv4 回退提示；这些图片不是正在进行的真实媒体会话截图。</sub>

<p><img src="../assets/cloudflare-preview/cloudflare-steps.gif" width="900" alt="Mac 被控端与浏览器的 Cloudflare Direct 步骤示例：Cloudflare 页签、示例 Worker 地址及空密码登录表单" title="示例：Mac Cloudflare 页签、复制示例 Worker 入口、浏览器登录表单" /></p>
<sub>步骤界面示例（中英字幕）：Mac Cloudflare 页签 → 复制示例 Worker 地址 → 浏览器登录表单。密钥留空，connected 仅为示例状态，不代表实网连接或媒体成功。</sub>


</div>

**Cloudflare 控制路径：** Worker 提供网页与鉴权/信令，媒体不经 Worker 中转。

```mermaid
flowchart LR
    Mac["Mac 被控端"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["浏览器控制端"]
    Mac -->|出站 WSS：鉴权、状态、有限 API、SDP| Relay
    Browser <-->|HTTPS：网页、登录、有限 API、SDP| Relay
    Mac <-->|UDP WebRTC 直连：画面、声音、输入| Browser
```

**远程解锁**是可选的辅助服务。macOS 使用正常 SMAppService 批准流程，需要匹配的 App/helper；当前生产验收未启用，helper ACK fixture 不代表真实 root helper 已安装验证。[权限与恢复说明](../CLOUDFLARE-DEPLOYMENT.md#mac-app-and-browser)。

### 本仓库更新渠道

更新检查、发行说明与下载固定 **later0day/tailremote**、**fork** 渠道，校验版本、包名、SHA-256，并保留原签名与回滚保护，无官方仓库/CDN fallback。合格版本须 **2.5.3+** 且新于已安装版本；开发 App 仍可能显示 **2.0.0**。历史 v2.5.2 不是合格更新；新发行版发布前请使用源码构建。[更新政策](../UPDATING-FORK.md)。

[验证记录](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)区分本地测试、原生平台与外部客户端媒体验收；不宣称异网 Windows 画面/声音/键鼠或真实 root helper 已通过。Linux 终端 fallback 的原历史失败和未定位原因继续保留，后续原生目标的通过范围另见同一索引。

<br />

## 对比

下表保留上游对比，原“临时远程支持”一项描述上游模式；本分支另有上方可选、自行部署且仅 Mac 被控端支持的 Cloudflare 路径。包体积和性能数字为上游测量。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="TailRemote 与 TeamViewer、RustDesk、Parsec 和 Moonlight + Sunshine 的功能对比" />
</picture>
</div>

<details>
<summary>查看完整文字对比表</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **浏览器控制端（免装应用）** | **任意浏览器** | 付费 / 需账号 | Pro / 预览 | Chromium（Windows 被控端） | 不支持 |
| **被控端体积** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 安装后 50–120 MB（下载器 3–5 MB） | 10–43 MB (Sunshine) |
| **无需账号 / 无付费墙** | **支持** (AGPL-3.0, P2P) | 付费 / 弹窗 | **支持** (自建) | 需账号 / Warp 付费 | **支持** |
| **120fps 硬件 HEVC** | **支持** | 不支持 (最高 60fps) | **支持** | **支持** | **支持** |
| **虚拟显示器 + 分辨率匹配** | **支持** (macOS / Win / Linux) | 付费 / 受限 | 仅 Windows | Windows（额外功能付费） | 外部 VDD |
| **远程解锁（锁屏 / UAC）** | **支持** | **支持** | **支持** | **支持** | **支持** |
| **Agent 友好** | **支持** (CLI + `SKILL.md`) | 不支持 | 不支持 | 不支持 | 不支持 |
| **Linux 被控端** | **支持** (Wayland · [支持矩阵](../../linux/README.md)) | **支持** | **支持** | 仅客户端 | **支持** |
| **HDR10 串流** | **支持** (Windows) | 不支持 | 不支持 | 不支持 | **支持** |
| **临时远程协助（无需 VPN）** | 不支持 | **支持** | **支持** | 需账号 | 不支持 |
| **4:4:4 色度** | 不支持 (4:2:0) | 不支持 | **支持** | 付费（Warp） | **支持** |
| **手柄** | 不支持 | 不支持 | 不支持 | **支持** | **支持** |

</details>

<br />

## 技术架构

三种连接方式共用原生被控端的系统采集/输入 API、可用的硬件 HEVC/H.264 编码，以及内置 **TailRTC** 的 WebRTC 视频、音频和数据通道。浏览器解码画面，通过 peer connection 回传操作。

- **Tailscale**：浏览器通过授权 tailnet 访问主机 HTTPS 信令/API，媒体走该网络的 peer 路径。
- **局域网 / VPN**：浏览器直接访问主机带认证的 HTTP Direct Network 接口，媒体走可达的 LAN/VPN 路径。
- **Cloudflare Direct（Mac）**：网页/控制面经 Worker/DO 和主机出站 WSS，见上方对应小节；媒体仍为 UDP 直连，不加 TURN/SFU/媒体中继。

下方原生技术栈和性能图作为**上游参考**保留，不是本分支或本次 Cloudflare 部署的实测结果。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="TailRemote 无框架原生软件架构：采用 ScreenCaptureKit、DXGI 与 Wayland/PipeWire 抓屏，VideoToolbox、NVENC/AMF/QSV 与 VA-API 硬件 HEVC 编码及自研 TailRTC，不依赖 Electron 或 Qt" />
</picture>
</div>

<br />

- **自研纯 C WebRTC 引擎（`TailRTC`）**：以精巧的 C11 协议栈（[`tailrtc/`](../../tailrtc/README.md)）替代庞大的 Google `libwebrtc`，支持硬件 HEVC/H.264 视频（`VideoToolbox`、NVENC、AMF、QuickSync、VA-API）、Opus 音频（macOS 使用 Apple `AudioToolbox`，Windows 与 Linux 使用内置 `TailOpus`）、拥塞控制与数据通道，将签名后的 macOS `.dmg` 压到 **`0.51 MB`**。
- **零框架原生被控端**：直接基于操作系统原生 API 编写：macOS 为纯 AppKit + `Network.framework`，Windows 为纯 Win32/Direct2D + Winsock2（`0.53 MB` 安装器），Linux 为纯 C11 原生 Wayland Hub 界面、PipeWire 音频、Wayland/Portal 抓屏与输入、剪贴板、自动亮屏与防休眠以及网络唤醒（Wake-on-LAN，详见 [linux/README.md](../../linux/README.md)）。无 WebView、无 FFmpeg、无第三方运行时 DLL。
- **为桌面与触控而生**：macOS 与 Windows 自动以无边框独立应用窗口打开，Linux 提供原生 Wayland Hub 界面；手机与平板端提供流畅本地光标、支持单手按住滑动拖拽的悬浮触控栏、随系统自适应的修饰键（`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`）、**拉满** / **省流** 串流模式以及三区拖拽文件传输（**下载**、**桌面**、**剪贴板**）。
- **虚拟显示器与远程解锁**：无显示器 Mac 原生创建 HiDPI Retina 虚拟屏，Windows 一键安装开源虚拟显示器驱动（带 SHA-256 校验），Linux 原生支持虚拟显示器（Hyprland、Sway、GNOME 与 KDE Plasma 6），并通过仅监听本地的轻量后台服务（`SMAppService` / Windows 服务）支持锁屏（Ctrl+Alt+Del）、UAC 弹窗以及任务管理器等管理员权限窗口的远程控制。
- **面向真实边缘场景打磨**：P2P 直连双向剪贴板与流式拖拽文件传输（免公网中转）、混合 DPI 与多屏异构精确坐标映射、完整中日韩 IME 输入法与跨系统键位/修饰键支持、老旧或无 GPU 主机自动软编 H.264 兜底，以及高丢包 Wi-Fi / 蜂窝弱网下的 TWCC 拥塞自适应与自动重连。

<br />

## CLI 与 AI Agent 自动化

macOS、Windows 和 Linux 均内置纯文本输出的 `tailremote` CLI，方便人与 AI Agent 直接读取（完整 Agent 指引见 [SKILL.md](../../SKILL.md)）：

```sh
tailremote start                                           # 静默启动被控端并输出访问链接 (Linux: tailremote up)
tailremote status                                          # 查询链接、显示器、权限、会话与在线节点
tailremote wake <peer|mac>                                 # 通过局域网或 Tailnet 中继唤醒休眠节点 (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # 创建 2x HiDPI 虚拟显示器 (macOS)
tailremote stop                                            # 停止被控端 (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>从源码构建与开发</b></summary>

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

Apple 公证（`macos/release.sh`）、基准测试与端到端测试指南见 **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)**。

</details>

<br />

## 上游理念

以下为上游维护政策；本分支问题请提交到 [later0day/tailremote](https://github.com/later0day/tailremote/issues)。

TailRemote 是一个**独立维护的开源项目**（开放源码，不接受外部贡献），代码库由作者严格把控与维护，因此不需要也不接受外部 Pull Request 以及代码补丁或实现建议（外部 PR 会自动关闭）。真正有帮助的参与方式是提交 [Issue](https://github.com/LewisOrton/tailremote/issues)，提供清晰的 Bug 报告与复现步骤、测试用例、真实环境诊断信息（如 `tailremote status`）或功能与设计方向建议。

<br />

## 赞助支持

如果 TailRemote 帮你省下了远控会员费或解决了痛点，欢迎请作者喝杯咖啡，支持后续开发：

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
基于 <a href="../../LICENSE">AGPL-3.0</a> 协议开源 · <a href="../../SECURITY.md">安全策略</a> · <a href="../../THIRD_PARTY_LICENSES.md">第三方许可</a> · 与 Tailscale Inc. 无隶属关系<br />
由 <a href="https://lewiso.com/about">Lewis Orton</a> 构建 · <a href="https://buymeacoffee.com/lewisorton">赞助支持</a>
</sub>

</div>
