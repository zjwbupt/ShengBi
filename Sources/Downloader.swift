import CryptoKit
import Foundation

/// 下载单个大文件：断点续传、多个来源自动切换、SHA256 校验通过后才改成正式文件名。
final class Downloader: NSObject, URLSessionDataDelegate {
    enum Failure: LocalizedError {
        case http(Int), checksum, unreachable(String)
        var errorDescription: String? {
            switch self {
            case .http(let c): return "服务器返回 \(c)"
            case .checksum: return "文件校验不通过，请重试"
            case .unreachable(let s): return "下载中断：\(s)。再点一次可从断点继续"
            }
        }
    }

    private let size: Int64
    private let progress: (Int64) -> Void
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var writeError: Error?
    private var statusError: Error?
    private var continuation: CheckedContinuation<Void, Error>?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25            // 25 秒没有任何数据就算断了
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    private init(size: Int64, progress: @escaping (Int64) -> Void) { self.size = size; self.progress = progress }

    static func fetch(_ urls: [URL], to destination: URL, size: Int64, sha256: String,
                      retryDelay: Double = 1.5, progress: @escaping (Int64) -> Void, verifying: () -> Void) async throws {
        let part = destination.appendingPathExtension("part")
        let d = Downloader(size: size, progress: progress)
        defer { d.session.invalidateAndCancel() }
        var index = 0, stuck = 0, rejected = 0       // 连续没有进展的次数；来源给出错误内容或状态的次数
        while true {
            try Task.checkCancellation()
            let before = fileSize(part)
            do {
                if before != size { try await d.attempt(urls[index % urls.count], part) }
                verifying()
                guard try await hash(part) == sha256 else {
                    try? FileManager.default.removeItem(at: part)
                    throw Failure.checksum
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: part, to: destination)
                return
            } catch {
                try Task.checkCancellation()
                if let e = d.writeError { throw e }                      // 磁盘满等，换源也没用
                if error is Failure {
                    rejected += 1
                    if rejected >= urls.count * 2 { throw error }
                } else {
                    // 网络断了：逐渐拉长间隔，总共等约半分钟，扛过短暂掉线。
                    stuck = fileSize(part) > before ? 0 : stuck + 1
                    if stuck >= 8 { throw Failure.unreachable(error.localizedDescription) }
                }
                index += 1
                try await Task.sleep(nanoseconds: UInt64(retryDelay * Double(min(max(stuck, 1), 4)) * 1e9))
            }
        }
    }

    private func attempt(_ url: URL, _ part: URL) async throws {
        if Self.fileSize(part) > size { try? FileManager.default.removeItem(at: part) }
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        let h = try FileHandle(forWritingTo: part)
        defer { try? h.close() }
        written = Int64(try h.seekToEnd())
        handle = h
        statusError = nil
        var request = URLRequest(url: url)
        if written > 0 { request.setValue("bytes=\(written)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation = $0; task.resume() }
        } onCancel: { task.cancel() }
        if written != size { throw URLError(.networkConnectionLost) }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 206: completionHandler(.allow)
        case 200:                                   // 服务器不支持续传，从头开始
            do { try handle?.truncate(atOffset: 0); written = 0; completionHandler(.allow) }
            catch { writeError = error; completionHandler(.cancel) }
        case let code:
            statusError = Failure.http(code); completionHandler(.cancel)   // 等 didComplete 再收尾
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch { writeError = error; dataTask.cancel(); return }
        written += Int64(data.count)
        if written > size { dataTask.cancel(); return }
        progress(written)
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { finish(statusError ?? error) }

    private func finish(_ error: Error?) {
        guard let c = continuation else { return }
        continuation = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func hash(_ url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            var sha = SHA256()
            while try autoreleasepool(invoking: {
                guard let d = try h.read(upToCount: 8 << 20), !d.isEmpty else { return false }
                sha.update(data: d); return true
            }) {}
            return sha.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// 同时试下各来源开头 1 MB，按快慢排序；连不上的排最后。
    static func fastestFirst(_ urls: [URL]) async -> [URL] {
        await withTaskGroup(of: (Int, Bool).self) { group in
            for (i, u) in urls.enumerated() {
                group.addTask {
                    var r = URLRequest(url: u, timeoutInterval: 6)
                    r.setValue("bytes=0-1048575", forHTTPHeaderField: "Range")
                    let c = URLSessionConfiguration.ephemeral
                    c.timeoutIntervalForResource = 8
                    let s = URLSession(configuration: c)
                    defer { s.invalidateAndCancel() }
                    let ok = ((try? await s.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 206
                    return (i, ok)
                }
            }
            var good: [Int] = [], bad: [Int] = []
            for await (i, ok) in group { if ok { good.append(i) } else { bad.append(i) } }
            return (good + bad).map { urls[$0] }
        }
    }
}
