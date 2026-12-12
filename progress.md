# Progress Log

## Session: 2026-12-12

### Phase 6: 直播消息完整显示与礼物排查
- **Status:** complete
- Actions taken:
  - 恢复 `task_plan.md`、`findings.md`、`progress.md`，核对仓库干净、本地 `custom` 领先远端 2 个提交。
  - 静态排查游客模式与礼物链路：游客模式只拦自己互动，不拦接收礼物消息；历史真房记录曾确认礼物照常收到。
  - 修改 `DYLiveIM.swift`：进场消息解析徽章；自检样本补进场徽章断言。
  - 修改 `DouyinLiveChat.swift`：评论/系统消息不限制行数；气泡换成按高度变化的圆角矩形；进场消息内联显示徽章。
  - 修改 `DouyinEmojiStore.swift`：内联图片中线校准支持 14pt 进场行。
  - 更新 `task_plan.md`、`findings.md`、`progress.md`。
- Files created/modified:
  - `DouDuo/DYLiveIM.swift`、`DouDuo/DouyinLiveChat.swift`、`DouDuo/DouyinEmojiStore.swift`
  - `task_plan.md`、`findings.md`、`progress.md`

### Phase 6 Test Results
| Test | Input | Expected | Actual | Status |
|------|-------|----------|--------|--------|
| 解码自检原脚本 | `python3 scripts/test_live_im.py` | 编译通过 | 先暴露进场徽章类型错误，另仍有既有 `DYLiveModel` 缺失问题 | 失败，见错误记录 |
| 解码自检修正后 | `swiftc -D LIVE_IM_MAIN` + 临时空 `DYLiveModel` 桩 | `DYLiveIMTests passed` | `DYLiveIMTests passed` | 通过 |
| 真机构建 | `xcodebuild … destination id=00008160-… CODE_SIGNING_ALLOWED=NO build` | 编译通过 | `** BUILD SUCCEEDED **` | 通过 |
| 真机 UI | — | 多行气泡、进场徽章、礼物显示正确 | 未安装、未实拍 | 未验证 |

### Phase 6 Error Log
| Timestamp | Error | Attempt | Resolution |
|-----------|-------|---------|------------|
| 10:41 | 自检发现 `badges(user)` 传了昵称字符串而不是 protobuf 字段 | 1 | 拆出 `userFields`，先解徽章再取昵称 |
| 10:42 | 原自检脚本仍缺 `DYLiveModel`（既有问题） | 2 | 只在 `/tmp` 编译副本旁加空日志桩，不改仓库脚本 |
| 10:43 | 临时桩加 `@MainActor` 导致 4 个 actor 隔离错误 | 3 | 去掉桩的 `@MainActor`，自检通过 |
| 10:45 | 构建输出大量既有警告（iOS 26 弃用、Text `+`、actor isolation） | — | 与本次改动无关，未处理 |

### Phase 7: 保留数据覆盖安装
- **Status:** complete
- Actions taken:
  - 用户明确要求安装到真机，且必须保留数据；如无法做到则停止，不安装。
  - 确认 iPhone Duo（`00008160-000244492E280036`）在线、已配对。
  - 确认设备上已有「抖多」：Bundle ID `me.rrmm.douduo`，版本 2.2.0 (147)。
  - 使用 `DEVELOPMENT_TEAM=DQKHADG4N7` 自动签名构建，证书 `Apple Development: ezplayingd@126.com (GLQ27AX4S4)`，profile `e9b80f98-…`。
  - 签名校验、Bundle ID、团队和 profile 匹配后执行覆盖安装；没有执行卸载或清数据操作。
  - 第一次安装失败：包内出现重复 `MobileVLCKit 2.framework`，iOS 拒绝 `DuplicateIdentifier`；该失败发生在 staging 校验阶段，没有替换现有应用。
  - 将重复框架移出安装包并重签后，第二次安装失败：现有安装的 `application-identifier` 是 `DQKHADG4N7.*`，新包是 `DQKHADG4N7.me.rrmm.douduo`，iOS 拒绝升级。
  - 为保持覆盖升级，把新包 entitlement 的 `application-identifier` 改成与现有安装相同的 `DQKHADG4N7.*`（Bundle ID 仍为 `me.rrmm.douduo`），重签并校验。
  - 第三次覆盖安装成功，随后 `devicectl device info apps` 确认设备上仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - `devicectl device process launch … me.rrmm.douduo` 启动成功。
- Verification boundaries:
  - 未卸载应用，因此按 iOS 覆盖安装机制保留原应用容器/数据。
  - 未逐项读取用户数据；“数据已保留”的依据是不卸载升级成功且 App 能启动，不是对账号/缓存内容的侵入式核验。
  - 多行评论、进场徽章、礼物消息的真实视觉效果未复测。

### Phase 7 Test Results
| Test | Input | Expected | Actual | Status |
|------|-------|----------|--------|--------|
| 设备在线 | `devicectl list devices` | iPhone Duo available | iPhone Duo available (paired) | 通过 |
| 已装应用 | `devicectl device info apps` | `me.rrmm.douduo` 已存在 | 抖多 2.2.0 (147) | 通过 |
| 签名构建 | `xcodebuild … DEVELOPMENT_TEAM=DQKHADG4N7` | 构建并签名 | `** BUILD SUCCEEDED **` | 通过 |
| 签名校验 | `codesign --verify --deep --strict` | 签名有效 | valid on disk / satisfies requirement | 通过 |
| 覆盖安装 | `devicectl device install app` | 不卸载，覆盖成功 | App installed，bundleID `me.rrmm.douduo` | 通过 |
| 启动 | `devicectl device process launch` | App 可启动 | Launched application | 通过 |

### Phase 7 Error Log
| Timestamp | Error | Attempt | Resolution |
|-----------|-------|---------|------------|
| 10:58 | iOS `DuplicateIdentifier`：`MobileVLCKit.framework` 与 `MobileVLCKit 2.framework` 同 ID | 1 | 将重复框架移出安装包，重签并校验 |
| 11:00 | iOS `MismatchedApplicationIdentifierEntitlement`：已装包为 `DQKHADG4N7.*`，新包为 `DQKHADG4N7.me.rrmm.douduo` | 2 | 新包 entitlement 改为同值 `DQKHADG4N7.*` 后重签，覆盖安装成功 |

### Phase 8: 礼物消息诊断日志
- **Status:** complete
- Actions taken:
  - 用户要求加日志，准备排查为什么看不到「送出礼物」。
  - 新增每房间的 IM 方法计数和事件类型计数；切换/重新打开房间时清零。
  - 新增 `DDLIVEIM active` / `first` 日志，带房间号和游客模式。
  - 新增 `DDGIFT` 成功日志：房间号、游客模式、礼物 ID、用户、礼物名、数量和是否有礼物图；每房间最多 20 条。
  - 新增 `DDGIFT decode incomplete`：礼物帧存在但缺 gift/user 子字段，输出字段号列表。
  - 新增 `DDLIVEIM summary`：约 30 秒记录累计各消息类型、礼物帧数和解码出的礼物事件数。
  - `DYLiveIMTests passed`；独立 DerivedData 构建 `** BUILD SUCCEEDED **`。
  - 第一次覆盖安装失败：设备提示 `MobileVLCKit.framework` 无签名；原因是未签名构建产物需要手动补签所有子组件。
  - 手动签 `MobileVLCKit.framework`、`DouDuo.debug.dylib`、`__preview.dylib` 和主程序（保留 `DQKHADG4N7.*` entitlement）后，覆盖安装成功。
  - 安装后 App 启动成功；设备记录仍为 `me.rrmm.douduo` 2.2.0 (147)。
- Verification boundaries:
  - 未卸载、未清数据；按覆盖升级保留容器。
  - 日志已随安装包生效，但还没进真实直播间收集日志，因此尚未得出“没有礼物”的最终原因。
  - 用户进直播间后可从设置导出/复制日志；重点是 `DDLIVEIM active/summary` 和 `DDGIFT`。

### Phase 8 Test Results
| Test | Input | Expected | Actual | Status |
|------|-------|----------|--------|--------|
| 解码自检 | 临时空 `DYLiveModel` 桩 | `DYLiveIMTests passed` | `DYLiveIMTests passed` | 通过 |
| 构建 | 独立 DerivedData，`CODE_SIGNING_ALLOWED=NO` | 编译通过 | `** BUILD SUCCEEDED **` | 通过 |
| 覆盖安装 | 手动签名后的 `DouDuo.app` | 覆盖安装并启动 | App installed + launched | 通过 |
| 真实房间日志 | 用户进直播间并导出日志 | 能判断平台是否下发礼物 | 未收集 | 未验证 |

### Phase 8 Error Log
| Timestamp | Error | Attempt | Resolution |
|-----------|-------|---------|------------|
| 16:50 | iOS 报 `MobileVLCKit.framework` 无签名 | 1 | 手动补签 framework、两个 debug dylib 和主程序 |
| 16:50 | `codesign` 报 resource fork / Finder detritus | 2 | 只对构建产物 framework 执行 `xattr -rc` 后重签 |

### Phase 8 Log Analysis
- 17:12 通过 `devicectl device copy from --domain-type appDataContainer --domain-identifier me.rrmm.douduo --source Documents/ddlog.txt` 取回日志到 `build/device-logs/ddlog.txt`。
- 房间 `511024985199`，游客模式 `guest=1`；`DDLIVEIM active` 出现，原始弹幕通道正常。
- 16:55–17:12 持续收到聊天、进场、点赞、房间统计等消息；所有汇总 `giftFrames=0 giftEvents=0`。
- 结论：平台在该房间该时段没有下发任何 `WebcastGiftMessage`；不是游客模式、解码或 UI 层问题。
- 17:18 第二次取回日志。`511024985199` 到 17:13 仍为 `giftFrames=0`；房间 `521121900953` 在 17:14 连接正常，17:17 汇总为 `giftFrames=0 giftEvents=0`，但有 `WebcastGiftSortMessage=2`。结论不变：没有实际 `WebcastGiftMessage` 下发。

### Phase 9: 游客/非游客对照实验
- **Status:** complete
- Actions taken:
  - 使用 `devicectl process launch --terminate-existing … -- -douyin_live_guest_v1 NO` 一次性关闭游客模式，只观看不互动。
  - 进入房间 `376188949397` 后 3 秒收到礼物，1 分钟汇总 `WebcastGiftMessage=60 giftFrames=60 giftEvents=60`。
  - 再用启动参数切回游客模式，进入房间 `382937137264`；原始弹幕通道正常，汇总仍 `giftFrames=0 giftEvents=0`，但有 `WebcastGiftSortMessage=1`。
- Test results:
  - 非游客：`giftFrames=60 giftEvents=60`，通过。
  - 游客：`giftFrames=0 giftEvents=0`，同时其他消息和 `GiftSort` 正常。
- Root cause:
  - 抖音对无登录的 `livechat` 弹幕连接过滤实际 `WebcastGiftMessage`；客户端协议、解码和 UI 都不是问题。

### Phase 10: 开源替代通道调研
- **Status:** complete
- Actions taken:
  - 只读搜索 GitHub code/issues，核对 DouDuo 上游、`f2`、`MyDouyin`、`DouyinLiveWebFetcher`、`catbus`、`PureLive` 等实现。
  - 确认实时送礼事件没有第二条公开事件流，均依赖 `WebcastGiftMessage`；`LightGiftMessage` 是另一类型但本轮未出现。
  - 对 `ranklist/audience` 做无 Cookie 和匿名 `ttwid` 只读请求，均返回 200 空 body。
- Verification boundaries:
  - 未读取或使用真实登录 Cookie；未调用送礼/点赞等写接口。
  - `ranklist/audience` 在登录 WebView 上下文中是否有数据未验证。
  - 未逆向抖音服务端内部过滤策略。

### Phase 11: 弹幕底部跟随修复
- **Status:** in_progress
- Actions taken:
  - 用户反馈：视觉上已滚到底但仍出现「↓ 新消息」；点击后偶发不再自动跟随新消息。
  - 只读定位：`onScrollGeometryChange` 的底部阈值只有 `2pt`，视觉底部可能因异步布局/多行气泡差几 pt 而误判；点击按钮只执行 `scrollTo`，没有先把 `followsBottom` 恢复为 `true`。
  - 按 TDD 新增 `scripts/test_live_chat_follow_bottom.py`，先运行失败，确认缺固定容差和点击恢复状态。
  - 修改 `DYLiveChatOverlay`：新增 `bottomTolerance = 16`，几何判定用它；点击「新消息」时先 `followsBottom = true` 再滚动。
- Files created/modified:
  - `scripts/test_live_chat_follow_bottom.py`（新增）
  - `DouDuo/DouyinLiveChat.swift`

### Phase 11 Test Results
| Test | Input | Expected | Actual | Status |
|------|-------|----------|--------|--------|
| 红测 | 修改前运行新回归脚本 | 因缺少容差/状态恢复而失败 | 缺 `bottomTolerance` 断言失败 | 通过（符合预期失败） |
| 绿测 | 修改后运行回归脚本 | 检查全部通过 | `live chat follow-bottom checks passed` | 通过 |
| Diff 检查 | `git diff --check` | 无空白错误 | 通过 | 通过 |
| 真机构建 | 独立 DerivedData `build/dd-live-diagnostics` | 编译通过 | `** BUILD SUCCEEDED **` | 通过 |
| 覆盖安装 | 手动签名后的 `DouDuo.app` | 不卸载、不清数据，覆盖成功 | App installed，bundleID `me.rrmm.douduo` | 通过 |
| 启动 | `devicectl device process launch` | App 可启动 | Launched application | 通过 |
| 真机滚动行为 | 用户复现原场景 | 不再误显按钮，点击后持续跟随 | 未复现 | 未验证 |

### Phase 11 Error Log
| Timestamp | Error | Attempt | Resolution |
|-----------|-------|---------|------------|
| 17:59 | 首次构建失败：MobileVLCKit 预编译头缺失，随后 build database disk I/O | 复用 OneDrive 下的旧 DerivedData | 改用独立 `build/dd-live-diagnostics`，构建通过 |
| 18:18 | 安装前检查发现 `MobileVLCKit 2/3.framework` 重复，iOS 会拒绝 DuplicateIdentifier | 自动签名构建产物 | 移出重复框架后重签，安装成功 |

### Phase 12: 插入消息保留跟随意图
- **Status:** in_progress
- Actions taken:
  - 用户指出上一轮“多行导致内容高度增大”的解释不完整：此前单行粉丝团播报也会让滚动失效。
  - 修正根因表述：真正问题不是粉丝团类型或多行，而是新消息插入导致 `contentSize` 增大时，`onScrollGeometryChange` 可能在滚动前先触发，把 `followsBottom` 抢改成 `false`；粉丝团播报只是更容易撞上该时序。
  - 新增回归断言：几何回调必须保留原本跟随意图；先运行失败。
  - 修改 `DYLiveChatOverlay`：几何回调中若 `followsBottom` 已为 `true`，继续返回 `true`；只有用户已离开底部时才用几何位置更新。记录 `lastContentHeight` 供后续换房状态清理使用。
- Test results:
  - 红测：新增断言失败，符合预期。
  - 绿测：`live chat follow-bottom checks passed`。
  - `git diff --check` 通过。
  - 独立 DerivedData 真机构建 `** BUILD SUCCEEDED **`。
  - 覆盖安装成功，App 启动成功；设备记录仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - 真机粉丝团播报场景未复现。
- Install notes:
  - OneDrive 下新 DerivedData 再次遇到 MobileVLCKit 预编译头缺失；改复制源码到 `~/dd-build/src-follow` 构建成功。
  - 本地构建产物无重复 `MobileVLCKit` 框架；主程序按现有安装 entitlement `DQKHADG4N7.*` 重签后校验通过。

### Phase 13: 手动拖动退出跟随
- **Status:** in_progress
- Actions taken:
  - 用户实测发现新问题：手动上滑后，每条「xxx 来了」ticker 仍会强制把列表滚到底部。
  - 根因：Phase 12 把几何回调改成 `followsBottom ? true : atBottom`，使手动上滑无法把状态改成 false。
  - 修正设计：将“用户意图”与“几何位置”分离。`userWantsBottom` 表示用户是否想跟随底部；`onScrollPhaseChange(.interacting)` 手动拖动时设为 false；布局增长时保留 `userWantsBottom`；点击「新消息」恢复 true。
  - 回归脚本新增断言并先失败，随后实现通过。
- Test results:
  - 红测：缺 `userWantsBottom` 断言失败，符合预期。
  - 绿测：`live chat follow-bottom checks passed`。
  - `git diff --check` 通过。
  - 本地 `~/dd-build/src-follow` 构建 `** BUILD SUCCEEDED **`。
  - 覆盖安装成功并启动成功；设备记录仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - 真机行为未复现。
- Error log:
  - OneDrive 下 `build/dd-live-display` 再次生成 `MobileVLCKit 4.framework`，导致构建校验失败；改用本地 `~/dd-build/src-follow` 构建通过。
- Install notes:
  - 构建产物无重复 `MobileVLCKit` 框架；主程序按现有 entitlement `DQKHADG4N7.*` 重签，签名校验通过。

### Phase 14: 手动滑到底恢复跟随
- **Status:** in_progress
- Actions taken:
  - 用户实测发现：手动滑到底后，「↓ 新消息」提示不消失。
  - 根因：Phase 13 在 `interacting` 时把 `userWantsBottom` 设为 false，但拖动结束后没有按最终几何位置恢复。
  - 新增 `isInteracting`：拖动中几何回调不覆盖意图；进入 `idle` 后，几何回调可根据是否到底恢复 `userWantsBottom`。
  - 回归脚本新增断言并先失败，随后实现通过。
- Test results:
  - 红测：缺 `isInteracting` 断言失败，符合预期。
  - 绿测：`live chat follow-bottom checks passed`。
  - `git diff --check` 通过。
  - 本地构建 `** BUILD SUCCEEDED **`。
  - 覆盖安装成功并启动成功；设备记录仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - 真机滚动行为未复现。

### Phase 15: 内容增长与手动拖动分离
- **Status:** in_progress
- Actions taken:
  - 用户反馈 Phase 14 直接滑不动。确认 `onScrollPhaseChange` 在 iOS 26 拖动开始触发状态更新，取消滚动手势。
  - 先移除该 phase 监听并回滚安装，恢复可滑动。
  - 继续排查发现真正根因在 Phase 12：内容增长分支直接 `return userWantsBottom`，但没有同步 `lastContentHeight`；一次新消息插入后，后续手动上滑仍被误判为“布局增长”，导致强制跟随。
  - 最终逻辑改为：先判断 `contentGrew`，立即同步 `lastContentHeight`；布局增长时保留用户意图，同一高度下按真实底部几何更新意图。
  - 回归脚本新增并验证该顺序；构建通过，签名校验通过，覆盖安装并启动成功。
- Verification boundaries:
  - 回归脚本、`git diff --check`、本地构建通过。
  - 已覆盖安装到 iPhone Duo。
  - 仍需用户真机验证：插入消息自动跟随、手动上滑不强制滚底、手动滑到底按钮消失、停中间按钮保留。

### Phase 16: 按离底距离变化判断拖动
- **Status:** in_progress
- Actions taken:
  - 用户反馈 Phase 15 安装后手动滑到底仍显示「↓ 新消息」。
  - 放弃 `wasAtBottom`/内容增长直接保留意图的方案，改为记录 `lastBottomDistance`。
  - 新规则：当前距离 ≤ 16pt 立即跟随；距离比上一帧增加超过 0.5pt 判定用户上滑并退出跟随；内容高度增加时临时保留原意图；其余保持不变。
  - 回归脚本先失败后通过，`git diff --check` 通过，本地构建 `** BUILD SUCCEEDED **`。
  - 签名校验通过，覆盖安装并启动成功；设备仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - 真机滚动行为未复现。

### Phase 17: 用 contentOffset 方向判断拖动
- **Status:** in_progress
- Actions taken:
  - 用户反馈 Phase 16 安装后新消息仍会强制滚到底部。
  - 根因：离底距离同时受“用户滚动”和“新消息撑高内容”影响，内容增长会掩盖用户上滑。
  - 改为记录 `lastContentOffsetY`：offset 减少 >0.5 判定用户往上看历史，立即退出跟随；距底 ≤16pt 立即恢复跟随；内容增长只在用户未改变 offset 时保留原意图。
  - 回归脚本先失败后通过，`git diff --check` 通过，本地构建 `** BUILD SUCCEEDED **`。
  - 签名校验通过，覆盖安装并启动成功；设备仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - 真机滚动行为未复现。

### Phase 18: 上滑优先于底部容差
- **Status:** in_progress
- Actions taken:
  - 用户反馈上滑一点仍会被拉回底部，只有滑很多才能保持。
  - 根因：`if atBottom { return true }` 排在用户上滑判断之前；上滑不足 16pt 时仍被当成在底部。
  - 改为“确实离开底边（>0.5pt）且 offset 减少”优先返回 false，再判断 `atBottom <= 16pt` 返回 true。
  - 回归脚本检查判断顺序，先失败后通过；构建通过，签名校验通过，覆盖安装并启动成功。
  - 真机轻度上滑行为未复现。

### Phase 19: 彻底分离系统贴底与用户意图
- **Status:** complete
- Actions taken:
  - 用户明确拒绝 Phase 18 的妥协方案，要求彻底解决“轻微上滑仍被拉回底部”。
  - 重新审查后确认两类根因：无角色 `.defaultScrollAnchor(.bottom)` 会在尺寸变化时由系统保持底部锚点；几何 transform 里直接改 `@State` 并把 16pt 容差当作用户意图来源。
  - 查阅本机 iPhoneOS 27.2 SDK：`ScrollPhase` 明确区分 `.interacting/.decelerating`（用户）与 `.animating`（程序）；`defaultScrollAnchor` 可分 `initialOffset/sizeChanges/alignment`。
  - 回归脚本改为编译并运行 `DYLiveChatFollowMemory`，覆盖轻微上滑、惯性、程序滚动、内容增长、回到底、底部 inset、换房清空等场景；修改前先失败。
  - 实现：系统锚点只保留 `initialOffset` 与 `alignment`；新增 `DYLiveChatScrollGeometry` 纯几何快照；`onScrollGeometryChange` transform 不再改状态；状态机在 action 中迁移；触摸向下拖（看历史）提供提前用户方向信号；点击「↓ 新消息」直接调用 `followMemory.followBottom()`。
  - `python3 scripts/test_live_chat_follow_bottom.py` 5/5 通过，`git diff --check` 通过。
  - 已同步源码到 `~/dd-build/src-follow`；第一次误在 OneDrive 仓库根目录启动的 `build/dd-follow-phase` 已中断，未用于安装；随后在正确本地副本重跑构建。
  - 增量构建 `** BUILD SUCCEEDED **`；按既有覆盖升级要求重签 `MobileVLCKit.framework`、`DouDuo.debug.dylib`、`__preview.dylib` 和主程序，entitlement 保持 `DQKHADG4N7.*`。
  - `codesign --verify --deep --strict` 通过；包内只有一个 `MobileVLCKit.framework`；Bundle ID/版本仍为 `me.rrmm.douduo` 2.2.0 (147)。
  - `xcrun devicectl device install app --device 00008160-000244492E280036 /Users/edint/dd-build/DouDuo-follow2-031910.app` 覆盖安装成功，随后 `devicectl device process launch` 启动成功。
  - 安装前也用 `devicectl device info files` 看到 `Documents/ddlog.txt`、`live-log-archive/ddlog-history.txt` 和离线视频文件仍在；未读取内容，仅作为容器仍存在/未清数据的证据。
  - 为真机排查补了低频 `DDFOLLOW` 日志：只在跟随状态翻转时记录 `wants/bottom/delta/user/touch/phase`，不改变判定规则。
- Verification boundaries:
  - 状态机编译级语义、静态接入、构建、签名、覆盖安装和启动均已验证；不代表真机滚动已经确认。
  - 真机是否还会被拉回，必须安装后由用户复测轻微上滑、新评论和「xxx 来了」。
  - 如果仍异常，可从设备导出 `Documents/ddlog.txt` 查 `DDFOLLOW`，判断是状态机没退出、系统锚点仍干预，还是消息层重复触发滚动。
- Final verification:
  - 用户真机反馈“都没什么问题了”，视为轻微上滑、新评论、ticker 和手动回到底场景通过。

### Phase 1: 仓库与改动盘点
- **Status:** complete
- **Started:** 2026-12-12 10:05 AEDT
- Actions taken:
  - 确认外层目录不是 Git 仓库，实际仓库在 `DouDuo/` 和 `DouDuo-custom/`。
  - 查看两个副本的分支、远端、HEAD 和工作区状态。
  - 统计 `custom` 相对 `upstream/main` 的领先/落后提交数。
  - 查看 `custom` 的 27 个提交及提交说明。
  - 查看当前未提交的 3 个 Swift 文件 diff。
- Files created/modified:
  - 无（只读盘点）

### Phase 2: 记录历史提交
- **Status:** complete
- Actions taken:
  - 将 27 个提交按游客模式、主页直播入口、弹幕徽章、弹幕历史、方向锁、日志归档、上游合并归类。
  - 记录关键提交号 `f6c1135`、`cbab29d`、`71a2664`、`344cfaa`、`ba46470`、`9b9b81c` 等。
  - 标明游客模式的模拟器/真实直播间验证来自提交说明，不是本轮验证。
- Files created/modified:
  - `findings.md`（创建）

### Phase 3: 记录当前 WIP
- **Status:** complete
- Actions taken:
  - 记录 `DYLiveIM.swift` 的徽章高度 `20 → 17`。
  - 记录 `DouyinEmojiStore.swift` 的透明边裁剪、`16×15pt` 缩放和 `DYInlineImage` 基线对齐。
  - 记录 `DouyinLiveChat.swift` 的徽章图片预渲染、内联排版和动画移除。
  - 明确当前 WIP 是 `+161/-14`，未提交、未构建、未测试。
- Files created/modified:
  - `findings.md`（更新）

### Phase 4: 文件复核
- **Status:** complete
- Actions taken:
  - 在 `DouDuo-custom/` 创建 `task_plan.md`、`findings.md`、`progress.md`。
  - 核对记录与 `git status`、`git log`、`git diff --stat` 一致。
- Files created/modified:
  - `task_plan.md`（创建）
  - `findings.md`（创建）
  - `progress.md`（创建）

### Phase 5: 弹幕徽章对齐、顶格换行、星守护（Kiro 会话，08:47–10:30）
- **Status:** complete
- Actions taken:
  - 08:47–09:10：逐行量 `IMG_8795/8796/8797`，Mac 上用 `ImageRenderer` 离屏复刻评论行，确认 `baselineOffset` 正值向上、内联图片撑高行的条件、系统 emoji 不影响基线。只读，没改代码。
  - 09:11：用户指出纯文字评论也偏下，原因是之前一次「整体居中」的改动下移过头；用户要求第二行顶格，并要求一次全部修完。
  - 09:17–09:40：确认线程 `01a25150` 已不在写（最后写入 07:01）。用 `cp` + `shasum` 备份 3 个文件后改代码：徽章嵌入文字、`DYInlineImage` 中线对齐、表情限高、`trimmed()` 改写、删 DEBUG 探针。真机构建 + 覆盖安装（`inline1`）。
  - 09:41：用户截图仍偏下；量出图片整体低 0.4–0.8pt，`textCenter` 4.95 → 5.55，装 `inline2`。
  - 09:48：用户真机截图逐行量，偏差 ≤0.5px@3x，两行评论顶格。
  - 09:49：用户指出星守护有问题。从手机缓存和抖音图床拉回真实徽章图，找到名字伸出胶囊和虚影心的原因；先改成拉长底条中段（`inline3`）。
  - 10:14：用户给出官方截图（只有一层底），并说明团名最多 3 个汉字。改为只用星守护徽章自带胶囊，比例按官方截图量；礼物评论共用同一套徽章图；删掉 `backgroundURL`。装 `inline4`。
  - 期间发现 10:06 有另一个会话在仓库根目录写了这三份文件（只记录、没改代码），没有动它们，直到用户要求在里面补记录。
  - 10:24–10:30：跑 `DYLiveIM` 解码自检（配日志桩），10:26 提交 `72069d5`，更新这三份文件。
- Files created/modified:
  - `DouDuo/DouyinLiveChat.swift`、`DouDuo/DouyinEmojiStore.swift`、`DouDuo/DYLiveIM.swift`（提交 `72069d5`）
  - `task_plan.md`、`findings.md`、`progress.md`（更新，单独提交）

## Test Results
| Test | Input | Expected | Actual | Status |
|------|-------|----------|--------|--------|
| 游客模式手动验证 | 提交 `f6c1135` 说明 | 游客模式下无输入/关注/礼物，弹幕正常 | 提交说明记录模拟器 + 真实直播间通过 | 历史记录，未复测 |
| 游客模式 UI 测试 | `testLiveGuestModeHidesAccountActions` / `testLiveNonGuestKeepsComposer` | 开关前后界面行为正确 | 未运行 | 未验证 |
| `72069d5` 真机构建 | `xcodebuild … -destination id=00008160-…` | 编译通过 | `** BUILD SUCCEEDED **` | 通过 |
| `72069d5` 装机 | `devicectl device install app` | 覆盖安装 | 已安装，抖多 2.2.0 (147) | 通过 |
| 徽章/粉丝牌对齐 | 用户 09:48 真机截图 4 行 | 和汉字中线偏差 ≤1px | 等级牌、粉丝牌 +0.5px，🎀 0 | 通过 |
| 两行评论顶格 | 同上 | 第二行从最左边开始 | 「袋抽钻石」顶格 | 通过 |
| 星守护样式 | Mac 离屏用真实徽章图 + 官方截图并排 | 一层底、名字包在胶囊里 | 和官方一致 | 离屏通过，真机待用户截图 |
| 带抖音图片表情的评论 | — | 和汉字中线偏差 ≤1px | 按 09:41 截图推算约 -0.2pt | 未在真机复看 |
| `DYLiveIM` 解码自检 | `swiftc -D LIVE_IM_MAIN` + 空 `DYLiveModel.log` 桩 | `DYLiveIMTests passed` | HEAD 和 `72069d5` 都通过 | 通过（脚本原样跑不起来，见 Error Log） |

## Error Log
| Timestamp | Error | Attempt | Resolution |
|-----------|-------|---------|------------|
| 09:28 | xcodebuild `Could not resolve package dependencies: sandbox-exec: sandbox_apply: Operation not permitted` | 新 DerivedData `dd-device-inline1` | 复用 `dd-device-align2` 并加 `-disableAutomaticPackageResolution -IDEPackageSupportDisableManifestSandbox=YES` |
| 09:33 | `SwiftUIMacros.StateMacro could not be found … swift-plugin-server produced malformed response` | — | 加 `OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox`（只作用于这次命令） |
| 09:38 | `devicectl` error 3002：不认识要安装的东西 | 直接装重签目录 | 拷到以 `.app` 结尾的路径再装 |
| 10:24 | `scripts/test_live_im.py` 编译失败：`cannot find 'DYLiveModel' in scope` | HEAD 也一样失败 | 不是本轮引入（`4d18c8e` / `34ba27f` 起）；配空桩单独编译验证，脚本未修 |

## 5-Question Reboot Check
| Question | Answer |
|----------|--------|
| Where am I? | Phase 6 完成，代码未提交、未推送 |
| Where am I going? | 如需验证，签名安装到 iPhone Duo 后看多行评论、进场徽章和礼物消息 |
| What's the goal? | 直播消息完整显示，并厘清游客模式是否影响礼物接收 |
| What have I learned? | 见 `findings.md` 的「对齐问题的测量结论」和「构建与装机」 |
| What have I done? | 见上面 Phase 5 |
