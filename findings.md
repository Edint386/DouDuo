# Findings & Decisions

## Requirements
- 使用 planning-with-files 记录当前项目已经做过的改动。
- 记录要能区分历史提交、当前未提交 WIP、已验证内容和未验证内容。
- 10:06 那轮只建立持久化记录，不提交代码、不推送远端。
- 之后用户要求（Kiro 会话）：徽章对齐修好；两行评论第二行顶格；星守护照官方只用一层底；团名最多 3 个汉字；改完记录到这三份文件并提交（不推送）。

## Research Findings

### Phase 19 底部跟随根因与最终规则
- Phase 18 仍是妥协方案：`bottomTolerance = 16` 会把离底 16pt 内的位置当成底部；`contentGrew` 分支本质仍是猜测；几何 transform 直接改 `@State` 会在滚动中触发 SwiftUI 重算。
- 更大的系统级来源是无角色 `.defaultScrollAnchor(.bottom)`：按 iOS 18 SDK，`defaultScrollAnchor` 可分 `initialOffset / sizeChanges / alignment`；不写角色会让内容尺寸变化也保持底部锚点，新评论或 ticker 一插入就可能绕过 `userWantsBottom` 自动滚底。
- iPhoneOS 27.2 SDK 确认 `ScrollPhase` 有 `.idle/.tracking/.interacting/.decelerating/.animating`；因此不需要靠 offset 方向猜测所有滚动来源，程序动画 `.animating` 不应退出跟随，用户拖动/惯性 `.interacting/.decelerating` 才应退出。
- 最终规则：系统只负责首次进房和短内容贴底（`initialOffset` + `alignment`），不负责 `sizeChanges`；状态机只在真实 `0pt` 底边恢复跟随，用户拖动/惯性且 offset 向历史方向减少才退出；静止帧、内容增高、程序滚动都不反改意图。
- 触摸向下拖（看历史）作为提前方向信号，只补充 phase 回调的竞态；是否退出仍以真实 offset 减少为准。
- 该结论已通过 `scripts/test_live_chat_follow_bottom.py` 的编译级用户场景验证；真机 UI 行为仍需装机后确认。
- 2026-12-13 03:19 构建的 `DouDuo-follow2-031910.app` 已重签为 `DQKHADG4N7.*`、深校验通过并覆盖安装到 iPhone Duo，启动成功；`DDFOLLOW` 只在状态翻转时记录。真机滚动行为尚未经用户确认。
- 随后用户真机反馈“都没什么问题了”，Phase 19 视为通过；保留 `DDFOLLOW` 低频日志用于未来回归排查。

### Phase 8 真实日志结论
- 2026-12-12 16:55–17:12，房间 `511024985199`，游客模式开启。
- `DDLIVEIM active room=511024985199 guest=1` 已出现，说明原始弹幕通道生效，不是 DOM 兜底。
- 该时段持续收到评论、进场、点赞、关注、房间统计等事件；最后一个汇总约 `17:12:34`，累计 `WebcastChatMessage=90`、`WebcastMemberMessage=1894`、`WebcastLikeMessage=190`。
- 同一时间段所有汇总均为 `giftFrames=0 giftEvents=0`，没有 `DDGIFT decode incomplete`。因此不是礼物解码失败、UI 过滤失败或游客模式拦截，而是平台在该房间该时段没有下发任何礼物消息。
- 17:14 切到房间 `521121900953`，原始弹幕通道同样正常；17:17 汇总仍为 `giftFrames=0 giftEvents=0`，但出现 `WebcastGiftSortMessage=2`。这表明礼物相关辅助消息有下发，只是没有实际送礼事件 `WebcastGiftMessage`。

### Phase 9 游客/非游客对照结论
- 受控对照：同一 iPhone，先以启动参数临时关闭游客模式进入礼物活跃房间 `376188949397`，只观看不做互动。
- 非游客结果：`17:20:07` 立即收到多枚礼物（点亮粉丝团、粉丝团灯牌、赢麻了、入团卡）；`17:21:04` 汇总 `WebcastGiftMessage=60 giftFrames=60 giftEvents=60`。说明礼物协议、解码和 UI 显示链路都正常。
- 游客结果：游客态房间 `382937137264` 原始弹幕通道正常，`17:22:18` 汇总 `giftFrames=0 giftEvents=0`，但仍有 `WebcastGiftSortMessage=1`。其他游客态房间也一致为 0。
- 已验证事实：游客态 `DDKEYS tag=livechat ... keys=000 sess=0`；原始弹幕连接正常；能收到聊天/进场/点赞/GiftSort；不能收到 `WebcastGiftMessage`。
- 根因：抖音在无登录/无账号态的直播弹幕连接中不下发实际礼物事件。之前历史提交说明里“游客模式礼物消息照常收到”与当前实测不一致，不能再用那条历史记录作为当前结论依据。
- 平台内部依据未验证：抖音服务端为什么对游客态过滤 `WebcastGiftMessage`（风控、隐私、登录订阅策略或实验开关）无法从客户端日志确定。

### Phase 10 开源替代通道调研
- 上游 DouDuo 和本地实现只有 `webcast/im/push` / `webcast/im/fetch` 原始弹幕通道；礼物事件类型是 `WebcastGiftMessage`。
- 开源调研对象：`Johnserf-Seed/f2`、`margbug01/MyDouyin`、`saermart/DouyinLiveWebFetcher`、`cv-cat/catbus`、`zhinjs/zhin`、`wzgrx/PureLive`。
- `f2` 文档支持游客 `ttwid` 走 `im/fetch`，并声明回调包含 `WebcastGiftMessage`、`WebcastLightGiftMessage`；但它只是解码服务端下发的事件，不提供第二条实时事件来源。
- `MyDouyin` 的 `live_gifts.go` 是礼物栏目录和送礼接口，不是获取别人的送礼事件；它的 `live_ws.go` / `live_poll.go` 仍是 `im/push/v2` 或 `im/fetch`。
- `DouyinLiveWebFetcher` 也是自签 `im/push/v2`，没有礼物替代端点。
- `PureLive` issue #192 的维护者记录：抖音游客连接收到 `GiftSort` 但未收到 `GiftMessage`，并明确等待登录态对照。该公开记录与 DouDuo 本轮实测一致。
- `WebcastLightGiftMessage` 是另一个事件类型，DouDuo 当前未解析；但本轮游客日志没有出现该 method，不能证明它能替代 `WebcastGiftMessage`。
- 贡献榜接口 `GET live.douyin.com/webcast/ranklist/audience/` 在开源项目中用于打赏/贡献排行，不是实时事件流。本轮对房间 `7718295982093749030` 分别用无 Cookie 和匿名 `ttwid` 请求，均返回 HTTP 200 且 body 为空；接口在游客/无登录态是否可用未验证。

### Phase 6 现状
- 游客模式只改变 `WKWebsiteDataStore`、禁发言、禁点赞和隐藏送礼入口；`DYLiveIM.event` 仍会解析 `WebcastGiftMessage`，没有按游客模式过滤礼物消息。
- `f6c1135` 提交说明记录过真实直播间验证：「弹幕、进场、点赞、礼物消息照常收到」。因此「从未见过送出礼物」不能归因于游客模式；更可能是观看房间/时段没人送礼，或当时只走了 DOM 文字兜底（兜底只把页面文字当 `.chat`，不会识别礼物）。
- 当前 `.chat` 有 `lineLimit(2)`；`.social/.member/.like` 有 `lineLimit(1)`；`WebcastMemberMessage` 解码时没有把用户徽章放进事件。
- 聊天行背景统一是 `Capsule`，不会按单行/多行切换形状。

### Phase 6 修改与验证
- `.chat` 去掉 `lineLimit(2)`；`.social` 和进场/点赞等系统行去掉 `lineLimit(1)`，文本按气泡宽度完整换行，不加尾部省略号。
- `WebcastMemberMessage` 现在保留用户徽章；`.member` 渲染为「徽章 + 昵称 + 来了」。14pt 行的徽章中线按 15pt 校准值等比例缩放。
- 聊天行背景换成 `DYLiveBubbleShape`：单行时接近胶囊（`height/2`，最低 10pt），多行时变成 10–16pt 圆角矩形。
- 游客模式与礼物排查结论：游客模式只禁自己发言/点赞并隐藏送礼入口；接收 `WebcastGiftMessage` 的解析链路不受游客模式影响。历史提交 `f6c1135` 记录过真实直播间礼物消息照常收到。若某次完全看不到礼物，需要区分：房间当时确实没人送礼，还是 `imActive` 未生效、只走了 DOM 文字兜底；本轮没有真实房间复测。

### 仓库结构
- 外层目录 `/Users/edint/Library/CloudStorage/OneDrive-个人/Coding/DouDuo` 不是 Git 仓库。
- `DouDuo/` 是公开副本，当前在 `main`，HEAD `b090554`，工作区干净，远端为 `81199000/DouDuo`。
- `DouDuo-custom/` 是自定义副本，当前在 `custom`，远端 `origin` 为 `Edint386/DouDuo`，`upstream` 为 `81199000/DouDuo`。10:06 时 HEAD 为 `9b9b81c`；现在本地多了 `72069d5` 和规划文件提交，`origin/custom` 仍是 `9b9b81c`。
- 10:06 时 `custom` 相对 `upstream/main`：领先 27 个提交，落后 60 个提交。

### 已提交改动
按合并基点 `360d0ed` 到 HEAD `9b9b81c` 统计：10 个文件，约 `+777/-70`。

| 功能 | 关键提交 | 主要内容 |
|------|----------|----------|
| 直播间游客模式 | `f6c1135` | 新增 `douyin_live_guest_v1` 设置；弹幕 WebView 使用 `.nonPersistent()`；隐藏输入框、关注和礼物；点赞只在本地冒爱心，不发请求 |
| 游客模式测试 | `f6c1135` | 新增 `testLiveGuestModeHidesAccountActions` 和 `testLiveNonGuestKeepsComposer` |
| 主页直播入口 | `cbab29d`、`3cd0ef8`、`4d18c8e` | 用户资料增加 `liveRoomID`；头像显示「直播中」；点击后交给直播频道打开；补 `web_rid`、主播昵称/头像/`sec_uid`/UID/竖屏标记 |
| 内屏与方向 | `009697b`、`e70a17a`、`cbab29d` | 内屏按宽屏处理；折叠形态变化时 `foldChanged(to:)` 交还系统方向锁；按有 `keyWindow` 的 scene 发送旋转请求 |
| 弹幕稳定性 | `66327ad`、`a9db267` | 修复宿主视图 `@ObservedObject` 导致的高频重挂；修复游客模式 `onChange` 误带 `initial` 导致评论不加载 |
| 弹幕徽章 | `78f3d64`、`c95963b`、`9e82022`、`f31e0eb`、`eb1dfa4`、`a917b77`、`34ba27f`、`9154762`、`e07967e` | 徽章高度对齐文字；宽度交给图片自身比例；修复透明黄色长条；粉丝团灯牌叠团名；星守护显示团名；加载失败不留空白 |
| 弹幕排版 | `18855b7`、`37a2db6`、`9b9b81c` | 弹幕换行顶左；星守护胶囊包裹；恢复徽章尺寸；对齐徽章与昵称基线 |
| 弹幕历史 | `71a2664` | 弹幕区域可上翻历史；隔离上下翻页手势，避免翻历史时触发切台 |
| 房间切换 | `43a4474` | 从用户主页进直播间时，弹幕页不再停在上一个房间 |
| 日志归档 | `344cfaa` | `ddlog.txt` 超过上限滚动截断时，把前半段写入 `Documents/live-log-archive/ddlog-history.txt` |
| 上游合并 | `ba46470` | 合入上游 v2.2.0：直播横屏、自动续火花、双指手势、音多 |

### `72069d5` 弹幕徽章嵌入文字、顶格换行、星守护（原 3 个未提交文件）
上面 10:06 记录的 WIP 是中间状态。之后 Kiro 会话继续改完、装机实测，最终提交为 `72069d5`，
`3 files changed, 174 insertions(+), 67 deletions(-)`：

- `DouDuo/DouyinLiveChat.swift`
  - 新增 `DYLiveBadgeImages`：拉徽章图 → 画成一张（高 `displayHeight` 17pt）→ 裁透明边 → 高度超过 15pt 就缩到 15pt → 按三种右侧留白各存一份（`none` 给礼物评论、`gap` 3pt 给徽章之间、`beforeName` 4pt 给最后一个徽章和昵称之间）。没备好的徽章先不显示，备好后 `version` 通知重画。
  - 普通评论：`badgeText(m) + name(m) + 正文` 拼成同一个 `Text`，`lineLimit(2)`，第二行从最左边开始。原来的 `HStack(alignment: .top)` 和 `padding(.top, 2)` 删掉。
  - 礼物评论：仍是 `HStack`（默认居中），但徽章改用 `DYLiveBadgeImages` 画好的图。原来的 `badge(_:)` 视图（`CachedAsyncImage` + 胶囊底）删掉。
  - 星守护（`starGuard(art:name:height:)`）：只用徽章图 `star_guard_advanced_badge_N`（90x48）自带的金色胶囊。左边蓝心和箭头保留原样（`1.31h`），右端圆头保留 `h/2`，只拉长中间空白段，团名写在上面：字号 `0.55h` medium，白色，右边留 `0.41h`。比例按官方截图量：团名从胶囊左端 1.5 倍胶囊高处开始、字高约 0.6 倍、右边留 0.47 倍。
  - 消息列表的三个全局 `.animation` 已在更早的 WIP 里删掉（为了消除抽搐），这次一并提交。
- `DouDuo/DouyinEmojiStore.swift`
  - `trimmed()` 改为先画进固定 RGBA8 画布再读 alpha。原写法直接读原图字节，只判断 alpha 在前还是在后、不管字节序，遇到 BGRA 会把蓝色当透明度；`bitmapInfo.contains` 的判断也不可靠。
  - 表情按 16x15pt 的盒子缩放（`scaled(_:toFit:)`），`scaled(_:toSide:)` 保留给 `DYLiveDanmakuView` 用。
  - 新增 `DYInlineImage`：图片以 1pt 字号嵌入 15pt 正文，`baselineOffset(textCenter - h/2)`，`textCenter = 5.55pt`，`maxHeight = 15pt`。徽章和表情都走它。
  - 删掉表情 DEBUG 探针；`baselineOffset(1)` 和写反方向的注释删掉。
- `DouDuo/DYLiveIM.swift`
  - `DYLiveBadge.backgroundURL` 删掉：星守护不再叠粉丝团底条（imageType 7）。底条图片照旧跳过、不当徽章显示。
  - 删掉徽章 URL 的 DEBUG 探针；`displayHeight` 仍是 17（更早的 WIP 从 20 改来），注释改为说明裁边后实际图案约 14pt。

### 对齐问题的测量结论
- 比例尺：截图是 3x，15pt 汉字字距 44–46px。
- 改动前（`9b9b81c` 之后、`align2` 装机版）：徽章在纯文字评论里比文字中线低约 1.3pt；用户确认原因是之前一次「整体居中」的改动下移过头（改前偏上约 1pt，`padding(.top, 2)` 挪了 2pt）。带图片表情的行看起来齐，是因为表情 `baselineOffset(+1)` 把行撑高、文字跟着往下沉了约 1pt。
- `baselineOffset` 正值是往上抬（离屏渲染确认），旧注释「正值向下」写反了。
- 内联图片超过约 15pt 高、或图片那段用 15pt 字号，都会把行撑高；用 1pt 字号 + 15pt 限高后不撑高（离屏渲染确认）。
- 系统 emoji（如 🌈）不改变行高和基线。
- `textCenter` 在 Mac 离屏量出 4.95pt，装到 iPhone 后图片整体低 0.4–0.8pt，改为 5.55pt。
- 星守护：底条 `fansclub_level_v6_N`（150x48）左端自带一颗普通粉丝团的心；星守护徽章的金色底是半透明的，所以旧拼法会透出一颗虚影心。官方 App 只用徽章自带胶囊。

### 验证边界
- 游客模式的提交说明记录：模拟器和真实直播间 `656097249299` 手动验证过；弹幕、进场、点赞、礼物消息正常；`DDKEYS` 显示 `sess=0 sdkN=0 keys=000`。
- 游客模式新增了 2 条 UI 测试，但没有记录显示这两条测试已在当前环境通过。
- `72069d5`：真机 Debug 构建通过，覆盖安装到 iPhone Duo（`00008160-000244492E280036`，不卸载不清数据）。
- `72069d5` 对齐：用户 09:48 的真机截图逐行量，等级牌、粉丝牌比汉字中线高 0.5px（0.17pt），昵称里的 🎀 偏差 0；两行评论第二行顶格。
- `72069d5` 星守护：最终版已装机，但还没有用户的真机截图确认；只有 Mac 离屏用真实徽章图和官方截图并排对照。
- 还没在真机上看过：带抖音图片表情的普通评论（按推算约低 0.2pt）、星守护的礼物评论。
- `DYLiveIM` 解码自检：`scripts/test_live_im.py` 在 HEAD 和改动后都编译失败，原因不是这次改动——`DYLiveIM.swift` 从 `4d18c8e` / `34ba27f` 起调用 `DYLiveModel.log`，而它定义在 `DouyinLiveRoom.swift`。临时加一个空的 `DYLiveModel.log` 桩单独编译，HEAD 和改动后都输出 `DYLiveIMTests passed`。脚本本身没有修。
- UI 测试没有跑。

## Technical Decisions
| Decision | Rationale |
|----------|-----------|
| 规划文件放在 `DouDuo-custom/` 根目录 | 实际改动和嵌套 Git 仓库都在这里 |
| 历史提交按功能归类 | 27 个提交里很多是同一功能的连续修复，按功能更容易恢复上下文 |
| WIP 单独记录 | 3 个文件当时未提交，不能和 `custom` 历史提交混在一起 |
| 不自动提交 | 用户只要求记录；提交和推送需要明确授权（10:06 时） |
| 徽章和表情共用 `DYInlineImage` 一条对齐规则 | 以后调对齐只改 `textCenter` 一个数，两类图片一起动 |
| 礼物评论共用 `DYLiveBadgeImages` | 星守护样式只有一份实现，改一处两种评论都生效 |

## Issues Encountered
| Issue | Resolution |
|-------|------------|
| 外层目录不是 Git 仓库 | 进入 `DouDuo-custom/` 执行 Git 命令 |
| `custom` 落后上游 60 个提交 | 记录现状，不在本轮自动合并或 rebase |
| 10:06 时 WIP 没有验证 | 之后已构建、装机、用真机截图测量，结果见上面「验证边界」 |
| 在 Kiro 沙箱里 xcodebuild 失败（`sandbox_apply: Operation not permitted`、宏插件 malformed response） | 复用 `~/dd-build/src/build/dd-device-align2`，加 `-disableAutomaticPackageResolution -IDEPackageSupportDisableManifestSandbox=YES "OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox"`；只作用于那一次命令，没改 Xcode 设置 |
| `devicectl` 拒装重签目录（error 3002） | 目录名必须以 `.app` 结尾，先拷到 `~/dd-build/DouDuo-<name>-<时间>.app` 再装 |
| `scripts/test_live_im.py` 单文件编译缺 `DYLiveModel` | 见「验证边界」；脚本未修 |

## 构建与装机（沿用线程 01a25150 的签名参数）
1. `rsync -a --delete --exclude build --exclude '*.xcuserdatad' --exclude '.git' DouDuo-custom/ ~/dd-build/src/`
2. 在 `~/dd-build/src` 跑 `xcodebuild -project DouDuo.xcodeproj -scheme DouDuo -configuration Debug -destination 'id=00008160-000244492E280036' -derivedDataPath build/dd-device-align2 DEVELOPMENT_TEAM=DQKHADG4N7 CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates build`（在 Kiro 沙箱里另加上表的三个参数）。
3. 拷出 `Debug-iphoneos/DouDuo.app`，嵌入 provisioning profile `e9b80f98-…`，用 `Apple Development: ezplayingd@126.com (GLQ27AX4S4)` 和 `get-task-allow` 授权重签 frameworks 与主程序，拷到 `.app` 路径后 `xcrun devicectl device install app`。
4. 可回退的旧包：`~/dd-build/DouDuo-align2.app`（`9b9b81c` + 旧 WIP）；最终版 `~/dd-build/DouDuo-inline4-*.app`。

## Resources
- `/Users/edint/Library/CloudStorage/OneDrive-个人/Coding/DouDuo/DouDuo-custom`
- `DouDuo/DouyinLiveChat.swift`
- `DouDuo/DYLiveIM.swift`
- `DouDuo/DouyinEmojiStore.swift`
- `DouDuo/DouyinLiveRoom.swift`
- `DouDuo/DouyinExtras.swift`
- `DouDuo/DYLiveLandscape.swift`
- `DouDuo/DYNativeAPI.swift`
- `DouDuoUITests/DouDuoUITests.swift`
- `scripts/test_live_im.py`

## Visual/Browser Findings
- 查看了根目录两张 `文字对齐检查-辅助线*.png` 的文件信息，但没有在本轮做新的视觉比对（它们属于另一张截图，和下面无关）。
- 10:06 时 WIP 的对齐参数来自现有代码和提交说明；`72069d5` 的参数来自下面的截图实测。
- 测量用到的截图：`~/Downloads/IMG_8795.jpg`、`IMG_8796.jpg`、`IMG_8797.jpg`（`align2` 装机版），以及用户在 Kiro 会话里贴的 09:11、09:41、09:48、09:49 真机截图和一张官方 App 星守护截图。
