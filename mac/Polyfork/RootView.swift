import SwiftUI

/// The main window: a sidebar with the library pages, and the page beside it.
struct RootView: View {
    @Environment(Router.self) private var router
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue
    @State private var columns = NavigationSplitViewVisibility.all
    private var server = Server.shared

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            // Not a List: a sidebar List draws its rows at the system's sidebar
            // size whatever the font says, and these follow 界面大小.
            ScrollView {
                VStack(alignment: .leading, spacing: 2 * interfaceSize) {
                    ForEach(Page.allCases) { page in
                        SidebarRow(page: page, size: InterfaceSize.from(interfaceSize), selected: Page.of(router.mainPath) == page) {
                            if Page.of(router.mainPath) != page { router.mainPath = page.path }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
            }
            .navigationSplitViewColumnWidth(min: 170 * interfaceSize, ideal: 200 * interfaceSize, max: 300)
        } detail: {
            ServerGate { base in
                // Pages move to SwiftUI one at a time; the rest are still web pages.
                if Page.of(router.mainPath) == .works {
                    WorksView(api: API(base: base))
                        .environment(\.interfaceScale, interfaceSize)
                } else if Page.of(router.mainPath) == .library {
                    LibraryPage(api: API(base: base))
                        .environment(\.interfaceScale, interfaceSize)
                } else if Page.of(router.mainPath) == .templates {
                    // /templates?t=<id> (from the editor) opens with that template chosen.
                    TemplatesPage(api: API(base: base), initialSelection: URLComponents(string: router.mainPath)?.queryItems?.first { $0.name == "t" }?.value)
                        .id(router.mainPath)
                        .environment(\.interfaceScale, interfaceSize)
                } else if Page.of(router.mainPath) == .palettes {
                    // /palettes/<id>?project=<id> (from the editor) opens that palette, aimed at that project.
                    let link = URLComponents(string: router.mainPath)
                    PalettesPage(api: API(base: base),
                                 initialPalette: link.map { $0.path.split(separator: "/").dropFirst().first.map(String.init) } ?? nil,
                                 initialProject: link?.queryItems?.first { $0.name == "project" }?.value)
                        .id(router.mainPath)
                        .environment(\.interfaceScale, interfaceSize)
                } else {
                    WebPage(base: base, path: router.mainPath, kind: .main, zoom: interfaceSize,
                            onNavigated: { router.mainPath = $0 },
                            onElsewhere: { router.open($0) })
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .navigationTitle(Page.of(router.mainPath)?.label ?? "Polyfork")
        .toolbar(removing: .title)
        .frame(minWidth: 900, minHeight: 600)
        .onAppear {
            router.openWindow = openWindow
            router.openSettings = openSettings
        }
    }
}

/// A sidebar row that follows 界面大小, drawn like the system's: the current
/// page filled with the accent colour, a light highlight under the pointer.
private struct SidebarRow: View {
    let page: Page
    let size: InterfaceSize
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * size.rawValue) {
                Image(systemName: page.symbol)
                    .font(.system(size: size.sidebarFont + 2))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .frame(width: 22 * size.rawValue)
                Text(page.label)
                    .font(.system(size: size.sidebarFont, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30 * size.rawValue)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 8 * size.rawValue, style: .continuous)
                    .fill(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.06 : 0)))
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Shows its content once the local server answers, and says so while it starts or if it can't.
struct ServerGate<Content: View>: View {
    @ViewBuilder var content: (URL) -> Content
    private var server = Server.shared

    init(@ViewBuilder content: @escaping (URL) -> Content) { self.content = content }

    var body: some View {
        switch server.state {
        case .starting:
            ProgressView("正在启动 Polyfork…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Polyfork 没能启动", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message).textSelection(.enabled)
            } actions: {
                HStack {
                    Button("重试") { server.start() }
                        .keyboardShortcut(.defaultAction)
                    Button("打开日志") { NSWorkspace.shared.open(Paths.log) }
                }
            }
        case .ready(let base):
            content(base)
        }
    }
}
