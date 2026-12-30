import Foundation

enum Paths {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ShengBi", isDirectory: true)
    static let models = support.appendingPathComponent("models", isDirectory: true)
    static let vocabulary = support.appendingPathComponent("词库.txt")
}

/// Qwen3-ASR，用本机 GPU（Metal）推理，不联网。非线程安全：只在一个串行队列上用。
final class Engine {
    enum Failure: LocalizedError {
        case missingModel(String), loadFailed
        var errorDescription: String? {
            switch self {
            case .missingModel(let f): return "缺少模型文件 \(f)"
            case .loadFailed: return "模型加载失败"
            }
        }
    }

    private let handle: OpaquePointer

    init(directory: URL) throws {
        let paths = ["decoder.gguf", "mmproj.gguf"].map { directory.appendingPathComponent($0).path }
        for p in paths where !FileManager.default.fileExists(atPath: p) {
            throw Failure.missingModel((p as NSString).lastPathComponent)
        }
        guard let h = qwen_open(paths[0], paths[1]) else { throw Failure.loadFailed }
        handle = h
    }

    deinit { qwen_close(handle) }

    /// 测试用：让接下来的若干次识别失败。
    static var injectedFailures = 0

    /// 返回 nil 表示推理失败（例如 GPU 内存不足），此时应重建引擎。
    func transcribe(_ samples: ArraySlice<Float>, hotwords: String) -> String? {
        guard Segmenter.hasSpeech(samples) else { return "" }
        if Self.injectedFailures > 0 { Self.injectedFailures -= 1; return nil }
        let raw = samples.withUnsafeBufferPointer { qwen_transcribe(handle, $0.baseAddress, Int32($0.count), hotwords) }
        guard let raw else { return nil }
        defer { qwen_free(raw) }
        return String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
