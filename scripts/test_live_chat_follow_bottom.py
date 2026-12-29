#!/usr/bin/env python3
"""直播弹幕底部跟随：不靠离底容差猜测；用户拖动/惯性向上才退出，真正到底才恢复。"""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / "DouDuo/DouyinLiveChat.swift"


def source_text() -> str:
    return SOURCE.read_text(encoding="utf-8")


def overlay_text(src: str) -> str:
    return src[src.index("struct DYLiveChatOverlay") : src.index("private struct DYLiveBubbleShape")]


def logic_source(src: str) -> str:
    return src[src.index("struct DYLiveChatScrollGeometry") : src.index("/// 抖音直播同款：左下角滚动聊天列表")]


class LiveChatFollowBottomTests(unittest.TestCase):
    def test_system_never_pins_size_changes_to_bottom(self):
        overlay = overlay_text(source_text())
        self.assertNotIn(".defaultScrollAnchor(.bottom)\n", overlay, "无角色 defaultScrollAnchor 会在尺寸变化时自动贴底，绕过用户意图")
        self.assertNotIn("for: .sizeChanges", overlay, "直播弹幕不能由系统在内容增高时自动滚底")
        self.assertIn(".defaultScrollAnchor(.bottom, for: .initialOffset)", overlay)
        self.assertIn(".defaultScrollAnchor(.bottom, for: .alignment)", overlay)

    def test_no_compromise_tolerance(self):
        src = source_text()
        overlay = overlay_text(src)
        logic = logic_source(src)
        self.assertNotIn("bottomTolerance", overlay + logic, "不能用 16pt 容差把离底位置误判成底部")
        self.assertNotIn("contentGrew", overlay + logic, "不能再用内容增长猜测用户意图")
        self.assertIn("if bottomDistance == 0", logic, "只有真正 0pt 底边才恢复跟随")

    def test_phase_and_touch_aware_reference_memory(self):
        overlay = overlay_text(source_text())
        self.assertIn("@State private var followMemory = DYLiveChatFollowMemory()", overlay)
        self.assertIn(".onScrollPhaseChange { _, newPhase in", overlay)
        self.assertIn("followMemory.note(newPhase: phase)", overlay)
        self.assertIn("followMemory.noteTouch(active: true, translationY: value.translation.height)", overlay)
        self.assertIn("followMemory.update(geometry: geometry, userDriven: followMemory.userDriven)", overlay)
        self.assertIn("followMemory.followBottom()", overlay)

    def test_transform_is_pure_and_action_updates_state(self):
        overlay = overlay_text(source_text())
        start = overlay.index(".onScrollGeometryChange")
        end = overlay.index("} action:", start)
        transform = overlay[start:end]
        self.assertIn("DYLiveChatScrollGeometry.self", transform)
        self.assertNotIn("followMemory.update", transform, "transform 里不能迁移状态机")
        action = overlay[end : overlay.index(".onChange(of: messages.last?.id)", end)]
        self.assertIn("if userWantsBottom != wants", action)
        self.assertIn("userWantsBottom = wants", action)
        self.assertIn("DDFOLLOW", action, "状态翻转时要有一行低频诊断，便于真机核对")

    def test_follow_memory_semantics_compile_and_pass(self):
        src = logic_source(source_text())
        harness = r'''

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        print("FAIL: \(message)")
        exit(1)
    }
}

func geometry(_ height: CGFloat, _ offset: CGFloat, _ container: CGFloat, inset: CGFloat = 0) -> DYLiveChatScrollGeometry {
    DYLiveChatScrollGeometry(contentHeight: height, offsetY: offset, containerHeight: container, bottomInset: inset)
}

func update(_ memory: DYLiveChatFollowMemory, height: CGFloat, offset: CGFloat, container: CGFloat, inset: CGFloat = 0) -> Bool {
    memory.update(geometry: geometry(height, offset, container, inset: inset), userDriven: memory.userDriven)
}

// 只看实际内容高度，少量多行弹幕也可进入历史。
check(geometry(376, 160, 216).overflows, "6 条长弹幕已溢出")
check(!geometry(216, 0, 216).overflows, "刚好放下时让外层处理翻页")
check(geometry(210, 4, 216, inset: 10).overflows, "计入底部遮挡")
let memory = DYLiveChatFollowMemory()

// 初始在底部，静止帧不得改变状态
check(update(memory, height: 300, offset: 100, container: 200), "初始底部应保持跟随")
check(update(memory, height: 300, offset: 100, container: 200), "静止底部帧不得反改意图")

// 插入消息但还没程序滚动：仍保持跟随；程序动画到底后同样保持
check(update(memory, height: 330, offset: 100, container: 200), "跟随中插入消息不能因为临时离底而退出")
memory.note(newPhase: .animating)
check(update(memory, height: 330, offset: 130, container: 200), "程序滚到底后仍应跟随")
memory.note(newPhase: .idle)

// 用户手指只移动 1pt 离开底部：立即退出跟随
memory.note(newPhase: .interacting)
check(!update(memory, height: 330, offset: 129, container: 200), "用户轻微上滑必须立即退出跟随")
memory.note(newPhase: .idle)

// 之后静止帧、内容继续增长、程序都没有滚动：不得恢复跟随
check(!update(memory, height: 330, offset: 129, container: 200), "轻微离底后的静止帧不得恢复跟随")
check(!update(memory, height: 360, offset: 129, container: 200), "用户离开时内容增长不得自动滚底")

// 用户惯性向上也算用户操作，即使已经松手
memory.note(newPhase: .decelerating)
check(!update(memory, height: 360, offset: 110, container: 200), "惯性向上必须保持退出跟随")

// 程序动画向上微调绝不能被误判成用户离开底部
let program = DYLiveChatFollowMemory()
_ = update(program, height: 330, offset: 130, container: 200)
program.note(newPhase: .animating)
check(update(program, height: 330, offset: 129.8, container: 200), "程序滚动小幅回正不得退出跟随")
program.note(newPhase: .idle)

// 触摸方向信号只提前识别用户意图；真实 offset 没变时不应退出
let touch = DYLiveChatFollowMemory()
_ = update(touch, height: 330, offset: 130, container: 200)
touch.noteTouch(active: true, translationY: 20)
check(update(touch, height: 330, offset: 130, container: 200), "触摸方向信号不能在 offset 未变化时误退出")
check(!update(touch, height: 330, offset: 129, container: 200), "触摸向历史方向且 offset 真减少时必须退出")
touch.noteTouch(active: false, translationY: 20)

// 用户往回滚并真正到底，才恢复跟随
memory.note(newPhase: .interacting)
check(!update(memory, height: 360, offset: 150, container: 200), "回滚途中 10pt 内不得提前恢复跟随")
check(!update(memory, height: 360, offset: 159.8, container: 200), "回滚途中 0.2pt 也不得当作已到底")
check(update(memory, height: 360, offset: 160, container: 200), "用户真正到底才恢复跟随")
memory.note(newPhase: .idle)

// 点击新消息按钮直接恢复状态机，不等下一帧几何
let button = DYLiveChatFollowMemory()
button.note(newPhase: .interacting)
_ = update(button, height: 330, offset: 129, container: 200)
button.followBottom()
check(update(button, height: 330, offset: 129, container: 200), "点击新消息必须直接恢复跟随")

// 底部 inset 不应让真正的底边被误判成离底
let insetMemory = DYLiveChatFollowMemory()
check(insetMemory.update(geometry: geometry(300, 90, 200, inset: 10), userDriven: false), "底部 inset 要计入真实离底距离")

// 换房清空内容时不应因为高度下降退出跟随
_ = update(memory, height: 360, offset: 160, container: 200)
check(update(memory, height: 0, offset: 0, container: 200), "换房清空内容不得误判为用户上滑")

print("follow memory checks passed")
'''
        with tempfile.TemporaryDirectory(prefix="douduo-follow-memory-") as tmp:
            swift = pathlib.Path(tmp) / "main.swift"
            binary = pathlib.Path(tmp) / "follow"
            swift.write_text("import CoreGraphics\nimport Foundation\n\n" + src + harness, encoding="utf-8")
            built = subprocess.run(["swiftc", str(swift), "-o", str(binary)], check=False, capture_output=True, text=True)
            if built.returncode != 0:
                self.fail(built.stdout + built.stderr)
            ran = subprocess.run([str(binary)], check=False, capture_output=True, text=True)
        self.assertEqual(ran.returncode, 0, ran.stdout + ran.stderr)
        self.assertIn("follow memory checks passed", ran.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
