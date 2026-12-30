import AppKit

/// 一次听写的全过程。所有属性只在主线程访问；识别在串行队列上跑。
final class Dictation {
    enum Phase: Equatable { case idle, recording, finishing }

    private(set) var phase: Phase = .idle { didSet { onChange() } }
    private(set) var partial = "" { didSet { onChange() } }
    private(set) var modelReady = false { didSet { onChange() } }
    private(set) var modelError: String? { didSet { onChange() } }
    var level: Float { recorder.currentLevel }

    var onChange: () -> Void = {}
    var onText: (String) -> Void = { _ in }
    var onMessage: (String) -> Void = { _ in }
    var onAutoStop: () -> Void = {}

    static let maxDuration = 10 * 60
    private static let idleUnload: TimeInterval = 15 * 60

    private let recorder: AudioSource
    private let queue = DispatchQueue(label: "shengbi.asr", qos: .userInitiated)
    private var engine: Engine?                  // 只在 queue 上访问
    private var engineDirectory: URL?            // 只在 queue 上访问
    private var modelDirectory: URL?
    private var vocabulary = Vocabulary(text: "")
    private var committed: [String] = []
    private var consumed = 0
    private var busy = false
    private var lastPartialCount = 0
    private var lastPartialText: String?         // 对应 consumed..<lastPartialCount 的识别结果
    private var session = 0
    private var timer: Timer?
    private var unloadTimer: Timer?

    init(source: AudioSource = Recorder()) { recorder = source }

    // MARK: 模型

    /// 切换模型；正在录的声音不受影响，后面的部分用新模型识别。
    func useModel(_ directory: URL?) {
        modelDirectory = directory
        modelReady = false
        modelError = directory == nil ? "还没有识别模型" : nil
        queue.async { self.engine = nil; self.engineDirectory = directory }
        if directory != nil { loadModel(); scheduleUnload() }
    }

    func loadModel() {
        unloadTimer?.invalidate()
        queue.async {
            guard self.engine == nil, let dir = self.engineDirectory else { return }
            do {
                self.engine = try Engine(directory: dir)
                DispatchQueue.main.async { if dir == self.modelDirectory { self.modelError = nil; self.modelReady = true } }
            } catch {
                DispatchQueue.main.async { if dir == self.modelDirectory { self.modelError = error.localizedDescription; self.modelReady = false } }
            }
        }
    }

    /// 在 queue 上调用。失败时重建引擎再试一次，仍失败返回 nil。
    private func recognize(_ samples: ArraySlice<Float>, _ hotwords: String) -> String? {
        for _ in 0..<2 {
            if engine == nil, let d = engineDirectory { engine = try? Engine(directory: d) }
            if let text = engine?.transcribe(samples, hotwords: hotwords) { return text }
            engine = nil
        }
        return nil
    }

    /// 退出前同步释放 GPU 资源。
    func shutdown() { queue.sync { engine = nil } }

    private func scheduleUnload() {
        unloadTimer?.invalidate()
        unloadTimer = .scheduledTimer(withTimeInterval: Self.idleUnload, repeats: false) { [weak self] _ in
            guard let self, self.phase == .idle else { return }
            self.queue.async { self.engine = nil }
        }
    }

    private func reloadVocabulary() {
        let text = (try? String(contentsOf: Paths.vocabulary, encoding: .utf8)) ?? ""
        vocabulary = Vocabulary(text: text)
    }

    // MARK: 录音

    func start() -> Bool {
        guard phase == .idle, modelDirectory != nil else { return false }
        reloadVocabulary()
        loadModel()
        do { try recorder.start() } catch {
            onMessage("无法录音：\(error.localizedDescription)")
            return false
        }
        session += 1
        committed = []; consumed = 0; lastPartialCount = 0; lastPartialText = nil; busy = false
        partial = ""
        phase = .recording
        timer = .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        return true
    }

    func cancel() {
        guard phase != .idle else { return }
        _ = recorder.stop()
        end()
    }

    func finish() {
        guard phase == .recording else { return }
        timer?.invalidate()
        phase = .finishing
        let id = session
        // 多录一点点尾音，避免松手太快吃掉最后一个字。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard id == self.session, self.phase == .finishing else { return }
            let all = self.recorder.stop()
            let vocab = self.vocabulary
            let hot = vocab.hotwordString
            self.queue.async {
                // 前面若有正在识别的段，会先在队列里完成并写回主线程，再轮到这里。
                DispatchQueue.main.async {
                    guard id == self.session, self.phase == .finishing else { return }
                    let rest = all[min(self.consumed, all.count)...]
                    let parts = self.committed
                    // 预览之后没有再说话，就直接用预览结果，不用重算。
                    let after = all[min(max(self.lastPartialCount, self.consumed), all.count)...]
                    let reuse = Segmenter.hasSound(after) ? nil : self.lastPartialText
                    self.queue.async {
                        let tail = reuse ?? self.recognize(rest, hot)
                        let text = vocab.apply(to: TextJoiner.join(parts + [tail ?? ""]))
                        DispatchQueue.main.async {
                            guard id == self.session, self.phase == .finishing else { return }
                            self.end()
                            if !text.isEmpty { self.onText(text) }
                            if tail == nil {
                                self.onMessage(self.modelError ?? (text.isEmpty ? "识别失败，可能是内存不足" : "最后一段识别失败，可能是内存不足"))
                            } else if text.isEmpty { self.onMessage("没有听到内容") }
                        }
                    }
                }
            }
        }
    }

    private func end() {
        timer?.invalidate()
        session += 1
        phase = .idle
        partial = ""
        scheduleUnload()
    }

    private func tick() {
        guard phase == .recording else { return }
        let all = recorder.samples
        if all.count > Self.maxDuration * Segmenter.sampleRate { onAutoStop(); return }
        guard !busy else { return }

        let pending = all[min(consumed, all.count)...]
        let cut = Segmenter.cutPoint(pending)
        // 没到切段的时候，就每多出 0.8 秒声音刷新一次预览。
        // 太长时先不预览，等切段，免得松手后还要等它算完。
        guard cut != nil || (all.count - lastPartialCount >= Segmenter.sampleRate * 8 / 10
                             && pending.count <= Segmenter.minSegment * 5 / 4) else { return }
        let piece = cut.map { pending.prefix($0) } ?? pending
        busy = true
        lastPartialCount = all.count
        lastPartialText = nil
        let id = session, vocab = vocabulary
        queue.async {
            let text = self.recognize(piece, vocab.hotwordString)
            DispatchQueue.main.async {
                guard id == self.session else { return }
                self.busy = false
                guard let text else { return }           // 识别失败：声音还在，下次再试
                if cut != nil {
                    self.consumed += piece.count
                    self.committed.append(text)
                    self.lastPartialCount = self.consumed
                } else {
                    self.lastPartialText = text
                }
                if self.phase == .recording {
                    self.partial = vocab.apply(to: TextJoiner.join(self.committed + (cut == nil ? [text] : [])))
                }
            }
        }
    }
}
