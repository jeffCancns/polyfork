import AppKit
import SwiftUI

private enum SettingsKey {
    static let quitAfterLastWindow = "quitAfterLastWindow"
    static let commentProvider = "editor.commentProvider"
    static let filmstripOpen = "editor.filmstripOpen"
}

struct SettingsView: View {
    @State private var tab = Self.initialTab

    var body: some View {
        TabView(selection: $tab) {
            Tab("通用", systemImage: "gearshape", value: "general") {
                GeneralSettingsTab()
            }
            Tab("编辑器", systemImage: "slider.horizontal.3", value: "editor") {
                EditorSettingsTab()
            }
            Tab("字体", systemImage: "f.cursive", value: "fonts") {
                FontSettingsTab()
            }
            Tab("命令行与 Agent", systemImage: "terminal", value: "cli") {
                CLISettingsTab()
            }
            Tab("数据", systemImage: "externaldrive", value: "data") {
                DataSettingsTab()
            }
        }
    }

    /// `-DVSettingsTab fonts` opens on that tab, for snapshots (see DebugSnapshot).
    private static var initialTab: String {
        #if DEBUG
        UserDefaults.standard.string(forKey: "DVSettingsTab") ?? "general"
        #else
        "general"
        #endif
    }
}

private struct GeneralSettingsTab: View {
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue
    @AppStorage(SettingsKey.quitAfterLastWindow) private var quitAfterLastWindow = true

    private var selectedSize: InterfaceSize {
        InterfaceSize.from(interfaceSize)
    }

    private var interfaceSizeBinding: Binding<InterfaceSize> {
        Binding(
            get: { InterfaceSize.from(interfaceSize) },
            set: { interfaceSize = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("界面大小", selection: interfaceSizeBinding) {
                    ForEach(InterfaceSize.allCases) { size in
                        Text(size.label).tag(size)
                    }
                }
                .pickerStyle(.segmented)

                LabeledContent("预览") {
                    Text("改一下标题的颜色")
                        .font(.system(size: CGFloat(13 * selectedSize.rawValue)))
                        .frame(minHeight: 26)
                }
            } footer: {
                Text("放大或缩小所有页面里的文字和按钮。⌘+、⌘− 和 ⌘0 留给编辑器缩放画布。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("外观") {
                    Text("跟随系统")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Button("在「系统设置 › 外观」里切换浅色和深色。") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension") {
                        _ = NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.footnote)
            }

            Section {
                Toggle("关闭最后一个窗口后退出 Polyfork", isOn: $quitAfterLastWindow)
            } footer: {
                Text("不勾选时，关掉所有窗口后 Polyfork 仍在程序坞里，作品随时可以再打开。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .settingsTabForm()
    }
}

private struct EditorSettingsTab: View {
    @AppStorage(SettingsKey.commentProvider) private var commentProvider = ""
    @AppStorage(SettingsKey.filmstripOpen) private var filmstripOpen = true
    @State private var providers: [AIProvider] = []
    @State private var loadError: String?
    private var server = Server.shared

    var body: some View {
        Form {
            Section {
                Picker("默认修改 AI", selection: $commentProvider) {
                    Text("不指定").tag("")
                    ForEach(providers) { provider in
                        Text(provider.available ? provider.name : "\(provider.name)（未安装）")
                            .tag(provider.id)
                    }
                }

                if let loadError {
                    Text("没能读取 AI 列表：\(loadError)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }

                Toggle("新打开作品时展开画板胶片条", isOn: $filmstripOpen)
            } footer: {
                Text("这些是新打开编辑器时的默认值；在编辑器里改过的，会以编辑器里的为准，直到这里再改一次。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .settingsTabForm()
        .task(id: server.state) {
            await loadProviders()
        }
    }

    private func loadProviders() async {
        providers = []
        loadError = nil
        guard case .ready(let base) = server.state else { return }
        do {
            let loaded = try await API(base: base).providers()
            guard !Task.isCancelled else { return }
            providers = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }
}

private struct CLISettingsTab: View {
    private enum InstallTarget {
        case cli
        case skill
    }

    @State private var status = Setup.Status(cli: false, skill: false)
    @State private var running: InstallTarget?
    @State private var result: Setup.Result?

    var body: some View {
        Form {
            Section {
                toolRow(
                    title: "polyfork 命令",
                    path: Setup.cliLink,
                    installed: status.cli,
                    isRunning: running == .cli
                ) {
                    install(.cli)
                }

                toolRow(
                    title: "Agent skill",
                    path: abbreviateHome(Setup.skillLink),
                    installed: status.skill,
                    isRunning: running == .skill
                ) {
                    install(.skill)
                }

                if let result, result.ok || result.message != nil {
                    resultRow(result)
                }
            } footer: {
                Text("装好以后，终端和 Claude Code、Codex 等 Agent 就能直接用 Polyfork 改图。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .settingsTabForm()
        .onAppear {
            status = Setup.status()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = Setup.status()
        }
    }

    private func toolRow(
        title: String,
        path: String,
        installed: Bool,
        isRunning: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if isRunning {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityLabel("正在安装")
            } else if installed {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text("已安装")
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            } else {
                Text("未安装")
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button(installed ? "重新安装…" : "安装…", action: action)
                .disabled(running != nil)
                .fixedSize()
        }
    }

    private func resultRow(_ result: Setup.Result) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(result.ok ? Color.green : Color.orange)
                .accessibilityLabel(result.ok ? "安装成功" : "安装失败")
            VStack(alignment: .leading, spacing: 2) {
                if let message = result.message, !message.isEmpty {
                    Text(message)
                }
                if let detail = result.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func install(_ target: InstallTarget) {
        guard running == nil else { return }
        running = target
        result = nil
        Task {
            let outcome: Setup.Result
            switch target {
            case .cli:
                outcome = await Setup.installCLI()
            case .skill:
                outcome = await Setup.installSkill()
            }
            status = Setup.status()
            result = (outcome.ok || outcome.message != nil) ? outcome : nil
            running = nil
        }
    }
}

private struct DataSettingsTab: View {
    @State private var logExists = false
    @State private var cacheBytes = 0
    @State private var confirmRestart = false
    private var server = Server.shared

    var body: some View {
        Form {
            Section("服务") {
                LabeledContent("本地服务") {
                    serverStatusView
                }

                if case .failed(let message) = server.state, !message.isEmpty {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }

                Button("重新启动服务…") {
                    confirmRestart = true
                }
                .disabled(server.state == .starting)
            }

            Section {
                LabeledContent("缩略图缓存") {
                    HStack(spacing: 12) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("清除") {
                            clearCache()
                        }
                        .fixedSize()
                    }
                }
            } header: {
                Text("缓存")
            } footer: {
                Text("只删除本机缓存的预览图，作品不受影响。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("数据文件夹")
                        Text(abbreviateHome(Paths.data.path))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 8)
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([Paths.data])
                    }
                    .fixedSize()
                }

                LabeledContent("服务日志") {
                    Button("打开") {
                        _ = NSWorkspace.shared.open(Paths.log)
                    }
                    .disabled(!logExists)
                }
            } footer: {
                Text("作品、素材和模板都存在这里。命令行和 Agent 用的也是这一份。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("版本") {
                    Text(AppInfo.version)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .settingsTabForm()
        .confirmationDialog(
            "重新启动本地服务？",
            isPresented: $confirmRestart,
            titleVisibility: .visible
        ) {
            Button("重新启动") {
                Server.shared.stop()
                Server.shared.start()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("打开的编辑器会重新连接，没保存的修改可能丢失。")
        }
        .onAppear {
            refreshStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
        .onChange(of: server.state) { _, _ in
            refreshStatus()
        }
    }

    @ViewBuilder
    private var serverStatusView: some View {
        switch server.state {
        case .ready(let url):
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text("运行中")
                }
                .fixedSize()
                Text(hostPort(of: url))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        case .starting:
            HStack(spacing: 6) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("正在启动…")
                    .foregroundStyle(.secondary)
            }
        case .failed:
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("没能启动")
            }
        }
    }

    private func refreshStatus() {
        logExists = FileManager.default.fileExists(atPath: Paths.log.path)
        cacheBytes = RemoteImageLoader.session.configuration.urlCache?.currentDiskUsage ?? 0
    }

    private func clearCache() {
        RemoteImageLoader.session.configuration.urlCache?.removeAllCachedResponses()
        cacheBytes = RemoteImageLoader.session.configuration.urlCache?.currentDiskUsage ?? 0
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            cacheBytes = RemoteImageLoader.session.configuration.urlCache?.currentDiskUsage ?? 0
        }
    }
}

private func hostPort(of url: URL) -> String {
    guard let host = url.host, !host.isEmpty else {
        return url.absoluteString
    }
    if let port = url.port {
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
    return host
}

private func abbreviateHome(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

private extension View {
    func settingsTabForm() -> some View {
        self
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 520)
            .fixedSize(horizontal: false, vertical: true)
    }
}
