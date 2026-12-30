import Foundation

let a = CommandLine.arguments, base = "http://127.0.0.1:\(a[1])/", size = Int64(a[2])!, sha = a[3]
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shengbi-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var failed = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "  ok   \(name)" : "  FAIL \(name)"); if !ok { failed += 1 } }
func get(_ kinds: [String], _ file: URL, _ first: ((Int64) -> Void)? = nil) async -> Error? {
    do {
        try await Downloader.fetch(kinds.map { URL(string: $0.hasPrefix("http") ? $0 : base + $0)! }, to: file, size: size, sha256: sha,
                                   retryDelay: 0.02, progress: { first?($0) }, verifying: {})
        return nil
    } catch { return error }
}
func good(_ f: URL) async -> Bool { (try? await Downloader.hash(f)) == sha && !FileManager.default.fileExists(atPath: f.path + ".part") }

var f = dir.appendingPathComponent("1"); var e = await get(["ok"], f); var g = await good(f)
check(e == nil && g, "正常下载")
f = dir.appendingPathComponent("2"); e = await get(["cut"], f); g = await good(f)
check(e == nil && g, "反复断线，从断点续传")
f = dir.appendingPathComponent("3"); e = await get(["http://127.0.0.1:1/x", "missing", "ok"], f); g = await good(f)
check(e == nil && g, "连不上或 404 时换下一个源")
f = dir.appendingPathComponent("4"); e = await get(["bad", "ok"], f); g = await good(f)
check(e == nil && g, "内容被改过：丢弃并换源")
f = dir.appendingPathComponent("5"); e = await get(["bad"], f)
if case Downloader.Failure.checksum? = e { check(!FileManager.default.fileExists(atPath: f.path), "一直校验失败：报错且不启用") } else { check(false, "一直校验失败：报错且不启用") }
f = dir.appendingPathComponent("5b"); e = await get(["http://127.0.0.1:1/x"], f)
if case Downloader.Failure.unreachable? = e { check(true, "一直连不上：最终报错，不会无限重试") } else { check(false, "一直连不上：最终报错，不会无限重试") }
f = dir.appendingPathComponent("6"); try Data(repeating: 1, count: 500_000).write(to: f.appendingPathExtension("part"))
e = await get(["norange"], f); g = await good(f)
check(e == nil && g, "服务器不支持续传：从头下载")
f = dir.appendingPathComponent("7"); let target = f
let t = Task { await get(["cut"], target) }; try await Task.sleep(nanoseconds: 15_000_000); t.cancel()
let ce = await t.value; let kept = Downloader.fileSize(f.appendingPathExtension("part")); e = await get(["ok"], f); g = await good(f)
check((ce == nil || ce is CancellationError) && e == nil && g, "暂停后继续（暂停时已有 \(kept) 字节）")
let order = await Downloader.fastestFirst(["missing", "http://127.0.0.1:1/x", "ok"].map { URL(string: $0.hasPrefix("http") ? $0 : base + $0)! })
check(order.first?.lastPathComponent == "ok" && order.count == 3, "测速后优先用可用的源")
try? FileManager.default.removeItem(at: dir)
print(failed == 0 ? "全部通过" : "\(failed) 个失败"); exit(failed == 0 ? 0 : 1)
