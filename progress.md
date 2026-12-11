# Progress Log

## Session: 2026-12-12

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
| Where am I? | Phase 5 完成，`72069d5` 已提交，未推送 |
| Where am I going? | 等用户看星守护真机效果；有需要再推送或同步上游 |
| What's the goal? | 让当前 DouDuo 直播改动可恢复、可区分已提交与未提交 |
| What have I learned? | 见 `findings.md` 的「对齐问题的测量结论」和「构建与装机」 |
| What have I done? | 见上面 Phase 5 |
