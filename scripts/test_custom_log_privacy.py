"""用临时文稿目录和虚构昵称，执行产品的轮转、清理和反馈脱敏代码。"""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "DouDuo"


def section(name, first, last):
    text = (SRC / (name + ".swift")).read_text()
    start = text.index(first)
    return text[start:text.index(last, start)]


class CustomLogPrivacy(unittest.TestCase):
    def test_round_trip_and_privacy(self):
        writer = section("DouyinLiveRoom", "enum DDLogWriter {", "\n@MainActor\nfinal class DYLiveModel")
        writer = writer.replace("FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]", "testDir")
        self.assertNotIn(".documentDirectory", writer)
        scrub = section("FCFeedbackApp", "@MainActor static func scrubLog", "\n}")
        tail = section("FCFeedback", "@MainActor static func logTail", "\n}")
        harness = r'''
import Foundation
let testDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
enum DYAccountStore {
    struct User { let name: String }
    struct Store { let accounts = [User(name:"虚构昵称"),User(name:"D"),User(name:"a")] }
    static let shared = Store()
}
enum DYLiveModel { static func log(_ message: String) {} }
enum FCFeedbackApp {
    static let logURL = testDir.appendingPathComponent("ddlog.txt")
''' + scrub + r'''
}
enum FCFeedbackAPI {
    struct Failure: LocalizedError { let errorDescription: String? }
''' + tail + "\n}\n" + writer + r'''
@main struct Probe {
    @MainActor static func main() async throws {
        let fm = FileManager.default, cur = FCFeedbackApp.logURL
        let dir = testDir.appendingPathComponent("live-log-archive")
        let history = dir.appendingPathComponent("ddlog-history.txt")
        let marker = " DDCHAT tick=1 new=1 first=不应外发：样本\n name=虚构昵称\n"
        func add(_ s: String) { DDLogWriter.queue.sync { DDLogWriter.append(s) } }
        // 让旧版的 600000 字节截断点正好落在三字节汉字中间。
        let a = String(repeating:"a",count:599988)+"\n"
        let b = "中"+String(repeating:"b",count:599998-marker.utf8.count)+marker
        let newest = "DDTEST next name=Demo12345\n"
        add(a);add(b);add(newest)
        let current = try Data(contentsOf:cur), prior = try Data(contentsOf:history)
        precondition(prior + current == Data((a+b+newest).utf8))
        precondition(prior.last == 10 && String(data:current,encoding:.utf8) != nil)
        let clean = try FCFeedbackAPI.logTail()!
        precondition(!String(decoding:clean,as:UTF8.self).contains("Demo12345"))
        let valid = FCFeedbackApp.scrubLog(Data(marker.utf8))!
        let text = String(decoding:valid,as:UTF8.self)
        precondition(!text.contains("虚构昵称") && !text.contains("不应外发"))
        let tricky = "DDCHAT tick=1 new=1 first=样本正文 first=第二段\n name=两个 单词 id=3\n"
        let scrubbed = String(decoding:FCFeedbackApp.scrubLog(Data(tricky.utf8))!,as:UTF8.self)
        precondition(!scrubbed.contains("样本正文") && !scrubbed.contains("第二段") && !scrubbed.contains("单词"))
        let ok = await DDLogWriter.clear()
        precondition(ok && !fm.fileExists(atPath:cur.path) && !fm.fileExists(atPath:history.path))
        try (Data([0xb8,0xad])+Data(marker.utf8)).write(to:cur)
        do { _ = try FCFeedbackAPI.logTail(); fatalError("invalid log must not upload") }
        catch is FCFeedbackAPI.Failure {}
        _ = await DDLogWriter.clear()
        let old = String(repeating:"过往日志🙂\n",count:135000)
        try Data(old.utf8).write(to:cur)
        add(newest)
        let joined = try Data(contentsOf:history)+Data(contentsOf:cur)
        precondition(joined == Data((old+newest).utf8))
        _ = await DDLogWriter.clear()
        // 模拟归档路径被普通文件占用，主日志必须完整保留。
        try fm.removeItem(at:dir)
        try Data().write(to:dir)
        add(old);add(newest)
        let retained = try Data(contentsOf:cur)
        precondition(retained == Data((old+newest).utf8))
        _ = await DDLogWriter.clear()
        try fm.removeItem(at:dir)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        try Data(repeating:0x0a,count:64*1024*1024).write(to:history)
        add(a);add(b);add(newest)
        let capped = try Data(contentsOf:history)
        precondition(capped.count <= 64*1024*1024 && capped.suffix(prior.count) == prior)
    }
}
'''
        with tempfile.TemporaryDirectory(prefix="dd-logs-") as folder:
            root = Path(folder)
            swift = root / "Probe.swift"
            swift.write_text(harness)
            exe = root / "test"
            subprocess.run(["swiftc", "-parse-as-library", str(SRC / "DYStorageFiles.swift"),
                            str(swift), "-o", str(exe)], check=True)
            subprocess.run([str(exe), str(root)], check=True)

    def test_summary_uses_timer(self):
        src = (SRC / "DouyinLiveChat.swift").read_text()
        self.assertIn("if ticks.isMultiple(of: 30) { logIMSummary() }", src[src.index("private func poll()"):])
        self.assertNotIn("logIMSummary()", src[src.index("private func receive(events:"):src.index("private func logIMSummary()")])
        self.assertNotIn("arr.first?.joined", src)


if __name__ == "__main__":
    unittest.main()
