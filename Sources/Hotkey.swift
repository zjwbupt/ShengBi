import AppKit

enum Trigger: String, CaseIterable {
    case mic, rightOption, rightCommand
    var title: String {
        switch self {
        case .mic: return "🎤 听写键（F5）"
        case .rightOption: return "右 ⌥（Option / Alt）"
        case .rightCommand: return "右 ⌘（Command）"
        }
    }
    var symbol: String { self == .mic ? "🎤" : self == .rightOption ? "右⌥" : "右⌘" }
    var keyCode: Int64 { self == .mic ? 176 : self == .rightOption ? 61 : 54 }
    /// 区分左右修饰键的设备位（IOLLEvent.h：NX_DEVICER*KEYMASK）。
    var deviceMask: UInt64 { self == .rightOption ? 0x40 : self == .rightCommand ? 0x10 : 0 }
}

/// 全局按键监听，需要“辅助功能”权限。
final class Hotkey {
    static let syntheticTag: Int64 = 0x53424921     // 标记自己发出的 ⌘V，避免误当成用户按键

    var triggers: Set<Trigger> = [.mic, .rightOption]
    var onAction: (HotkeyState.Action) -> Void = { _ in }
    private(set) var state = HotkeyState()
    private var active: Trigger?
    private var tap: CFMachPort?

    var isInstalled: Bool { tap != nil }
    func reset() { state.reset(); active = nil }

    func install() -> Bool {
        if tap != nil { return true }
        let mask: CGEventMask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(0) { $0 | (1 << $1.rawValue) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, ref in
            let swallow = Unmanaged<Hotkey>.fromOpaque(ref!).takeUnretainedValue().handle(type, event)
            return swallow ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    /// 返回 true 表示吞掉该事件。
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticTag { return false }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let now = ProcessInfo.processInfo.systemUptime

        if let t = triggers.first(where: { $0.keyCode == code }) {
            let down: Bool
            if t == .mic {
                guard type != .flagsChanged else { return false }
                if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
                down = type == .keyDown
            } else {
                guard type == .flagsChanged else { return false }
                down = event.flags.rawValue & t.deviceMask != 0
                // 和别的修饰键一起按，是快捷键而不是说话。
                let others = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
                    .subtracting(t == .rightOption ? .maskAlternate : .maskCommand)
                if down, !state.isRecording, !others.isEmpty { return false }
            }
            // 免按模式或按住期间，只认同一个键的松开。
            if !down, active != t { return t == .mic }
            if down { active = t }
            send(state.handle(down ? .triggerDown : .triggerUp, at: now))
            return t == .mic        // 🎤 键不再传给系统，自带听写就不会弹出
        }

        guard type == .keyDown, state.isRecording else { return false }
        if code == 53 { send(state.handle(.escape, at: now)); return true }
        if active != .mic { send(state.handle(.otherKeyDown, at: now)) }
        return false
    }

    private func send(_ action: HotkeyState.Action) {
        guard action != .none else { return }
        DispatchQueue.main.async { self.onAction(action) }   // 回调要快，否则系统会停掉监听
    }
}
