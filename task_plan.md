# Task Plan: DouDuo custom 直播改动记录

## Goal
把 `DouDuo-custom` 当前直播相关改动记录成可恢复的规划文件。
最初是 27 个历史提交 + 3 个未提交文件；这 3 个文件已在 Phase 5 改完、装机实测并提交为 `72069d5`。

## Next Step
`72069d5` 只在本地，尚未推送。下次开发前先读本文件和 `findings.md`，再核对 `git status` 与远端状态。
还没在真机上看过的两种行：带抖音图片表情的普通评论（按推算约低 0.2pt）、星守护发的礼物评论。

## Current Phase
Phase 5（完成）

## Phases

### Phase 1: 仓库与改动盘点
- [x] 确认工作副本、分支和远端
- [x] 区分已提交改动与未提交改动
- [x] 记录验证边界
- **Status:** complete

### Phase 2: 记录历史提交
- [x] 按功能归类 27 个 `custom` 提交
- [x] 记录关键提交号、文件和行为变化
- [x] 标明哪些是上游合并、哪些是自定义改动
- **Status:** complete

### Phase 3: 记录当前 WIP
- [x] 记录 3 个未提交 Swift 文件的 diff
- [x] 记录徽章、表情和弹幕排版的具体调整
- [x] 标明本轮没有构建或测试
- **Status:** complete

### Phase 4: 文件复核
- [x] 将 `task_plan.md`、`findings.md`、`progress.md` 写入 `DouDuo-custom/`
- [x] 与 `git status` / `git log` 对照
- **Status:** complete

### Phase 5: 弹幕徽章对齐、顶格换行、星守护（Kiro 会话）
- [x] 量三张旧截图（IMG_8795/8796/8797）和离屏渲染，找出徽章偏下的真正原因
- [x] 徽章和表情嵌进文字、按汉字中线对齐；两行评论第二行顶格
- [x] 修裁透明边读错颜色通道；删掉两处 DEBUG 探针
- [x] 星守护照官方样式只用徽章自带胶囊；礼物评论共用同一套徽章图
- [x] 每一步都装到 iPhone Duo 上，用用户的真机截图量偏差
- [x] 提交为 `72069d5`（未推送）
- **Status:** complete

## Key Questions
1. 改动在哪个副本？`DouDuo-custom`，分支 `custom`。
2. 哪些已提交？原 27 个历史提交 + `72069d5`，当前 HEAD 为 `72069d5`。
3. 哪些未提交？只有这三份规划文件（单独提交，见 progress.md）。
4. 哪些验证过？`72069d5` 真机构建通过、装机后用真机截图量过对齐；`DYLiveIM` 解码自检通过（需配一个日志桩，见 findings.md）。
5. 本轮是否提交或推送？提交了，没有推送。

## Decisions Made
| Decision | Rationale |
|----------|-----------|
| 规划文件放在 `DouDuo-custom/` | 实际代码改动和嵌套 Git 仓库都在这里 |
| 只记录，不提交 WIP | 用户只要求记录；提交需要明确授权（Phase 1-4 时） |
| 区分历史提交与本轮操作 | 避免把仓库已有提交误报成本轮提交 |
| 徽章嵌进文字，而不是 HStack 并排 | 只有同一段文字才能让第二行从最左边开始；徽章和表情因此共用一条对齐规则 |
| 对齐用「图片中心对准汉字中线」，不再用固定下移 | 固定下移只能对准一种行；中线规则对纯文字、带表情、带系统 emoji、两行都一样 |
| 星守护只用徽章自带胶囊 | 官方 App 就是一层底；叠粉丝团底条会多出一层和一颗虚影心 |
| 不给团名加长度截断 | 用户确认团名最多 3 个汉字，胶囊最宽约 57pt，和官方「王清流」约 56pt 相当 |
| 代码和规划文件分两个提交 | 规划文件不是代码，单独一个提交，不要时可以单独撤掉 |

## Errors Encountered
| Error | Attempt | Resolution |
|-------|---------|------------|
| 上一轮把「徽章偏下」归因为带表情的行 | 用户指出纯文字评论也偏下 | 重新量出：改动前高 1pt，`padding(.top, 2)` 下移过头；最终整体改成中线对齐 |
| 第一版装机后图片整体偏低约 0.4–0.8pt | Mac 离屏量的 4.95pt 在 iPhone 上偏小 | `DYInlineImage.textCenter` 改为 5.55pt，第二次真机截图偏差 ≤0.5px@3x |
| 星守护名字伸出胶囊、徽章后有虚影心 | 第一版改为拉长底条中段 | 用户给官方截图后改为只用徽章自带胶囊 |
| 沙箱里 xcodebuild 解析不了本地包 / 宏插件失败 | 换新 DerivedData | 复用 `build/dd-device-align2`，加 `-disableAutomaticPackageResolution -IDEPackageSupportDisableManifestSandbox=YES` 和 `OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox`（只作用于这一次命令） |

## Notes
- 当前 `custom` 相对 `upstream/main` 领先 28 个代码提交（另有规划文件提交）、落后 60 个提交；恢复开发前先确认是否需要同步上游。
- `DouDuo` 公开副本的 `main` 是干净的，当前自定义改动只在 `DouDuo-custom`。
- `72069d5` 和规划文件提交都只在本地，`origin/custom` 仍停在 `9b9b81c`。
