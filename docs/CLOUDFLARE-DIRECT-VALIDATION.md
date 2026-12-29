# Cloudflare Direct 本地验收记录

## Current source baseline

<a id="full-macos-20261230"></a>
### 2026-12-30 02:15：新隔离fixture的完整默认Mac回归

完整受测源码为 **`2dc4d5832609865bb2274205410e0a5027bf9cc7`**，已机械整合为主仓修复分支的 **`7eeb4861233d103cdac4e49b9214e1c69706c8f3`**；两者完整tree均为 **`560b5dc5f8744a521d833efae9611a8a72666efa`**，726个tracked输入逐项一致。这是修改13文件后的**新隔离fixture**，不是原ff8未改fixture原样全套通过。

02:13:08–02:15:08+08的正常完整默认入口实际得到 **320个唯一顶层XCTest，320 passed、0 failed、0 skipped，原exit0**；嵌套Python生命周期 **14 tests/OK** 与真实Chrome→本地Worker→Swift的 **8 checks** 分别进入并通过，**不与320相加**。实际平台为macOS15.7.3 arm64、Xcode26.3、Swift6.2.4、SDK26.2。完整日志SHA256：`3f8e1f9f51a1cf75e70acbed5eaf8d1f481daabc57d91adcbe3f4a90673f11b6`。

该版将非被测剪贴板、capture/probe和进程收尾隔离到自有fixture，保留原业务断言、默认测试注册与时限。最小生产DropTarget seam默认仍绑定原 `dropProbe.probe` 委托，路由通过该委托调用；仅测试注入合成结果，不是关闭生产probe或远程可控开关。本节记录已取得的完整回归，不以早期52b的接受替代新增隔离/seam的独立复核，也不预写其新结论。

旧52b的28项定向/Node4、fa0的311以及所有原安全红/CF中间失败仍是各自阶段的记录。此处只证明新隔离版在本机SDK26.2的结果，**不证明线上Xcode16.4/SDK15.5或全部CI通过**；实网媒体、真实签名更新/服务安装、生产root helper等未验边界保持。后续线上真实执行见[PR3 Checks](https://github.com/later0day/tailremote/pull/3/checks)，不从本地回归推定App/helper/Worker已安装或部署。

<a id="fixes-20261230"></a>
### 2026-12-30早期阶段：定向Mac、Windows原生与独立复核

该早期阶段的四项代码修复及三类文档校正已在修复分支整合。**该阶段受测代码完整tree为 `3e419c5c6a54bce50f2c7d590bab3bb329550612`**：本地 `42a3d449c7ada1a1f7e5e875c835c4dc67f2c817`、来源 `15162f2959d2a3ef0f56a7c19dcc2b991fb1a043`、[草稿PR3](https://github.com/later0day/tailremote/pull/3)远端代码提交 `37081a8a462c2920cfd88d00510160cbb25b50be` 的完整源tree相同，父链/作者时间等metadata不同，不能称同一commit。Windows实际checkout的PR合成提交 `0c183ddede20b75d4814f956f77eb544166ba810` 含fa0与37081父提交，tree也相同。随后c325阶段只追加两份MD，不把文档变更本身当新测试结果；后续新隔离版完整Mac结果另见[02:15小节](#full-macos-20261230)。

独立复核已分别接受Mac固定 `52b37981115501f96155f7d6a3ba67ce355d4b17` 的实现/受控覆盖，以及Windows固定15162的完整Job成员列表、共享确认期限与回归设计。Mac生产/fixture构建输入在上述整合tree中不变；新的Windows算法不借用旧8017静态接受或Mac结果当作原生验收。

| 对象与真实跑次 | 实际结果 | 覆盖界限 |
|---|---|---|
| 早期Mac固定52b定向回归 | 原exit0；**28个唯一XCTest**：6 admission/期限、3来源隔离、10既有Cloud撤销/TTL、9既有HTTP；另有Node ready/EOF契约 **4/4，exit0** | macOS arm64、Xcode26.3/SDK26.2；验证共享64槽/绝对header预算、LAN off/rotate不误关Cloud和真实fixture收尾。**该52b阶段未跑默认完整Mac套件**；后续2dc隔离版320结果另列，不拼旧311/77/38，也不替代线上Xcode16.4/SDK15.5。 |
| [Windows run 52571372946](https://github.com/later0day/tailremote/actions/runs/52571372946) / [job 162664067466](https://github.com/later0day/tailremote/actions/runs/52571372946/job/162664067466) | 原生MSVC **19.52.37032.0**、SDK **10.0.26100.0**；**24个CTest全部通过**（23旧目标+1个含20场景的正式transaction目标，不能再加20成44）；HTTP **36/36 OK**，job/全部steps success | 直接编译生产TU，受控故障注入验证F3回滚/不混合启动、F4自有child/Job确认及保留恢复材料；不是实际签名更新安装或服务部署。 |
| 同run打包与提取 | native setup及tar.exe ZIP提取验证 **PASS，9项SHA256匹配**；两项artifact上传成功 | setup **547,328 bytes**，超500,000字节软guideline，日志有警告；**不称体积预算通过**。提取兼容性不等于生产UpdaterApply真实安装通过，也未发布Release资产。 |

Windows原日志绑定的checkout后CRLF SHA256：生产文件 `310cdb14b8c907ec674c0e5d24270f197cfba369bf9f943f20410e42f3e1797b`；测试文件 `2c39efd3b77ddeec1940bb5033f172ce442bef47ccbd562699bec16818e22fda`。原日志SHA256为 `b3a87bd6694a50328c77a9b0f39e50d0cf849fca8535bfd0dac4bfea833665c9`，物料由维护者保管，不在公共文档列本机路径。

- F3受控复制失败实际恢复为3旧/0新、host/service启动请求0；rollback本身失败时保备份且不启动。不是掉电原子事务或自动崩溃恢复保证。
- F4正常对照与额外成员/截断列表API负控通过；测试截短主wait时真实观测109ms、keeper退出1067、文件字节4→4；这些不是生产超时常数。未知Job状态仍保目录。安全summary三条件满足、`NATIVE_REGRESSION_PASS`/exit0；不把API负控称真实多后代退役验证。
- 首轮[run 52567055207](https://github.com/later0day/tailremote/actions/runs/52567055207)的真实FAIL保留：23旧目标通过、F4正常对照失败，HTTP/打包跳过。新run由正常追加源码触发，不是把旧run重跑改绿；[旧PR2](https://github.com/later0day/tailremote/pull/2)的预期exit3诊断及Mac安全红/CF中间失败也保留，不计作正式通过。
- 01:19+08的旧收据中，[CI Checks 52571372804](https://github.com/later0day/tailremote/actions/runs/52571372804)为queued；只保留为当时时点，不当作持续的当前状态。后续**02:08固定收据**对应PR3 head `c32596517ef8a86d1d20d9853ade357e3e71d963`：自动触发的[Windows run 52576198796](https://github.com/later0day/tailremote/actions/runs/52576198796)为success（本条仅API job/step结论，未重新统计24/36或包体积）；[CI Checks 52576198955](https://github.com/later0day/tailremote/actions/runs/52576198955)七个job成功，唯一未成功的[Mac job 162681072429](https://github.com/later0day/tailremote/actions/runs/52576198955/job/162681072429)因hosted runner未分配而取消，runner_id=0、steps为空。该run总体failure不是Mac代码执行失败，也没有实际Xcode/SDK可报告；不是全部CI通过。它是固定历史收据，后续线上状态见PR3 Checks。
- **触发判断更正**：此前仅看最近两次commit的两MD增量、据此判断Windows paths不触发是错误的。[GitHub官方规则](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#git-diff-comparisons)明确PR paths使用相对base的累计three-dot diff，不是最近一次两点差分。本PR累计差异仍含 `windows/**`，所以c325的两MD追加也实际触发了上述Windows run。受测代码输入未变与workflow会被触发是两回事；不据此手动重跑或推定未来run结果。
- 代码仍在 `fix/global-findings-20261229` / 草稿PR3，**未合并main（main仍fa0）**，未安装App/helper、部署Worker或发行更新包。真实更新/服务安装、生产root helper、实网媒体和host WSS故障恢复等未验边界保留。

### 2026-12-29：已合并源码与修复前验证

最新已记录的 main 快照为 **`fa0a1b27c4ce6a2a9808a476ddaeb4323ec1d5cb`**（tree `8f5b83b9eed4781ab67a03aadc82a3f167a8ff0f`）。下面是**本轮新代码修复之前**的证据索引，不是随后修复的验收结果。原 feature `8f78dd651693f4fef6cbdc7daa77e6ef17aee87a` 已经合并并保留；它与该 main 的内容差异只有三份 README 和两张顶部 SVG，运行、测试、CI 与 Worker/web 输入相同。

| 精确源码/阶段 | 已有结果 | 能证明与不能证明的范围 |
|---|---|---|
| e764 历史整合 | 303 唯一 XCTest、Worker35、JS77等原exit0记录见下节 | 只绑定该历史源码和其候选；后续有helper预算、UI文案和TailRTC提取差异，不能直接当fa0或新修复结果。 |
| fa0 本地默认验证，22:16:22–22:18:37+08 | **311个唯一XCTest，0失败/skip，原exit0**；完整 `HostHTTPServerTests`，含真实loopback workerd/Chrome的8类API检查（不额外相加）；单次默认JS **77/77，exit0** | macOS15.7.3 arm64、Xcode26.3 / Swift6.2.4 / SDK26.2；配置、profile、依赖/build路径隔离。并非Windows SDK、更新真实安装、外网媒体或生产root helper验证。 |
| 等价运行输入的已合并main158 | [Windows run 52520270721](https://github.com/later0day/tailremote/actions/runs/52520270721)：原生MSVC CTest23/23及HTTP36项通过；[CI Checks 52520270708](https://github.com/later0day/tailremote/actions/runs/52520270708)：总体failure，Mac因hosted runner容量取消、无steps；其余jobs实际执行 | 这是上述固定run的历史收据，不是fa0新触发CI全绿。TailRTC Linux MbedTLS/OpenSSL各9/9，Worker/DO38/38、Web默认77及DataChannel12通过；原生Arch的updater/terminal-fallback当前目标执行通过，不解释或改写旧组合exit1。Linux Wayland、Windows真实WinHTTP更新安装仍需独立证据。 |
| 后续修复索引 | 代码整合、独立接受及定向/Windows原生结果见[2026-12-30小节](#fixes-20261230) | 本表保留fa0/e764修复前性质，不把它们的通过记录当作新修复验收。 |

fa0 本地原日志摘要：Mac `mac-default.log` SHA256 `f4755025e858af255ce1cb12a4b9e718b071c624d856a25f128ea9df80e64584`；JS `portable-js.log` SHA256 `149a668cf3094c10ef789b9f1c64712c218f22b7f4b2b7ae5fafd7ae26c75763`。完整原始日志由维护者私下保管，不在公共文档暴露本机验收目录。

### 源码、运行App、Worker与候选必须分开

- **源码**：2026-12-30小节绑定修复分支的同tree受测对象；fa0表仍是修复前历史。文档修订/源码commit不会自动替换App或已安装helper。
- **App/候选**：e764的已验签名候选来源仍有效，见[更新渠道中的历史候选说明](UPDATING-FORK.md#current-publication-boundary--当前发布边界)。后续候选须有自己的sourceRevision、binary/签名与安装收据；未安装不能写成当前运行。这里不读取或推断此刻App状态。
- **Worker/web**：14:16:53+08的真实部署 `cd438df0-e52e-48ac-bc50-eeb42865d88e`、当时100%流量/36资产42HTTP记录见[部署第7节](CLOUDFLARE-DEPLOYMENT.md#deployment-20261229)；它不是本机311或未来代码修复部署成功的替身，也不是当前live GET。
- **未验**：外部Windows客户端实际画面/声音/输入、真实host WSS连接级失联恢复、客户端socket abort传播、生产root helper启用后的ACK、真实更新安装各有独立边界。不能用UI示例、原生编码增长、同机UDP或旧绿日志覆盖它们。

### 历史整合基线：e764 / 303 XCTest

2026-12-29该阶段最终整合源码 `e7640ec71fc38e4ef7f18e0aaf81cab4eb69c88d`：隔离、固定Git快照下的303个唯一XCTest（含10撤销及27 updater）、Worker35、JS默认77（含generator5/retry14）、发布/CI契约24、portable updater组件16、DataChannel6、网页退役native/cloud各6断言、原LAN smoke、minifier和actionlint最终均exit0。Release source build及候选同签名/strict验证exit0。首次依赖布局、SDK和检查器失败及修正记录保留；没有把旧跑次计数相加，也没有为文档提交重跑测试。

这些是**本地源码/fixture证据**，不是原生Windows SDK/MSVC/WinHTTP、Linux完整/Wayland或外部Windows真实画面/声音/键鼠通过。Linux完整组合终端fallback曾exit1，同二进制一次诊断269pass的原因未定位，旧FAIL继续保留。host真实受控WSS失联/恢复及HTTP socket abort到request.signal传播等仍未覆盖。配套helper dispatch后ACK在隔离路径验证，生产Remote Unlock尚未启用；不能宣称新root helper已经实测。

源码提交、线上Worker/web部署和App安装是三个独立版本面；当前部署必须另核实际收据，不能用本表推断线上已更新。操作见[部署与使用](CLOUDFLARE-DEPLOYMENT.md)，地址族实现证据见[IPv4验证记录](CLOUDFLARE-IPV4-VALIDATION.md)。以下保留2026-12-28各历史阶段原记录，其中“未部署”仅指当时阶段，不代表现在。

## Historical runs

日期：2026-12-28（Asia/Shanghai）。分支：`feature/cloudflare-ipv6-direct`；接手基点：`63d2eceedb45e405f3d0440859b0df01fe9bd23a`。既有 IPv6 提交保留。本轮为唯一执行者，本地实现、审查与提交；没有推送、合并 main 或公网部署。

原始日志和每条命令的退出码/耗时/完整 argv由维护者按该阶段保管，汇总为 `summary.json`。每条命令直接保存原始退出码，无日志管道尾部状态替代。

| 检查 | 实际命令（缓存目录参数见同名 JSON） | 结果 / 日志 |
|---|---|---|
| Swift 全量 | `swift test --disable-sandbox --cache-path <临时缓存> --package-path macos --filter HostHTTPServerTests` | exit 0；258 XCTest，0 失败、0 跳过；`swift-full-final.log` |
| Cloudflare 针对性 | 同上，`--filter Cloudflare` | exit 0；29 XCTest；`swift-focused-2.log` |
| 并发归属补充 | 同上，`--filter CloudflareRelayClientTests.testConcurrentViewersDoNotBleedIdentity` | exit 0；1 XCTest；`ownership-final.log` |
| CLI preflight | Release 二进制的 `--help`、缺参、非 TLS URL、userinfo URL、非法 stdin secret | exit 0（测试脚本）；5 cases，正常退出 0/拒绝退出 1，无配置或 key 变更；`cli-preflight.log` |
| Release 产品 | `swift build --disable-sandbox --cache-path <临时缓存> --package-path macos -c release --product TailRemote -Xswiftc -DTAILREMOTE_RELEASE_APP` | exit 0；`swift-release-final.log` |
| Worker/DO | `cd workers` 后 `bun run test` | exit 0；23 Node TAP tests；`worker-ci-script.log` |
| 可复现依赖 | `cd workers` 后 `bun install --frozen-lockfile` | exit 0；锁未变化；`worker-lock.log` |
| 打包准备 | `cd workers` 后 `bun run dry-run --outdir <临时目录>` | exit 0；DO 与 ASSETS 绑定存在；`worker-dry-run.log` |
| 网页 JS | `node --test tests/*.test.mjs`（JSON 保留展开后的 9 个文件参数） | exit 0；65 tests；`js-final.log` |
| Minifier | `python3 scripts/minify-web.py --check` | exit 0；自测与 23 个 JS 文件通过；`minifier-reviewed.log` |
| 原 LAN 网页 | `python3 tests/web_smoke.py` | exit 0；完整 smoke、配对输入/IME/布局、WebRTC 色条，0 console/page/非预期 HTTP 错误；`web-smoke-final.log` |
| 原 DataChannel | `node --test tests/e2e/datachannel-recovery.test.mjs` | exit 0；6 TAP tests（含父测试及 5 子测试）；`datachannel-e2e.log` |
| Workflow | `actionlint .github/workflows/ci-checks.yml` | exit 0；`actionlint.log` |

环境：macOS arm64、系统 Swift/Xcode 26.3、Node 22.24.0、Bun 1.3.5、Wrangler 4.177.0 / Miniflare 5.20261217.1。Chrome 使用本机 `Google Chrome Dev`，由 `CHROME`/`WEB_E2E_CHROME` 指定。SwiftPM 的 `--disable-sandbox` 仅绕过执行环境不允许嵌套 sandbox 的 manifest 限制；没有禁用 TLS 校验。Chrome 在默认工具沙箱中以 -6 退出后，经自动审批在沙箱外启动隔离 profile；没有调整系统隐私权限。

所有设置经 `TAILREMOTE_SETTINGS_PATH` 指向临时目录；host key 单测另用临时 0600 文件。真实 workerd 显式注入测试秘密，未使用真实 Cloudflare 账号或用户密钥。Wrangler dry-run 使用临时 XDG 配置并移除账号凭据环境变量。

`CloudflareWorkerdTests` 实际启动 production Worker/DO，连接真正的 Swift `CloudflareRelayClient`，验证 hello/ready、Cookie、并发 rid 关联、成功 offer 绑定、三个动作与 DELETE、角色/归属失败、10 秒超时、断线取消及同一客户端 stop/start。之后真实 Chromium 打开 Worker 页面，使用浏览器 Cookie 和真实 `api.js/cloud.js` 再完成 8 类检查。只有 host request handler 隔离屏幕/音频；没有 mock 客户端或 Worker。

另有独立 Mac 真实 session registry 测试验证 A/B 并发 offer、owner 删除允许、其它 viewer 与非 cloud 身份拒绝、无 GUA、八请求上限、旧连接迟到 handler 不删除新连接 rid、资源释放。Worker 的真实 DO 休眠重建测试检查实例确实变化，ready/lastSeen 精确恢复；测试时钟 seam 检查真实 alarm 撤销静默 host 的 Cookie。

Alma 本地预览已打开登录页并显示中文密码输入。截图：`cloud-login.png`。预览只监听 loopback，使用公开测试凭据，不能用作生产配置。

历史失败日志原样保留：初始 Swift 25 XCTest 有 16 次失败、2 跳过；最初 Worker 测试入口与断线预期不正确。收尾全量发现系统返回空显示器名称，已在生产枚举代码补回退；网页 smoke 发现密码框无障碍属性缺失，已修复，保留原断言。一次 Release 与源修复重叠被 Swift 拒绝，稳定后重新构建通过。最终结果以上表指定日志为准。

本轮没有证明公网 IPv6 UDP 入站、手机运营商网络或跨网媒体成功。仍需部署后由手机关闭 Wi-Fi 验证画面、声音、键鼠与重连；GUA/IPv6 出站可用不等同于入站可达，不推断线路省市。没有真实账号或手机不影响本轮本地验收完成。


## 2026-12-28：P1 修复、真实部署与当前验收边界

本节是后续生产阶段记录；上方的“未部署”描述是此前本地阶段的历史，不代表当前状态。**画面、声音、键鼠和手机跨网仍未验收**，不能把以下信令/API 成功表述为公网媒体成功。

### 收敛与修复

初次复核漏掉 viewer 撤销不终止 P2P、未完成 body 跨 session/host 代次两处 P1。发现后已执行 `cloudflare off` 并退出本轮真实 App，确保进程的媒体/输入结束（此前未发起媒体），再通过 Cloudflare API 关闭这个新服务的 workers.dev 和预览入口；公开页当时实测 404。没有关闭其它服务或改 DNS/网络/隐私权限。

- `dc7cf83ae9436845ea66c31ab0814f94cea25636`：WSS v2 撤销/确认、原会话 revision 与 host epoch 栅栏、短租约、真实 transport/input 清理及回归；v1 host 不能 ready。
- `e194b65511f92d9b485c4fdcac0fc98616237e77`：真实运行发现旧模式会在无 Tailscale、无显式 LAN 设置时自动开放 LAN。已结束该实例并恢复本轮自动写入的 LAN 子树；Cloud-only 启动抑制这个默认，保留用户显式 LAN 设置。
- `962447138e06cc2a880efc4d3a5550174ed87678`：真实权限布尔值经 Mac→白名单快照→实际页面传递；回归要求页面通过门槛并发送真正的浏览器 SDP offer，而非仅调用 API。
- `e65b308ac586fedea267e5e226ec172733c6dac5`：输入队列独立到期释放按住的键/鼠标，即使 MainActor 被阻塞；有真实事件 sink + 阻塞主 actor 的回归。

正常 logout、TTL、登录挤出仅结束对应 viewer 的真实 session/transport/input 并取消在途，Mac 完成后才 ack。无法确认最多等 5s，返回 503 `revocation-unconfirmed` 并断 host；Cookie 仍失效。不能只把发消息或删 Cookie 当作停控。通知失联时，可信时钟/正常调度下，最后有效租约最长 60s；媒体/输入热路径独立拒绝过期授权，输入队列定时释放 held 状态，主 actor 收尾 transport。已有网络/播放缓冲无法追回，不承诺硬实时或绝对安全。

### 最终本地证据

原始退出码由 subprocess 直接保存，不用管道尾部或 Swift Testing 的 0 tests 判通过。隔离 `TAILREMOTE_SETTINGS_PATH`，仅使用合成测试秘密。以下按原日志文件名识别；原物料位于维护者受限验收目录，公共文档不列本机绝对路径。

| 检查 | 实际命令/范围 | 结果 | 原始日志 |
|---|---|---|---|
| 最终 Swift 全量 | `swift test --disable-sandbox --cache-path <isolated-cache> --package-path macos --filter HostHTTPServerTests` | exit 0；270 XCTest，0 失败、0 skip | `swift-all-1798405566885503000.log` |
| 最终 Worker | `node --test workers/test/relay.test.mjs` | exit 0；32，0 失败/skip | `worker-1798405568023747000.log` |
| 真正页面→workerd→Swift | `--filter CloudflareWorkerdTests`；Cookie、页面实际发 SDP、8 类 API 检查 | exit 0；1 XCTest；handler 隔离，非媒体证明 | `swift-workerd-1798404882135677000.log` |
| 默认 LAN / IPv6 | `--filter 'DirectShortTokenTests|DirectIPv6Tests|DirectBonjourTests|DirectSameDeviceTests'` | exit 0；38 XCTest | `swift-direct-1798404556796101000.log` |
| 租约/输入定向 | `--filter CloudflareRelayTests`，含阻塞 MainActor 的输入到期测试 | exit 0；16 XCTest，随后已纳入上方 270 | `swift-codec-1798405487379572000.log` |
| 网页适配 | `node --test tests/cloud-relay.test.mjs` | exit 0；6 | `js-cloud-1798404838667099000.log` |
| Minifier | `python3 scripts/minify-web.py --check` | exit 0 | `minifier-1798404838761108000.log` |
| 正式 App | 清除本进程失效 SDKROOT 后 `bash macos/build.sh --release`；`codesign --verify --deep --strict` | build 0 / verify 0；现有 Apple Development 签名；无 UI-test 构建 | `app-build-1798405703328983000.log` |
| 部署包 | 锁定 Wrangler `deploy --dry-run --config workers/wrangler.toml --minify --upload-source-maps=false --outdir <受限临时目录>` | exit 0；ASSETS 已绑定；36 静态文件；无测试 handler/测试凭据/绝对本机路径命中；不上传 sourcemap | `dry-run.log` |

真实 workerd 用可观察的未完成 HTTP chunked body 固定时序，分别跨 logout、host 替换后补齐 body，旧请求均 401，新 host 未收到旧 offer；迟到 SDP 不返回/不绑定。另覆盖错/缺 ack、旧 host 的 ack 不能移交新 host、旧存储 Cookie fail closed、DO 真休眠重建。Swift 新增的 7 个 registry 集成用真正的 Worker/客户端/MediaEngine/TailRTCSession/input，viewer 不主动关 RTC，检查 owner 清理、有效 B 保留、通知失败/断线、TTL、挤出与不合作的迟到协商；仅媒体协商/capture 隔离系统权限。

保留了时间戳稳定阶段的原始失败及成功日志（例如 `swift-all-1798404013881746000.log` 中旧 v1 断言失败，以及 `swift-workerd-1798404826891776000.log` 中空 displays fixture 导致页面未发 offer）。早期固定名的首轮 Worker 29/26/3 失败日志曾被覆盖，工具记录 exit 1；不把它算验收证据，之后改为唯一时间戳保存。没有删除关键断言或 skip，也未通过延长 sleep 掩盖失败。

### 真实 Cloudflare 与 Mac

- 目标：当时由维护者控制的独立测试 Worker（不在公共记录列个人服务地址）。SQLite DO `RelayState`，没有自定义域名/DNS/付费计划变更。OAuth + 锁定 Wrangler，双 Secret 为独立 OS 安全随机值，私有 0600 文件/本机钥匙串保护，JSON 仅经 stdin 上传；Git/参数/URL/日志/localStorage 无生产秘密。未展示任何密钥片段。
- 该历史时点 Worker 版本：`f7e7689d-2e8b-48a6-93ff-fe39e6d4d9e2`，Cloudflare 返回 100% 流量；部署源 `9624471`，后续 `e65b308` 只改原生输入清理。`preview_urls=false`；Cloudflare API 确认预览关闭，旧版本 URL 探测 404。部署收据 `final-deployment.json`。
- 24 项低量生产探测全通过：页/config 200；匿名 status/offer/action 与缺/错 host Bearer、viewer 冒充 host、host 冒充 viewer 401；外 Origin 403；错误 JSON 类型 400；管理/更新/peers/clipboard/代理/测试入口 404；Cookie 标志齐全。host 离线时 logout 返回未确认 503，旧 Cookie 后续 401。未做生产压力/尺寸攻击。证据 `repair-security-probes-1798405081421799000.json`。
- 最初 Python 默认 UA 的 403/1010 来自边缘检查，不算应用鉴权通过；使用明确的测试客户端 UA 后重测，未改 Cloudflare 安全规则。
- 真正 Chromium→真实 Worker→真实 Mac：登录 200，HttpOnly Cookie 对 JS 不可见，host-status 200/online=true，真实权限 false 显示录屏前置提示；没有 offer/PC/画面/音频/输入。logout 等 Mac ack 后 200，旧 Cookie 401。证据 `production-browser-1798405164193489000.json`。该次是生产 handler，无隔离 handler。
- 一次受控断线测试：在真实媒体计数为 0 时，以合法 host 身份建立短暂 WSS，只 ping 不 hello、无 handler；原 Mac 被替换后真实自动经历 connected→reconnecting→connecting→connected，原 t 的 pong 正确。不是模拟 Mac/Worker，也不是媒体成功。证据 `production-reconnect.json`。
- 最终 App 路径：`macos/.build/TailRemote.app`，bundle `com.reddawn.tailremote`。观察时云模式 connected；LAN enabled/listening 都 false，只有 1 个 loopback TCP listener；媒体会话 0；录屏/辅助功能均 false。私有 key 文件 0600。HTTPS Date 与本机时钟样本差约 0.97 秒，仅是该时点样本。证据 `final-runtime.json`。未登录/安装 Tailscale，没有改路由器、防火墙或 TCC。
- 原生主窗口的“离线/尚未安装 Tailscale”属于旧设备发现 UI，不代表 cloud WSS 状态；本模式不需要安装 Tailscale，以 `cloudflare status` 及认证网页 host-status 为准。

最后复核另外扫描了 95 个功能差异、网页、ignored Wrangler 产物与最终 App 文件，未命中生产双 Secret（`workspace-secret-scan.json`）。最终全量日志中没有 XCTest skipped case。最后一次只读账号 metadata helper 返回 `account_read: failed`（无可定位的 HTTP code，不能因进程 exit 0 算通过）；没有据此改登录或账号设置。上面的版本/100%/预览状态来自部署后成功 API 收据，真实公开 API/WSS 随后仍通过；不把失败的重复核对算新证据。

### 本人操作与关闭

1. 在真实 TailRemote 的“去授权”进入系统设置，亲自为这个 App 打开“屏幕与系统音频录制”和“辅助功能”。系统要求时退出并重新打开同一个签名 bundle；不写 TCC 数据库、不借其它进程权限。权限未授予前，不绕过页面门槛。
2. 由本人在自己的密码库中选取保存的 viewer 凭据，解锁后安全输入浏览器密码框。不要贴聊天，不生成带密码的 URL/二维码，不将它作为附件或普通 workspace 文件。不要把真实凭据或用户专有入口作为公共文档附件。
3. 当时计划使用手机移动网络，验证选中的 IPv6 non-relay pair、画面/声音/键鼠及重连；这不是当前唯一方法，后续IPv4及其它真正异网浏览器验证见[现行协议](CLOUDFLARE-DIRECT.md#7-媒体路径与候选ipv6-优先ipv4-p2p-降级)。本机 same-network、GUA 或 IPv6 出站、WSS 在线均不能替代这些验收。
4. 立即停云：在仓库运行 `macos/.build/TailRemote.app/Contents/MacOS/TailRemote cloudflare off`，会停 WSS/重连并清理 cloud 会话和输入；需要时再退出 App。停云后，legacy LAN 默认在无显式设置且下次重启时仍可能生效；如要关闭所有远控，另外显式关闭 LAN 或保持 App 退出。轮换时先停云/结束 P2P，再轮换 Worker 双 Secret 并安全更新本机 host key、钥匙串 viewer 项；仅轮换或删 Cookie 不足以追溯结束旧 P2P。也可只禁用这个测试服务的 workers.dev/preview 入口。

本轮均为本地逻辑提交，没有 push、PR 更新、merge、tag/release，也没有开通或升级付费计划。最初用户 settings/本轮自动 LAN 差异在本机私有恢复目录保留；不向仓库或对外 artifact 交付其内容。
