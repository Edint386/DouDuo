import SwiftUI
import UIKit

/// 抖音表情包：displayName（"[微笑]"）→ UIImage。
/// 评论里出现 [微笑] 这种文本时，渲染成官方表情图，跟抖音一致。
@MainActor
final class DYEmojiStore: ObservableObject {
    static let shared = DYEmojiStore()
    @Published private(set) var images: [String: UIImage] = [:]
    /// 官方表情顺序（表情面板按这个排）
    @Published private(set) var names: [String] = []
    private var started = false

    func load(bridge: DouyinBridge) async {
        guard !started else { return }
        started = true
        let list = await bridge.emojiList()
        guard !list.isEmpty else { started = false; return }
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for e in list {
                guard let s = e.url, let u = URL(string: s) else { continue }
                group.addTask {
                    guard let (d, _) = try? await URLSession.shared.data(from: u),
                          let img = UIImage(data: d) else { return (e.displayName, nil) }
                    // 缩到正文行高大小（20pt）：Text 里内联图片不会自动缩放，原图直接塞会撑大整行
                    return (e.displayName, Self.scaled(img, toSide: 20))
                }
            }
            for await (name, img) in group {
                if let img { images[name] = img }
            }
        }
        names = list.map(\.displayName).filter { images[$0] != nil }
    }

    /// 等比缩放到指定边长（pt），供 Text 内联使用
    nonisolated static func scaled(_ img: UIImage, toSide side: CGFloat) -> UIImage {
        let ratio = min(side / max(img.size.width, 1), side / max(img.size.height, 1))
        let size = CGSize(width: max(1, img.size.width * ratio), height: max(1, img.size.height * ratio))
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 把 "好[微笑]的" 拼成带表情图的 Text
    func rich(_ s: String) -> Text {
        var out = Text("")
        var buf = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "[", let close = s[i...].firstIndex(of: "]"), s.distance(from: i, to: close) <= 14 {
                let name = String(s[i...close])
                if let img = images[name] {
                    if !buf.isEmpty { out = out + Text(buf); buf = "" }
                    out = out + Text(Image(uiImage: img)).baselineOffset(0)
                    i = s.index(after: close)
                    continue
                }
            }
            buf.append(s[i])
            i = s.index(after: i)
        }
        if !buf.isEmpty { out = out + Text(buf) }
        return out
    }

    func inlineImage(_ key: URL, badge: DYLiveBadge, height: Double) -> UIImage? {
        guard let source = ImageCache.shared.memoryCached(key) else { return nil }
        let side = CGFloat(height)
        if !badge.isStarGuard {
            return Self.scaled(source, toSide: side)
        }
        guard let backgroundURL = badge.backgroundURL.flatMap(URL.init(string:)),
              let background = ImageCache.shared.memoryCached(backgroundURL) else { return nil }
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let textWidth = (badge.clubName as NSString).size(withAttributes: [.font: font]).width
        let badgeHeight = side * 0.9
        let badgeWidth = badgeHeight * 2
        let horizontalPadding = side * 0.18
        let width = badgeWidth + horizontalPadding * 2 + textWidth
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: side), format: format).image { _ in
            let frame = CGRect(x: 0, y: 0, width: width, height: side)
            background.draw(in: frame)
            Self.scaled(source, toSide: badgeHeight)
                .draw(at: CGPoint(x: horizontalPadding, y: (side - badgeHeight) / 2))
            (badge.clubName as NSString).draw(
                at: CGPoint(x: badgeWidth + horizontalPadding * 1.5, y: (side - font.lineHeight) / 2),
                withAttributes: [.font: font, .foregroundColor: UIColor.white]
            )
        }
    }
}
