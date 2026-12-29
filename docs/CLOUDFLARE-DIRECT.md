# Cloudflare 直连模式（Cloudflare Direct）— 功能 v1 / WSS v2

本文档是 Worker、Mac 出站客户端与网页共用的**源码接口合同**；线上运行版本须用实际部署收据确认，不能从本地测试或本文推断。首次部署、升级、OAuth、凭据交付和浏览器使用见 [部署与使用指南](CLOUDFLARE-DEPLOYMENT.md)。
目标：在外面只用浏览器远控本机 Mac；无需安装登录 Tailscale；**不用 TURN、不做媒体中继/SFU**。保留现有 Tailscale/LAN 模式，新模式默认关闭。

## 1. 架构总览

```
浏览器 Viewer                    Cloudflare Worker (鉴权/信令/有限API转发)             Mac (TailRemote Host)
  │                                │                                                │
  │ GET https://<worker>/          │          WSS 出站长连接（Mac 唯一新增网络面）      │
  │ POST /api/relay/login ────────▶│                                                │
  │ GET /api/relay/host-status ───▶│◀──── hello / status 快照帧 ────────────────────│── WSS
  │ POST /api/relay/offer ────────▶│──── request 帧(rid) ─▶ Mac 处理 ─▶ response 帧 ─│
  │                                │                                                │
  │═══ WebRTC 音视频 + 键鼠（IPv6 GUA host 优先、IPv4 srflx 降级 + 浏览器 ICE，纯直连，无 TURN）═════▶│
```

- Worker 只做鉴权、信令与 5 个白名单 API 的应用层转发；Mac 不为云控制面在公网开启入站 TCP 监听，控制面使用**出站 WSS**（标准 TLS 443 出站）。媒体另使用 UDP socket，包含 STUN 映射收集及 ICE 检查；不能把“只有出站 WSS”理解为没有 UDP 网络流量。
- 媒体路径与现状一致：WebRTC over UDP。IPv6 检查可回退到 IPv4 P2P；两路 ICE/DTLS 均失败则明确失败，**不回退媒体 WebSocket 中继、SFU 或 TURN**。

## 2. 凭据模型（v1：管理员显式配置）

个人单机部署，Worker 管理员一次性配置两个**独立高熵秘密**（各 32 随机字节，hex 编码 64 字符）：

| 凭据 | 配置方 | 用途 |
|---|---|---|
| `HOST_SECRET` | Worker 管理员（`wrangler secret`）+ 本机 TailRemote | Mac 出站 WSS 升级请求鉴权 |
| `VIEWER_SECRET` | Worker 管理员（`wrangler secret`） | 浏览器登录口令（`POST /api/relay/login` body `{password}`） |

- **没有**短码 viewerPass、**没有**自动浏览器配对/注册写 Worker Secret 的流程；不做成动态注册平台。
- 用户只需一次配置本机 TailRemote（CLI 输入 worker URL + stdin 密钥）；外面浏览器输入 `VIEWER_SECRET` 建会话。
- host 与 viewer 凭据完全隔离：`VIEWER_SECRET` 只能经白名单 API 看控屏幕；拿不到 Mac 管理面。
- 凭据**不进 URL、不写日志、不在任何输出中打印或预览任何部分**（包括长度/前缀掩码也不输出到用户可见面）。Mac 端 host secret 存放于 `Application Support/TailRemote/cloudflare.key`（0600，复用 LocalKeyStore 的私有文件机制），不写入 settings.json。
- Worker 端会话为短期 HttpOnly Cookie（见 §5）；登录失败限流沿用 5 次/60s 模式。

## 3. WSS 连接与鉴权（Mac ↔ Worker）

- URL：`wss://<worker>/api/relay/host`。worker 配置地址为 `https://<worker>`（或 `wss://`），只接受 origin 根路径，可带端口；拒绝 userinfo、query、fragment 和非根路径。Mac 端派生 WSS URL。
- **升级请求携带 `Authorization: Bearer <HOST_SECRET>`，在升级前由 Worker 校验**；失败拒绝升级（HTTP 401）。`hello` 帧不再包含任何密钥。
- TLS 正常验证（系统默认证书校验，**不禁用**）。生产必须 `wss://`/`https://`；仅 `localhost`/`127.0.0.1`/`[::1]` 开发场景允许 `ws://`/`http://`。
- 心跳：双向 `ping`/`pong` 帧，间隔 20s；连续 60s 无对端消息判定断线。
- 断线行为：Mac 端指数退避重连（1s→2s→4s→…上限 60s，无限重试；`cloudflare off` 或应用退出立即停止重连并关闭连接）。重连成功重新走升级鉴权 + `hello`。断线或 host 被替换时 Worker 撤销 viewer Cookie 会话；Mac 端取消全部在途请求处理并关闭仅属于 Cloudflare 的媒体会话，不关闭 LAN/Tailscale 会话。DO 休眠重建从 `host` 标签和 socket 附件恢复 ready/lastSeen，不能重新延长静默期限。
- 仅使用系统库（URLSessionWebSocketTask / Workers WebSocket API）与标准 TLS，不引入新网络依赖。

## 4. 帧协议（JSON 文本帧，双向）

所有帧为 UTF-8 JSON。公共字段 `v`（协议版本，固定 `2`）、`type`；`rid` 仅请求-响应配对帧携带（无 rid 的帧可省略该字段，**不写 null**）。

| 帧 | 方向 | 形状 |
|---|---|---|
| hello | Mac→Worker | `{"v":2,"type":"hello","status":{…白名单快照…}}`（连接/重连成功后发送） |
| ready | Worker→Mac | `{"v":2,"type":"ready"}`（校验 hello 后回，host 标记在线） |
| status | Mac→Worker | `{"v":2,"type":"status","status":{…同白名单快照…}}`（连接时与周期/变更推送） |
| request | Worker→Mac | `{"v":2,"type":"request","rid":"<uuid>","viewerId":"<opaque会话id>","method":"GET\|POST\|DELETE","path":"<原生API路径>","body":<JSON对象,可选>,"timeoutMs":<毫秒>}` |
| viewer-lease | Worker→Mac | `{"v":2,"type":"viewer-lease","viewerId":"<id>","expiresAt":<绝对 epoch-ms>,"ttlMs":<1..60000>}`；request 前及约 20s 周期更新，截止时间不晚于 Cookie 到期 |
| revoke | Worker→Mac | `{"v":2,"type":"revoke","revocationId":"<uuid>","viewerId":"<id>"}` |
| revoked | Mac→Worker | `{"v":2,"type":"revoked","revocationId":"<同 revoke>","viewerId":"<同 revoke>"}`；清理完成后才回 |
| response | Mac→Worker | `{"v":2,"type":"response","rid":"<同request>","status":<HTTP整数>,"body":<JSON对象,可选>}` |
| ping / pong | 双向 | `{"v":2,"type":"ping","t":<epoch-ms>}` / `{"v":2,"type":"pong","t":<epoch-ms>}` |
| error | 双向 | `{"v":2,"type":"error","rid":"…(可选)","code":"<短码>","message":"<已脱敏>"}` |

规则：
- 帧上限 **256 KiB**；超限视为协议错误，Mac 断开重连，Worker 关闭连接。
- 在途请求（已收到 request 未回 response）最多 **8** 个/host；超限 Worker 回浏览器 429 或排队，Mac 端同样拒绝并回 `error` 帧 `code:"busy"`。
- Worker 在读取 body 之前预留请求槽位，并将读取和等待 host 纳入同一截止；提交前收到请求中止、撤销、到期或换 host 时取消 reader/请求并释放预留。请求中止依赖运行时传播 `request.signal`，不能把 HTTP socket 断开等同于已收到中止通知。每 viewer 另有 **8** 个媒体槽位，累计已绑定和正在创建的 offer 一起计数；Worker 转发前与 Mac 创建 RTC 前各自原子检查。超限在创建前回 429，不返回未绑定的成功 SDP。
- 超时：普通请求 **10s**，`/api/offer` **30s**（Worker 读取/等待 host 的截止，不是持久化及 HTTP 输出的端到端时限；Mac 端遵守帧内较短的 `timeoutMs`，普通请求上限 10s、offer 上限 30s，超时回 504 response）。未知 `rid` 的迟到 response 由 Worker 丢弃（幂等）。
- offer 的逻辑提交点是 host 成功响应通过原 viewer/revision/epoch 校验，且其 UUID 已绑定到该 viewer；此时 host 已创建 RTC，预留转为已绑定槽位。HTTP 200 还需 `storage.put` 返回及再次授权检查。提交后发生的截止/请求中止不承诺回滚已创建的会话；持久化/HTTP 失败或客户端没收到应答，也不能证明会话没有创建。这不是跨 native、DO 与 HTTP 的原子事务或恰好一次交付保证。已提交资源仍受归属、8 槽上限、媒体活性、viewer 租约及 v2 撤销约束；已知 UUID 可单独 DELETE，未知 UUID 可通过正常 logout/到期撤销其 owner。
- 提交前请求取消/超时只销毁本请求预留或创建的 RTC，不能撤销 viewer 共享 lease 或其余会话；真实 viewer 撤销/到期在提交后也仍 fail closed、不可续活，继续执行 v2 revoke/ACK 和 epoch/revision/owner 栅栏。
- 未知 `type` 或 `v != 2` → `error` 帧并断开。
- Worker 下发的 `path` 限定白名单（§5）；白名单外一律不转发（Worker 拒绝在先；Mac 端适配层也独立校验，双保险）。

### 4.1 撤销、租约和异步边界

- WSS v2 不兼容 v1；Worker 拒绝旧版本 hello，旧 Mac 不能上线；旧持久化 Cookie 会话缺少 revision 时撤销并拒绝。LAN/Tailscale 协议不变。socket 附件记录协议版本、host epoch、ready、lastSeen，DO 重建保持同一代次。
- logout、Cookie TTL 到期、登录挤出首先删除原 Cookie 会话并取消该 viewer 的 pending；再发送 revoke。Mac 先使该 viewer 租约失效、取消其在途、关闭真实媒体/UDP/音频 transport、排空并释放输入，再回匹配的 revoked。正常撤销只清理该 viewer。
- Worker 最多等待确认 5s；缺失、错误或失败确认均 fail closed，断 host 并撤销其余 Cookie。logout/挤出不能确认时返回 503 `revocation-unconfirmed`，不能把消息已发送或 Cookie 已删当作媒体已停。
- Mac 同时保有最长 60s 的短租约，截止时间为 Worker 下发的绝对时间与接收时的单调时钟期限中较早者；不能晚于 Cookie TTL。租约过期或撤销后不可原地恢复。视频/音频发送和输入队列独立检查租约，即使清理 Task 调度延迟，也不得继续投递新的媒体/输入；已经发送或播放缓冲的数据无法追回。输入队列还独立定时释放按住的键/鼠标，不依赖 MainActor；真实 transport 由到期 Task 收尾。
- 因此不能承诺断网瞬间停控：正常撤销等 Mac 确认；通知丢失时，在本机可信时钟正常的前提下，以最后有效短租约的截止时间为界（单次最多 60s），而非 30 分钟 Cookie TTL。OS 调度、已有传输/播放缓冲不是硬实时保证。手动关闭云模式或退出 App 会主动结束所有 cloud transport。
- 每个 HTTP 中继绑定原 token、不可变 session revision、原 host socket/epoch。续期/读 body/收响应/写绑定等异步边界后重验；被撤销或跨 host 代次的请求返回 401，不转发、不绑定、不返回 SDP。原生路由持有同一租约对象，在协商前、准备 capture 和协商后重验，迟到或不合作的协商不得复活会话。

## 5. Worker HTTP API（浏览器侧端点）

同源部署（网页与 API 同 Worker）。Viewer 会话为 `HttpOnly; Secure; SameSite=Strict` 短期 Cookie（Worker 签发，TTL ≤30 分钟，滑动续期）。

| 端点 | 方法 | 鉴权 | 说明 |
|---|---|---|---|
| `/` | GET | 公开 | 静态网页（A 复用/适配现有 web/ 前端） |
| `/api/relay/config` | GET | 公开 | 模式检测：`{"mode":"cloudflare"}` 等描述字段；**不含任何秘密** |
| `/api/relay/login` | POST | `VIEWER_SECRET`（body `{password}`） | 建立会话 Cookie；失败限流 5 次/60s |
| `/api/relay/logout` | POST | 会话 | 撤销 Cookie、媒体和输入，Mac 确认后 200；无法确认返回 503，仍已撤销 Cookie |
| `/api/relay/host-status` | GET | 会话 | 返回 hello/status 快照白名单字段 + `hostOnline` |
| `/api/relay/offer` | POST | 会话 | 中继 offer：body 为现有 `/api/offer` 请求体（`session.js` 构造的对象），转成 request 帧 `/api/offer`；请求体上限 256 KiB |
| `/api/relay/sessions/<id>/<action>` | POST | 会话 | action 仅 `audio` / `stream` / `display`（与现有 `handleSessionPost` 一致） |
| `/api/relay/sessions/<id>` | DELETE | 会话 | 关闭会话（对应现有 DELETE 路由） |

- Worker 下发原生 path 对应：`POST /api/offer`、`POST /api/sessions/<id>/<action>`、`DELETE /api/sessions/<id>`。**action 名以上述为准（已按现有 API 核对：`HostControllerRoutes.handleSessionPost` 支持 audio/stream/display）。**
- 浏览器按创建时的模式与 origin 保存退役目标，cloud 的 stop/reconnect/pagehide/迟到 answer 均 DELETE `/api/relay/sessions/<id>`，pagehide 保留 keepalive；普通退役识别非 2xx。DO 仅对已经绑定到当前 viewer 的 DELETE 将 native 404 当作幂等成功（204）并释放槽位；未知/别人的 ID 仍 403，native 401/403 不释放绑定。
- **严格会话归属**：Worker 在 request 帧携带 `viewerId`（该 viewer 会话的 opaque id）；Mac 端以 viewerId 绑定会话所有权，A 会话不能修改/关闭 B 会话的媒体会话（见 §7）。
- **明确不代理**：`/api/status` 全量、`/api/peers`、`/api/wake`、`/api/clipboard`、`/api/control-state`、display/display-mode/display-delete、update、任意其它 URL。host-status 一律取 hello/status 快照，不做 `/api/status` 转发。额外元数据为 `hostOnline` 和当前登录会话的 `viewerId`。loopback 管理接口（localKey 面）绝不暴露。
- Worker 不得把浏览器请求当作来自 Mac 本机（`X-Forwarded-For` 等不可信）。

## 6. hello/status 快照字段白名单

```
name, platform, deviceId?, displays[], codecs[], viewing,
screenRecording, accessibility, sessionLocked?, lastSessionError?(截断200字符)
```

`displays[]` 内只允许 `id/name` 字符串、`width/height/pixelWidth/pixelHeight/refreshRate` 有限数值及 `primary/isVirtual/hdr/canRestore/cursorBaked` 布尔值；codecs 只允许短字母数字字符串。所有未知嵌套字段均丢弃。

`hostOnline` 由 Worker 依据收到 hello 后的 WSS ready 状态添加。明确不含：`url`、`direct`（含 token）、`lan`、`wakeablePeers`、`localSettings`、`update`、`connections`、`sameDevice`、任何凭据。

## 7. 媒体路径与候选（IPv6 优先，IPv4 P2P 降级）

- **IPv6 host 候选**：`DirectNetwork.publicIPv6Addresses()` 只发布可用的 2000::/3 GUA，排除虚拟网卡、特殊用途地址、逐地址 deprecated/tentative/optimistic/duplicate/detached 状态；在去重和最多 4 条限额之前过滤。读取逐地址状态失败也不发布该地址。不把 LAN IPv4 当成公网候选。
- **真实 IPv4 gather**：仅 Cloudflare 会话在自己的同一媒体 UDP socket 上向 `stun.cloudflare.com:3478`、`stun.l.google.com:19302` 发送无凭据标准 Binding 请求。系统 DNS 的 IPv4 查询最多 1200ms，可取消；随后 gather 最多 1800ms，每个服务最多 3 次请求（0/500/1500ms 重传）。只接受来自对应服务端 IP/端口、匹配安全随机 transaction ID 的规范成功响应，检查 wire 长度、XOR-MAPPED-ADDRESS、可选 FINGERPRINT、重复属性与公网 IPv4 分类。正常 ICE HMAC 鉴权路径不因此放宽。握手尚未得到有效 ICE peer 时，10 秒后仅对成功服务额外刷新一轮映射；刷新应答不修改已发布 SDP，也不标为 ICE 成功。STUN 是映射/检查，不承载媒体，也不接收 host/viewer 秘密。
- 请求格式、重传间隔与候选优先级分别参照 [RFC 8489 §6.2.1](https://www.rfc-editor.org/rfc/rfc8489.html#section-6.2.1) 和 [RFC 8445 §5.1.2](https://www.rfc-editor.org/rfc/rfc8445.html#section-5.1.2)。这里用应用截止时间提前结束 gather，不照搬完整约 39.5 秒事务等待。
- **SDP**：从真实 XOR 映射产生 `typ srflx` 与实际映射端口；`raddr/rport` 是该路由的本机基址与同一媒体 socket 端口。两个 STUN 服务返回不同映射时最多发布两条，重复映射合并。无 GUA 但有真实公网 IPv4 映射仍可协商；两者都没有则 offer 503，区分 DNS 失败与无公网映射，不猜 IP/端口。
- **IPv6 优先的执行语义**：GUA host priority（type 126）高于 IPv4 srflx（type 100）。除此之外，仅双方已提供可解析 IPv6 候选且媒体 socket 双栈时，native ICE 给 IPv6 checks 最多 1200ms 的 head start：暂缓 IPv4 出站 checks 和入站成功响应/nomination，到期自动放行 IPv4；仅 IPv4 offer 不等此窗口。窗口从 native offer 完成并开始 ICE checks 计时，不因 IPv6 无响应而无限延长。浏览器仍负责 controlling nomination；隐匿于 mDNS、未以字面量提供的 IPv6 不作为已知 IPv6 检查路径。已建立连接沿用原有经过验证的迁移/DTLS 指纹校验，不为了降级跳过认证。
- **边界与清理**：媒体仍为 UDP WebRTC P2P，无 TURN/SFU/媒体 WSS。STUN gather 不等于候选检查成功；IPv4 srflx 不能保证对称/端点相关 NAT 或 UDP 封锁可穿透。ICE 检查及 DTLS 仍受 15 秒握手 watchdog 约束。DNS、gather、I/O socket 在取消/撤销/关闭时取消或 join；迟到映射不生成候选，迟到协商仍受 viewer lease、registry、revision/host epoch 栅栏约束。租约/revoke/ACK 的 v2 协议不变。
- **浏览器**：保留 STUN-only（默认同上，可配置，拒绝 `turn/turns`）、有界 ICE 收集与原 API/鉴权，不需要更换入口或重新登录来选择地址族。诊断按实际 remoteDescription 计候选，独立于 getStats 中缺失的 remote-candidate 记录；只输出数量/阶段，区分 SDP 未设置、候选检查/UDP 不可达与 DTLS 失败，不输出地址、SDP 或凭据。Worker 与 web assets 应从同一审核源码发布；本机新增文案不因 App 更新就自动上线。
- 会话归属实现：Mac 端以显式的 `HostRequest.cloudViewer` 携带身份，offer 时以 `ownerClientIP = "cf:<viewerId>"` 标记（不可与任何真实网络地址碰撞），后续 session 操作经现有 `sessionAccess` 归属校验；非本 viewerId 的请求一律 403。Worker 来的请求**不**标记 local/direct-token，身份只来自已认证 viewerId。Cloud offer 不启用基于浏览器 clientId 的跨客户端抢占；LAN 的旧抢占逻辑也不会关闭 Cloud 会话。

## 8. Mac 端生命周期与 CLI（v1 范围）

- 设置 `cloudflareRelay.enabled`（默认 **false**）+ `workerURL`，持久化于 settings.json；host secret 独立 0600 文件。配置随应用启动持久生效、自动重连；只有 TailRemote 一个应用实例。
- CLI：`tailremote cloudflare on --worker <url>`（secret 从 **stdin** 读取，TTY 下关闭回显；不打印、不进 URL/日志）、`tailremote cloudflare off`、`tailremote cloudflare status`。状态输出仅 worker URL 与连接状态/错误（不含凭据）。运行中经 `POST /api/cloudflare`（**仅 local**）热更新；错误配置返回非 2xx，不会吞掉失败后返回 200。`off` 删除独立 host key；`status` 在应用未运行时仍显示已保存配置及 idle 状态。
- 默认关闭、离线默认不启动；enabled 但 secret 缺失/worker URL 非法时不启动并记录错误，不隐式开启 LAN 监听、不要求 Tailscale 登录。Cloudflare 已启用且没有显式 LAN 设置时，启动抑制旧的“未安装 Tailscale 就自动开 LAN”默认；已有显式 LAN 设置保持原值。v1 不做完整设置 GUI；如需提示用现有翻译机制（AppLanguage），不做无关重构。
- Mac 主窗口的 **Cloudflare** 页签显示实时出站连接状态，以及公开网页地址的打开/复制操作；不展示或读取 host/viewer 密钥，不提供隐式启用 LAN/Tailscale 的操作。顶部“就绪”会计入已收到 `ready` 的 Cloudflare 连接；连接中和重连中分别显示，信令在线不等于媒体直连已可达。该页签用浏览器接入说明替代 Tailscale 设备列表错误；原有 Tailscale/LAN 页签保留。尚无保存的页签选择且 Cloudflare 已启用时，默认打开 Cloudflare 页签。

## 9. 失败语义（允许 IPv4 直连回退，无中继回退）

| 失败 | 表现 |
|---|---|
| WSS 断开 | Mac 退避重连；Worker 终止 viewer 会话（浏览器收 401 走现有 auth overlay）；在途请求取消 |
| offer 超时 | 504 + 明确错误 |
| ICE failed | 明确失败页（IPv6/IPv4 候选检查、UDP 或 DTLS 分类，无中继回退） |
| host 离线 | host-status `hostOnline:false` 等待页 |
| 无公网 IPv6 | 自动收集真实 IPv4 srflx；两路无候选才 offer 503（§7） |
| 凭据错误 | 升级被拒（401）/登录 401，限流如 §2/§5 |

## 10. 安全约束（实现强制）

- HOST_SECRET/VIEWER_SECRET/session 凭据不进 URL、不进日志（NSLog/Worker console）、不打印任何部分。
- 升级鉴权用 Bearer 头常量时间/摘要比较（Worker 端比较 SHA-256 摘要）；Mac 端不校验 viewer 凭据（信任已鉴权 WSS 通道 + viewerId 归属）。
- Mac 端请求适配层独立执行白名单与归属校验（不依赖 Worker 单侧）；绝不把 Worker 请求当 local/loopback，不用改 clientIP 字符串绕过身份逻辑——cloud 身份显式建模（§7）。
- 仅标准 TLS 与既有系统库；帧上限 256 KiB；在途上限 8；短超时。
- 文本注入在每个字符开始检查 stop/lease，已经发出的 keydown 必须完成配对 keyup。SecureEventInput 转发逐字符等待 helper 实际 dispatch 的 ACK 后再检查授权；IPC 连接建立后，每字符发送（包括分段写）与 ACK 共享 250ms 单调时钟预算，缺 ACK 不重放、不退回可能重复的普通输入。旧 helper 不支持 ACK 时该文本转发失败关闭，需要使用配套 helper；此边界不是绝对的系统事件完成时延承诺。held 释放不受新事件拒绝条件阻挡。
- 不得在文档/代码/日志输出任何 Cloudflare API token、GitHub 密钥、密码。
- Linux 显式 Direct 启动日志不显示 token 或含 token 的分享 URL；单独显式取 token 的用户命令不因此改变。

## 11. 本地验证与部署准备

工具链：Node.js 22.24.0、Bun 1.3.5；Worker 开发依赖按 `workers/bun.lock` 固定。无需 Cloudflare 登录即可运行以下检查：

```sh
cd workers
bun install --frozen-lockfile
bun run test
bun run dry-run --outdir /tmp/tailremote-worker-bundle
```

`wrangler.toml` 使用 SQLite Durable Object 迁移、`ASSETS` 绑定、`run_worker_first = true`，并关闭版本预览 URL（`preview_urls = false`），避免旧版本仍可通过独立 URL 访问。首页与 `/display/<id>` 深链显示同一网页；不存在的资源和其它未知路径保持 404，所有 `/api/*` 先经过 Worker，不能被 SPA fallback 吞掉。中文登录与失败提示包含在静态 i18n 资源内，Cloud 模式从同源加载语言包。

Mac 与浏览器的集成测试：

```sh
# 从仓库根目录运行；选一个新的临时配置目录。
TAILREMOTE_SETTINGS_PATH=/tmp/tailremote-test-config/settings.json \
  swift test --package-path macos --filter HostHTTPServerTests
swift build --package-path macos -c release --product TailRemote -Xswiftc -DTAILREMOTE_RELEASE_APP
node --test tests/*.test.mjs
python3 scripts/minify-web.py --check
python3 tests/web_smoke.py
```

Chrome/Chromium 必须可用，非标准安装位置可通过 `CHROME` 指定。`CloudflareWorkerdTests` 自动启动并停止真实 workerd，使用真正的 `CloudflareRelayClient`、HTTP Cookie 和 Chromium 页面的 `api.js/cloud.js` 走通登录、host-status、offer、audio/stream/display/delete、超时与断线；仅 host request handler 隔离屏幕和音频权限。Mac 归属测试使用真实媒体 session registry，并注入显示解析与媒体协商，避免读取屏幕、请求隐私权限或跳过关键断言。`RelayStateProbe` 仅在测试构造时附加，观察真实 DO 重建/报警；Wrangler 的生产入口不包含它。

单独查看隔离的登录页可在仓库根目录运行 `node workers/test/serve.mjs`，它仅监听 loopback 并使用公开的测试凭据，**不能作为生产配置**。该进程不连接 Cloudflare 账号。

生产操作使用 [部署与使用指南](CLOUDFLARE-DEPLOYMENT.md)：管理员通过密码库/安全随机源保存两个不同的高熵秘密，经 Wrangler 私有文件或 stdin 设置 `HOST_SECRET`/`VIEWER_SECRET`。`STUN_URLS` 是浏览器侧可选列表（逗号分隔、拒绝 TURN），不会改变 native 固定的两个 gather 目的地。Mac 运行：

```sh
tailremote cloudflare on --worker https://<your-worker>.workers.dev
# 在隐藏输入提示中输入 HOST_SECRET，或从安全 stdin 提供。
tailremote cloudflare status
tailremote cloudflare off
```

浏览器访问 Worker 首页，在密码框输入 VIEWER_SECRET。CLI 不会隐式开启 LAN 或要求 Tailscale；原 LAN/Tailscale 路径继续使用原来的入口与鉴权。

本地通过只证明实现及信令链路。公网媒体验收仍需独立异网客户端，以实际选中的 IPv6 或 IPv4 non-relay candidate pair 及收包/解码确认画面、声音、键鼠及恢复；本机 GUA、STUN 映射和本机 UDP 成功不证明异网可达。两路候选检查/DTLS 失败均明确失败，不进行媒体中继回退。

## 12. v1 明确不做

动态注册/多租户/通用 VPN 化；短码 viewerPass 与浏览器配对；IPv4 srflx 伪造；TURN/媒体中继/SFU；完整设置 GUI。源码提交、Worker 部署和二进制发行是不同操作，分别按各自批准和验收边界执行。

IPv4 降级的新增实现、真实 UDP/解码与生命周期验证及未覆盖边界见 [CLOUDFLARE-IPV4-VALIDATION.md](CLOUDFLARE-IPV4-VALIDATION.md)。
