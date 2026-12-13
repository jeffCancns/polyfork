import AppKit
import SwiftUI

/// The native macOS toolbar of an editor window: copy link on the leading side,
/// add tools and panel toggles in the center, and history, zoom, preview, and
/// export (or template actions when browsing a template) on the trailing side.
struct EditorToolbar: ToolbarContent {
    let model: EditorModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            CopyLinkButton(model: model)
        }

        if !model.state.viewOnly {
            ToolbarItemGroup(placement: .principal) {
                principalTools
            }
        }

        if model.connected {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.state.viewOnly {
                    viewOnlyActions
                } else {
                    editingActions
                }
            }
        }
    }

    // MARK: - Principal (Add Tools & Panels)

    @ViewBuilder
    private var principalTools: some View {
        let disabled = !model.connected

        Button {
            Task { await model.add(.text) }
        } label: {
            Label("文字", systemImage: "t.square")
        }
        .labelStyle(.titleAndIcon)
        .help("添加文字（T）")
        .disabled(disabled)

        Menu {
            Button {
                if !model.state.libraryOpen {
                    Task { await model.toggleLibrary() }
                }
            } label: {
                Label("从素材库选择", systemImage: "photo.on.rectangle")
            }

            Button {
                Task { await model.uploadImages() }
            } label: {
                Label("从本地上传…", systemImage: "arrow.up.doc")
            }
        } label: {
            Label("图片", systemImage: "photo")
                .labelStyle(.titleAndIcon)
        }
        .labelStyle(.titleAndIcon)
        .help("添加图片（也可以拖进画布或 ⌘V 粘贴）")
        .disabled(disabled)

        Button {
            Task { await model.add(.rect) }
        } label: {
            Label("矩形", systemImage: "rectangle")
        }
        .labelStyle(.titleAndIcon)
        .help("添加矩形（R）")
        .disabled(disabled)

        Button {
            Task { await model.add(.ellipse) }
        } label: {
            Label("椭圆", systemImage: "circle")
        }
        .labelStyle(.titleAndIcon)
        .help("添加椭圆（O）")
        .disabled(disabled)

        Menu {
            ForEach(EditorLine.allCases) { kind in
                Button {
                    Task { await model.addLine(kind) }
                } label: {
                    Label(kind.label, systemImage: kind.symbolName)
                }
            }
        } label: {
            Label("直线", systemImage: "line.diagonal")
                .labelStyle(.titleAndIcon)
        }
        .labelStyle(.titleAndIcon)
        .help("添加直线：实线、虚线、箭头")
        .disabled(disabled)

        ToolbarDivider()

        Toggle(isOn: libraryBinding) {
            Label("素材", systemImage: "photo.on.rectangle")
        }
        .toggleStyle(.button)
        .labelStyle(.titleAndIcon)
        .help("素材库")
        .disabled(disabled)

        Toggle(isOn: paletteBinding) {
            Label("配色", systemImage: "paintpalette")
        }
        .toggleStyle(.button)
        .labelStyle(.titleAndIcon)
        .help("配色")
        .disabled(disabled)
    }

    // MARK: - Primary Action (Editing)

    @ViewBuilder
    private var editingActions: some View {
        ControlGroup {
            Button {
                Task { await model.undo() }
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
            }
            .help("撤销 ⌘Z")
            .accessibilityLabel("撤销")
            .disabled(!model.state.canUndo)

            Button {
                Task { await model.redo() }
            } label: {
                Label("重做", systemImage: "arrow.uturn.forward")
            }
            .help("重做 ⇧⌘Z")
            .accessibilityLabel("重做")
            .disabled(!model.state.canRedo)
        }

        zoomMenu

        Button {
            Task { await model.showPlatformPreview() }
        } label: {
            Label("平台预览", systemImage: "iphone")
        }
        .help("平台预览：看看封面在抖音、小红书、B站、YouTube 等平台上的样子")
        .accessibilityLabel("平台预览")

        ExportToolbarButton(model: model)
    }

    // MARK: - Primary Action (View-Only Template)

    @ViewBuilder
    private var viewOnlyActions: some View {
        zoomMenu

        Button {
            Task { await model.showPlatformPreview() }
        } label: {
            Label("平台预览", systemImage: "iphone")
        }
        .labelStyle(.titleAndIcon)
        .help("看看封面在抖音、小红书、B站、YouTube 等平台上的样子")

        Button("编辑封面") {
            Task { await model.editTemplate() }
        }
        .buttonStyle(.bordered)
        .help("直接修改模板本身")

        Button(model.state.starting ? "新建中…" : "使用此模板") {
            Task { await model.useTemplate() }
        }
        .buttonStyle(.borderedProminent)
        .help("把模板整份复制成一个新作品，在副本上改")
        .disabled(model.state.starting)
    }

    // MARK: - Shared Controls

    private var zoomMenu: some View {
        let zoom = model.state.zoom
        let presets = [25, 50, 100, 200]

        return Menu {
            Button {
                Task { await model.zoomIn() }
            } label: {
                Label("放大", systemImage: "plus.magnifyingglass")
            }

            Button {
                Task { await model.zoomOut() }
            } label: {
                Label("缩小", systemImage: "minus.magnifyingglass")
            }

            Button {
                Task { await model.zoomToFit() }
            } label: {
                Label("适应画布", systemImage: "arrow.up.left.and.arrow.down.right")
            }

            Divider()

            ForEach(presets, id: \.self) { percent in
                Toggle(isOn: Binding(
                    get: { model.state.zoom == percent },
                    set: { _ in Task { await model.zoom(to: Double(percent) / 100) } }
                )) {
                    Text("\(percent)%")
                        .monospacedDigit()
                }
            }

            Divider()

            Button {
                Task { await model.toggleHelp() }
            } label: {
                Label("键盘快捷键…", systemImage: "keyboard")
            }
        } label: {
            Text("\(zoom)%")
                .monospacedDigit()
        }
        .help("缩放")
        .accessibilityLabel("缩放，当前 \(zoom)%")
    }

    // MARK: - Panel Bindings

    private var libraryBinding: Binding<Bool> {
        Binding(
            get: { model.state.libraryOpen },
            set: { next in
                guard model.connected, next != model.state.libraryOpen else { return }
                Task { await model.toggleLibrary() }
            }
        )
    }

    private var paletteBinding: Binding<Bool> {
        Binding(
            get: { model.state.paletteOpen },
            set: { next in
                guard model.connected, next != model.state.paletteOpen else { return }
                Task { await model.togglePalette() }
            }
        )
    }
}

// MARK: - Supporting Views & Helpers

/// Copies the current board's `polyfork://` link and swaps to a checkmark briefly.
private struct CopyLinkButton: View {
    let model: EditorModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    @State private var copyCount = 0

    private var canCopy: Bool {
        model.connected && !model.state.projectID.isEmpty
    }

    var body: some View {
        Button(action: copy) {
            Label(copied ? "已复制链接" : "复制链接", systemImage: copied ? "checkmark" : "link")
                .contentTransition(.symbolEffect(.replace))
        }
        .help(copied ? "已复制链接" : "复制当前画板的链接（发给 Agent）")
        .accessibilityLabel(copied ? "已复制链接" : "复制链接")
        .disabled(!canCopy)
        .task(id: copyCount) {
            guard copyCount > 0 else { return }
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                copied = false
            }
        }
        .onChange(of: model.connected) { _, connected in
            if !connected {
                copied = false
            }
        }
    }

    private func copy() {
        guard canCopy else { return }
        model.copyLink()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            copied = true
        }
        copyCount += 1
        AccessibilityNotification.Announcement("已复制链接").post()
    }
}

/// A subtle vertical hairline separating add tools from panel toggles in the toolbar.
private struct ToolbarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

private extension EditorLine {
    var symbolName: String {
        switch self {
        case .solid: "minus"
        case .dashed: "ellipsis"
        case .arrow: "arrow.right"
        case .double: "arrow.left.and.right"
        }
    }
}
