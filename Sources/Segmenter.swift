import Foundation

/// 长语音切段：边说边把已经说完的部分识别掉，松手后只需处理最后一小段。
enum Segmenter {
    static let sampleRate = 16_000
    static let frame = 480                    // 30 ms
    static let minSegment = 8 * sampleRate    // 不足 8 秒不切，保留上下文
    static let maxSegment = 18 * sampleRate   // 超过 18 秒强制切
    static let minPauseFrames = 15            // 约 0.45 秒停顿

    static func frameLevels(_ s: ArraySlice<Float>) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(s.count / frame)
        var i = s.startIndex
        while i + frame <= s.endIndex {
            var sum: Float = 0
            for j in i..<(i + frame) { sum += s[j] * s[j] }
            out.append((sum / Float(frame)).squareRoot())
            i += frame
        }
        return out
    }

    /// 是否包含人声：静音和平稳噪声直接丢弃，避免模型凭空编字。
    static func hasSpeech(_ s: ArraySlice<Float>) -> Bool {
        let levels = frameLevels(s)
        guard levels.filter({ $0 > 0.004 }).count >= 4 else { return false }   // 至少约 0.12 秒有声音
        // 人声音量起伏大，风扇、空调之类的底噪很平。
        let sorted = levels.sorted()
        return sorted[(sorted.count - 1) * 95 / 100] > 1.5 * sorted[(sorted.count - 1) / 10]
    }

    /// 是否有任何明显的声音（比 hasSpeech 宽松，宁可多算一次也不漏字）。
    static func hasSound(_ s: ArraySlice<Float>) -> Bool { frameLevels(s).filter { $0 > 0.003 }.count >= 2 }

    /// 返回相对 pending 起点的切点；还不该切时返回 nil。
    static func cutPoint(_ pending: ArraySlice<Float>) -> Int? {
        guard pending.count >= minSegment else { return nil }
        let levels = frameLevels(pending)
        let sorted = levels.sorted()
        let loud = sorted[Int(Double(sorted.count - 1) * 0.9)]
        let quiet = max(0.004, loud * 0.12)
        let first = minSegment / 2 / frame       // 前 4 秒内不切

        var bestStart = 0, bestLen = 0, start = -1
        for i in first..<levels.count {
            if levels[i] < quiet {
                if start < 0 { start = i }
                if i - start + 1 > bestLen { bestStart = start; bestLen = i - start + 1 }
            } else { start = -1 }
        }
        if bestLen >= minPauseFrames { return (bestStart + bestLen / 2) * frame }

        guard pending.count >= maxSegment else { return nil }
        // 一直没停顿：在最安静的约 0.2 秒处切。
        let w = 7
        var bestI = first, best = Float.greatestFiniteMagnitude
        for i in first..<(levels.count - w) {
            let e = levels[i..<(i + w)].reduce(0, +)
            if e < best { best = e; bestI = i }
        }
        return (bestI + w / 2) * frame
    }
}
