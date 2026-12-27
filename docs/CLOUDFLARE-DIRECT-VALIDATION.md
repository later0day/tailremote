# Cloudflare Direct 本地验收记录

日期：2026-12-28（Asia/Shanghai）。分支：`feature/cloudflare-ipv6-direct`；接手基点：`63d2eceedb45e405f3d0440859b0df01fe9bd23a`。既有 IPv6 提交保留。本轮为唯一执行者，本地实现、审查与提交；没有推送、合并 main 或公网部署。

原始日志和每条命令的退出码/耗时/完整 argv：`/private/tmp/tailremote-cf-20261228/`。汇总为 `summary.json`。每条命令直接保存原始退出码，无日志管道尾部状态替代。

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

Alma 本地预览已打开登录页并显示中文密码输入。截图：`/private/tmp/tailremote-cf-20261228/cloud-login.png`。预览只监听 loopback，使用公开测试凭据，不能用作生产配置。

历史失败日志原样保留：初始 Swift 25 XCTest 有 16 次失败、2 跳过；最初 Worker 测试入口与断线预期不正确。收尾全量发现系统返回空显示器名称，已在生产枚举代码补回退；网页 smoke 发现密码框无障碍属性缺失，已修复，保留原断言。一次 Release 与源修复重叠被 Swift 拒绝，稳定后重新构建通过。最终结果以上表指定日志为准。

本轮没有证明公网 IPv6 UDP 入站、手机运营商网络或跨网媒体成功。仍需部署后由手机关闭 Wi-Fi 验证画面、声音、键鼠与重连；GUA/IPv6 出站可用不等同于入站可达，不推断线路省市。没有真实账号或手机不影响本轮本地验收完成。
