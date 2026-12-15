#!/usr/bin/env python3
"""作者主页点开第 N 个作品：分页器不能只靠 scrollPosition 初值，否则 LazyVStack 首次布局停在第一条。"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
EXTRAS = (ROOT / "DouDuo/DouyinExtras.swift").read_text(encoding="utf-8")


def list_player() -> str:
    return EXTRAS[EXTRAS.index("struct DYListPlayer") : EXTRAS.index("// MARK: - 搜索", EXTRAS.index("struct DYListPlayer"))]


class AuthorGridInitialSelectionTests(unittest.TestCase):
    def test_pager_has_explicit_initial_alignment(self):
        src = list_player()
        self.assertIn("ScrollViewReader", src, "作者页播放器需要 ScrollViewReader 才能显式纠正首屏位置")
        self.assertIn("proxy.scrollTo(playback.currentID, anchor: .center)", src, "首帧后必须滚到 logical current，不能只赋值 scrollPos")
        self.assertIn("Task { @MainActor in", src, "首次纠偏要等 LazyVStack 完成首帧布局")
        self.assertIn("await Task.yield()", src, "第一次纠偏要等 LazyVStack 先完成初始测量")
        self.assertIn("milliseconds(80)", src, "需要第二次延迟纠偏，覆盖慢布局/图片测量场景")

    def test_grid_still_passes_tapped_index(self):
        src = EXTRAS
        self.assertIn("player = DYAuthorPlay(playback: DYListPlayback(items: posts, start: i))", src)
        self.assertIn("currentID = items.indices.contains(start) ? items[start].id : items.first?.id", src)


if __name__ == "__main__":
    unittest.main(verbosity=2)
