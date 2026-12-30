import Foundation

/// 触发键状态机：按住说话、松开结束；短按一下进入免按模式，再按一次结束。
struct HotkeyState {
    enum Event { case triggerDown, triggerUp, otherKeyDown, escape }
    enum Action: Equatable { case none, start, finish, cancel }
    enum Phase: Equatable { case idle, holding(since: TimeInterval), handsFree }

    static let tapThreshold: TimeInterval = 0.35
    private(set) var phase: Phase = .idle

    var isRecording: Bool { phase != .idle }

    mutating func handle(_ event: Event, at now: TimeInterval) -> Action {
        switch (phase, event) {
        case (.idle, .triggerDown):
            phase = .holding(since: now)
            return .start
        case (.holding(let since), .triggerUp):
            if now - since < Self.tapThreshold {
                phase = .handsFree
                return .none
            }
            phase = .idle
            return .finish
        case (.handsFree, .triggerDown), (.holding, .triggerDown):
            // 后一种情况说明漏收了松键事件，按“结束”处理，避免一直录下去。
            phase = .idle
            return .finish
        case (.holding, .otherKeyDown):
            // 用户其实是在按组合键（例如 ⌥+字母），不是要说话。
            phase = .idle
            return .cancel
        case (.holding, .escape), (.handsFree, .escape):
            phase = .idle
            return .cancel
        default:
            return .none
        }
    }

    mutating func reset() { phase = .idle }
}
