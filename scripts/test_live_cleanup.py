#!/usr/bin/env python3
"""直播自定义遗留清理：取证探针、误导注释、缓存淘汰和游客切换时序。"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
IM = (ROOT / "DouDuo/DYLiveIM.swift").read_text(encoding="utf-8")
CHAT = (ROOT / "DouDuo/DouyinLiveChat.swift").read_text(encoding="utf-8")
ROOM = (ROOT / "DouDuo/DouyinLiveRoom.swift").read_text(encoding="utf-8")


class LiveCleanupTests(unittest.TestCase):
    def test_no_forensic_probes(self):
        for needle in ["文媒", "有呀", "DDBADGE", "DDBADGECHAT", "DDCLUBMSG"]:
            self.assertNotIn(needle, IM + CHAT, f"取证探针 {needle} 不应留在生产路径")
        self.assertNotIn("DDGIFT decode incomplete", IM, "礼物结构诊断不应让数据层依赖外层日志对象")

    def test_no_per_gift_sample_log(self):
        self.assertNotIn("giftDiagnostics", CHAT, "每房间前 20 条礼物取证日志已完成任务")
        self.assertIn("DDLIVEIM summary", CHAT, "低频通道健康汇总仍可保留")

    def test_badge_list_selection_is_shared(self):
        self.assertIn("static func badgeImages(_ user: DYLivePB.Fields?)", IM)
        self.assertIn("let images = badgeImages(user)", IM)
        self.assertNotIn("user?.subs(61).isEmpty == false", IM, "61/21 徽章列表选择只能有一份实现")

    def test_bounded_cache_is_lru_not_clear_all(self):
        self.assertIn("struct DYBoundedCache", IM)
        self.assertNotIn("clubNames.removeAll", IM)
        self.assertNotIn("roomIDsByAnchor.removeAll", ROOM)
        self.assertIn("order.removeAll { $0 == key }", IM, "重复读写必须刷新 LRU 顺序")
        self.assertIn("DYBoundedCache<String, String>(capacity: 200)", ROOM)

    def test_guest_switch_has_no_fixed_sleep(self):
        self.assertNotIn("milliseconds(200)", ROOM, "游客切换不能靠固定时长赌旧 WebView 关闭")
        self.assertIn("chat.open(rid)", ROOM)
        self.assertIn("generation 拦截", ROOM)

    def test_guest_does_not_join_authenticated_room_requests(self):
        api = (ROOT / "DouDuo/DouyinFeedView.swift").read_text(encoding="utf-8")
        resolve = api.split("func resolveFollowRoom(", 1)[1].split("private var followLiveTask", 1)[0]
        self.assertIn("if DYLiveAccountMode.isGuest", resolve)
        self.assertLess(resolve.index("DYLiveEnterClient.guestRoom"), resolve.index("followSessionCache.beginRoom"))
        self.assertIn("c.httpCookieStorage = nil", ROOM)
        self.assertIn('if !guest {\n                                        Button("官网互动（礼物）"', ROOM)
        self.assertIn(".id(chat.webGeneration)", ROOM)
        self.assertIn("message.webView === web", CHAT)
        self.assertIn(".allowsHitTesting(canScroll)", CHAT)
        self.assertIn("geometry.overflows", CHAT)

    def test_comments_match_final_design(self):
        self.assertNotIn("scaledToFit 自己按图片真实比例收", CHAT, "误导性的旧方案注释不能回潮")
        self.assertIn("DYLiveBadgeImages` 的离屏预渲染结果", CHAT)
        self.assertIn("若 CDN 路径改版，失效表现", IM)
        self.assertIn("若文案改版，失效表现", IM)


if __name__ == "__main__":
    unittest.main(verbosity=2)
