# Findings & Decisions

## Requirements
- 使用 planning-with-files 记录当前项目已经做过的改动。
- 记录要能区分历史提交、当前未提交 WIP、已验证内容和未验证内容。
- 10:06 那轮只建立持久化记录，不提交代码、不推送远端。
- 之后用户要求（Kiro 会话）：徽章对齐修好；两行评论第二行顶格；星守护照官方只用一层底；团名最多 3 个汉字；改完记录到这三份文件并提交（不推送）。

## Research Findings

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
