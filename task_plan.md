# Task Plan: DouDuo custom 直播改动记录

## Goal
把 `DouDuo-custom` 当前直播相关改动记录成可恢复的规划文件。
最初是 27 个历史提交 + 3 个未提交文件；这 3 个文件已在 Phase 5 改完、装机实测并提交为 `72069d5`。

## Next Step
Phase 19 已由用户真机确认“都没什么问题了”。本轮代码改动与规划记录将分开提交，不推送。

## Current Phase
Phase 19（真机确认通过，准备提交）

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

### Phase 6: 直播消息完整显示与礼物排查
- [x] 复核游客模式是否过滤礼物消息
- [x] 评论正文与粉丝团文案不限制行数
- [x] 进场消息保留等级/粉丝团徽章
- [x] 多行气泡使用圆角矩形
- [x] 验证编译/解码自检并更新记录
- **Status:** complete

### Phase 7: 保留数据覆盖安装
- [x] 确认 iPhone Duo 在线且现有 DouDuo 已安装
- [x] 使用现有开发团队签名构建
- [x] 校验签名与 Bundle ID
- [x] 覆盖安装且不卸载、不清数据
- [x] 验证安装结果并记录
- **Status:** complete

### Phase 8: 礼物消息诊断日志
- [x] 记录 IM 是否激活、游客模式与房间号
- [x] 记录礼物帧解码成事件的结果
- [x] 记录缺字段/解码失败
- [x] 定期记录各消息类型计数
- [x] 构建、覆盖安装并验证日志可收集
- **Status:** complete

### Phase 10: 开源替代通道调研
- [x] 查 DouDuo 上游与本地代码
- [x] 查开源抖音直播弹幕项目
- [x] 确认实时送礼事件均依赖 `WebcastGiftMessage`
- [x] 验证贡献榜接口的无 Cookie 行为
- [x] 区分可选项与未验证项
- **Status:** complete

### Phase 11: 弹幕底部跟随修复
- [x] 复现源代码中的过紧底部阈值和状态未恢复问题
- [x] 新增回归脚本并确认先失败
- [x] 放宽底部容差并点击后恢复跟随状态
- [x] 构建验证
- [ ] 真机滚动复现验证
- **Status:** in_progress

### Phase 12: 插入消息保留跟随意图
- [x] 承认用户反例：单行粉丝团播报也可能触发，不局限于多行
- [x] 回归脚本新增“几何回调不得抢改跟随意图”断言并先失败
- [x] 实现跟随意图优先于插入期几何状态
- [x] 构建验证
- [ ] 覆盖安装并真机复现粉丝团播报
- **Status:** in_progress

### Phase 13: 手动拖动退出跟随
- [x] 复现反馈：上一版导致「xxx 来了」在用户上滑后仍强制滚底
- [x] 回归脚本新增手动 `interacting` 必须退出跟随的断言并先失败
- [x] 实现用户意图与几何状态分离
- [x] 本地目录构建验证
- [x] 覆盖安装并启动
- [ ] 真机复现验证
- **Status:** in_progress

### Phase 14: 手动滑到底恢复跟随
- [x] 复现反馈：手动滑到底后「↓ 新消息」不消失
- [x] 回归脚本新增交互阶段与 idle 恢复断言并先失败
- [x] 实现拖动中保护、拖动结束后按几何位置恢复意图
- [x] 构建与覆盖安装
- [ ] 真机复现验证
- **Status:** in_progress

### Phase 15: 内容增长与手动拖动分离
- [x] 复现反馈：Phase 14 的 `onScrollPhaseChange` 在拖动开始触发状态重渲染，导致列表滑不动
- [x] 回滚会破坏手势的 phase 监听
- [x] 找到 Phase 12 的真正缺陷：内容增长分支未同步 `lastContentHeight`
- [x] 修复为“增长时保留意图，同时同步高度；同高度拖动按几何更新意图”
- [x] 回归、构建、签名和覆盖安装
- [ ] 真机验证四个滚动场景
- **Status:** in_progress

### Phase 16: 按离底距离变化判断拖动
- [x] 复现反馈：手动滑到底后「↓ 新消息」仍存在
- [x] 回归脚本改为验证 `lastBottomDistance`/`movedAway` 状态机并先失败
- [x] 实现到底立即 true、上滑立即 false、增长期间临时保护
- [x] 回归、构建、签名和覆盖安装
- [ ] 真机验证四个滚动场景
- **Status:** in_progress

### Phase 17: 用 contentOffset 方向判断拖动
- [x] 复现反馈：新消息仍会强制滚到底部
- [x] 回归脚本改为验证 `lastContentOffsetY`/`movedTowardTop` 并先失败
- [x] 实现 offset 方向优先判断：到底 true、上滑 false、增长保护不覆盖手动上滑
- [x] 回归、构建、签名和覆盖安装
- [ ] 真机验证四个滚动场景
- **Status:** in_progress

### Phase 18: 上滑优先于底部容差
- [x] 复现反馈：上滑一点仍被强制拉回，只有滑很多才保持
- [x] 回归断言检查 `movedTowardTop` 必须排在 `atBottom` 之前并先失败
- [x] 实现真实离底距离与上滑优先判断
- [x] 回归、构建、签名和覆盖安装
- [ ] 真机验证轻度上滑
- **Status:** in_progress

### Phase 19: 彻底分离系统贴底与用户意图
- [x] 承认 Phase 18 仍是妥协方案：16pt 容差和内容增长猜测都可能绕过用户意图
- [x] 回归脚本改为编译并执行 `DYLiveChatFollowMemory` 用户场景，先失败
- [x] 移除无角色 `.defaultScrollAnchor(.bottom)`，系统只负责首次和短内容贴底
- [x] 新增滚动态/触摸方向状态机：只有用户向上离开才退出，只有真正 0pt 到底或点按钮才恢复
- [x] 编译级回归、真机构建、签名和覆盖安装完成
- [x] 真机验证轻微上滑、新评论、「xxx 来了」、手动回到底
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
