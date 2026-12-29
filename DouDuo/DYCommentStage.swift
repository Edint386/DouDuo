import SwiftUI

/// 推荐页评论排布：四种界面同一份。
///
/// 原样搬自经典推荐页（DYClassicFeedScreen.flatArrangement），一套布局通吃所有状态，且**不换容器**
/// （换容器会重建播放器 → 黑屏 / 重播）：
/// - Duo 外屏 / 内屏竖拿：横屏视频移到顶部，评论在下（DYInlineCommentOverlay）
/// - 平放 / 外屏：够宽时评论从右侧滑出（视频缩窄），窄屏走贴边底部面板（dyBottomSheet）
/// - 半折叠：视频缩到一多半，另一半常驻评论（宽>高→左右分；高>宽→上下分）
/// - 横屏右划 / 下拉关闭：评论面板自带（DYPanelDismissGesture）
///
/// 维护规矩：评论「怎么摆」只改这里。各界面只负责菜单（评论盖住视频时自己把菜单收起）。
struct DYCommentStage<Feed: View, Author: View>: View {
    let geo: GeometryProxy
    let bridge: DouyinBridge
    /// 当前评论对象（推荐 / 关注 / 简介）
    let aweme: DYAweme?
    @Binding var showComments: Bool
    let showSearch: Bool
    let isLive: Bool
    /// 外屏 / 内屏竖拿时把横屏视频叠在评论上方（系统铰链：DYHingeStateRoot）
    let stacksLandscapeComments: Bool
    /// 外屏叠放评论时状态栏让位（经典口径）
    let hidesCommentStatus: Bool
    let horizontalCommentStatus: Bool
    /// 经典简介面板：评论面板顶部显示作者 / 全文
    var showsCaption = false
    /// 右侧作者页（经典内屏）；其它界面传 nil
    var authorPane: (id: String?, workOpen: Bool, supportsSidePanel: Bool)? = nil
    /// 半折叠触控板上下滑翻页（+1 下一条 / -1 上一条）；nil = 不支持
    var onPage: ((Int) -> Void)? = nil
    /// 当前条是推荐流里的直播间：没有评论可显示，下半屏直接是触控板，单击 = 进直播间
    var onLiveTap: (() -> Void)? = nil
    @ViewBuilder var feed: () -> Feed
    @ViewBuilder var author: () -> Author
    /// 布局结果回报给外层（菜单让位、顶栏宽度等）
    var onLayout: (_ resident: Bool, _ bookFold: Bool) -> Void = { _, _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// 半折叠下半屏：评论 4 秒没人碰 → 触控板
    @State private var padShown = false
    @State private var padTimer: Task<Void, Never>?
    @State private var keyboardUp = false
    /// 最后一次碰评论区的时刻（不存「按着」开关，见 DYTouchSniffer）
    @State private var lastTouch = Date.distantPast
    static var padDelay: Double { 4 }

    var body: some View {
        let authorOpen = authorPane?.id != nil
        let showsAuthorPane = (authorPane?.supportsSidePanel ?? false) && authorOpen
        let placement = showComments && !showSearch && !authorOpen && !isLive
            ? DYInlineCommentPlacement(geo, aweme: aweme, enabled: stacksLandscapeComments,
                                       showsCaption: showsCaption, usesCompactPanel: stacksLandscapeComments)
            : nil
        let layout = DYCommentPaneMetrics(geo, isPresented: !showSearch && (showsAuthorPane || (showComments && placement == nil)),
                                          allowsResident: !showSearch && !isLive,
                                          paneFraction: showsAuthorPane ? 0.5 : nil,
                                          keepsSideBySide: showsAuthorPane && (authorPane?.workOpen ?? false))
        let w = geo.size.width, h = geo.size.height
        // 只在竖屏半折叠（上视频下评论）且下半屏是评论时；书本式左右分、作者页、直播都不变
        let padLayout = layout.resident && layout.showsPane && !layout.sideBySide && !showsAuthorPane && !authorOpen
        // 竖屏半折叠的完整状态：上下分 + 弹键盘后的「小电脑」左右分。键盘只是半折叠里的临时形态，
        // 不能当成离开/重新进入半折叠——否则收键盘那一下会把评论区重置成触控板
        let halfFold = padLayout || (layout.keyboardSplit && !showsAuthorPane && !authorOpen)
        // 刷到直播间（aweme == nil 且有 onLiveTap）：没有评论，直接是触控板，不能让下半屏黑着卡住
        let liveHere = aweme == nil && onLiveTap != nil
        let padActive = padLayout && ((padShown && aweme != nil) || liveHere)

        return ZStack(alignment: .topLeading) {
            feed()
                .environment(\.dyTouchpadEngaged, padActive)
                // 分页器自己 ignoresSafeArea()，键盘把可布局区压矮后它照样伸到屏幕底（页高=滚动高度，翻页才对得齐），
                // 视频却按整屏居中、下半截被键盘盖住。只传「键盘盖住多高」，每页内容压在键盘上方居中（只改参数不换结构）
                .environment(\.dyPagerKeyboardOverlap, layout.keyboardSplit ? geo.safeAreaInsets.bottom : 0)
                // 弹键盘只换宽不换页高：滚动位置原地不动，不会和过渡动画抢位置（上下抽动）
                .environment(\.dyPagerHoldsPageHeight, layout.keyboardSplit)
                .frame(width: layout.videoSize.width, height: layout.videoSize.height, alignment: .topLeading)
                // 半折叠弹键盘不切这个开关：它一变，播放器的遮罩（DDOptionalMask）就换一种写法，
                // 画面层整块拆掉重建，键盘一弹一收视频就闪一下。键盘分屏时视频照样被下面的 DDClipIf 裁在左栏里。
                .environment(\.dyRestrictsPlaybackToPane, layout.showsPane && layout.sideBySide && !layout.keyboardSplit)
                // 侧栏评论时视频区要裁边：播放器的黑边填充底会铺满整屏宽，盖住右侧评论栏
                .modifier(DDClipIf(on: layout.showsPane && layout.sideBySide))
            if layout.showsPane {
                Group {
                    if showsAuthorPane {
                        author()
                            .padding(.trailing, layout.trailingInset)
                    } else if let cur = aweme {
                        // 上下半折叠：关闭=最小化回触控板；书本式/常驻面板关闭入口为空，避免死操作；
                        // 非半折叠的底部面板才允许真正关闭评论。
                        let closeComments: (() -> Void)? = showsCaption || layout.resident ? (padLayout ? {
                            padTimer?.cancel()
                            withAnimation(.easeInOut(duration: 0.25)) { padShown = true }
                        } : nil) : { showComments = false }
                        DYCommentPanel(bridge: bridge, aweme: cur,
                                       onClose: closeComments,
                                       fillsPane: true,
                                       trailingInset: horizontalCommentStatus ? geo.safeAreaInsets.trailing : layout.trailingInset,
                                       horizontalStatus: horizontalCommentStatus)
                            .id(cur.id)
                            // 面板被触控板盖住时让输入框交出焦点（见 DYCommentPanel），下次叫回评论不会自己弹键盘
                            .environment(\.dyTouchpadEngaged, padActive)
                            .opacity(padActive ? 0 : 1)
                            .allowsHitTesting(!padActive)
                            .accessibilityHidden(padActive)
                            .background(DYTouchSniffer { lastTouch = Date() })
                    } else {
                        // 刷到直播间：没有评论。⚠️ 这里不能空着——空 Group 上挂的 frame / overlay（触控板）整块不渲染，
                        Color.black
                    }
                }
                .padding(.top, !DYDuoMetrics.isDuoHardware && layout.sideBySide ? DYDuoMetrics.windowSafeTop : 0)
                .frame(width: layout.paneSize.width, height: layout.paneSize.height)
                .clipped()
                // 触控板压在评论上面、倒影下面：桌面倒影照样投在黑底上（不重复挂第二层投光）
                .overlay {
                    if padActive {
                        DYTouchpadPane(onTap: {
                            if liveHere { DYLiveModel.log("DDTOUCHPAD tap → 进直播间"); onLiveTap?(); return }
                            if aweme?.images.isEmpty == false { DYTouchpadLink.shared.gallery?.togglePause() }
                            else { DYTouchpadLink.shared.player?.togglePlay() }
                        }, onPage: onPage, hint: liveHere ? "轻点进入直播间" : nil, danmakuTopInset: liveHere ? 16 : 68)
                        .transition(.opacity)
                    }
                }
                // 半折叠上下分：作者信息条放在触控区左下。必须排在触控板 overlay 之后：
                // 触控板最底层是一整块 Color.black，信息条挂在它前面会被整个盖住。
                // 直播间没有作品标题，不画。
                .overlay(alignment: .bottomLeading) {
                    if padActive, !liveHere, let cur = aweme, !showsCaption {
                        DYHalfFoldInfoStrip(aweme: cur)
                            .background(.ultraThinMaterial.opacity(0.92), in: .rect(cornerRadius: 14))
                            .padding(.leading, 14)
                            .padding(.trailing, 76 + layout.trailingInset)
                            .padding(.bottom, 14)
                    }
                }
                .animation(.easeInOut(duration: 0.35), value: padActive)
                .overlay(alignment: .leading) {
                    if layout.sideBySide { Color(uiColor: .separator).frame(width: 0.5) }
                }
                .padding(.leading, layout.paneOrigin.x)
                .padding(.top, layout.paneOrigin.y)
            }
            // 半折叠弹键盘：Duo 的键盘只画在折痕以下，系统报的键盘区从可布局区底边就开始了，
            // 中间这条空带会露出底下的黑。垫一块和评论区同色的底（只在键盘区里，被键盘盖住的部分看不见），
            // 看上去就是键盘铺满了下半屏。一弹键盘就整块铺上、不做动画：下半屏原本就是这个颜色的评论区，
            // 键盘升起的这一下不会先闪黑
            if layout.keyboardSplit {
                DYCommentPanel.paneFill
                    .frame(width: w + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                           height: geo.safeAreaInsets.bottom)
                    .offset(x: -geo.safeAreaInsets.leading, y: h)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .overlayPreferenceValue(DYTouchpadActionsKey.self, alignment: .topLeading) { actions in
            if padActive, let actions, actions.id == aweme?.id {
                actions.view
                    .fixedSize()
                    .padding(.trailing, 12 + layout.trailingInset)
                    .frame(width: layout.paneSize.width, height: layout.paneSize.height, alignment: .trailing)
                    .padding(.leading, layout.paneOrigin.x)
                    .padding(.top, layout.paneOrigin.y)
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("douyin.touchpad.rail")
            }
        }
        .onChange(of: layout.resident, initial: true) { _, resident in
            onLayout(resident, layout.resident && layout.sideBySide)
        }
        .onChange(of: layout.resident && layout.sideBySide, initial: true) { _, bookFold in
            onLayout(layout.resident, bookFold)
        }
        // 折成半折叠直接是触控板，点了才出评论；评论 4 秒没碰再回触控板。换视频不复位
        // 键盘弹出/收起只在 halfFold 内部切换（上下分 ↔ 小电脑），不复位触控板
        .onChange(of: halfFold, initial: true) { _, on in
            DYLiveModel.log("DDTOUCHPAD layout=\(on ? "半折叠" : "其他")")
            padTimer?.cancel()
            padShown = on
        }
        .onChange(of: layout.keyboardSplit) { _, split in
            DYLiveModel.log("DDHALFKB split=\(split ? 1 : 0) geo=\(Int(w))x\(Int(h)) safeB=\(Int(geo.safeAreaInsets.bottom)) video=\(Int(layout.videoSize.width))x\(Int(layout.videoSize.height)) pane=\(Int(layout.paneSize.width))x\(Int(layout.paneSize.height))")
        }
        // 评论键在 feed 层：把「叫回评论」和当前状态共享出去（关闭按钮=最小化后的闭环）
        .onChange(of: padActive, initial: true) { _, active in
            DYHalfFoldPad.shared.engaged = active
            DYHalfFoldPad.shared.reopen = {
                // 常驻面板不依赖 showComments，但三态闭环会读它；叫回时回填，避免第一次手动最小化落空
                if !showComments { showComments = true }
                withAnimation(.easeInOut(duration: 0.25)) { padShown = false }
                lastTouch = Date()
                armPad()
            }
        }
        .onChange(of: padLayout, initial: true) { _, on in
            DYHalfFoldPad.shared.padLayoutLive = on
            DYHalfFoldPad.shared.minimize = on ? {
                padTimer?.cancel()
                withAnimation(.easeInOut(duration: 0.25)) { padShown = true }
            } : {}
        }
        .onDisappear {
            DYHalfFoldPad.shared.engaged = false
            DYHalfFoldPad.shared.padLayoutLive = false
            DYHalfFoldPad.shared.reopen = {}
            DYHalfFoldPad.shared.minimize = {}
        }
        // 从直播间划回视频：保持触控板
        .onChange(of: liveHere) { _, live in
            if live, padLayout { padTimer?.cancel(); padShown = true }
        }
        // 点了右侧菜单的评论键（它是 toggle）：不管开关往哪边变，都回到评论
        .onChange(of: showComments) { _, _ in
            if padShown, padLayout { withAnimation(.easeInOut(duration: 0.25)) { padShown = false }; lastTouch = Date(); armPad() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
            lastTouch = Date()
        }
        .background((layout.resident ? Color.black : theme.media.strongScrim.color(for: scheme)).ignoresSafeArea())
        .animation(showSearch ? nil : .snappy, value: layout.resident)
        .animation(!showSearch && layout.sideBySide ? .snappy : nil, value: showComments)
        .animation(showSearch ? nil : .snappy, value: authorPane?.id)
        .modifier(DYInlineCommentOverlay(placement: placement, bridge: bridge, aweme: aweme,
                                         sheetVideoFrame: DYInlineCommentPlacement.sheetVideoFrame(
                                            geo, aweme: aweme,
                                            sheetShown: !showSearch && showComments && placement == nil && !layout.sideBySide && !layout.resident),
                                         onClose: { showComments = false }))
        .dyBottomSheet(isPresented: Binding(
            get: { !showSearch && showComments && placement == nil && !layout.sideBySide && !layout.resident },
            set: { if placement == nil && !(authorPane?.supportsSidePanel ?? false) && !layout.resident { showComments = $0 } }
        ), kind: .comments, hidesStatusBar: hidesCommentStatus) {
            if let cur = aweme {
                DYCommentSheet(bridge: bridge, aweme: cur, onClose: { showComments = false })
            }
        }
    }
}

extension DYCommentStage {
    /// 重新计时：评论区 4 秒没人碰、没在打字 / 写回复 → 淡成触控板。每 0.5 秒看一次，不靠「按下 / 抬起」配对
    fileprivate func armPad() {
        padTimer?.cancel()
        let armed = Date()
        padTimer = Task { @MainActor in
            var lastReason = ""
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                let idle = Date().timeIntervalSince(max(armed, lastTouch))
                let reason = keyboardUp ? "键盘弹着" : DYTouchpadHold.shared.composing ? "正在回复" : idle < Self.padDelay ? "" : "ok"
                if reason == "ok" {
                    withAnimation(.easeInOut(duration: 0.35)) { padShown = true }
                    DYLiveModel.log("DDTOUCHPAD on（评论 \(Int(Self.padDelay)) 秒没动）")
                    return
                }
                if !reason.isEmpty, reason != lastReason { DYLiveModel.log("DDTOUCHPAD 先不切：\(reason)") }
                lastReason = reason
            }
        }
    }
}

extension DYCommentStage where Author == EmptyView {
    init(geo: GeometryProxy, bridge: DouyinBridge, aweme: DYAweme?, showComments: Binding<Bool>,
         showSearch: Bool, isLive: Bool, stacksLandscapeComments: Bool,
         hidesCommentStatus: Bool, horizontalCommentStatus: Bool,
         onPage: ((Int) -> Void)? = nil,
         onLiveTap: (() -> Void)? = nil,
         @ViewBuilder feed: @escaping () -> Feed,
         onLayout: @escaping (_ resident: Bool, _ bookFold: Bool) -> Void = { _, _ in }) {
        self.init(geo: geo, bridge: bridge, aweme: aweme, showComments: showComments, showSearch: showSearch,
                  isLive: isLive, stacksLandscapeComments: stacksLandscapeComments,
                  hidesCommentStatus: hidesCommentStatus, horizontalCommentStatus: horizontalCommentStatus,
                  onPage: onPage, onLiveTap: onLiveTap, feed: feed, author: { EmptyView() }, onLayout: onLayout)
    }
}

extension EnvironmentValues {
    /// 评论打开（默认 / 简洁 / 极简）：视频页上的按钮和信息收起
    @Entry var dyCommentsOpen = false
    /// 侧栏评论打开时限制画面和环境光的安全区扩展，保持播放器视图身份。
    @Entry var dyRestrictsPlaybackToPane = false
    /// 竖屏半折叠弹键盘：键盘盖住分页器底部的高度（0 = 没盖）。分页器页高不变，只把每页内容收到键盘上方。
    /// 参数切换，不换成另一种视图，避免重建播放器。
    @Entry var dyPagerKeyboardOverlap: CGFloat = 0
    /// 竖屏半折叠弹键盘：分页器页高沿用弹键盘前的值（滚动位置不用按新页高重排）。
    @Entry var dyPagerHoldsPageHeight = false
}

/// 侧栏评论时把视频区裁到自己的框内（环境光底铺满整屏会盖住右侧评论栏，dd405e6 拿掉后评论纯黑）。
///
/// 裁剪**一直挂着、视图类型不变**：以前写成 `if on { content.clipped() } else { content }`，两个分支是两种视图，
/// Duo 内屏横屏一开关评论 SwiftUI 就把整块视频连播放器拆掉重建 → 从头播。
/// 关评论时裁剪框只往外放 200pt（盖住安全区就够）。**别放到几万点**：95ef04d 用 ±100000 的超大裁剪，
/// 真机评论区黑屏（渲染不了那么大的遮罩），已回滚。
struct DDClipIf: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.clipShape(DDPaneClipShape(on: on))
    }
}

/// 开评论时只裁左右（别盖住右侧评论栏），上下照样外扩：环境光要铺到屏幕最底边，
/// 否则底部手势条那一截露出页面底色。
private struct DDPaneClipShape: Shape {
    let on: Bool
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: on ? 0 : -200, dy: -200))
    }
}

/// 触控板左下角的作者与标题。视频进度只属于当前作品，图集不显示视频进度。
private struct DYHalfFoldInfoStrip: View {
    let aweme: DYAweme
    @Environment(\.dyOpenCommentAuthor) private var openAuthor
    @ObservedObject private var railProgress = DDRailProgress.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if let sec = aweme.author.secUid, !sec.isEmpty { openAuthor?(aweme.author) }
                } label: {
                    HStack(spacing: 8) {
                        CachedAsyncImage(url: aweme.author.avatar.flatMap(URL.init(string:))) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.primary.opacity(0.12) }
                        .frame(width: 26, height: 26).clipShape(Circle())
                        Text("@" + aweme.author.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(.themeTextPrimary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("douyin.halffold.author")
                Spacer(minLength: 0)
            }
            if !aweme.desc.isEmpty {
                Text(aweme.desc).font(.caption).foregroundStyle(.themeTextSecondary).lineLimit(1)
                    .accessibilityIdentifier("douyin.halffold.title")
            }
            if aweme.images.isEmpty {
                let fraction = railProgress.ownerID == aweme.id ? railProgress.fraction : 0
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(Color.white.opacity(0.75))
                            .frame(width: max(0, geo.size.width * fraction))
                    }
                }
                .frame(height: 2.5)
                .accessibilityIdentifier("douyin.halffold.progress")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
