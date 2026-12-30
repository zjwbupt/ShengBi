import AppKit
import Carbon

enum Inserter {
    enum Result { case pasted, copiedOnly }
    private static var restore: DispatchWorkItem?
    private static var saved: [[NSPasteboard.PasteboardType: Data]]?

    /// 借剪贴板粘贴到当前光标处，随后还原剪贴板。
    static func insert(_ text: String) -> Result {
        let pb = NSPasteboard.general
        // 密码框等安全输入场景，或没有权限时，只放进剪贴板。
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else {
            pb.clearContents(); pb.setString(text, forType: .string)
            return .copiedOnly
        }
        if restore == nil { saved = snapshot(pb) }       // 连续输入时保留最初的内容
        restore?.cancel()

        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // 约定俗成的标记：让 Alfred 等剪贴板历史忽略这一条。
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pb.clearContents()
        pb.writeObjects([item])
        let mine = pb.changeCount

        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.setIntegerValueField(.eventSourceUserData, value: Hotkey.syntheticTag)
            e?.post(tap: .cgSessionEventTap)
        }

        let work = DispatchWorkItem {
            defer { restore = nil; saved = nil }
            guard pb.changeCount == mine, let saved else { return }   // 期间用户又复制了别的，就不动
            pb.clearContents()
            pb.writeObjects(saved.map { dict in
                let i = NSPasteboardItem()
                dict.forEach { i.setData($1, forType: $0) }
                return i
            })
        }
        restore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        return .pasted
    }

    private static func snapshot(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
    }
}
