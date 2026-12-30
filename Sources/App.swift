import AppKit
import AVFoundation
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let dictation = Dictation()
    private let hotkey = Hotkey()
    private let overlay = Overlay()
    private let store = ModelStore()
    private let modelWindow = ModelWindow()
    private var item: NSStatusItem!
    private var history: [String] = []         // 只留在内存里，退出即清空
    private var meter: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        createVocabularyIfNeeded()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu(); menu.delegate = self
        item.menu = menu

        if let saved = UserDefaults.standard.stringArray(forKey: "triggers") {
            hotkey.triggers = Set(saved.compactMap(Trigger.init))
        }
        hotkey.onAction = { [weak self] in self?.perform($0) }
        dictation.onChange = { [weak self] in self?.refresh() }
        dictation.onText = { [weak self] in self?.deliver($0) }
        dictation.onMessage = { [weak self] in self?.overlay.flash($0) }
        dictation.onAutoStop = { [weak self] in self?.hotkey.reset(); self?.dictation.finish() }
        store.onSelect = { [weak self] in self?.dictation.useModel($0) }
        dictation.useModel(store.directory)
        refresh()
        if store.directory == nil { modelWindow.show(store) }

        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.requestAccessibility() } }
    }

    private func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        installHotkey()
    }

    /// 用户在系统设置里打开权限后自动生效，不用重启 app。
    private func installHotkey() {
        if AXIsProcessTrusted(), hotkey.install() {
            refresh()
            overlay.flash("声笔已就绪：按住 \(triggerText) 说话")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.installHotkey() }
    }

    private var triggerText: String {
        Trigger.allCases.filter(hotkey.triggers.contains).map(\.symbol).joined(separator: " 或 ")
    }

    // MARK: 听写

    private func perform(_ action: HotkeyState.Action) {
        switch action {
        case .start:
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                hotkey.reset(); overlay.flash("请先在系统设置里允许声笔使用麦克风"); return
            }
            guard store.directory != nil else {
                hotkey.reset(); modelWindow.show(store); return
            }
            overlay.model.hint = "请说话…"
            if !dictation.start() {
                hotkey.reset()
                if dictation.phase == .finishing { overlay.flash("上一段还在识别，请稍候") }
            }
        case .finish: dictation.finish()
        case .cancel: dictation.cancel()
        case .none: break
        }
    }

    private func deliver(_ text: String) {
        history.insert(text, at: 0)
        history = Array(history.prefix(10))
        if Inserter.insert(text) == .copiedOnly { overlay.flash("已复制，请按 ⌘V 粘贴") }
    }

    private func refresh() {
        let symbol: String
        switch dictation.phase {
        case .idle:
            symbol = hotkey.isInstalled && dictation.modelError == nil ? "mic" : "mic.slash"
            meter?.invalidate(); meter = nil
            if !overlay.isShowingMessage { overlay.dismiss() }   // 提示文字自己会定时消失
        case .recording:
            symbol = "mic.fill"
            overlay.show(.recording, text: dictation.partial)
            if meter == nil {
                meter = .scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.overlay.push(level: self.dictation.level)
                }
            }
        case .finishing:
            symbol = "ellipsis"
            meter?.invalidate(); meter = nil
            overlay.show(.finishing, text: dictation.partial)
        }
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "声笔")
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, to m: NSMenu? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self
            (m ?? menu).addItem(i); return i
        }
        let status: String
        if let e = dictation.modelError { status = e }
        else if !hotkey.isInstalled { status = "等待“辅助功能”权限" }
        else if !dictation.modelReady { status = "正在加载模型…" }
        else { status = "按住 \(triggerText) 说话，松开上屏" }
        _ = add(status)
        if hotkey.isInstalled { _ = add("短按一下可免按，再按结束；Esc 取消") }
        else { _ = add("打开辅助功能设置…", #selector(openAccessibility)) }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            _ = add("打开麦克风设置…", #selector(openMicrophone))
        }
        menu.addItem(.separator())

        let keys = NSMenu()
        for t in Trigger.allCases {
            let i = add(t.title, #selector(toggleTrigger(_:)), to: keys)
            i.representedObject = t.rawValue
            i.state = hotkey.triggers.contains(t) ? .on : .off
        }
        add("触发键").submenu = keys

        let recent = NSMenu()
        for h in history {
            let i = add(h.count > 40 ? h.prefix(40) + "…" : h, #selector(copyHistory(_:)), to: recent)
            i.representedObject = h
        }
        let r = add("最近输入（点击复制）"); r.submenu = recent; r.isEnabled = !history.isEmpty
        _ = add("识别模型：\(store.selected?.name ?? "未安装")…", #selector(openModels))
        _ = add("编辑词库…", #selector(openVocabulary))
        add("开机自动启动", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        _ = add("退出声笔", #selector(quit))
    }

    @objc private func toggleTrigger(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let t = Trigger(rawValue: raw) else { return }
        var next = hotkey.triggers
        if next.contains(t) { next.remove(t) } else { next.insert(t) }
        guard !next.isEmpty else { overlay.flash("至少保留一个触发键"); return }
        hotkey.triggers = next
        UserDefaults.standard.set(next.map(\.rawValue), forKey: "triggers")
    }

    @objc private func openModels() { modelWindow.show(store) }

    @objc private func copyHistory(_ i: NSMenuItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(i.representedObject as? String ?? "", forType: .string)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { overlay.flash("设置失败：\(error.localizedDescription)") }
    }

    private func createVocabularyIfNeeded() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: Paths.vocabulary.path) {
            try? Vocabulary.template.write(to: Paths.vocabulary, atomically: true, encoding: .utf8)
        }
    }

    @objc private func openVocabulary() {
        createVocabularyIfNeeded()
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([Paths.vocabulary], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
    @objc private func openAccessibility() { openPrivacy("Privacy_Accessibility") }
    @objc private func openMicrophone() { openPrivacy("Privacy_Microphone") }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ note: Notification) { dictation.shutdown() }
}

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.count > 2, args[1] == "--transcribe" { exit(transcribe(Array(args.dropFirst(2)))) }
        if args.count == 3, args[1] == "--download" { download(args[2]) }
        if args.count > 2, args[1] == "--simulate" { simulate(Array(args.dropFirst(2))) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// 命令行下载模型，和窗口里的按钮走同一条路径。
    private static func download(_ id: String) -> Never {
        let store = ModelStore()
        guard let spec = ModelSpec.all.first(where: { $0.id == id }) else { print("没有这个模型：\(id)"); exit(1) }
        store.download(spec)
        var last = Date.distantPast
        while store.isBusy(id) {
            RunLoop.main.run(until: Date() + 0.1)
            if -last.timeIntervalSinceNow > 5, let a = store.activity[id] { print(a); last = Date() }
        }
        if case .failed(let e) = store.activity[id] { print("失败：" + e); exit(1) }
        print("已安装：\(store.directory?.path ?? "?")"); exit(0)
    }

    /// 命令行用的模型：SHENGBI_MODEL 可以是模型 id 或目录，默认用当前选中的。
    private static var cliModel: URL? {
        guard let m = ProcessInfo.processInfo.environment["SHENGBI_MODEL"] else { return ModelStore().directory }
        return ModelStore.installedDirectory(m) ?? URL(fileURLWithPath: m)
    }

    private static func load(_ path: String) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil else { return nil }
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    /// 按真实速度模拟一次听写（不碰麦克风、键盘和剪贴板），报告松手后要等多久。
    private static func simulate(_ files: [String]) -> Never {
        let source = ReplaySource(), d = Dictation(source: source)
        d.useModel(cliModel)
        while !d.modelReady, d.modelError == nil { RunLoop.main.run(until: Date() + 0.05) }
        Engine.injectedFailures = Int(ProcessInfo.processInfo.environment["SHENGBI_FAIL"] ?? "") ?? 0
        for f in files {
            guard let s = load(f) else { print("\(f): 需要 16kHz 单声道音频"); exit(1) }
            source.data = s
            var done = false, last = "", released = Date()
            let report = { (t: String) in
                print(String(format: "== %.1fs 音频，松手后 %.2fs 出字：", source.duration, -released.timeIntervalSinceNow) + t); done = true
            }
            d.onChange = { if d.partial != last, !d.partial.isEmpty { last = d.partial; print("   预览 " + last) } }
            d.onText = report
            d.onMessage = { report("[提示] " + $0) }
            _ = d.start()
            RunLoop.main.run(until: Date() + source.duration)
            released = Date(); d.finish()
            while !done { RunLoop.main.run(until: Date() + 0.02) }
        }
        d.shutdown()
        exit(0)
    }

    /// 命令行识别音频文件，走和听写相同的引擎与词库，用来测试。
    private static func transcribe(_ files: [String]) -> Int32 {
        do {
            let vocab = Vocabulary(text: (try? String(contentsOf: Paths.vocabulary, encoding: .utf8)) ?? "")
            var t = Date()
            let engine = try Engine(directory: cliModel ?? Paths.models)
            print(String(format: "加载模型 %.2fs", -t.timeIntervalSinceNow))
            for f in files {
                guard let s = load(f) else { print("\(f): 需要 16kHz 单声道音频"); return 1 }
                t = Date()
                var parts: [String] = [], rest = s[...]
                while let c = Segmenter.cutPoint(rest) {
                    parts.append(engine.transcribe(rest.prefix(c), hotwords: vocab.hotwordString) ?? "[识别失败]"); rest = rest.dropFirst(c)
                }
                parts.append(engine.transcribe(rest, hotwords: vocab.hotwordString) ?? "[识别失败]")
                print(String(format: "[%.1fs 音频，%.2fs 识别，%d 段] ", Double(s.count) / 16_000, -t.timeIntervalSinceNow, parts.count)
                      + vocab.apply(to: TextJoiner.join(parts)))
            }
            return 0
        } catch { print(error.localizedDescription); return 1 }
    }
}
