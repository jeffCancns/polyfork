import SwiftUI

/// One work in a window of its own. Its title is the work's name.
///
/// The canvas is the web editor; the toolbar and the layer panel are native
/// and talk to it through `EditorModel`.
struct EditorWindow: View {
    let path: String
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue
    @State private var current: String?
    @State private var loadedName = ""
    @State private var model = EditorModel()
    @State private var banner: Banner?

    private var shown: String { current ?? path }

    /// p_xxx in /editor/p_xxx?b=yyy
    private var projectID: String {
        let p = shown.split(separator: "?", maxSplits: 1).first.map(String.init) ?? shown
        return p.replacingOccurrences(of: "/editor/", with: "").split(separator: "/").first.map(String.init) ?? ""
    }

    private var name: String {
        model.connected && !model.state.name.isEmpty ? model.state.name : loadedName
    }

    /// Under the title: whether the work is saved, and that it is a template.
    private var subtitle: String {
        guard model.connected else { return "" }
        let s = model.state
        let saved = switch s.saveState {
        case "saving": "保存中…"
        case "dirty": "有未保存的修改"
        case "error": "保存失败"
        default: "已保存"
        }
        if s.viewOnly { return "模板 · 只读预览" }
        return s.isTemplate ? "模板 · \(saved)" : saved
    }

    /// The title is the work's name, renamed by editing it in place (once the
    /// page is up and the work is not a template on view).
    private var titleBinding: Binding<String> {
        Binding(
            get: { name.isEmpty ? "Polyfork" : name },
            set: { next in
                guard model.connected, !model.state.viewOnly else { return }
                let n = next.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !n.isEmpty, n != name else { return }
                Task { loadedName = await model.rename(n) }
            })
    }

    /// The right-hand panel (properties or the AI edit panel); a template on
    /// view keeps the web's read-only one.
    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { model.connected && (!model.state.viewOnly || model.state.cover != nil || !model.state.selected.isEmpty) },
            set: { _ in })
    }

    /// The page owns these sheets: they show while its state says so, and a
    /// dismissal (Esc, clicking away) tells it.
    private var cropBinding: Binding<EditorCrop?> {
        Binding(get: { model.state.crop }, set: { if $0 == nil, model.state.crop != nil { Task { await model.cancelCrop() } } })
    }
    private var platformBinding: Binding<Bool> {
        Binding(get: { model.state.platformPreview }, set: { if !$0, model.state.platformPreview { Task { await model.closePlatformPreview() } } })
    }
    private var helpBinding: Binding<Bool> {
        Binding(get: { model.state.help }, set: { if !$0, model.state.help { Task { await model.closeHelp() } } })
    }

    /// Native chrome floating over the canvas: the selection's comment box and the drawers.
    private var canvasOverlays: some View {
        ZStack(alignment: .topLeading) {
            if model.state.dropping { DropHint() }
            SelectionCommentBox(model: model, zoom: interfaceSize)
            EditorDrawer(model: model)
        }
        .environment(\.interfaceScale, interfaceSize)
    }

    var body: some View {
        ServerGate { base in
            NavigationSplitView {
                LayerPanelView(model: model, base: base)
                    .environment(\.interfaceScale, interfaceSize)
                    .navigationSplitViewColumnWidth(min: 200, ideal: 252 * interfaceSize, max: 400)
            } detail: {
                VStack(spacing: 0) {
                WebPage(base: base, path: shown, kind: .editor, zoom: interfaceSize,
                        onNavigated: { current = $0 },
                        onElsewhere: { p in
                            router.open(p)
                            dismiss()
                        },
                        editor: model)
                .overlay(alignment: .topLeading) { canvasOverlays }
                FilmstripBar(model: model)
                    .environment(\.interfaceScale, interfaceSize)
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .banner($banner)
                .inspector(isPresented: inspectorShown) {
                    Group {
                        if model.state.viewOnly, let cover = model.state.cover {
                            CoverInfoPanel(cover: cover)
                        } else if model.state.rightPanel == "comments" {
                            CommentsPanelView(model: model)
                        } else {
                            PropertiesPanel(model: model)
                        }
                    }
                    .environment(\.interfaceScale, interfaceSize)
                        .inspectorColumnWidth(min: 260, ideal: 290 * interfaceSize, max: 420)
                }
            }
            .toolbar { EditorToolbar(model: model) }
            .sheet(item: cropBinding) { crop in
                CropSheet(model: model, crop: crop)
                    .environment(\.interfaceScale, interfaceSize)
            }
            .sheet(isPresented: platformBinding) {
                MacPlatformPreview(source: .editor(model))
                    .environment(\.interfaceScale, interfaceSize)
            }
            .sheet(isPresented: helpBinding) {
                ShortcutsSheet(model: model)
                    .environment(\.interfaceScale, interfaceSize)
            }
            .task(id: projectID) {
                model.base = base
                await loadName(base)
            }
        }
        .navigationTitle(titleBinding)
        .toolbarRole(.editor)
        .navigationSubtitle(subtitle)
        .frame(minWidth: 960, minHeight: 620)
        #if DEBUG
        // -DVSelectLayer <name>: select that layer once the page is up (screenshots).
        .onChange(of: model.connected) { _, up in
            guard up, let name = UserDefaults.standard.string(forKey: "DVSelectLayer"),
                  let row = model.state.rows.first(where: { $0.name == name }) else { return }
            Task { await model.select([row.id]) }
        }
        // -DVComments 1: open the AI edit panel (screenshots).
        .onChange(of: model.connected) { _, up in
            if up, UserDefaults.standard.bool(forKey: "DVComments") { Task { await model.showComments() } }
        }
        #endif
        .onChange(of: model.notice) { _, notice in
            guard let notice else { return }
            banner = notice
            model.notice = nil
        }
        .onChange(of: model.error) { _, message in
            guard let message else { return }
            banner = Banner(text: message)
            model.error = nil
        }
    }

    private struct Response: Decodable {
        struct Project: Decodable { let name: String }
        let project: Project
    }

    /// The name for the title until the page is up.
    private func loadName(_ base: URL) async {
        guard !projectID.isEmpty else { return }
        let url = base.appendingPathComponent("api/projects/\(projectID)")
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(Response.self, from: data) else { return }
        loadedName = r.project.name
    }
}

/// Pictures dragged over the canvas: where they will land.
private struct DropHint: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22 * scale, style: .continuous)
        Label("松开鼠标，把图片放到这里", systemImage: "photo.badge.plus")
            .scaledFont(.title3, weight: .semibold)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.accentColor.opacity(0.08), in: shape)
            .overlay(shape.strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
            .padding(16 * scale)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}
