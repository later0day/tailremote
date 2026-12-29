> **这是社区分支 [later0day/tailremote](https://github.com/later0day/tailremote)，不是官方发行渠道。Fork 构建未签名或使用 ad-hoc 签名。** 下载、检查更新和发行说明统一使用[本仓库 Releases](https://github.com/later0day/tailremote/releases)。历史 v2.5.2 早于当前修复，不要用它覆盖较新的源码构建。更新器要求具备完整校验信息的 **2.5.3+** fork 发行版；本次修改尚未发布该版本。详见[更新渠道说明](../UPDATING-FORK.md)。
>
> **本分支 Cloudflare Direct 的被控端范围是 macOS，控制端为浏览器（含 Windows 浏览器）。** 优先 IPv6，并提供 IPv4 STUN 候选回退；实际直连仍取决于双方网络的 UDP 可达性。不代表 Windows / Linux 原生被控端已接入 Cloudflare。下文官网、原生客户端、对比与评测保留为上游项目资料。

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**社区分支：macOS 被控端可选 Cloudflare Direct 浏览器接入，同时保留 Tailscale 与局域网模式。**

[本分支 CI](https://github.com/later0day/tailremote/actions/workflows/ci-checks.yml) · [源码构建](../../README.md#build-this-fork) · [Cloudflare 部署与使用](../CLOUDFLARE-DEPLOYMENT.md) · [本仓库更新渠道](../UPDATING-FORK.md)

**[原生客户端：iPad、Android、桌面端与 Steam Deck（经由 Steam）· 报名 TestFlight →](https://tailremote.com/zh/apps)**

**[官网](https://tailremote.com/zh)** &nbsp;·&nbsp; **[文档](https://tailremote.com/zh/docs)** &nbsp;·&nbsp; **[对比 UU 远程](https://tailremote.com/zh/compare/uu-remote)** &nbsp;·&nbsp; **[实测第一](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac 评测](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[赞助](https://buymeacoffee.com/lewisorton)**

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

<br />

> **Cloudflare Direct：保持 Mac App 运行，在浏览器打开 Worker 地址。** Cloudflare 页签显示信令连接与网页入口；画面、声音和输入走 UDP WebRTC 直连，对 IPv6 候选有界偏好，并提供 IPv4 STUN 候选；最终由浏览器选择，仍取决于双方 UDP 可达性。

<br />

## 快速开始

### Cloudflare Direct：Mac → 浏览器

“连接通道”和“软件更新渠道”是两件事：Cloudflare/Tailscale/LAN 决定如何连接，软件始终从 `later0day/tailremote` 的 `fork` 渠道检查更新。

1. 先按[源码构建步骤](../../README.md#build-this-fork)使用 `feature/cloudflare-ipv6-direct` 分支；历史 v2.5.2 不包含当前修复，尚未发布合格的2.5.3+包。
2. 按[部署指南](../CLOUDFLARE-DEPLOYMENT.md)通过锁定Wrangler/Bun与Cloudflare OAuth部署自己的Worker、SQLite DO和web assets，安全配置独立 `HOST_SECRET`、`VIEWER_SECRET`。Mac执行 `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev`，在隐藏提示输入host密钥，然后正常打开本次构建的App。
3. 为同一App授予录屏/系统录音及辅助功能权限；**Cloudflare**页签显示实时状态和公开网页入口。浏览器打开该HTTPS地址，在密码框输入viewer密钥后连接；host重连导致登录失效时重新登录。无需Tailscale或常驻cloudflared，不隐式开启LAN；原有显式LAN设置须自行确认。

画面、声音和输入走UDP WebRTC P2P，无TURN/SFU/媒体WSS中继。IPv6有界优先，IPv4使用同一媒体socket收集真实STUN映射，最终由浏览器nomination；不保证所有NAT/UDP网络可直连。IPv6网站0分或7890 HTTPS代理不能直接说明媒体路径。远程解锁是另行启用的SMAppService可选项，当前生产验收未启用；同机fixture不代表异网或原生Windows/Linux已验，见[验证边界](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)。

更新器固定本仓库、`fork`渠道、合法版本/包名/SHA和既有签名检查，不回退官方包或镜像。开发App仍可能显示2.0.0；最低合格更新版本为2.5.3，旧v2.5.2 manifest应被拒绝。[更新说明](../UPDATING-FORK.md)。

### 原有 Tailscale / 局域网方式

让 Agent 先核对本分支的构建与更新说明：

```text
请阅读 https://github.com/later0day/tailremote 和 docs/UPDATING-FORK.md。
仅使用本分支，先核对当前发行说明及源码构建要求，再决定安装。
```

请先阅读本分支发行说明和校验文件。当前公开 v2.5.2 属于历史版本；当前源码修复需等待新的审核后发行。

| 平台 | 系统要求 | 直接下载 |
| :--- | :--- | :--- |
| **macOS** | macOS 13.0+ (Apple Silicon) | [本仓库 DMG / ZIP](https://github.com/later0day/tailremote/releases) · 未签名 / ad-hoc |
| **Windows** | Windows 10 / 11 (x64) | [本仓库安装程序 / 便携 ZIP](https://github.com/later0day/tailremote/releases) · 未签名 |
| **Linux** | Wayland · Arch (x86_64) · Ubuntu / Debian (amd64 / arm64) | [本仓库 Arch / deb 包](https://github.com/later0day/tailremote/releases) · [支持矩阵](../../linux/README.md) |

1. **安装被控端**：macOS 将 **TailRemote.app** 拖入 `/Applications` 并授予**屏幕录制**与**辅助功能**权限；Windows 运行单文件安装程序（详见 [windows/README.md](../../windows/README.md)）；Linux (Wayland) 安装 `.pkg.tar.zst` 或 `.deb` 包并启用 `tailremote-host.service`（完整支持矩阵见 [linux/README.md](../../linux/README.md)）。
2. **开启 HTTPS 证书**：在 [Tailscale 控制台](https://login.tailscale.com/admin/dns) 开启 HTTPS 证书；或切换为**局域网 / VPN** 模式，兼容本地局域网、Headscale、NetBird、ZeroTier 或自建 WireGuard。
3. **打开即连**：在任意浏览器访问 `https://<你的主机名>.ts.net:7443`，或直接扫描 TailRemote 窗口中的二维码；无需安装 TailRemote 控制端（Tailscale 模式需控制设备已接入 tailnet，局域网 / VPN 模式直接打开）。

> **严格的 Tailscale 权限 / 防火墙：** Web 界面使用 `tcp:7443`，WebRTC 媒体使用临时点对点 UDP（`udp:*`）。请同时放行控制端到被控端的这两个通道，避免 ICE 卡在 `checking`。

<br />

## 对比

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

此图描述 macOS 被控端的 Cloudflare 模式：Worker/SQLite DO 提供网页、鉴权、有限 API 和 SDP；画面、音频与输入保持 P2P。IPv6 候选有界偏好，IPv4 STUN 候选与媒体使用同一 UDP socket，最终由浏览器选择；两个地址族都不保证可达。不增加 TURN/SFU/媒体中继。原有 Tailscale、LAN 是另外的连接方式。

```mermaid
flowchart LR
    Mac["Mac 被控端"]
    Relay["Cloudflare Worker + SQLite DO"]
    Browser["浏览器控制端"]
    Mac -->|出站 WSS：鉴权、状态、有限 API、SDP| Relay
    Browser <-->|HTTPS：网页、登录、有限 API、SDP| Relay
    Mac <-->|UDP WebRTC 直连：画面、声音、输入| Browser
```

下方原生技术栈及性能图保留为上游参考，不是本次 Cloudflare 部署的实测结果。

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
