# Cloudflare Direct：部署、连接与停用

本指南适用于本 fork 的 **macOS 被控端 + 浏览器控制端**。Cloudflare Worker、SQLite Durable Object 和同源 web assets 负责鉴权、有限 API 和 SDP；Mac 主动连出 WSS。画面、系统音频和输入仍走 UDP WebRTC P2P，不需要 Tailscale 登录、常驻 cloudflared、TURN、SFU 或媒体 WebSocket 中继。

这里的 Worker URL 是**远控连接入口**；软件更新仍属于独立的 [`later0day/tailremote` / `fork` 渠道](UPDATING-FORK.md)。部署步骤的域名和路径使用占位示例；第7节另列明确时点的真实版本收据。这不是一个共享公共远控服务。不要使用历史 fork v2.5.2 或官方包替代本分支源码。

## 1. 固定源码和工具

先按 [README 源码构建入口](../README.md#build-this-fork)检出当前 `main`（旧 feature 分支保留为历史快照）。在拟发布的精确提交、干净工作树上操作；Worker 与 `web/` 应来自同一提交。准备 Node.js 22+、Bun（验收使用1.3.5）；Wrangler版本由 `workers/package.json` 和 `workers/bun.lock` 固定，不使用临时 npx 安装：

```sh
cd workers
bun install --frozen-lockfile
bun run test
worker_bundle_dir=$(mktemp -d)
bun run dry-run --outdir "$worker_bundle_dir"
```

`bun run wrangler …` 使用本地 `node_modules/.bin` 的锁定工具；`dry-run` 是已有 package script，不是部署。检查输出仅包含生产入口 `src/worker.js`、`src/do.js`、`src/shared.js` 及 `../web` assets；不能打包 `test/`、`.dev.vars`、日志或私有凭据文件。不要将本地测试 server/fixture 作为生产入口。

## 2. OAuth、目标与绑定

```sh
bun run wrangler login
bun run wrangler whoami
bun run wrangler deployments list --name tailremote-relay
```

登录使用官方 Cloudflare 浏览器 OAuth，让账号本人确认所需 Workers、DO 等权限；不创建或在聊天中索取 API Token。Wrangler默认回调到本机 `http://localhost:8976/oauth/callback`，不是 Worker URL，不应给Worker配置OAuth回调路由或公开此端口。若需密码/2FA，由本人输入；授权URL/code/token不进入文档、日志或截图。

**首次创建必须确认同名Worker不存在**。`403`、网络错误或无法列部署不能当成“名称空闲”；同名已有服务时停止覆盖，先核其归属。选择自己的名称后修改 `wrangler.toml` 的 `name`；公开地址由Cloudflare返回，通常形如 `https://your-worker.your-subdomain.workers.dev`。一个部署对应一个Mac，不增加多租户或通用代理。

当前配置必须保持：

| 配置 | 值/作用 |
| --- | --- |
| `main` | `src/worker.js`，生产入口导出 `RelayState` |
| `compatibility_date` | `2026-04-07`，不要为测试随意变更 |
| `workers_dev` / `preview_urls` | `true` / **`false`**；历史版本不能通过公开preview URL绕过当前版本 |
| `assets.directory` / `binding` | `../web` / **`ASSETS`** |
| `assets.run_worker_first` / `not_found_handling` | `true` / `"none"`；API先经过Worker，未知资源保持404 |
| DO binding / class | **`RELAY_STATE`** / **`RelayState`** |
| migration | tag **`v1`**，`new_sqlite_classes = ["RelayState"]`；创建SQLite DO，不重置既有数据 |

确认账号计划支持这些资源及其配额；不要为部署错误自动购买/升级计划。本指南不需要自定义域名、DNS或路由器/防火墙修改。`STUN_URLS` 可作为Worker普通变量提供逗号分隔的 `stun:` 地址，供浏览器使用，拒绝 `turn:`/`turns:`；它不会修改Mac固定的Cloudflare3478/Google19302映射收集目的地。不需要更改默认值来启用IPv4回退。

## 3. 独立秘密与首次发布

需要两个不同的 **64字符小写hex秘密，各32个系统安全随机字节**：`HOST_SECRET`仅给Mac，`VIEWER_SECRET`仅给浏览器用户。推荐由可信密码管理器生成并保存。下面是不会打印秘密的另一种生成方法，**只用于首次建立自己的服务**，不应在已有服务上重新生成或轮换：

```sh
umask 077
tailremote_secret_dir=$(mktemp -d)
export TAILREMOTE_SECRET_DIR="$tailremote_secret_dir"
python3 - <<'PY'
import json, os, secrets
from pathlib import Path
directory = Path(os.environ["TAILREMOTE_SECRET_DIR"])
host = secrets.token_hex(32)
viewer = secrets.token_hex(32)
while viewer == host:
    viewer = secrets.token_hex(32)
files = {
    "secrets.json": json.dumps({"HOST_SECRET": host, "VIEWER_SECRET": viewer}),
    "host.key": host + "\n",
    "viewer.key": viewer + "\n",
}
for name, contents in files.items():
    fd = os.open(directory / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        stream.write(contents)
PY
```

目录仅本机用户可读，文件0600，位于仓库之外。将两项安全导入密码库并保留恢复副本；不要 `cat`/`echo`秘密、开shell跟踪、拍摄显示密码的窗口，或把它们放入命令参数、URL、二维码、Git、浏览器localStorage。浏览器凭据通过密码管理器或用户本人在密码框输入，不通过聊天发送。

新目标确认和dry-run完成后，Mac先保持cloud关闭，再发布：

```sh
# workers/ 目录；仅限已确认的新目标
bun run wrangler deploy
bun run wrangler secret bulk "$tailremote_secret_dir/secrets.json"
bun run wrangler deployments list
```

先部署代码、后一次上传两个Secret：未齐全、非法或相等时，除了公开 `/api/relay/config`，包括网页在内的请求均503 fail closed，不能提前连接Mac。`secret bulk`本身也更新部署，必须以其后的deployment/version为实际版本，而不是仅记第一次deploy的ID。无需把秘密写入wrangler.toml/.env/.dev.vars。

确认返回的URL/版本属于预期目标、当前100%流量、preview关闭、绑定及迁移正确。使用HTTPS匿名做少量探测：配置和网页应200；无Cookie的host-status/offer应401；缺少或错误Bearer的host WSS升级应401；管理/更新/任意代理/测试入口应404或403。错误方法也可能405。先区分“尚未配置”的503，不能将它当作鉴权通过。不要批量猜密码/压测；不要输出Cookie、SDP、完整地址或秘密。外部探测不能替代Mac/媒体实际验收。

## Mac App and browser

以下CLI中的 `tailremote` 表示本次源码构建的可执行文件；未安装CLI时，替换成仓库根目录下 `./macos/.build/TailRemote.app/Contents/MacOS/TailRemote`。先配置再启动可避免首次启动沿用其它模式的默认值：

```sh
tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev
# 在TTY隐藏提示输入 HOST_SECRET；若沿用上方临时文件，也可安全重定向：
# tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev < "$TAILREMOTE_SECRET_DIR/host.key"
open macos/.build/TailRemote.app
tailremote cloudflare status
```

- URL必须为origin根路径，无userinfo/query/fragment；Mac自动派生 `/api/relay/host` WSS。生产正常TLS验证，不使用跳过证书校验。仅loopback开发允许明文。
- cloud默认关闭。URL/enabled持久化，host key独立0600文件，不写settings；运行中的App可通过本机受local-key保护的接口热更新。应用没运行时CLI只保存，之后正常打开App。显式LAN设置保留，Cloudflare不会替用户开启LAN；纯cloud使用者如已有LAN监听，可显式 `tailremote direct off`。
- 对**实际运行的同一签名App**授予“屏幕与系统音频录制”和“辅助功能”；系统要求重开时正常退出并重开同一bundle。系统音频仍须在viewer开启并实际确认音轨/解码或听感，不能只凭录屏布尔值。不要写TCC或用测试进程代替授权。
- App的 **Cloudflare** 页签显示真实连接/重连状态和公开网页的打开/复制入口；它不管理秘密。Tailscale设备列表不用于cloud模式。`connected`表示WSS已hello/ready，不代表ICE/DTLS或媒体成功。
- **远程解锁（Remote Unlock）**为可选SMAppService后台服务。仅在确需锁屏输入时通过App正常开关/系统批准启用；daemon使用同一App可执行文件，升级时必须配套，不能拿旧helper当新dispatch后ACK已生效。本轮生产验收未启用它，不能据fixture宣称真实root输入已验。

控制端用支持WebRTC的浏览器打开同一Worker HTTPS首页，在密码框填 `VIEWER_SECRET`，选择显示器连接；无须安装TailRemote viewer或登录Tailscale。Cookie为HttpOnly/Secure/SameSite=Strict，30分钟滑动TTL；最多两个viewer登录，第三个正常登录会撤销最旧登录及其媒体/输入。不要为试连连续建立多份登录而影响正在使用的人。

host WSS断开/重连会使旧viewer登录失效；网页出现登录提示时重新登录并建立新会话。正常logout会等待Mac撤销确认（上限5秒）；确认失败可能503并断host，不能把页面退出等同于P2P立即停止。失联仍受最长60秒本机短租约限制，已有发送/播放缓冲及OS调度不是硬实时保证。需要立即停云连接时在Mac执行 `tailremote cloudflare off`（同时删除本机host key），保留密码库中的原key以便以后重新启用。

确认密码库已安全保存并且Mac已配置后，再删除这次临时凭据文件及目录，不删除唯一的恢复副本。

## 5. 路径诊断与实际验收

IPv6 GUA候选优先级较高；双方有可解析IPv6且socket双栈时，native给IPv6检查最多1200ms窗口，IPv4-only offer不等待该窗口。IPv4候选来自**同一媒体UDP socket**真实STUN响应；浏览器最终nomination，因此不保证所有情况下先选IPv6。不能将内网IPv4、收到STUN checks、STUN映射或getStats没有remote记录当成公网媒体成功。

区分：无可用GUA、IPv4映射收集失败、ICE/UDP不可达、DTLS握手失败、已有媒体但未解码。两路仍失败时明确失败，无中继回退。IPv6测试网站0分不等于IPv4 WebRTC不可用；7890等HTTP CONNECT/SOCKS代理可能只承载HTTPS/WSS，不能据此宣称WebRTC UDP走了异网或代理。

验收需要观察最终selected pair的IPv6/IPv4、host/srflx/prflx、UDP/non-relay分类，以及实际收包、视频解码/帧增长、系统音频和临时无副作用键鼠目标；结束后核真实session/transport/input停止。只输出分类/计数，不输出地址/SDP/桌面内容。真正异网客户端可以是另一网络的电脑或手机，不把关Wi-Fi作为唯一方法。same-device保护不得绕过；本机fixture或同机代理不能代替异网验收。范围和未验见[验证记录](CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)。

## 6. 已有服务升级、回滚与撤销

已有自己的Worker不要重跑“首次生成秘密”。先协调所有viewer，保存当前deployment/version及可回滚源码，正常停Mac的cloud连接并确认媒体/输入结束；单独改Cookie并不能停止已建P2P。核新源码与Mac的WSS v2/租约/撤销协议兼容后dry-run，再对**已核归属的同名目标**执行 `bun run wrangler deploy`。保留已有Secrets、`RELAY_STATE`、迁移历史和DO数据，不删除/重建namespace。用原host key重新启用Mac，复核hello/ready、鉴权负面路径，再让viewer重新登录。

如需代码回滚，先停止cloud媒体；仅选择已安全复核且与当前Mac/DO协议兼容的版本：

```sh
bun run wrangler deployments list
bun run wrangler rollback REVIEWED_VERSION_ID
```

确认目标版本的代码、Secrets绑定和当前流量，不回退到缺撤销/租约或其它已知安全修复的历史版本；不通过删除DO数据、开启preview、禁鉴权或降级TLS“恢复”。代码回滚不是会话撤销，也不自动回滚Mac包。

日常停用用 `tailremote cloudflare off`，它不影响原LAN/Tailscale会话。单个viewer用网页logout；需要撤销所有访问或怀疑泄漏时先停Mac所有cloud transport，管理员再经同样的私有输入流程轮换对应Secret，并验证旧凭据及旧登录失效。不要只依赖Secret轮换/关闭网页来断开P2P。

<a id="deployment-20261229"></a>
## 7. 本 fork 已部署记录（2026-12-29 的历史时点）

2026-12-29 **14:16:53+08:00**，对既有服务的一次 Worker + 完整 web assets 发布成功，原命令 **exit 0**，未重试或回滚。发布使用受审生产源码 `e7640ec71fc38e4ef7f18e0aaf81cab4eb69c88d`；文档提交 `39e32f1650defd408cf69af09191734173866756` 的全部48项生产输入逐 blob 相同。

记录的发布命令如下；当时的独立产物目录以变量代称：

```sh
# workers/ 目录；使用当时已锁定的 Bun 1.3.5 / Wrangler 4.177.0
bun run wrangler deploy --config wrangler.toml --outdir "$worker_bundle_dir" --keep-vars --minify --upload-source-maps=false --message "Reviewed e7640ec71fc3 production inputs; docs 39e32f1650de"
```

- 实际 version 为 `cd438df0-e52e-48ac-bc50-eeb42865d88e`；14:18 的新鲜已授权管理 API 核对确认其**当时获100%流量**。该记录不代替以后对 live 版本的查询。
- 实际 Worker bundle 为22,817 bytes，与预检SHA-256 `7b16fad57b0595bc9dc3b895c80cf0c91080e3e6cb3a28bd6686f2cca016943b`相同；36个资产共563,359 bytes，4个更新、32个复用，线上全部逐bytes/SHA匹配。
- 发布后共42个只读GET：36个资产200且hash相同，公开config 200/cloudflare；匿名 `/api/relay/host-status` 为401，`/api/cloudflare`、`/api/status`、`/api/update`及缺失JS均404，没有HTML兜底吞掉管理/API路径。
- 14:17:06的一次原Mac本机白名单样本为connected，录屏/辅助功能权限true、LAN enabled/listening均false。没有重启App、开新host、生产viewer、媒体/输入或故障注入；这不是异网收帧、不中断租约或恢复时间上界的证明。
- 原绑定、Secret名称、持久数据、兼容配置、routes/schedules与关闭preview的状态保留；使用 `--keep-vars`，没有读取/导出Secret值、清数据、轮换凭据、扩scope或请求费用/计划变更。

以上是已完成的控制面、静态资源与时点host状态记录，不是全平台或实网媒体验收。README的步骤GIF使用示例UI和空密码，与这次部署验证分开标注；后续原生源码/候选包也不能仅凭本记录视为已安装。
