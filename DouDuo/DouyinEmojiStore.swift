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
                    // 先裁掉四周透明边，再缩到正文一行里放得下的大小：原图四周有留白，
                    // 连留白一起缩放会让表情看起来偏小；太高的会把这一行撑高
                    let box = CGSize(width: 16, height: DYInlineImage.maxHeight)
                    return (e.displayName, Self.scaled(Self.trimmed(img), toFit: box))
                }
            }
            for await (name, img) in group {
                if let img { images[name] = img }
            }
        }
        names = list.map(\.displayName).filter { images[$0] != nil }
    }

    /// 裁掉四周全透明的边。先把图画进固定排列（RGBA、每通道 8 位）的画布再看透明度：
    /// 直接读原图字节就得自己分辨 RGBA / BGRA / ARGB 等排列，认错了会把颜色当成透明度。
    nonisolated static func trimmed(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return img }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return img }
        // 画布内存里第 0 行就是图片最上面一行，和 cropping(to:) 用的坐标一致
        var loX = w, hiX = -1, loY = h, hiY = -1
        for y in 0..<h {
            let row = y * w * 4
            for x in 0..<w where px[row + x * 4 + 3] > 8 {
                loX = min(loX, x); hiX = max(hiX, x); loY = min(loY, y); hiY = max(hiY, y)
            }
        }
        guard hiX >= 0, loX > 0 || hiX < w - 1 || loY > 0 || hiY < h - 1 else { return img }
        let rect = CGRect(x: loX, y: loY, width: hiX - loX + 1, height: hiY - loY + 1)
        guard let cut = cg.cropping(to: rect) else { return img }
        return UIImage(cgImage: cut, scale: img.scale, orientation: img.imageOrientation)
    }

    /// 等比缩放到最长边等于 side（pt）
    nonisolated static func scaled(_ img: UIImage, toSide side: CGFloat) -> UIImage {
        scaled(img, toFit: CGSize(width: side, height: side))
    }

    /// 等比缩放到正好放进 box（pt）：宽或高有一边贴边
    nonisolated static func scaled(_ img: UIImage, toFit box: CGSize) -> UIImage {
        let ratio = min(box.width / max(img.size.width, 1), box.height / max(img.size.height, 1))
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
                    out = out + DYInlineImage.text(img)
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

}

/// 把图片当成一个「字」嵌进 15pt 的正文里。表情和普通评论开头的徽章都走这里，
/// 所以它们和汉字对准的是同一条中线，不会各对各的。
enum DYInlineImage {
    /// 图片中心要抬到基线上方多高才和 15pt 汉字的中线齐平。
    /// Mac 离屏量出来是 4.95pt；装到 iPhone 上实测图片整体偏低：等级牌低约 0.4pt、
    /// 粉丝牌和表情低约 0.8pt（@3x 截图 1–3px），按真机折中再抬 0.6pt
    static let textCenter: CGFloat = 5.55
    /// 图片比这更高，就会把这一行撑高、把文字往下挤（离屏实测 15pt 以内不会）
    static let maxHeight: CGFloat = 15

    static func text(_ img: UIImage, pointSize: CGFloat = 15) -> Text {
        // baselineOffset 正值往上抬：把图片中心抬到汉字中心。
        // 图片这一小段用 1pt 字号：否则这段自己的 15pt 字体也跟着往下挪，会把行撑高约 1.7pt
        Text(Image(uiImage: img))
            .font(.system(size: 1))
            .baselineOffset(textCenter * pointSize / 15 - img.size.height / 2)
    }
}
