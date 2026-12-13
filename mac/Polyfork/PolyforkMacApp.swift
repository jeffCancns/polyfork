import AppKit
import SwiftUI

@main
struct PolyforkMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var router = Router.shared

    var body: some Scene {
        Window("Polyfork", id: "main") {
            RootView().environment(router)
                .onboardingSheet()
        }
        .defaultSize(width: 1280, height: 820)
        // The pages draw their own large titles: keep the window's bar slim.
        .windowToolbarStyle(.unifiedCompact)
        .commands { AppCommands(router: router) }

        WindowGroup("作品", id: "editor", for: String.self) { $path in
            EditorWindow(path: path ?? "/").environment(router)
        }
        .defaultSize(width: 1440, height: 900)
        .commandsRemoved()
        // Links (polyfork://) go through the app delegate, never into a blank editor window.
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            #if DEBUG
            DebugSnapshot.setUp()
            #endif
            // The first launch takes over the works of davinci, Polyfork's earlier
            // name. Its folder can't be moved while that app still runs on it,
            // and starting on an empty folder instead would leave them behind.
            if let legacy = Paths.legacyDataToAdopt(), Paths.legacyServerRunning(in: legacy) {
                let alert = NSAlert()
                alert.messageText = String(localized: "请先退出 DaVinci")
                alert.informativeText = String(localized: "Polyfork 第一次打开时会接手 DaVinci 里的作品和素材。退出 DaVinci 后，再打开 Polyfork。")
                alert.addButton(withTitle: String(localized: "好"))
                alert.runModal()
                NSApp.terminate(nil)
                return
            }
            Paths.adoptLegacyData()
            Server.shared.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Server.shared.stop() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 设置 › 通用; on unless turned off.
        UserDefaults.standard.object(forKey: "quitAfterLastWindow") as? Bool ?? true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls where url.scheme == "polyfork" { Router.shared.open(link: url) }
        }
    }
}

/// The menu bar. ⌘0, ⌘1, ⌘+ and ⌘− stay free: the editor uses them for the canvas.
struct AppCommands: Commands {
    let router: Router
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("安装命令行工具…") { Task { @MainActor in Setup.report(await Setup.installCLI()) } }
            Button("安装 Agent skill…") { Task { @MainActor in Setup.report(await Setup.installSkill()) } }
        }
        CommandGroup(after: .help) {
            Button("显示引导…") { Onboarding.shared.show() }
        }
        CommandGroup(replacing: .newItem) {
            Button("打开数据文件夹") { NSWorkspace.shared.open(Paths.data) }
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Picker("界面大小", selection: $interfaceSize) {
                ForEach(InterfaceSize.allCases) { Text($0.label).tag($0.rawValue) }
            }
            Divider()
        }
        CommandMenu("前往") {
            ForEach(Page.allCases) { page in
                Button(page.label) { router.open(page.path) }
            }
        }
    }
}
