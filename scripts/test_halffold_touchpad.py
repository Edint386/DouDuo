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
check("关闭按钮只在上下半折叠传入 onClose", "closeComments: (() -> Void)? = showsCaption ? nil : (padLayout ? {" in stage)
check("关闭语义是最小化成触控板", "padShown = true" in stage and "最小化成触控板" in stage)
check("padLayoutLive/minimize 共享钩子存在", "padLayoutLive" in touch and "var minimize" in touch)
check("rail 评论键三态闭环", "pad.engaged { pad.reopen() }" in feed and "pad.padLayoutLive, showComments { pad.minimize() }" in feed)

# 3) 分享/选项面板不超过下半屏
check("底部面板按折痕下半屏限高", "hingeSplit(geo), !hinge.book else { return nil }" in duo
      and "foldPane.map { min(uncapped, $0.height) } ?? uncapped" in duo)

# 4) 作者信息条
check("信息条视图存在且含进度", "DYHalfFoldInfoStrip" in stage and "railProgress.fraction" in stage)
check("信息条常驻面板顶部 overlay", "DYHalfFoldInfoStrip(aweme: cur)" in stage)
check("评论面板顶部让位 62pt", "padLayout && !liveHere && !showsCaption ? 62 : 0" in stage)
check("触控板弹幕让位参数", "danmakuTopInset" in touch and "danmakuTopInset: liveHere ? 16 : 68" in stage)
check("进度推送不再限 rail/沉浸", "guard isActive, progressOnRail" not in player)
check("折痕激活即常驻面板（上游语义）", "showsPane = true" in duo and "showsPane = !hinge.book" not in duo)
check("长按倍速起停立即同步弹幕时钟", "dmClock.userToggle(v.current, playing: v.isPlaying, rate: Double(target))" in player
      and "dmClock.userToggle(pos, playing: isPlaying, rate: target)" in player)

if failures:
    print(f"{len(failures)} 项检查失败")
    sys.exit(1)
print("全部通过")
