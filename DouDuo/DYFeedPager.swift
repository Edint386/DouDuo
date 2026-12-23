import SwiftUI

struct DYFeedPager<Page: View>: View {
    let items: [DYAweme]
    @Binding var currentID: String?
    @Binding var scrollID: String?
    @Binding var userScrolling: Bool
    @Binding var scrollEndTask: Task<Void, Never>?
    var pageAxes: Axis.Set = .vertical
    /// 第二个参数 = 这一条是不是当前条，用分页器自己读到的 currentID 算。
    @ViewBuilder let page: (DYAweme, Bool) -> Page

    @State private var mounted: [String] = []
    @State private var shiftTask: Task<Void, Never>?
    @State private var jumpToken = 0
    @State private var scrollMoving = false
    @State private var hideTask: Task<Void, Never>?
    static var shiftDelay: TimeInterval { 0.3 }
    /// 竖屏半折叠弹键盘时，键盘盖住分页器底部多高（见 DYCommentStage）
    @Environment(\.dyPagerKeyboardOverlap) private var keyboardOverlap
    /// 竖屏半折叠弹键盘：页高沿用弹键盘前的值（见 DYCommentStage）
    @Environment(\.dyPagerHoldsPageHeight) private var holdsPageHeight
    /// 不锁页高时一直跟着外框走；锁住的那一刻停在弹键盘前的页高
    @State private var heldPageHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let natural = max(geo.size.height, 1)
            // 页高（翻页步长）必须等于滚动视图高度。半折叠弹键盘时外框会伸到屏幕底，页高要是跟着从半屏变整屏，
            // 滚动位置就得按新页高整体挪（刷到第 66 条要挪 3 万多 pt），和过渡动画对不齐，画面上下抽一下。
            // 所以弹键盘时锁住原页高，滚动视图也钉成这个高：滚动位置原地不动，每页内容只是变窄、收到键盘上方。
            let h = holdsPageHeight && heldPageHeight > 1 ? heldPageHeight : natural
            let contentH = max(min(h, geo.size.height - keyboardOverlap), 1)
            ScrollView(.vertical) {
                ZStack(alignment: .top) {
                    Color.clear.frame(width: geo.size.width, height: h * CGFloat(max(items.count, 1)))
                    ForEach(slots, id: \.item.id) { slot in
                        Group {
                            if slot.mounted {
                                page(slot.item, slot.item.id == currentID)
                            } else {
                                DYPagerPlaceholder(item: slot.item, showsCover: true)
                            }
                        }
                        .frame(width: geo.size.width, height: contentH)
                        .frame(width: geo.size.width, height: h, alignment: .top)
                        .clipped()
                        .opacity(slot.item.id == currentID || scrollMoving || userScrolling ? 1 : 0)
                        .offset(y: CGFloat(slot.index) * h)
                        .id(slot.item.id)
                    }
                }
                .frame(width: geo.size.width, height: h * CGFloat(max(items.count, 1)), alignment: .top)
                .background(DYPagingSpeedBridge(ids: items.map(\.id), currentID: $currentID, jumpToken: jumpToken))
            }
            .onScrollPhaseChange { _, phase in
                hideTask?.cancel()
                if phase != .idle {
                    if !scrollMoving { scrollMoving = true }
                } else {
                    hideTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        guard !Task.isCancelled else { return }
                        scrollMoving = false
                    }
                }
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always)
            .ignoresSafeArea()
            .frame(height: h, alignment: .top)
            // 锁页高期间不更新；解锁后马上跟回外框
            .onChange(of: holdsPageHeight ? -1 : natural, initial: true) { _, v in
                if v > 0, v != heldPageHeight { heldPageHeight = v }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .ignoresSafeArea()
        .simultaneousGesture(DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                scrollEndTask?.cancel()
                if !userScrolling { userScrolling = true }
            }
            .onEnded { _ in
                scrollEndTask = Task {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled else { return }
                    userScrolling = false
                }
            })
        .onAppear {
            scrollID = currentID
            if let id = currentID { DDAudioFloor.commit(id, via: "appear") }
            mounted = window(around: currentID)
            jumpToken &+= 1
        }
        .onChange(of: currentID) { _, id in
            if let id { DDAudioFloor.commit(id, via: "current") }
            if let id, !mounted.contains(id) { mounted.append(id) }
            scheduleShift()
            jumpToken &+= 1
        }
        .onChange(of: items.map(\.id)) { _, _ in
            if let id = currentID, !mounted.contains(id) { mounted.append(id) }
            scheduleShift()
            jumpToken &+= 1
        }
        .onChange(of: scrollID) { _, id in
            guard let id, id == currentID else { return }
            jumpToken &+= 1
        }
    }

    private struct Slot { let item: DYAweme; let index: Int; let mounted: Bool }

    private var slots: [Slot] {
        guard let id = currentID, let i = items.firstIndex(where: { $0.id == id }) else {
            return items.prefix(2).enumerated().map { Slot(item: $1, index: $0, mounted: mounted.contains($1.id)) }
        }
        let lo = max(0, i - 2), hi = min(items.count - 1, i + 2)
        guard lo <= hi else { return [] }
        return (lo...hi).map { k in
            let it = items[k]
            return Slot(item: it, index: k, mounted: k == i || mounted.contains(it.id))
        }
    }

    private func window(around id: String?) -> [String] {
        guard let id, let i = items.firstIndex(where: { $0.id == id }) else { return items.prefix(2).map(\.id) }
        return items[max(0, i - 1)...min(items.count - 1, i + 1)].map(\.id)
    }

    private func scheduleShift() {
        shiftTask?.cancel()
        shiftTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.shiftDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let next = window(around: currentID)
            if next != mounted { mounted = next }
        }
    }
}
