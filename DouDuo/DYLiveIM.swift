import Foundation
#if canImport(Compression)
import Compression
#endif

/// 直播间弹幕的数据层：直播间网页自己连 WebSocket / 拉 im/fetch（签名跟着官方走），
/// 我们在网页里只截下它收到的原始字节（见 DYLiveChat.imHookJS），在这里解 gzip + protobuf，
/// 按消息类型原生显示：文字弹幕、表情、礼物（带礼物图）、进场、点赞、关注 / 分享、下播。
/// 以前是每秒抓一次页面渲染出来的文字：只有文字、还要等页面渲染。
///
/// 只依赖 Foundation，便于脚本单测（scripts/test_live_im.py）。

// MARK: - 无 schema 的 protobuf 读取

enum DYLivePB {
    typealias Fields = [Int: [Value]]
    enum Value {
        case int(UInt64)
        case bytes(Data)
        var int: UInt64? { if case .int(let v) = self { return v }; return nil }
        var data: Data? { if case .bytes(let d) = self { return d }; return nil }
    }

    static func decode(_ d: Data) -> Fields? {
        let b = [UInt8](d)
        var out: Fields = [:]
        var i = 0
        func varint() -> UInt64? {
            var shift: UInt64 = 0, v: UInt64 = 0
            while i < b.count, shift <= 63 {
                let x = b[i]; i += 1
                v |= UInt64(x & 0x7f) << shift
                if x & 0x80 == 0 { return v }
                shift += 7
            }
            return nil
        }
        while i < b.count {
            guard let key = varint() else { return nil }
            let n = Int(key >> 3), wire = key & 7
            guard n > 0 else { return nil }
            switch wire {
            case 0: guard let v = varint() else { return nil }; out[n, default: []].append(.int(v))
            case 1: guard i + 8 <= b.count else { return nil }; out[n, default: []].append(.bytes(Data(b[i..<i + 8]))); i += 8
            case 2:
                guard let len = varint(), len <= UInt64(b.count - i) else { return nil }
                out[n, default: []].append(.bytes(Data(b[i..<i + Int(len)]))); i += Int(len)
            case 5: guard i + 4 <= b.count else { return nil }; out[n, default: []].append(.bytes(Data(b[i..<i + 4]))); i += 4
            default: return nil
            }
        }
        return out
    }

    /// 只描述结构（字段号:类型/长度），不含内容，供日志定位字段
    static func shape(_ d: Data, depth: Int = 0) -> String {
        guard let f = decode(d) else { return "?\(d.count)" }
        return f.keys.sorted().map { k in
            let v = f[k]!.first!
            if let x = v.int { return "\(k)=\(x < 100_000 ? String(x) : "big")\(f[k]!.count > 1 ? "×\(f[k]!.count)" : "")" }
            let data = v.data ?? Data()
            if depth < 1, data.count > 1, decode(data) != nil, String(data: data, encoding: .utf8) == nil {
                return "\(k):{\(shape(data, depth: depth + 1))}"
            }
            return "\(k):b\(data.count)\(f[k]!.count > 1 ? "×\(f[k]!.count)" : "")"
        }.joined(separator: ",")
    }
}

extension DYLivePB.Fields {
    func int(_ n: Int) -> UInt64 { self[n]?.first?.int ?? 0 }
    func data(_ n: Int) -> Data? { self[n]?.first?.data }
    func string(_ n: Int) -> String { data(n).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    func sub(_ n: Int) -> DYLivePB.Fields? { data(n).flatMap(DYLivePB.decode) }
    func subs(_ n: Int) -> [DYLivePB.Fields] { (self[n] ?? []).compactMap { $0.data.flatMap(DYLivePB.decode) } }
}

// MARK: - gzip

enum DYGzip {
    static func isGzip(_ d: Data) -> Bool { d.count > 18 && d[d.startIndex] == 0x1f && d[d.startIndex + 1] == 0x8b }

    /// 解 gzip（RFC 1952）：跳过头部，剩下的原始 deflate 交给系统 Compression（COMPRESSION_ZLIB 就是原始 deflate）
    static func inflate(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 { guard i + 2 <= b.count else { return nil }; i += 2 + Int(b[i]) | Int(b[i + 1]) << 8 }
        if flags & 0x08 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 0x10 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 0x02 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        let isize = Int(b[b.count - 4]) | Int(b[b.count - 3]) << 8 | Int(b[b.count - 2]) << 16 | Int(b[b.count - 1]) << 24
        let deflated = Array(b[i..<(b.count - 8)])
        #if canImport(Compression)
        var capacity = max(isize, deflated.count * 4, 1024)
        for _ in 0..<4 {
            var out = [UInt8](repeating: 0, count: capacity)
            let n = compression_decode_buffer(&out, capacity, deflated, deflated.count, nil, COMPRESSION_ZLIB)
            if n > 0, n < capacity || n == isize { return Data(out[0..<n]) }
            capacity *= 4
        }
        #endif
        return nil
    }
}

// MARK: - 消息

/// 用户名前的小徽章（荣誉等级 / 粉丝团 / 管理等），官方下发的图片。
struct DYLiveBadge: Equatable, Hashable {
    var url: String
    /// 仅星守护粉丝团徽章（imageType 51 且 URL 含 star_guard）有值，写在徽章自带的金色胶囊上
    var clubName: String = ""
    /// 服务端没有给结构化的“星守护”字段，只能按官方图片 URL 识别；
    /// 若 CDN 路径改版，失效表现是星守护退化成普通粉丝团徽章、不再写团名，不会崩溃。
    var isStarGuard: Bool { url.contains("star_guard") }
    /// 徽章按这个高度画；普通评论里画好后还会裁掉四周透明边，实际图案约 14pt，放进 15pt 字的一行
    var displayHeight: Double { 17 }
}

/// 直播间头部要的状态：本场点赞、在线人数、前三名观众头像。只更新收到的那几项。
struct DYLiveRoomStats: Equatable {
    var likeTotal: Int? = nil
    var online: Int? = nil
    var topViewers: [String]? = nil

    var isEmpty: Bool { likeTotal == nil && online == nil && topViewers == nil }

    mutating func apply(_ u: DYLiveRoomStats) {
        if let v = u.likeTotal { likeTotal = max(v, likeTotal ?? 0) }   // 点赞只增不减（乱序的旧帧不能把数字拉回去）
        if let v = u.online { online = v }
        if let v = u.topViewers { topViewers = v }
    }

    /// 官方写法：一万以下原数，以上「1.2万」
    static func short(_ n: Int) -> String {
        guard n >= 10_000 else { return String(n) }
        let w = Double(n) / 10_000
        let s = w >= 100 ? String(format: "%.0f", w) : String(format: "%.1f", w)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "万"
    }
}

/// 一条直播间消息（界面用）
struct DYLiveIMEvent: Equatable, Identifiable {
    enum Kind: String, Equatable { case chat, emoji, gift, member, like, social, ended }
    var id: String              // 服务端 msgId；礼物连击合并时用「人+礼物+组」做键
    var kind: Kind
    var user: String
    var text: String            // 弹幕原文（含 [表情] 代码）/ 系统消息文案
    var image: String? = nil    // 礼物图 / 大表情图
    var giftName: String = ""
    var count: Int = 0          // 礼物个数（连击累计）
    var badges: [DYLiveBadge] = []
}

enum DYLiveIM {
    /// 一帧网页收到的数据 → 消息列表。
    /// - ws：WebSocket 帧（PushFrame），payload 一般 gzip
    /// - fetch：im/fetch 回包（Response），可能 gzip
    static func events(fromFrame raw: Data, kind: String) -> (events: [DYLiveIMEvent], methods: [String], stats: DYLiveRoomStats) {
        var body = raw
        if kind == "ws" {
            guard let frame = DYLivePB.decode(raw), let payload = frame.data(8) else { return ([], [], .init()) }
            // payloadType（field 7）不是 msg 的（心跳 / ack）跳过
            let type = frame.string(7)
            if !type.isEmpty, type != "msg" { return ([], [], .init()) }
            body = payload
        }
        if DYGzip.isGzip(body) { guard let unzipped = DYGzip.inflate(body) else { return ([], [], .init()) }; body = unzipped }
        guard let response = DYLivePB.decode(body) else { return ([], [], .init()) }
        var out: [DYLiveIMEvent] = [], methods: [String] = [], stats = DYLiveRoomStats()
        for m in response.subs(1) {
            let method = m.string(1)
            methods.append(method)
            guard let payload = m.data(2), let p = DYLivePB.decode(payload) else { continue }
            if let e = event(method: method, msgID: m.int(3), p) { out.append(e) }
            if let u = roomStats(method: method, p) { stats.apply(u) }
        }
        return (out, methods, stats)
    }

    /// 头部状态（2026-11-28 真实数据核对过字段号）：
    /// - WebcastLikeMessage 3 = 本场点赞总数
    /// - WebcastRoomStatsMessage 5 / WebcastRoomUserSeqMessage 3 = 在线人数
    /// - WebcastRoomRankMessage 2 = 前几名观众，每项 1 是用户（9 头像）
    static func roomStats(method: String, _ p: DYLivePB.Fields) -> DYLiveRoomStats? {
        switch method {
        case "WebcastLikeMessage":
            let total = p.int(3)
            return total > 0 ? DYLiveRoomStats(likeTotal: Int(total)) : nil
        case "WebcastRoomStatsMessage":
            let n = p.int(5)
            return n > 0 ? DYLiveRoomStats(online: Int(n)) : nil
        case "WebcastRoomUserSeqMessage":
            let n = p.int(3)
            return n > 0 ? DYLiveRoomStats(online: Int(n)) : nil
        case "WebcastRoomRankMessage":
            let avatars = p.subs(2).compactMap { imageURL($0.sub(1)?.sub(9)) }
            return DYLiveRoomStats(topViewers: Array(avatars.prefix(3)))
        default:
            return nil
        }
    }

    /// 用户名前的徽章。抖音同时下发新旧两个列表：field 21 是旧列表，
    /// field 61 是新列表（官方网页在用）。有 61 就只用 61。
    ///
    /// imageType 含义（真机实测）：
    ///   1  = 荣誉等级牌（96x48）
    ///   51 = 粉丝团徽章（60x48，圆牌 + 等级数字）
    ///   7  = 粉丝团底条（150x48，半透明长条，给文字留位的底图）
    /// 7 和 51 是同一个粉丝团等级同时下发的两种图，只显示 51，否则每个
    /// 粉丝团成员前面都会多出一条透明黄色长条。
    static let fanBadgeType: UInt64 = 51
    static let fanStripType: UInt64 = 7
    static let maxBadges = 4

    /// 粉丝团名称缓存：主播 id → 名称。来源是 FansclubMessage 的加入文案
    /// （“恭喜 xx 成为第 N 名<粉丝团名>成员”），普通弹幕消息里不带名称。
    ///
    /// events() 在后台队列跑（热门直播间一秒几十条，并发多个队列块），
    /// 字典本身不是线程安全的，所以读写都要过锁。
    /// 有界 LRU 缓存：满了只淘汰最久未用的一批，不再一次性清空。
    /// 字典本身不保留顺序，这里单独维护 key 的插入顺序；数量只有几百，线性移除足够便宜。
    struct DYBoundedCache<Key: Hashable, Value> {
        private var values: [Key: Value] = [:]
        private var order: [Key] = []
        let capacity: Int

        init(capacity: Int) { self.capacity = max(1, capacity) }

        mutating func insert(_ value: Value, for key: Key) {
            order.removeAll { $0 == key }
            order.append(key)
            values[key] = value
            while order.count > capacity {
                let key = order.removeFirst()
                values.removeValue(forKey: key)
            }
        }

        mutating func value(for key: Key) -> Value? {
            guard let value = values[key] else { return nil }
            order.removeAll { $0 == key }
            order.append(key)
            return value
        }
        var count: Int { values.count }
    }

    private static var clubNames = DYBoundedCache<String, String>(capacity: 200)
    private static let clubNamesLock = NSLock()

    /// 从加入文案里取出粉丝团名：「…成为第123名南一枪成员」→「南一枪」。
    /// 服务端没有单独下发结构化团名，只能依赖这条中文文案；若文案改版，失效表现是团名悄悄为空，
    /// 徽章仍显示但不会写名字，不会崩溃。
    static func clubName(fromJoinText text: String) -> String? {
        guard let open = text.range(of: "成为第"), let close = text.range(of: "名", range: open.upperBound..<text.endIndex) else { return nil }
        let afterCount = close.upperBound
        guard let tail = text.range(of: "成员", range: afterCount..<text.endIndex) else { return nil }
        let name = String(text[afterCount..<tail.lowerBound])
        return name.isEmpty ? nil : name
    }

    static func rememberClub(name: String, anchor: String) {
        guard !anchor.isEmpty, anchor != "0", let name = clubName(fromJoinText: name) else { return }
        clubNamesLock.lock()
        defer { clubNamesLock.unlock() }
        if clubNames.value(for: anchor) != name { storeClub(name, for: anchor) }
    }

    /// 缓存上限：只留最近插入的 200 个主播；满了一个个淘汰最旧的，避免第 201 个把正在看的主播也一起清掉。
    private static func storeClub(_ name: String, for anchor: String) {
        clubNames.insert(name, for: anchor)
    }

    private static func lookupClub(_ anchor: String) -> String? {
        clubNamesLock.lock()
        defer { clubNamesLock.unlock() }
        return clubNames.value(for: anchor)
    }

    /// 徽章图片列表：field 61 是新版列表，拿不到才退回旧版 field 21。
    /// 聊天分支之前也判断过一次，但只用于探针；探针删除后统一走这里，避免两处规则漂移。
    static func badgeImages(_ user: DYLivePB.Fields?) -> [DYLivePB.Fields] {
        guard let user else { return [] }
        let fresh = user.subs(61)
        return fresh.isEmpty ? user.subs(21) : fresh
    }

    static func badges(_ user: DYLivePB.Fields?) -> [DYLiveBadge] {
        guard let user else { return [] }
        let images = badgeImages(user)
        var club = ""
        if let data = user.sub(24)?.sub(1) {
            club = data.string(1)
            let anchor = data.int(6)
            if club.isEmpty, anchor != 0 { club = lookupClub(String(anchor)) ?? "" }
        }
        let clubName = cleanClubName(club)
        var out: [DYLiveBadge] = []
        for img in images {
            guard let url = imageURL(img) else { continue }
            // 粉丝团底条不显示（见 fanStripType）：星守护也不用它，官方是把团名直接写在星守护徽章自己的金色胶囊上
            if img.int(6) == fanStripType { continue }
            let isFanBadge = img.int(6) == fanBadgeType
            out.append(DYLiveBadge(url: url,
                                   clubName: isFanBadge && url.contains("star_guard") ? clubName : ""))
            if out.count >= maxBadges { break }
        }
        return out
    }


    /// 粉丝团名称清洗：去掉控制字符与替换符，过长截断。
    /// 服务端偶尔给到空/脏数据，直接显示会撑宽灯牌但看不到字。
    static func cleanClubName(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars
            .filter { $0.properties.generalCategory != .control && $0.value != 0xFFFD }
            .map(String.init)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(12))
    }

    static func nickname(_ user: DYLivePB.Fields?) -> String { user?.string(3) ?? "" }

    /// Image：url_list 是 field 1（repeated string）
    static func imageURL(_ image: DYLivePB.Fields?) -> String? {
        guard let image else { return nil }
        for v in image[1] ?? [] { if let s = v.data.flatMap({ String(data: $0, encoding: .utf8) }), s.hasPrefix("http") { return s } }
        return nil
    }

    static func event(method: String, msgID: UInt64, _ p: DYLivePB.Fields) -> DYLiveIMEvent? {
        let id = String(msgID)
        switch method {
        case "WebcastChatMessage":
            let text = p.string(3)
            guard !text.isEmpty else { return nil }
            let user = p.sub(2)
            return DYLiveIMEvent(id: id, kind: .chat, user: nickname(user), text: text, badges: badges(user))
        case "WebcastEmojiChatMessage":
            // emojiContent（Text，field 4）里的图片片段；没有就用 defaultContent（field 5）
            let pieces = p.sub(4)?.subs(4) ?? []
            let url = pieces.lazy.compactMap { imageURL($0.sub(8)?.sub(1)) }.first
            return DYLiveIMEvent(id: id, kind: .emoji, user: nickname(p.sub(2)), text: p.string(5), image: url)
        case "WebcastGiftMessage":
            let gift = p.sub(15)
            let name = gift?.string(16) ?? ""
            let user = p.sub(7)
            let count = Int(max(p.int(29), p.int(5), p.int(6), 1))
            // 连击：同一个人、同一个礼物、同一组（groupId field 11）合成一条，个数往上加
            let key = "gift:\(user?.int(1) ?? 0):\(p.int(2)):\(p.int(11))"
            return DYLiveIMEvent(id: key, kind: .gift, user: nickname(user), text: "送出了 \(name.isEmpty ? "礼物" : name)",
                                 image: imageURL(gift?.sub(1)) ?? imageURL(gift?.sub(21)), giftName: name, count: count,
                                 badges: badges(user))
        case "WebcastFansclubMessage":
            // 加入粉丝团的系统提示。文案里带粉丝团名，主播 id 在 user.fansClub.data.anchorId，
            // 两者记下来，之后普通弹幕的粉丝团徽章就能显示名称。
            let content = p.string(3)
            if let data = p.sub(4)?.sub(24)?.sub(1) {
                rememberClub(name: content, anchor: String(data.int(6)))
            }
            let user = nickname(p.sub(4))
            guard !user.isEmpty, !content.isEmpty else { return nil }
            return DYLiveIMEvent(id: id, kind: .social, user: "", text: content)

        case "WebcastMemberMessage":
            let userFields = p.sub(2)
            let user = nickname(userFields)
            guard !user.isEmpty else { return nil }
            return DYLiveIMEvent(id: id, kind: .member, user: user, text: "来了", badges: badges(userFields))
        case "WebcastLikeMessage":
            let user = nickname(p.sub(5))
            guard !user.isEmpty else { return nil }
            return DYLiveIMEvent(id: id, kind: .like, user: user, text: "为主播点赞了", count: max(0, Int(truncatingIfNeeded: p.int(2))))
        case "WebcastSocialMessage":
            let user = nickname(p.sub(2))
            guard !user.isEmpty else { return nil }
            let action = p.int(4)
            return DYLiveIMEvent(id: id, kind: .social, user: user, text: action == 1 ? "关注了主播" : "分享了直播间")
        case "WebcastControlMessage":
            return p.int(2) == 3 ? DYLiveIMEvent(id: id, kind: .ended, user: "", text: "直播已结束") : nil
        default:
            return nil
        }
    }

    /// 进场 / 点赞不进聊天列表，只留最新一条当滚动提示
    static func split(_ events: [DYLiveIMEvent]) -> (list: [DYLiveIMEvent], ticker: DYLiveIMEvent?) {
        let passing: (DYLiveIMEvent) -> Bool = { $0.kind == .member || $0.kind == .like }
        return (events.filter { !passing($0) }, events.last(where: passing))
    }

    /// 并进已有列表：礼物连击更新同一条（个数取大的、挪到最后）；其它按 id 去重。只留最近 limit 条。
    static func merge(_ list: [DYLiveIMEvent], _ new: [DYLiveIMEvent], limit: Int = 60) -> [DYLiveIMEvent] {
        var out = list
        for e in new {
            if let i = out.firstIndex(where: { $0.id == e.id }) {
                guard e.kind == .gift else { continue }
                var g = out.remove(at: i)
                g.count = max(g.count, e.count)
                out.append(g)
            } else {
                out.append(e)
            }
        }
        return Array(out.suffix(limit))
    }
}

#if DEBUG || LIVE_IM_MAIN
enum DYLiveIMTests {
    // 极简 protobuf 编码（只给测试拼帧用）
    static func v(_ x: UInt64) -> Data { var x = x, o = Data(); repeat { var b = UInt8(x & 0x7f); x >>= 7; if x != 0 { b |= 0x80 }; o.append(b) } while x != 0; return o }
    static func f(_ n: Int, _ x: UInt64) -> Data { v(UInt64(n << 3)) + v(x) }
    static func f(_ n: Int, _ d: Data) -> Data { v(UInt64(n << 3 | 2)) + v(UInt64(d.count)) + d }
    static func f(_ n: Int, _ s: String) -> Data { f(n, Data(s.utf8)) }
    static func user(_ id: UInt64, _ nick: String, badge: String? = nil, avatar: String? = nil) -> Data {
        var d = f(1, id) + f(3, nick)
        if let avatar { d += f(9, f(1, avatar)) }
        if let badge { d += f(21, f(1, badge) + f(3, 16) + f(4, 32)) }
        return d
    }
    static func msg(_ method: String, _ id: UInt64, _ payload: Data) -> Data { f(1, f(1, method) + f(2, payload) + f(3, id)) }

    #if canImport(Compression)
    /// gzip 封装：原始 deflate（Compression 的 ZLIB）+ 10 字节头 + 8 字节尾（CRC 不校验，填 0）
    static func gzip(_ d: Data) -> Data {
        let src = [UInt8](d)
        var dst = [UInt8](repeating: 0, count: src.count + 1024)
        let n = compression_encode_buffer(&dst, dst.count, src, src.count, nil, COMPRESSION_ZLIB)
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
        out += Data(dst[0..<n])
        out += Data([0, 0, 0, 0])
        let size = UInt32(src.count)
        out += Data([UInt8(size & 0xff), UInt8(size >> 8 & 0xff), UInt8(size >> 16 & 0xff), UInt8(size >> 24 & 0xff)])
        return out
    }
    #endif

    static func run() -> [String] {
        var failures: [String] = []
        func check(_ c: Bool, _ m: String) { if !c { failures.append(m) } }

        let img = f(1, "https://example.invalid/gift.png")
        let gift = f(7, user(9, "送礼的")) + f(2, 463) + f(5, 1) + f(6, 1) + f(11, 77) + f(15, f(1, img) + f(16, "小心心"))
        let chatPayload: Data = f(2, user(1, "甲", badge: "https://example.invalid/lv37.png")) + f(3, "主播好[比心]")
        let emojiPayload: Data = f(2, user(5, "戊")) + f(4, f(4, f(8, f(1, f(1, "https://example.invalid/e.png"))))) + f(5, "[大表情]")
        let rankA: Data = f(2, f(1, user(7, "a", avatar: "https://example.invalid/a.jpg")))
        let rankB: Data = f(2, f(1, user(8, "b", avatar: "https://example.invalid/b.jpg")))
        let parts: [Data] = [
            msg("WebcastChatMessage", 1, chatPayload),
            msg("WebcastGiftMessage", 2, gift),
            msg("WebcastMemberMessage", 3, f(2, user(2, "乙", badge: "https://example.invalid/member-grade.png"))),
            msg("WebcastLikeMessage", 4, f(2, 3) + f(5, user(3, "丙"))),
            msg("WebcastSocialMessage", 5, f(2, user(4, "丁")) + f(4, 1)),
            msg("WebcastEmojiChatMessage", 6, emojiPayload),
            msg("WebcastControlMessage", 7, f(2, 3)),
            msg("WebcastRoomStatsMessage", 8, f(5, 100)),
            msg("WebcastLikeMessage", 9, f(2, 1) + f(3, 10473) + f(5, user(6, "己"))),
            msg("WebcastRoomRankMessage", 10, rankA + rankB),
            f(2, "cursor"),
        ]
        let response = parts.reduce(Data(), +)

        let (events, methods, stats) = DYLiveIM.events(fromFrame: response, kind: "fetch")
        check(methods.count == 10, "10 条消息都认出类型")
        check(events.map(\.kind) == [.chat, .gift, .member, .like, .social, .emoji, .ended, .like], "各类消息都解出来，不认识的跳过")
        check(events.first?.badges == [DYLiveBadge(url: "https://example.invalid/lv37.png")], "弹幕带上用户徽章（旧列表）")
        check(stats.likeTotal == 10473, "本场点赞总数")
        check(stats.online == 100, "在线人数")
        check(stats.topViewers == ["https://example.invalid/a.jpg", "https://example.invalid/b.jpg"], "前几名观众头像")
        var acc = DYLiveRoomStats(likeTotal: 20000, online: 5)
        acc.apply(DYLiveRoomStats(likeTotal: 19000))
        check(acc.likeTotal == 20000 && acc.online == 5, "点赞只增不减、没收到的项不动")
        check(DYLiveRoomStats.short(5) == "5" && DYLiveRoomStats.short(55_000) == "5.5万" && DYLiveRoomStats.short(20_000) == "2万" && DYLiveRoomStats.short(1_234_567) == "123万", "人数写法")
        check(events.first?.user == "甲" && events.first?.text == "主播好[比心]", "弹幕：昵称 + 原文（表情代码保留给界面换图）")
        check(events[2].badges.map(\.url) == ["https://example.invalid/member-grade.png"], "进场消息带等级徽章")
        let g = events[1]
        check(g.user == "送礼的" && g.giftName == "小心心" && g.image == "https://example.invalid/gift.png", "礼物：送礼人、礼物名、礼物图")
        check(g.id == "gift:9:463:77", "礼物连击按 人+礼物+组 合并")
        check(events[3].count == 3 && events[3].user == "丙", "点赞人在 field 5")
        check(events[4].text == "关注了主播", "关注")
        check(events[5].image == "https://example.invalid/e.png", "大表情图")

        // WebSocket 帧：PushFrame（payloadType=msg、payload gzip）
        #if canImport(Compression)
        let frame = f(7, "msg") + f(8, gzip(response))
        let ws = DYLiveIM.events(fromFrame: frame, kind: "ws")
        check(ws.events.count == 8, "WebSocket 帧解 gzip 后同样解出")
        check(DYGzip.inflate(gzip(Data("hello".utf8))) == Data("hello".utf8), "gzip 往返")
        #endif
        check(DYLiveIM.events(fromFrame: f(7, "hb") + f(8, Data([1])), kind: "ws").events.isEmpty, "心跳帧跳过")
        check(DYLiveIM.events(fromFrame: Data([0xff, 0xff]), kind: "fetch").events.isEmpty, "坏数据不崩")

        // 合并：礼物连击更新同一条；同 id 不重复
        var more = g; more.count = 5
        let merged = DYLiveIM.merge(DYLiveIM.merge([], events), [more, events[0]])
        check(merged.filter { $0.kind == .gift }.count == 1 && merged.last?.count == 5, "连击合成一条、个数更新、挪到最后")
        check(merged.filter { $0.id == "1" }.count == 1, "同一条弹幕不重复")
        check(DYLiveIM.merge([], (0..<100).map { DYLiveIMEvent(id: "\($0)", kind: .chat, user: "", text: "x") }).count == 60, "只留最近 60 条")

        let (list, ticker) = DYLiveIM.split(events)
        check(!list.contains { $0.kind == .member || $0.kind == .like }, "进场 / 点赞不进聊天列表")
        check(ticker?.kind == .like && ticker?.user == "己", "滚动提示用最新一条进场 / 点赞")
        // 徽章：有新列表（61）就只用它；粉丝团底条（type 7）不显示，名称跟在粉丝团徽章（type 51）上
        func badgeImage(_ type: UInt64, _ name: String) -> Data {
            f(1, "https://example.invalid/\(name)") + f(6, type)
        }
        let grade = badgeImage(1, "grade.png")
        let strip = badgeImage(7, "fansclub_level_v6_3.png")
        let fanBadge = badgeImage(51, "fansclub_new_advanced_badge_3.png")
        let starGuardBadge = badgeImage(51, "star_guard_advanced_badge_3.png")
        let anchor: UInt64 = 4212941561308924
        let fanData = f(2, UInt64(3)) + f(3, UInt64(1)) + f(6, anchor)

        // 只有旧列表（21）时照常显示
        let legacy = DYLiveIM.badges(DYLivePB.decode(user(1, "甲", badge: "https://example.invalid/old.png")))
        check(legacy.map(\.url) == ["https://example.invalid/old.png"], "只有旧徽章列表时照常显示")

        // 新列表里底条和徽章同时下发：只留徽章，不再出现透明黄色长条
        let both = DYLivePB.decode(f(3, "乙")
            + f(21, badgeImage(7, "legacy-strip.png"))
            + f(61, strip) + f(61, fanBadge) + f(61, grade)
            + f(24, f(1, fanData)))
        let shown = DYLiveIM.badges(both)
        check(shown.map(\.url) == ["https://example.invalid/fansclub_new_advanced_badge_3.png", "https://example.invalid/grade.png"],
              "有新徽章列表时忽略旧列表，且不显示粉丝团底条")
        check(shown.allSatisfy { $0.clubName.isEmpty }, "没收到加入提示时不显示粉丝团名")

        // 加入粉丝团的提示文案里有名称：按主播 id 记下，之后的弹幕徽章就能带上名称
        check(DYLiveIM.clubName(fromJoinText: "恭喜 yong 成为第165435名南一枪成员") == "南一枪", "从加入文案取出粉丝团名")
        check(DYLiveIM.clubName(fromJoinText: "恭喜 yong 加入粉丝团") == nil, "没有名称的文案不乱取")
        DYLiveIM.rememberClub(name: "恭喜 yong 成为第165435名南一枪成员", anchor: String(anchor))
        check(DYLiveIM.badges(both).map(\.clubName) == ["", ""], "普通粉丝团徽章不带名称，荣誉等级牌不带")
        let missingID = f(24, f(1, f(2, UInt64(3))))
        let join = f(3, "恭喜甲成为第1名甲房团成员") + f(4, f(3, "甲") + missingID)
        _ = DYLiveIM.event(method: "WebcastFansclubMessage", msgID: 100, DYLivePB.decode(join)!)
        let otherRoom = DYLivePB.decode(f(3, "乙") + f(61, starGuardBadge) + missingID)
        check(DYLiveIM.badges(otherRoom).first?.clubName == "", "缺失主播 ID 时不能沿用别的房间的团名")
        let starGuard = DYLivePB.decode(f(3, "乙")
            + f(61, strip) + f(61, starGuardBadge) + f(61, grade)
            + f(24, f(1, fanData)))
        check(DYLiveIM.badges(starGuard).map(\.clubName) == ["南一枪", ""], "星守护徽章带名称，荣誉等级牌不带")

        // 有界缓存：满容量只淘汰最早插入的，不把仍在用的条目一起清空；重复写同 key 只更新值
        var cache = DYLiveIM.DYBoundedCache<Int, String>(capacity: 2)
        cache.insert("一", for: 1)
        cache.insert("二", for: 2)
        cache.insert("三", for: 3)
        check(cache.value(for: 1) == nil && cache.value(for: 2) == "二" && cache.value(for: 3) == "三", "缓存满了只淘汰最旧")
        cache.insert("二改", for: 2)
        cache.insert("四", for: 4)
        check(cache.count == 2 && cache.value(for: 2) == "二改" && cache.value(for: 4) == "四", "重复写同 key 只占一个名额")

        return failures
    }
}
#endif

#if LIVE_IM_MAIN
@main
struct DYLiveIMMain {
    static func main() {
        let failures = DYLiveIMTests.run()
        if failures.isEmpty { print("DYLiveIMTests passed") } else { for f in failures { print("FAIL \(f)") }; exit(1) }
    }
}
#endif
