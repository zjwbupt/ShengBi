import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "  ok   \(name)" : "  FAIL \(name)"); if !ok { failed += 1 } }

// 按键
var h = HotkeyState()
check(h.handle(.triggerDown, at: 0) == .start && h.handle(.triggerUp, at: 1) == .finish && !h.isRecording, "按住说话，松开结束")
check(h.handle(.triggerDown, at: 2) == .start && h.handle(.triggerUp, at: 2.1) == .none && h.isRecording, "短按进入免按模式")
check(h.handle(.otherKeyDown, at: 3) == .none && h.isRecording, "免按模式下打字不打断")
check(h.handle(.triggerDown, at: 4) == .finish && h.handle(.triggerUp, at: 4.1) == .none && !h.isRecording, "再按一次结束")
check(h.handle(.triggerDown, at: 5) == .start && h.handle(.otherKeyDown, at: 5.1) == .cancel && h.handle(.triggerUp, at: 5.2) == .none, "组合键不触发")
check(h.handle(.escape, at: 6) == .none, "空闲时 Esc 不受影响")
_ = h.handle(.triggerDown, at: 7); check(h.handle(.escape, at: 8) == .cancel && !h.isRecording, "录音中 Esc 取消")

_ = h.handle(.triggerDown, at: 9); check(h.handle(.triggerDown, at: 12) == .finish && !h.isRecording, "漏收松键时可再按结束")

// 切段
let sr = Segmenter.sampleRate
func tone(_ sec: Double, _ amp: Float = 0.1) -> [Float] { (0..<Int(sec * Double(sr))).map { amp * sin(Float($0) * 0.08) } }
func hush(_ sec: Double) -> [Float] { [Float](repeating: 0.0005, count: Int(sec * Double(sr))) }
check(Segmenter.cutPoint(tone(5)[...]) == nil, "短语音不切")
check(Segmenter.cutPoint(tone(12)[...]) == nil, "无停顿且未超长不切")
let a = tone(10) + hush(0.6) + tone(4)
if let c = Segmenter.cutPoint(a[...]) { check(c > 10 * sr && c < Int(10.6 * Double(sr)), "切在停顿中间") } else { check(false, "切在停顿中间") }
let b = tone(3) + a
if let c = Segmenter.cutPoint(b[(3 * sr)...]) { check(c > 10 * sr && c < Int(10.6 * Double(sr)), "切片下标偏移正确") } else { check(false, "切片下标偏移正确") }
if let c = Segmenter.cutPoint(tone(26)[...]) { check(c >= 4 * sr && c <= 26 * sr, "超长强制切") } else { check(false, "超长强制切") }
check(!Segmenter.hasSpeech(hush(2)[...]) && Segmenter.hasSpeech((hush(1) + tone(0.5))[...]) && !Segmenter.hasSpeech([][...]), "静音检测")

check(!Segmenter.hasSpeech((0..<sr * 3).map { _ in Float.random(in: -0.05...0.05) }[...]), "平稳噪声不当成人声")

// 词库
let v = Vocabulary(text: "# 注释\n T3 Code \n\nT三 => T3\na,b\n嗯， =>")
check(v.hotwordString == "T3 Code,a b", "热词解析")
check(v.apply(to: "嗯，用t三写") == "用T3写", "替换")
let n = Vocabulary(text: "GitHub\nT3 Code\nmacOS\nC++")
check(n.apply(to: "用Git Hub和github上的T3code，Mac OS，c++，GitHubs") == "用GitHub和GitHub上的T3 Code，macOS，C++，GitHubs", "常用词统一写法")
check(Vocabulary(text: "T三 => T3\nA+ => $1").apply(to: "用 T 三 Code，a +") == "用 T3 Code，$1", "替换忽略空格，特殊字符安全")
check(TextJoiner.join(["你好。", " hello", "world ", "", "再见"]) == "你好。hello world再见", "多段拼接")
print(failed == 0 ? "全部通过" : "\(failed) 个失败"); exit(failed == 0 ? 0 : 1)
