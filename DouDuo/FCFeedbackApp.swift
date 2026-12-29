import SwiftUI

/// 反馈中心在抖多里的配置：名称 / 颜色 / 日志（FCFeedback.swift 是两个 App 共用的，别在那里写 App 专属的东西）
enum FCFeedbackApp {
    static let name = "抖多"
    /// 官网反馈接口的项目名
    static let project = "DouDuo"

    // 跟随亮 / 暗外观：系统语义色 + App 主色
    static var background: Color { .ddBackground }
    static var surface: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    static var surfaceHigh: Color { Color(uiColor: .tertiarySystemFill) }
    static var accent: Color { DDTheme().accent.light }
    static var onAccent: Color { .white }
    static var textPrimary: Color { .primary }
    static var textSecondary: Color { .secondary }
    static var textTertiary: Color { Color(uiColor: .tertiaryLabel) }
    static var radius: CGFloat { 10 }

    static func log(_ s: String) { DYLiveModel.log(s) }
    static var logURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ddlog.txt") }
    static var logSize: Int? {
        let n = ((try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size]) as? NSNumber)?.intValue ?? 0
        return n > 0 ? n : nil
    }

    /// 上传前把用户名换成代号（只处理用户名类信息，播放内容本身公开，不改）。
    /// 已知的：本机存过的账号昵称、日志里 name=/nick=/me= 后面的值、「登录成功 <昵称>」、关注列表 first= 里的作者名。
    @MainActor static func scrubLog(_ d: Data) -> Data? {
        guard var s = String(data: d, encoding: .utf8) else { return nil }
        // 先处理字段，避免单字昵称（D、a 等）替换掉 DDCHAT、name= 等标记。
        let rules: [(String, String)] = [
            (#"((?:DDCHAT tick=|DDFOLLOW |关注 ok )[^\n]*?first=)[^\n]+"#, "$1<已隐藏>"),
            (#"(登录成功 )[^\n]+"#, "$1<用户>"),
            (#"((?:^|\s)(?:name|nick|nickname|me|author)=)[^\n]*?(?=\s+\w+=|$)"#, "$1<用户>"),
        ]
        for (p, r) in rules {
            guard let re = try? NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) else { return nil }
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: r)
        }
        var names = DYAccountStore.shared.accounts.map(\.name)
        names = names.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        for (i, n) in names.enumerated() { s = s.replacingOccurrences(of: n, with: "<账号\(i + 1)>") }
        return Data(s.utf8)
    }
}
