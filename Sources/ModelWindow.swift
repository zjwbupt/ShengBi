import SwiftUI
import UniformTypeIdentifiers

private func gb(_ n: Int64) -> String { String(format: "%.1f GB", Double(n) / 1e9) }

struct ModelView: View {
    @ObservedObject var store: ModelStore
    @State private var deleting: ModelSpec?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.selectedID == nil ? "先选一个识别模型" : "识别模型").font(.title2.bold())
                Text("模型只需下载一次，之后识别全在这台 Mac 上完成，不联网。").foregroundStyle(.secondary)
            }
            ForEach(ModelSpec.all) { card($0) }
            HStack {
                Button("导入已下载的文件…", action: pick).buttonStyle(.link)
                Spacer()
                if let n = store.notice { Text(n).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .padding(22)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .alert("删除 \(deleting?.name ?? "")？", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { m in
            Button("删除", role: .destructive) { store.delete(m.id) }
            Button("取消", role: .cancel) {}
        } message: { Text("会释放 \(gb($0.size)) 磁盘空间，以后要用需要重新下载。") }
    }

    private func card(_ m: ModelSpec) -> some View {
        let installed = store.isInstalled(m.id), current = store.selectedID == m.id
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                .font(.title2).foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(m.name).font(.headline)
                    if m.id == ModelStore.recommendedID {
                        Text("推荐这台 Mac").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: Capsule()).foregroundStyle(.tint)
                    }
                }
                Text(m.summary)
                Text(m.detail).font(.callout).foregroundStyle(.secondary)
                status(m)
            }
            Spacer(minLength: 8)
            actions(m, installed: installed, current: current)
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: current ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { store.select(m.id) }
    }

    @ViewBuilder private func status(_ m: ModelSpec) -> some View {
        switch store.activity[m.id] {
        case .downloading(let done, let speed):
            ProgressView(value: min(1, Double(done) / Double(m.size))).padding(.top, 4)
            Text("\(gb(done)) / \(gb(m.size))" + (speed > 0 ? String(format: " · %.1f MB/s · 约剩 %d 分钟", speed / 1e6, max(1, Int(Double(m.size - done) / speed / 60 + 0.5))) : " · 正在选择较快的下载源…"))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        case .verifying:
            ProgressView().progressViewStyle(.linear).padding(.top, 4)
            Text("正在校验…").font(.caption).foregroundStyle(.secondary)
        case .failed(let e):
            Text(e).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        case nil: EmptyView()
        }
    }

    @ViewBuilder private func actions(_ m: ModelSpec, installed: Bool, current: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if store.isBusy(m.id) { Button("暂停") { store.cancel(m.id) } }
            else if current { Text("使用中").foregroundStyle(.secondary) }
            else if installed { Button("使用") { store.select(m.id) } }
            else { Button(store.resumable(m) ? "继续下载" : "下载 \(gb(m.size))") { store.download(m) } }
            if installed, store.canDelete(m.id) {
                Button("删除", role: .destructive) { deleting = m }.buttonStyle(.link).font(.callout)
            }
        }
    }

    private func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data]
        p.message = "选择同一模型的两个 Q8_0 文件（主模型和 mmproj）"
        if p.runModal() == .OK { store.importFiles(p.urls) }
    }
}

final class ModelWindow {
    private var window: NSWindow?
    func show(_ store: ModelStore) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ModelView(store: store)))
            w.title = "声笔"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
