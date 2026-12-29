"""用记录参数的本地替身验证访客隔离、主播资料和关注更新。"""
from pathlib import Path
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "DouDuo"


def part(name, first, after):
    src = (SOURCE / f"{name}.swift").read_text()
    i = src.index(first)
    return src[i:src.index(after, i)]


class LivePathTests(unittest.TestCase):
    def test_offline_paths(self):
        feed = "DouyinFeedView"
        room = "DouyinLiveRoom"
        swift = r'''
import Foundation
enum DYAweme {
    struct Author { let name: String; let avatar: String?; let secUid: String?; var uid: String? = nil; var follow: Int? = nil }
}
enum DYLiveAccountMode { static var isGuest = true }
enum DYNative {
    static let enabled = true
    static var reads = 0
    static func anchorRoomID(secUID: String) async -> Result<String, CocoaError> {
        reads += 1
        return .success("888")
    }
}
''' + part("DouyinExtras", "struct DYUser:", "/// 评论表情（") + part(
            feed, "struct DYLiveRoom:", "extension DYLiveRoom {") + part(
            feed, "struct DYFollowLiveResult:", "private struct DYFollowLivePayload") + part(
            room, "struct DYLiveStream:", "/// 进房接口（") + r'''
@MainActor enum DYLiveEnterClient {
    static var calls: [String] = []
    static var unavailable = false
    static func enter(webRid: String?, roomID: String?) async -> DYLiveEnterStreams? {
        calls.append(webRid.map { "web:\($0)" } ?? "session:\(roomID ?? "-")")
        if unavailable || webRid == "ended" { return nil }
        return DYLiveEnterStreams(id:"999",flv:[:],hls:["HD1":"https://example.invalid/mock"],def:nil)
    }
''' + part(room, "    private static var roomIDsByAnchor", "    /// 进房接口说") + part(
            room, "    static func streams(webRid:", "    private static func enter(webRid:") + r'''
}
@MainActor final class Bridge {
    static var identity = "original"
    static func loginFingerprint() async -> String { identity }
    var signedReads = 0
    var followSession = 1
    var authorFollowStates: [String: Bool] = [:]
    var changedDuringRead = false
    func followState(sec: String) async throws -> (followed: Bool, uid: String?) {
        if changedDuringRead { followSession += 1 }
        return (true, "123")
    }
    func performFollowRoom(_ id: String) async -> DYFollowLiveResult {
        signedReads += 1
        return DYFollowLiveResult(kind:.nobodyLive,items:[],status:200,stats:nil)
    }
''' + part(feed, "    func rememberFollow(", "    let web: WKWebView") + part(
            feed, "    func resolveFollowRoom(", "    private func performFollowLive(") + r'''
}
typealias DouyinBridge = Bridge
''' + part(feed, "    @MainActor struct Visit {", "    @State private var visit: Visit?") + r'''
@main struct Verify {
    @MainActor static func main() async {
        let bridge = Bridge()
        let a = await bridge.resolveFollowRoom(webRid:"101")
        precondition(a.items.first?.webRid == "101" && bridge.signedReads == 0)
        DYLiveEnterClient.unavailable = true
        let b = await bridge.resolveFollowRoom(webRid:"101")
        precondition(b.items.isEmpty && bridge.signedReads == 0)
        DYLiveEnterClient.unavailable = false
        var author = DYUser(name:"本地",avatar:nil,signature:"",secUid:"anchor",uid:"",followers:0,
                            following:0,likes:0,works:0,ip:nil,liveRoomID:"999",cover:nil)
        let c = await DYLiveEnterClient.room(for:author)
        precondition(DYLiveEnterClient.calls.last == "session:999" && c?.webRid == "" && DYNative.reads == 0)
        DYLiveEnterClient.rememberRoom(webRid:"777",anchorSec:"anchor")
        let cached = await DYLiveEnterClient.room(for:author)
        precondition(cached?.webRid == "777" && DYNative.reads == 0)
        author.liveWebRID = "ended"
        let fallback = await DYLiveEnterClient.room(for:author)
        precondition(fallback?.webRid == "777" && DYLiveEnterClient.knownRoomID(anchorSec:"anchor") == "777")
        author.liveWebRID = "555"
        let known = await DYLiveEnterClient.room(for:author)
        precondition(DYLiveEnterClient.calls.last == "web:555" && known?.webRid == "555")
        DYLiveAccountMode.isGuest = false
        _ = await bridge.resolveFollowRoom(webRid:"101")
        precondition(bridge.signedReads == 1)
        await bridge.refreshFollowAfterWeb(sec:"anchor")
        precondition(bridge.authorFollowStates["anchor"] == true && bridge.authorFollowStates["123"] == true)
        let sec = "MS4wLjABAAAA" + String(repeating:"A", count:48)
        let url = URL(string:"https://www.douyin.com/user/" + sec)!
        let visit = Visit(url)
        var refreshed = 0
        await visit.finish(bridge: bridge, reload: { refreshed += 1 })
        precondition(bridge.authorFollowStates[sec] == true && refreshed == 0)
        bridge.authorFollowStates[sec] = false
        await visit.finish(bridge: bridge, reload: { refreshed += 1 }, empty:true)
        precondition(refreshed == 1 && bridge.authorFollowStates[sec] == false)
        Bridge.identity = "next"
        await visit.finish(bridge: bridge, reload: { refreshed += 1 })
        precondition(refreshed == 2 && bridge.authorFollowStates[sec] == false)
        bridge.changedDuringRead = true
        await bridge.refreshFollowAfterWeb(sec:"prior")
        precondition(bridge.authorFollowStates["prior"] == nil)
    }
}
'''
        self.assertNotIn("URLSession", swift)
        with tempfile.TemporaryDirectory(prefix="dd-live-paths-") as temp:
            root = Path(temp)
            script = root / "Probe.swift"
            script.write_text(swift)
            exe = root / "test"
            subprocess.run(["swiftc", "-parse-as-library", str(SOURCE / "FollowLiveLogic.swift"),
                            str(SOURCE / "DYLiveIM.swift"), str(SOURCE / "DYShareLinkParse.swift"),
                            str(script), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True)


if __name__ == "__main__":
    unittest.main()
