import AppKit

struct ModelSpec: Identifiable {
    struct File { let local, remote, sha256: String; let size: Int64 }
    let id, name, summary, detail: String
    let repo, huggingFaceRevision, modelScopeRevision: String
    let files: [File]
    var size: Int64 { files.reduce(0) { $0 + $1.size } }

    func urls(_ f: File) -> [URL] {
        [URL(string: "https://huggingface.co/\(repo)/resolve/\(huggingFaceRevision)/\(f.remote)")!,
         URL(string: "https://modelscope.cn/models/\(repo)/resolve/\(modelScopeRevision)/\(f.remote)")!]
    }

    /// llama.cpp 团队转换的 Qwen3-ASR（Apache 2.0）。版本和校验值都锁定。
    static let all = [
        ModelSpec(id: "qwen3-asr-1.7b", name: "1.7B · 更准", summary: "语速快、有噪声时明显更准",
                  detail: "使用时约占 2.5 GB 内存，建议 16 GB 以上的 Mac",
                  repo: "ggml-org/Qwen3-ASR-1.7B-GGUF",
                  huggingFaceRevision: "3b2c29585c2180452ccb14d3b6b58127f352400d",
                  modelScopeRevision: "c805fd550277559eeecac313c16f1724c6152122",
                  files: [.init(local: "decoder.gguf", remote: "Qwen3-ASR-1.7B-Q8_0.gguf",
                                sha256: "cd5f5ce9d7c9c03ff47d54d7f2726e63a39e61e3001640c5d08b6e4d3aed1e6d", size: 2_165_035_232),
                          .init(local: "mmproj.gguf", remote: "mmproj-Qwen3-ASR-1.7B-Q8_0.gguf",
                                sha256: "24eaf9a96fa94fe36ed0c1de68d44cccdb3f2229ee614e5b1b5bab951bc37883", size: 355_709_376)]),
        ModelSpec(id: "qwen3-asr-0.6b", name: "0.6B · 更省", summary: "日常说话够用，出字更快",
                  detail: "使用时约占 1.3 GB 内存，适合内存紧张的 Mac",
                  repo: "ggml-org/Qwen3-ASR-0.6B-GGUF",
                  huggingFaceRevision: "b98bf4381df3b400b929dcaff0dc83b6dafe221b",
                  modelScopeRevision: "e91f54aac13fec518ea926331b1fb660f19b5031",
                  files: [.init(local: "decoder.gguf", remote: "Qwen3-ASR-0.6B-Q8_0.gguf",
                                sha256: "05c9e10cecb37f6fc0cac0e786195dba82f12c15021f0b8a09473dbf3b6f090d", size: 804_749_536),
                          .init(local: "mmproj.gguf", remote: "mmproj-Qwen3-ASR-0.6B-Q8_0.gguf",
                                sha256: "3b5e371a03e7d14bc1b5a66f38ff3c5eec3a99b3f96deb72b3814da9adafb16d", size: 214_392_544)]),
    ]
}

/// 管理已安装的模型、当前选择和下载。只在主线程使用。
final class ModelStore: ObservableObject {
    enum Activity: Equatable { case downloading(done: Int64, speed: Double), verifying, failed(String) }

    @Published private(set) var selectedID: String?
    @Published private(set) var activity: [String: Activity] = [:]
    @Published private(set) var notice: String?
    /// 正在使用的模型变了；nil 表示一个都没有。
    var onSelect: (URL?) -> Void = { _ in }
    private var tasks: [String: Task<Void, Never>] = [:]
    private let key = "model"

    init() { selectedID = resolve(UserDefaults.standard.string(forKey: key)) }

    static var recommendedID: String {
        ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? ModelSpec.all[0].id : ModelSpec.all[1].id
    }

    var selected: ModelSpec? { ModelSpec.all.first { $0.id == selectedID } }
    var directory: URL? { selectedID.flatMap(Self.installedDirectory) }

    static func userDirectory(_ id: String) -> URL { Paths.models.appendingPathComponent(id, isDirectory: true) }

    /// 用户目录优先，其次是安装包自带的。文件只有校验过才会用正式名字，所以存在即可用。
    static func installedDirectory(_ id: String) -> URL? {
        [userDirectory(id), Bundle.main.resourceURL?.appendingPathComponent(id, isDirectory: true)]
            .compactMap { $0 }.first { d in
                ["decoder.gguf", "mmproj.gguf"].allSatisfy { FileManager.default.fileExists(atPath: d.appendingPathComponent($0).path) }
            }
    }
    func isInstalled(_ id: String) -> Bool { Self.installedDirectory(id) != nil }
    func canDelete(_ id: String) -> Bool { Self.installedDirectory(id) == Self.userDirectory(id) }
    func isBusy(_ id: String) -> Bool { tasks[id] != nil }

    /// 偏好的模型没装时，退回任何一个已装的。
    private func resolve(_ preferred: String?) -> String? {
        ([preferred, Self.recommendedID].compactMap { $0 } + ModelSpec.all.map(\.id)).first(where: isInstalled)
    }

    func select(_ id: String) {
        guard isInstalled(id), id != selectedID else { return }
        selectedID = id
        UserDefaults.standard.set(id, forKey: key)
        onSelect(directory)
    }

    // MARK: 下载

    /// 下载完成后自动切换过去；期间继续用原来的模型。
    func download(_ spec: ModelSpec) {
        guard tasks[spec.id] == nil, !isInstalled(spec.id) else { return }
        notice = nil
        let dir = Self.userDirectory(spec.id)
        let have = spec.files.reduce(Int64(0)) { $0 + Self.present($1, dir) }
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { activity[spec.id] = .failed(error.localizedDescription); return }
        let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > spec.size - have + 500_000_000 else { activity[spec.id] = .failed("磁盘空间不足"); return }

        activity[spec.id] = .downloading(done: have, speed: 0)
        tasks[spec.id] = Task { @MainActor in
            do {
                let meter = Meter(start: have)
                var base: Int64 = 0
                for f in spec.files {
                    let target = dir.appendingPathComponent(f.local)
                    if !FileManager.default.fileExists(atPath: target.path) {
                        let urls = await Downloader.fastestFirst(spec.urls(f))
                        let offset = base
                        try await Downloader.fetch(urls, to: target, size: f.size, sha256: f.sha256, progress: { [weak self] n in
                            guard let speed = meter.update(offset + n) else { return }
                            DispatchQueue.main.async {
                                if self?.tasks[spec.id] != nil { self?.activity[spec.id] = .downloading(done: offset + n, speed: speed) }
                            }
                        }, verifying: { DispatchQueue.main.async { if self.tasks[spec.id] != nil { self.activity[spec.id] = .verifying } } })
                    }
                    base += f.size
                }
                self.tasks[spec.id] = nil
                self.activity[spec.id] = nil
                self.select(spec.id)
            } catch {
                self.tasks[spec.id] = nil
                self.activity[spec.id] = error is CancellationError ? nil : .failed(error.localizedDescription)
            }
        }
    }

    func cancel(_ id: String) { tasks[id]?.cancel() }

    private static func present(_ f: ModelSpec.File, _ dir: URL) -> Int64 {
        let u = dir.appendingPathComponent(f.local)
        return max(Downloader.fileSize(u), Downloader.fileSize(u.appendingPathExtension("part")))
    }
    func resumable(_ spec: ModelSpec) -> Bool {
        spec.files.contains { Self.present($0, Self.userDirectory(spec.id)) > 0 }
    }

    // MARK: 删除与导入

    func delete(_ id: String) {
        guard canDelete(id), !isBusy(id) else { return }
        try? FileManager.default.removeItem(at: Self.userDirectory(id))
        objectWillChange.send()
        if selectedID == id { selectedID = resolve(nil); onSelect(directory) }
    }

    /// 手动下载的 GGUF：按校验值认出是哪个文件，再复制进来。
    func importFiles(_ urls: [URL]) {
        notice = "正在校验所选文件…"
        Task { @MainActor in
            var added = 0, ready: String?
            for u in urls {
                guard let sha = try? await Downloader.hash(u),
                      let spec = ModelSpec.all.first(where: { $0.files.contains { $0.sha256 == sha } }),
                      let f = spec.files.first(where: { $0.sha256 == sha }), !self.isBusy(spec.id) else { continue }
                let dir = Self.userDirectory(spec.id), target = dir.appendingPathComponent(f.local)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.copyItem(at: u, to: target) }
                    added += 1
                    if self.isInstalled(spec.id) { ready = spec.id }
                } catch { self.notice = "导入失败：\(error.localizedDescription)"; return }
            }
            if let ready { self.notice = "导入完成"; self.select(ready) }
            else if added > 0 { self.notice = "已导入 \(added) 个文件，还缺同一模型的另一个文件" }
            else { self.notice = "没有认出可用的模型文件" }
        }
    }
}

/// 下载速度：每 0.25 秒更新一次，返回平滑后的字节/秒。
private final class Meter {
    private var last = Date(), bytes: Int64, speed = 0.0
    init(start: Int64) { bytes = start }
    func update(_ now: Int64) -> Double? {
        let dt = -last.timeIntervalSinceNow
        guard dt > 0.25 else { return nil }
        let v = Double(max(0, now - bytes)) / dt
        speed = speed == 0 ? v : speed * 0.85 + v * 0.15
        last = Date(); bytes = now
        return speed
    }
}
