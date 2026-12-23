# 半折叠下半屏交互（2026-12-17）：单击暂停、关闭=最小化、信息条、分享面板不越上半屏。
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
failures = []


def check(name, ok):
    if ok:
        print("PASS", name)
    else:
        failures.append(name)
        print("FAIL", name)


touch = (root / "DouDuo" / "DYTouchpad.swift").read_text(encoding="utf-8")
stage = (root / "DouDuo" / "DYCommentStage.swift").read_text(encoding="utf-8")
player = (root / "DouDuo" / "ShortVideoPlayer.swift").read_text(encoding="utf-8")
feed = (root / "DouDuo" / "DouyinFeedView.swift").read_text(encoding="utf-8")
duo = (root / "DouDuo" / "DouyinDuoLayout.swift").read_text(encoding="utf-8")

# 1) 单击 = 暂停/播放
check("Player 挂接带 togglePlay/isPlaying 闭包",
      "togglePlay: () -> Void = {}" in touch and "isPlaying: () -> Bool = { true }" in touch)
check("播放器 attach 接上了 togglePlay", "togglePlay: { [self] in togglePlay() }" in player)
check("触控板单击调用 togglePlay 而不是回评论",
      "DYTouchpadLink.shared.player?.togglePlay()" in stage)
check("单击回评论的旧逻辑已移除", "withAnimation(.easeInOut(duration: 0.25)) { padShown = false }\n                            lastTouch" not in stage.split("onTap")[1][:400] if "onTap" in stage else False)
check("触控板不再显示暂停图标", "douyin.touchpad.paused" not in touch and "DYPlaybackVisibility.shared" not in touch)

# 2) 关闭 = 最小化 + rail 闭环
check("关闭按钮只在上下半折叠或非半折叠面板传入 onClose", "closeComments: (() -> Void)? = showsCaption || layout.resident ? (padLayout ? {" in stage)
check("关闭语义是最小化成触控板", "padShown = true" in stage and "关闭=最小化回触控板" in stage)
check("padLayoutLive/minimize 共享钩子存在", "padLayoutLive" in touch and "var minimize" in touch)
check("rail 评论键三态闭环", "pad.engaged { pad.reopen() }" in feed and "pad.padLayoutLive, showComments { pad.minimize() }" in feed)

# 3) 分享/选项面板不超过下半屏
check("底部面板按折痕下半屏限高", "hingeSplit(geo), !hinge.book else { return nil }" in duo
      and "foldPane.map { min(uncapped, $0.height) } ?? uncapped" in duo)

# 4) 作者信息条
check("信息条视图存在且含进度", "DYHalfFoldInfoStrip" in stage and "railProgress.fraction" in stage)
check("信息条仅触控板态显示在左下", "if padActive, !liveHere, let cur = aweme, !showsCaption {" in stage and ".overlay(alignment: .bottomLeading)" in stage)
# 信息条 overlay 必须排在触控板 overlay 之后：触控板底层是整面 Color.black，挂反了信息条会被整个盖住
_touchpad_pos = stage.find("if padActive {\n                        DYTouchpadPane")
_strip_pos = stage.find(".overlay(alignment: .bottomLeading)")
check("信息条 overlay 排在触控板 overlay 之后", 0 < _touchpad_pos < _strip_pos)
check("触控板弹幕让位参数", "danmakuTopInset" in touch and "danmakuTopInset: liveHere ? 16 : 68" in stage)
check("进度推送不再限 rail/沉浸", "guard isActive, progressOnRail" not in player)
check("折痕激活即常驻面板（上游语义）", "showsPane = true" in duo and "showsPane = !hinge.book" not in duo)
check("书本式关闭入口为 nil", "showsCaption || layout.resident ? (padLayout ? {" in stage and "} : nil) : { showComments = false }" in stage)
check("reopen 回填 showComments 防状态脱同步", "if !showComments { showComments = true }" in stage)
check("unlockBoost 同步弹幕时钟", "private func unlockBoost()" in player and "dmClock.userToggle(v.current, playing: v.isPlaying, rate: target)" in player)
check("经典界面评论入口接入三态闭环", "commentAweme != nil else { return }" in feed and feed.count("pad.engaged { pad.reopen() }") >= 4)
pager = (root / "DouDuo" / "DYFeedPager.swift").read_text(encoding="utf-8")
# 5) 竖屏半折叠弹键盘 =「小电脑」：左视频（只在键盘上方居中）、右评论（横屏同比例）
check("键盘分屏按几何识别（物理竖屏但可布局区被压成宽条）",
      "keyboardSplit = resident && w > h && portraitHeight > w" in duo)
check("键盘分屏评论栏与横屏呼出同比例", "paneW = w * min(380, portraitHeight * 0.42) / portraitHeight" in duo)
import re


def code_only(src):
    """去掉 // 注释再查，免得把注释里的旧写法当成代码"""
    return "\n".join(line.split("//", 1)[0] for line in src.splitlines())


pager_code = code_only(pager)
stage_code = code_only(stage)
# 页高变量叫什么都行，但必须是「锁住时用弹键盘前的值，否则跟外框」
hold = re.search(r"let (\w+) = holdsPageHeight && heldPageHeight > 1 \? heldPageHeight : natural\b", pager_code)
H = re.escape(hold.group(1)) if hold else "NO_PAGE_HEIGHT"
check("键盘分屏只传键盘遮挡高度，每页内容收在键盘上方",
      re.search(r"\.environment\(\\\.dyPagerKeyboardOverlap, layout\.keyboardSplit \? geo\.safeAreaInsets\.bottom : 0\)", stage_code) is not None
      and re.search(rf"let contentH = max\(min\({H}, geo\.size\.height - keyboardOverlap\), 1\)", pager_code) is not None
      and re.search(rf"\.frame\(width: geo\.size\.width, height: contentH\)\s*\n\s*\.frame\(width: geo\.size\.width, height: {H}, alignment: \.top\)", pager_code) is not None)
# 页高（offset 步长）必须等于滚动视图高度，否则对齐错位、整块黑；半折叠弹键盘时页高还不能变，
# 变了滚动位置要按新页高整体挪（第 66 条要挪 3 万多 pt），和过渡动画对不齐 → 画面上下抽动
check("弹键盘锁住页高：滚动视图钉成同一个高，滚动位置原地不动",
      hold is not None
      and re.search(r"\.environment\(\\\.dyPagerHoldsPageHeight, layout\.keyboardSplit\)", stage_code) is not None
      and pager_code.count(".ignoresSafeArea()") == 3 and "pagerSafeEdges" not in pager_code
      and re.search(rf"\.ignoresSafeArea\(\)\s*\n\s*\.frame\(height: {H}, alignment: \.top\)", pager_code) is not None
      and re.search(rf"\.offset\(y: CGFloat\(slot\.index\) \* {H}\)", pager_code) is not None
      and len(re.findall(rf"height: {H} \* CGFloat\(max\(items\.count, 1\)\)", pager_code)) == 2
      # 只在没锁的时候跟外框；锁住期间一次都不能改
      and re.search(r"\.onChange\(of: holdsPageHeight \? -1 : natural, initial: true\)", pager_code) is not None
      and len(re.findall(r"\bheldPageHeight\s*=(?!=)", pager_code)) == 1)
# 这个开关一翻，播放器遮罩（DDOptionalMask 是 if/else）就换写法 → 画面层重建、闪黑；键盘分屏必须保持和上下分一致
restrict = re.findall(r"\.environment\(\\\.dyRestrictsPlaybackToPane, ([^\n]+)\)\n", stage_code)
check("弹键盘不翻 dyRestrictsPlaybackToPane（画面层不重建）",
      len(restrict) == 1 and re.fullmatch(r"layout\.showsPane && layout\.sideBySide && !layout\.keyboardSplit", restrict[0]) is not None)
# 键盘上方空带：只在键盘分屏时垫、颜色和评论面板同一个来源、从可布局区底边（键盘区顶端）开始、不吃点击
fill = re.search(r"if layout\.keyboardSplit \{\s*\n\s*DYCommentPanel\.paneFill\b(.*?)\n\s*\}", stage_code, re.S)
feed_code = code_only(feed)
check("键盘上方空带垫成评论区同色",
      fill is not None
      and ".offset(x: -geo.safeAreaInsets.leading, y: h)" in fill.group(1)
      and "height: geo.safeAreaInsets.bottom" in fill.group(1)
      and ".allowsHitTesting(false)" in fill.group(1)
      and feed_code.count("Self.paneFill") == 2
      and "fillsPane { Color.ddBackground }" not in feed_code
      and "fillsPane ? Color(uiColor: .secondarySystemBackground)" not in feed_code)
check("不再把视频撑进键盘区",
      "maxHeight: layout.keyboardSplit ? .infinity" not in stage
      and ".ignoresSafeArea(layout.keyboardSplit ? .keyboard" not in stage)
check("分页器不再另行限高（限高与滚动分页高度不一致会黑屏）", "heightLimit" not in pager and "heightLimit" not in feed)
check("视频层不再整块裁切（保持上游 DDClipIf）", ".frame(width: layout.videoSize.width, height: layout.videoSize.height, alignment: .topLeading)\n                .clipped()" not in stage)
check("键盘收放不算离开半折叠：触控板复位只看 halfFold",
      "let halfFold = padLayout || (layout.keyboardSplit" in stage and ".onChange(of: halfFold, initial: true)" in stage
      and ".onChange(of: padLayout, initial: true) { _, on in\n            DYLiveModel.log" not in stage)
check("被触控板盖住时交出输入焦点", ".environment(\\.dyTouchpadEngaged, padActive)" in stage
      and "if engaged, inputFocused { inputFocused = false }" in feed)
check("不在 willHide 里一律清焦点", "keyboardWillHideNotification)) { _ in\n            // 系统键盘上的收起键" not in feed
      and "if inputFocused, !DYKeyboardInputState.isEditingText() { inputFocused = false }" in feed)
check("面板变宽/变窄时回复对象回到可见位置", ".onGeometryChange(for: CGFloat.self) { $0.size.width }" in feed
      and "guard inputFocused, let id = replyTo?.id else { return }" in feed)
check("探索期临时状态已清理", all(k not in (stage + feed + duo + touch) for k in
      ["DYReplyLayoutState", "DYCommentComposeState", "upperHalfHeight", "keyboardBottomCompensation", "sawVerticalPadLayout", "DDCMREPLY"]))
check("长按倍速起停立即同步弹幕时钟", "dmClock.userToggle(v.current, playing: v.isPlaying, rate: Double(target))" in player
      and "dmClock.userToggle(pos, playing: isPlaying, rate: target)" in player)

if failures:
    print(f"{len(failures)} 项检查失败")
    sys.exit(1)
print("全部通过")
