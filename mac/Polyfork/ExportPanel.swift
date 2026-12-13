import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The toolbar button that opens the native export popover.
struct ExportToolbarButton: View {
    let model: EditorModel

    @Environment(\.interfaceScale) private var envScale
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue
    @State private var isPresented = false

    init(model: EditorModel) {
        self.model = model
    }

    private var effectiveScale: Double {
        envScale != 1 ? envScale : InterfaceSize.from(interfaceSize).rawValue
    }

    var body: some View {
        Button("导出图片") {
            isPresented.toggle()
        }
        .buttonStyle(.borderedProminent)
        .help("导出图片")
        .disabled(!model.connected)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ExportPanel(model: model) {
                isPresented = false
            }
            .environment(\.interfaceScale, effectiveScale)
        }
        .onChange(of: model.connected) { _, connected in
            if !connected {
                isPresented = false
            }
        }
    }
}

/// The native export popover of the editor window: scope, format, scale,
/// quality, transparent/selection toggles, live output dimensions, save to
/// disk, and copy as PNG to the clipboard.
struct ExportPanel: View {
    let model: EditorModel
    var onDone: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("export.format") private var storedFormat = ExportFormat.png.rawValue
    @AppStorage("export.scale") private var storedScale = 1
    @AppStorage("export.quality") private var storedQuality = 0.92
    @AppStorage("export.transparent") private var transparent = false

    @State private var scope: ExportScope = .current
    @State private var onlySelected = false
    @State private var busy: BusyAction? = nil
    @State private var copied = false
    @State private var errorMessage: String? = nil
    @State private var isAppeared = false
    @State private var closeTask: Task<Void, Never>? = nil

    init(model: EditorModel, onDone: @escaping () -> Void = {}) {
        self.model = model
        self.onDone = onDone
    }

    private enum ExportScope: Hashable {
        case current
        case all
    }

    private enum ExportFormat: String, Hashable {
        case png
        case jpeg
        case webp
    }

    private enum BusyAction: Equatable {
        case save
        case copy
    }

    private var format: ExportFormat {
        ExportFormat(rawValue: storedFormat) ?? .png
    }

    private var exportScale: Int {
        [1, 2, 3].contains(storedScale) ? storedScale : 1
    }

    private var quality: Double {
        storedQuality.isFinite ? min(max(storedQuality, 0.3), 1.0) : 0.92
    }

    private var hasMultipleBoards: Bool {
        model.state.boardCount > 1
    }

    private var allBoards: Bool {
        scope == .all && hasMultipleBoards
    }

    private var selectedCount: Int {
        model.state.selected.count
    }

    private var canSelect: Bool {
        !allBoards && selectedCount > 0
    }

    private var useSelection: Bool {
        onlySelected && canSelect
    }

    private var canTransparent: Bool {
        format != .jpeg
    }

    private var effectiveTransparent: Bool {
        canTransparent && transparent
    }

    private var isBusy: Bool {
        busy != nil
    }

    private var transparentBinding: Binding<Bool> {
        Binding(
            get: { effectiveTransparent },
            set: { next in
                transparent = next
                errorMessage = nil
            }
        )
    }

    private var onlySelectedBinding: Binding<Bool> {
        Binding(
            get: { useSelection },
            set: { next in
                onlySelected = next
                errorMessage = nil
            }
        )
    }

    private var outputSizeText: String {
        if allBoards {
            return "\(model.state.boardCount) 张（各画板 \(exportScale)×）"
        }
        if useSelection {
            return "选中范围"
        }
        if let width = model.state.canvas["width"].double,
           let height = model.state.canvas["height"].double,
           width.isFinite, height.isFinite {
            let scaledWidth = Int((width * Double(exportScale)).rounded())
            let scaledHeight = Int((height * Double(exportScale)).rounded())
            return "\(scaledWidth)×\(scaledHeight)"
        }
        return "—"
    }

    private var saveButtonTitle: String {
        if busy == .save {
            return "导出中…"
        }
        return allBoards ? "存储 ZIP…" : "存储…"
    }

    private var copyButtonTitle: String {
        if busy == .copy {
            return "复制中…"
        }
        if copied {
            return "已复制 PNG"
        }
        return "复制到剪贴板"
    }

    private var hostWindow: NSWindow? {
        model.web?.window ?? NSApp.keyWindow?.parent ?? NSApp.keyWindow ?? NSApp.mainWindow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * scale) {
            if hasMultipleBoards {
                InspectorSegmented(
                    "导出范围",
                    selection: scope,
                    options: [
                        (ExportScope.current, "当前画板"),
                        (ExportScope.all, "所有画板"),
                    ]
                ) { next in
                    scope = next
                    errorMessage = nil
                }
            }

            InspectorSegmented(
                "格式",
                selection: format,
                options: [
                    (ExportFormat.png, "PNG"),
                    (ExportFormat.jpeg, "JPG"),
                    (ExportFormat.webp, "WebP"),
                ]
            ) { next in
                storedFormat = next.rawValue
                errorMessage = nil
            }

            InspectorSegmented(
                "倍率",
                selection: exportScale,
                options: [
                    (1, "1×"),
                    (2, "2×"),
                    (3, "3×"),
                ]
            ) { next in
                storedScale = next
                errorMessage = nil
            }

            if format != .png {
                InspectorSlider(
                    "质量",
                    value: quality,
                    range: 0.3...1.0,
                    step: 0.01,
                    display: { "\(Int(($0 * 100).rounded()))%" },
                    onCommit: { next in
                        storedQuality = next
                        errorMessage = nil
                    }
                )
            }

            VStack(alignment: .leading, spacing: 8 * scale) {
                Toggle(isOn: transparentBinding) {
                    Text("透明背景")
                        .scaledFont(.callout)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(!canTransparent)

                Toggle(isOn: onlySelectedBinding) {
                    Text("只导出选中的 \(selectedCount) 个图层")
                        .scaledFont(.callout, monospacedDigits: true)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(!canSelect)
                .help(allBoards ? "所有画板会导出每个画板的全部图层" : "")
            }

            Divider()

            HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                Text("输出尺寸")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4 * scale)
                Text(outputSizeText)
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(.primary)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 8 * scale) {
                Button(action: saveExport) {
                    HStack(spacing: 5 * scale) {
                        if busy == .save {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(saveButtonTitle)
                            .scaledFont(.callout, weight: .medium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isBusy || copied)

                Button(action: copyExport) {
                    HStack(spacing: 5 * scale) {
                        if busy == .copy {
                            ProgressView()
                                .controlSize(.small)
                        } else if copied {
                            Image(systemName: "checkmark")
                                .scaledFont(.caption, weight: .semibold)
                                .accessibilityHidden(true)
                        }
                        Text(copyButtonTitle)
                            .scaledFont(.callout)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy || copied || allBoards)
                .help(allBoards ? "复制到剪贴板仅支持当前画板" : "复制为 PNG，可直接粘贴到小红书、微信等")
            }

            if allBoards {
                Text("所有画板将打包为 ZIP；复制到剪贴板仅支持当前画板。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: 5 * scale) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .scaledFont(.caption)
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(errorMessage)
                        .scaledFont(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16 * scale)
        .frame(width: 280 * scale, alignment: .leading)
        .onAppear {
            isAppeared = true
            if !isBusy {
                scope = .current
                onlySelected = false
                copied = false
                errorMessage = nil
            }
        }
        .onDisappear {
            isAppeared = false
            closeTask?.cancel()
            closeTask = nil
        }
        .onChange(of: model.state.boardCount) { _, count in
            if count <= 1 {
                scope = .current
            }
        }
    }

    // MARK: - Actions

    private func saveExport() {
        guard !isBusy, !copied else { return }
        busy = .save
        errorMessage = nil

        let options = EditorModel.ExportOptions(
            format: format.rawValue,
            scale: exportScale,
            quality: quality,
            transparent: effectiveTransparent,
            onlySelected: useSelection,
            allBoards: allBoards
        )

        Task { @MainActor in
            defer { busy = nil }
            do {
                let file = try await model.exportImage(options)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = file.filename
                panel.canCreateDirectories = true
                panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                if let contentType = Self.contentType(for: file) {
                    panel.allowedContentTypes = [contentType]
                }

                let response: NSApplication.ModalResponse
                if let window = hostWindow {
                    response = await panel.beginSheetModal(for: window)
                } else {
                    response = panel.runModal()
                }
                guard response == .OK, let destination = panel.url else { return }

                let data = file.data
                try await Task.detached(priority: .userInitiated) {
                    try data.write(to: destination, options: .atomic)
                }.value

                if isAppeared {
                    onDone()
                }
            } catch is CancellationError {
                return
            } catch {
                let message = error.localizedDescription
                errorMessage = message
                if !isAppeared {
                    model.error = message
                }
            }
        }
    }

    private func copyExport() {
        guard !isBusy, !copied, !allBoards else { return }
        busy = .copy
        errorMessage = nil

        let options = EditorModel.ExportOptions(
            format: ExportFormat.png.rawValue,
            scale: exportScale,
            quality: quality,
            transparent: effectiveTransparent,
            onlySelected: useSelection,
            allBoards: false
        )

        Task { @MainActor in
            defer { busy = nil }
            do {
                let file = try await model.exportImage(options)
                try Self.writePNGToPasteboard(file.data)
                model.error = nil
                AccessibilityNotification.Announcement("已复制 PNG").post()

                if isAppeared {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        copied = true
                    }
                    closeTask?.cancel()
                    closeTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1200))
                        guard !Task.isCancelled else { return }
                        onDone()
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                let message = error.localizedDescription
                errorMessage = message
                if !isAppeared {
                    model.error = message
                }
            }
        }
    }

    private static func contentType(for file: EditorModel.ExportedFile) -> UTType? {
        let ext = URL(fileURLWithPath: file.filename).pathExtension
        if !ext.isEmpty, let byExt = UTType(filenameExtension: ext) {
            return byExt
        }
        if !file.mime.isEmpty, let byMime = UTType(mimeType: file.mime) {
            return byMime
        }
        return nil
    }

    private static func writePNGToPasteboard(_ data: Data) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        _ = item.setData(data, forType: .png)
        if let image = NSImage(data: data), let tiff = image.tiffRepresentation {
            _ = item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else {
            throw NSError(domain: "Polyfork", code: 1, userInfo: [NSLocalizedDescriptionKey: "写入剪贴板失败"])
        }
    }
}
