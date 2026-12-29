# Cloudflare Direct：IPv6 优先 / IPv4 P2P 降级验收

日期：2026-12-29，Asia/Shanghai。起点 `cef659e25f9878654dbecec2f4f220a4fc33f367`，分支 `feature/cloudflare-ipv6-direct`。本地提交号、候选签名和实际运行切换另记于临时目录最终收据，不以旧 App 的通过日志代替新代码。

本文为当时IPv4实现、02:44–02:46切换及随后单bit修复的**历史记录**。后续main源码/311验证与修复中阶段见[当前证据索引](CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)，后续Worker发布见[部署第7节](CLOUDFLARE-DEPLOYMENT.md#deployment-20261229)。不将下文的旧运行包/旧Worker当成此刻状态。

## 实现

真实 host IPv4 STUN gather 使用同一媒体 UDP socket，来源/事务/报文/公网映射校验；DNS 最多 1200ms，gather 最多 1800ms（0/500/1500ms 请求），握手未完成时仅额外刷新一轮映射。双方有已知 IPv6 时，native checks/成功响应给 IPv6 1200ms 窗口，随后放行 IPv4；IPv4-only offer 不等窗口。无 GUA 但有真实 IPv4 映射仍可建立会话。两路无候选、checks/UDP 不可达、DTLS/consent 错误按分类诊断。

逐地址读取 IPv6 deprecated/tentative/duplicate/detached 等状态，过滤后才占最多四个 GUA 槽位。原 LAN/Tailscale 不进行新 gather。cloudDirect 选项只来自已认证 lease，新增 DNS/gather 随取消、撤销、关闭清理，原 v2 lease/revoke/ACK、revision/host epoch 与 owner 栅栏保持。

## 实际通过范围

- 97 XCTest 受影响面回归：Cloudflare 配置/客户端/归属/撤销/真实 workerd/浏览器 API、IPv6、旧 Direct/LAN、Hub。此轮在最后 STUN 定时器调整之前通过；不声称重跑完整 270 项。
- 最终定时器与生命周期版 11 XCTest：DNS/gather 撤销、请求取消释放真实 registry/UDP socket；双方 UDP 都无响应时，真实 15 秒 watchdog 自动结束 transport/input；真实 Chromium IPv4 视频；7 项 workerd + Swift 撤销回归。未关闭客户端来帮助超时/撤销测试通过。
- 9 个 C 测试程序通过。新增受控 UDP STUN 测试覆盖 source/transaction、非对称字节序 XOR mapping、双服务交叉应答/去重、真实端口与 SDP/raddr/rport、无 GUA SDP/重协商、500ms 退避/截止、一次刷新、取消刷新、超时/销毁/迟到应答。双栈测试通过真实 ICE、DTLS、SRTP 接收验证 IPv6 优先、IPv6 静默后的 IPv4、IPv4-only 无额外等待、双方不可达。
- ASan/UBSan 对 gather/双栈两个 C 测试程序通过，无 sanitizer 报错；额外非对称字节序断言在普通和 sanitizer 构建各通过。不是泄漏扫描器或公网保证。
- 67 JS tests、23 文件 minifier、原网页 smoke、6 DataChannel tests、最终 Release 产品构建与候选 `--help` 通过。没有 Worker 源码/协议变更，没有重跑未改动的 32 Worker 或长 TTL。

## 真实 IPv4 媒体证据及限制

使用独立临时 Chromium profile 与真正 `TailRTCSession` / C ICE / DTLS / SRTP / VideoToolbox。生产默认 STUN 域名真实 DNS 与 UDP Binding 成功，answer 中存在真实 IPv4 srflx，hostIPs 为空（无伪造 host IPv4）。为受控验证，传给 native 的浏览器 offer 只保留 numeric IPv4 UDP 候选；这不是 OS 网络命名空间或异网模拟。

本轮浏览器视频解码帧数 **15 → 25 → 35**，RTP 包 **17 → 28 → 38**，字节 **667 → 1057 → 1382**。320×180 自有 NV12 校准图的四点 RGB 分别为 `[[0, 0, 0], [255, 255, 255], [56, 56, 56], [191, 191, 191]]`，通过 rVFC / immutable VideoFrame 采样。native 在 peer 关闭前观测到 36 次 connected/AF=4，真实公网映射 1 条。浏览器本地 candidate=IPv4 host/UDP，远端 type=prflx、地址未报告，不能凭 prflx 或缺失地址声称跨网；native 独立选中 AF=4 与视频解码共同证明本机真实 IPv4 UDP 媒体。客户端主动关闭后 native connected=0 是预期，再由 test 关闭 session 并确认 rtc=nil。

测试没有读桌面/用户内容、没有借测试进程录屏权限、没有发真实输入、播放系统声音或改音量。新增 IPv4 传输的**系统音频/键鼠公网**没有据此标 PASS；此前 IPv6 生产功能验收保留为历史证据，不冒充本次 IPv4 异网结果。用户 Windows Chrome 的异网 IPv4 NAT 穿透仍需重试。对称 NAT/UDP 封锁等可能无法直连，无 TURN/SFU/媒体中转。

## 原始命令、退出码与日志

原始物料由维护者按该阶段保管，不在公共文档列本机绝对路径。`*-exit.json` 保存实际 argv、原始退出码、墙钟及 monotonic 耗时。Swift 测试配置独立指向 `test-config/settings.json`；编译目录独立，不写真实设置/key。浏览器 SDP/ICE 测试凭据仅通过匿名 pipes 在进程内交接，收据只存分类/计数/自有像素。

| 跑次 | 开始时间 | 原退出码 | 文件 |
|---|---|---|---|
| `swift-final` | 02:21:51 | 0 | `swift-final.log` / `swift-final-exit.json` |
| `swift-lifecycle-final` | 02:32:00 | 0 | `swift-lifecycle-final.log` / `swift-lifecycle-final-exit.json` |
| `c-sealed` | 02:32:02 | 0 | `c-sealed.log` / `c-sealed-exit.json` |
| `c-gather-byte-order` | 02:34:03 | 0 | `c-gather-byte-order.log` / `c-gather-byte-order-exit.json` |
| `asan-sealed` | 02:32:09 | 0 | `asan-sealed.log` / `asan-sealed-exit.json` |
| `asan-gather-byte-order` | 02:34:07 | 0 | `asan-gather-byte-order.log` / `asan-gather-byte-order-exit.json` |
| `js-final` | 02:23:02 | 0 | `js-final.log` / `js-final-exit.json` |
| `minifier-final` | 02:23:03 | 0 | `minifier-final.log` / `minifier-final-exit.json` |
| `web-smoke` | 02:23:04 | 0 | `web-smoke.log` / `web-smoke-exit.json` |
| `datachannel` | 02:24:45 | 0 | `datachannel.log` / `datachannel-exit.json` |
| `release-reviewed` | 02:28:21 | 0 | `release-reviewed.log` / `release-reviewed-exit.json` |
| `candidate-minify` | 02:32:47 | 0 | `candidate-minify.log` / `candidate-minify-exit.json` |
| `candidate-strip` | 02:32:47 | 0 | `candidate-strip.log` / `candidate-strip-exit.json` |
| `candidate-help` | 02:32:49 | 0 | `candidate-help.log` / `candidate-help-exit.json` |

早期失败保留为 FAIL/exit 1，见 `initial-failures.json` 与原日志：编译/启动问题、浏览器未报告 prflx 地址、在 peer 关闭后读取 connected 的时序断言均未删除。offer 初始化失败的原类别不足以复原具体历史根因；新增真实 DOM 就绪边界后，以独立 native/浏览器实时断言、帧增长和固定校准点形成新证据，不把旧跑次改判或重试单个失败采样直到通过。

## 发布边界

该阶段的Worker/web部署为 `f7e7689d`，本轮没有部署、轮换秘密、push/PR/merge/tag/release、购买、修改路由器/防火墙/TUN/全局代理/TCC。现有线上网页能使用新 App 的 IPv4 SDP；新的详细网页失败诊断只在源码和本地候选，尚未发布到 Worker。候选同签名准备在 `candidate/TailRemote.app`；生产 App 切换前后白名单状态/签名/二进制收据以同目录实际记录为准。

## 最终运行切换与 UDP 补证（02:44–02:46）

- 产品源码提交：`0e145c11a4b6e1b43663b88e12454510c4d603a4`。后续仅测试/文档提交不改变产品源码、构建或已运行二进制。
- 02:44 已正常退出原 App、保留同签名回滚包、原位替换并重开同一 bundle。实际新进程为单一实例，运行文件与候选 SHA-256 一致，`codesign --verify --strict --deep` exit 0，满足原 designated requirement。
- 新鲜本地白名单：cloud enabled/connected（ready 后）且无错误；LAN enabled/listening 都 false；录屏、辅助功能 true；观测时 media_count=0。没有以本次切换新建生产 viewer 或媒体。`install/result.json`、`install/final-events.json` 为实际回执。
- 一次替换前保护检查因用户新媒体出现退出 1，未退出或替换 App；只读观察其结束后才继续。第一次实际切换的临时校验脚本误用了旧的 per-launch local.key，35 秒后误判并自动回滚，exit 1；原记录保留。源码 `Server.swift:168/236` 与 `App.swift:254` 表明本地 API 临时鉴权每次启动生成、退出移除。修正临时脚本为逐次内存读取后，最终切换/验证 exit 0。未改产品代码、host/viewer 生产 Secret 或持久设置。
- 回滚副本：`install/rollback/TailRemote.app`，以及 `macos/.build/.TailRemote-before-ipv4-0e145c1.app`。没有删除历史 App 备份。
- 02:46 真正运行包的 `TailRemote status`：exit 0、`Status: Ready`；原输出仅内存过滤，未保存 Direct token/用户字段，见 `cli-status-receipt.json`。
- 追加一项真实 UDP 计数回归以排除“没发 checks 也因 timer 退出”的假通过：两个仅接收、不回应的 IPv4/IPv6 socket 实际观测结果如下，生产 watchdog 在约 15 秒自行清理 registry/transport/input；该补证 exit 0，不修改产品或重开 App。

`ICE_UNREACHABLE_RECEIPT IPv4checks=221 IPv6checks=240 firstSecondIPv4=0 firstSecondIPv6=16`

证据：`swift-udp-timeout-proof.log` / `swift-udp-timeout-proof-exit.json`。首秒 IPv4=0、IPv6>0，之后两路确实发过 checks，均无响应而正确超时。没有把受控 loopback 丢弃应答写成真实线路断网。

## 独立复核 P2：Optimistic DAD 排除（源码补丁，未换运行包）

基线6664a9c的独立复核发现 `rtc_ipv6_flags.c` 掩码遗漏独立 `IN6_IFF_OPTIMISTIC`。本轮只补该bit；稳定TEMPORARY继续允许，不改真实接口/权限/服务。

新增macOS-only CTest直接执行生产ioctl桥接源码，注入真实Darwin SDK flag返回值：13个向量/2组边界。修复前optimistic-only及temporary-optimistic真实失败（CTest原exit8）；修复后0失败/exit0。另只运行四槽过滤1 XCTest，exit0；增量日志确认编译了修改C文件。新test接入CMake的APPLE分支，没有跑其它C目标或Swift全套。

原始命令、退出码、red/green日志：`REPORT.md`。本轮不重签/安装/重启，已交付runtime仍按0e145c1单列；不要把新源码补丁当已在运行包生效。新建的详细诊断仅是临时目录DIAGNOSIS.md中的方案，没有新增生产接口或修改超时、DTLS校验/来源约束。现有主机观测不足以确认Windows公网结果或定位媒体故障原因，等待用户客户端事实。
