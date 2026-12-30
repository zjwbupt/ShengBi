import SwiftUI

final class OverlayModel: ObservableObject {
    enum Mode: Equatable { case recording, finishing, message(String) }
    @Published var mode: Mode = .recording
    @Published var text = ""
    @Published var hint = ""
    @Published var levels = [Float](repeating: 0, count: 9)
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        VStack {
            Spacer()
            HStack(alignment: .center, spacing: 12) {
                icon.frame(width: 40, height: 24)
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(model.text.isEmpty ? .secondary : .primary)
                    .lineLimit(3)
                    .truncationMode(.head)           // 总是露出最新说的话
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var label: String {
        if case .message(let m) = model.mode { return m }
        if !model.text.isEmpty { return model.text }
        return model.mode == .finishing ? "识别中…" : model.hint
    }

    @ViewBuilder private var icon: some View {
        switch model.mode {
        case .recording:
            HStack(spacing: 2.5) {
                ForEach(model.levels.indices, id: \.self) { i in
                    Capsule().fill(.red).frame(width: 2.5, height: 3 + 21 * CGFloat(min(1, model.levels[i] * 9)))
                }
            }
            .animation(.linear(duration: 0.06), value: model.levels)
        case .finishing: ProgressView().controlSize(.small)
        case .message: Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(.secondary)
        }
    }
}

/// 屏幕底部的悬浮窗，不抢焦点、不挡鼠标。
final class Overlay {
    let model = OverlayModel()
    private var hide: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: .init(x: 0, y: 0, width: 640, height: 160),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: OverlayView(model: model))
        return p
    }()

    func show(_ mode: OverlayModel.Mode, text: String = "") {
        hide?.cancel()
        if model.mode != mode { model.mode = mode }
        if model.text != text { model.text = text }
        if !panel.isVisible {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            if let f = screen?.visibleFrame { panel.setFrameOrigin(.init(x: f.midX - 320, y: f.minY + 24)) }
            panel.orderFrontRegardless()
        }
    }

    func flash(_ message: String) {
        show(.message(message))
        let w = DispatchWorkItem { [weak self] in self?.dismiss() }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
    }

    var isShowingMessage: Bool { if case .message = model.mode { return true } else { return false } }
    func push(level: Float) { model.levels = Array(model.levels.dropFirst()) + [level] }
    func dismiss() { hide?.cancel(); panel.orderOut(nil) }
}
