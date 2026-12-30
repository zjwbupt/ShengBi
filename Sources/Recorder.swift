import AVFoundation

protocol AudioSource: AnyObject {
    var samples: [Float] { get }
    var currentLevel: Float { get }
    func start() throws
    func stop() -> [Float]
}

/// 按真实速度播放一段录音，用来测试整条听写流程。
final class ReplaySource: AudioSource {
    var data: [Float] = []
    private var began = Date()
    private var frozen: [Float]?
    var duration: Double { Double(data.count) / Double(Segmenter.sampleRate) }
    var samples: [Float] { frozen ?? Array(data.prefix(Int(-began.timeIntervalSinceNow * Double(Segmenter.sampleRate)))) }
    var currentLevel: Float { 0 }
    func start() { began = Date(); frozen = nil }
    func stop() -> [Float] { let s = samples; frozen = s; return s }
}

/// 麦克风 → 16 kHz 单声道 Float。声音只留在内存里，不写盘。
final class Recorder: AudioSource {
    enum Failure: LocalizedError {
        case noInput
        var errorDescription: String? { "没有可用的麦克风" }
    }

    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private let lock = NSLock()
    private var buffer: [Float] = []
    private var level: Float = 0

    var samples: [Float] { lock.lock(); defer { lock.unlock() }; return buffer }
    var currentLevel: Float { lock.lock(); defer { lock.unlock() }; return level }

    func start() throws {
        lock.lock(); buffer.removeAll(keepingCapacity: true); level = 0; lock.unlock()
        try startEngine()
    }

    private func startEngine() throws {
        let engine = AVAudioEngine()       // 每次新建，自动跟随当前默认麦克风
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Segmenter.sampleRate),
                                   channels: 1, interleaved: false)!
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: target) else { throw Failure.noInput }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            let capacity = AVAudioFrameCount(Double(buf.frameLength) * target.sampleRate / format.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buf
            }
            guard let self, let p = out.floatChannelData?[0], out.frameLength > 0 else { return }
            let chunk = UnsafeBufferPointer(start: p, count: Int(out.frameLength))
            let rms = (chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
            self.lock.lock()
            self.buffer.append(contentsOf: chunk)
            self.level = rms
            self.lock.unlock()
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        self.engine = engine
        // 录音途中插拔耳机：接上新设备继续录，已录内容保留。
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                          object: engine, queue: .main) { [weak self] _ in
            guard let self, self.engine != nil else { return }
            self.stopEngine()
            try? self.startEngine()
        }
    }

    private func stopEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    func stop() -> [Float] { stopEngine(); return samples }
}
