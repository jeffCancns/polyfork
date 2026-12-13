import AppKit
import SwiftUI

/// The native layer sidebar of the editor window: front-to-back rows with
/// multi-select, inline rename, drag-to-reorder and the page's right-click menu.
struct LayerPanelView: View {
    let model: EditorModel
    let base: URL

    @Environment(\.interfaceScale) private var scale
    @State private var selection: Set<String> = []
    @State private var renamingID: String?

    private var displayedRows: [EditorLayerRow] {
        model.connected ? model.state.rows : []
    }

    private var selectedCount: Int {
        let valid = Set(displayedRows.map(\.id))
        return selection.intersection(valid).count
    }

    private var countLabel: String {
        let total = displayedRows.count
        return selectedCount > 1 ? "已选 \(selectedCount) / \(total) 个" : "\(total) 个"
    }

    private var selectionBinding: Binding<Set<String>> {
        Binding(
            get: { selection },
            set: { updateSelection(to: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            List(selection: selectionBinding) {
                ForEach(displayedRows) { row in
                    LayerRowView(
                        row: row,
                        base: base,
                        viewOnly: model.state.viewOnly,
                        isRenaming: renamingID == row.id,
                        onToggleVisible: {
                            Task { await model.setVisible(row, !row.visible) }
                        },
                        onToggleLocked: {
                            Task { await model.setLocked(row, !row.locked) }
                        },
                        onStartRename: {
                            guard !model.state.viewOnly, !row.isBackground else { return }
                            renamingID = row.id
                        },
                        onCommitRename: { newName in
                            if renamingID == row.id { renamingID = nil }
                            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty, trimmed != row.name {
                                Task { await model.renameLayer(row, to: trimmed) }
                            }
                        },
                        onCancelRename: {
                            if renamingID == row.id { renamingID = nil }
                        },
                        onRightClick: { view, point in
                            handleRightClick(for: row, in: view, at: point)
                        }
                    )
                    .tag(row.id)
                    .moveDisabled(row.isBackground || model.state.viewOnly || renamingID == row.id)
                }
                .onMove(perform: model.state.viewOnly ? nil : moveRows)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("图层")
            .overlay {
                if !model.connected {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在加载图层")
                }
            }
            .overlay(alignment: .topLeading) {
                if model.connected && displayedRows.isEmpty && !model.state.viewOnly {
                    Text("还没有图层。用上方的工具添加，或者把图片拖进画布。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14 * scale)
                        .padding(.top, 8 * scale)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.state.selected, initial: true) { _, next in
            selection = Set(next)
        }
        .onChange(of: model.connected) { _, connected in
            if !connected {
                selection = []
                renamingID = nil
            }
        }
        .onChange(of: model.state.viewOnly) { _, viewOnly in
            if viewOnly { renamingID = nil }
        }
        .onChange(of: model.state.rows) { _, rows in
            if let renamingID, !rows.contains(where: { $0.id == renamingID && !$0.isBackground }) {
                self.renamingID = nil
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("图层")
                .scaledFont(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8 * scale)
            if model.connected {
                Text(countLabel)
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14 * scale)
        .padding(.top, 10 * scale)
        .padding(.bottom, 6 * scale)
    }

    private func updateSelection(to raw: Set<String>) {
        let rows = displayedRows
        let old = selection
        var next = raw

        // Background can only be selected alone so the inspector shows canvas settings.
        if let bgID = rows.last(where: \.isBackground)?.id, next.contains(bgID) {
            if !old.contains(bgID) {
                next = [bgID]
            } else if next.count > 1 {
                next.remove(bgID)
            }
        }

        let ordered = rows.map(\.id).filter { next.contains($0) }
        let normalized = Set(ordered)
        guard normalized != selection || ordered != model.state.selected else { return }

        selection = normalized
        Task { await model.select(ordered) }
    }

    private func moveRows(from source: IndexSet, to destination: Int) {
        guard !model.state.viewOnly else { return }
        let rows = displayedRows
        let movedIndices = source.filter { rows.indices.contains($0) && !rows[$0].isBackground }.sorted()
        guard !movedIndices.isEmpty else { return }

        let movedIDs = Set(movedIndices.map { rows[$0].id })
        let remainingReal = rows.enumerated().filter { !$0.element.isBackground && !movedIDs.contains($0.element.id) }
        guard let lastReal = remainingReal.last?.element else { return }

        let target: EditorLayerRow
        let above: Bool
        if let nextReal = remainingReal.first(where: { $0.offset >= destination })?.element {
            target = nextReal
            above = true
        } else {
            target = lastReal
            above = false
        }

        let orderedMoved = (above ? movedIndices : movedIndices.reversed()).map { rows[$0].id }
        Task {
            for id in orderedMoved {
                await model.move(id, onto: target.id, above: above)
            }
        }
    }

    private func handleRightClick(for row: EditorLayerRow, in view: NSView, at point: NSPoint) {
        guard !model.state.viewOnly, !row.isBackground else { return }
        if renamingID != nil {
            view.window?.makeFirstResponder(nil)
        }
        Task {
            if !selection.contains(row.id) {
                selection = [row.id]
                await model.select([row.id])
            }
            let items = await model.menuItems(for: row.id)
            guard view.window != nil else { return }
            popUpEditorMenu(items, in: view, at: point) { item in
                Task { await model.runMenuItem(item, for: row.id) }
            }
        }
    }
}

// MARK: - Row

private struct LayerRowView: View {
    let row: EditorLayerRow
    let base: URL
    let viewOnly: Bool
    let isRenaming: Bool
    let onToggleVisible: () -> Void
    let onToggleLocked: () -> Void
    let onStartRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onRightClick: (NSView, NSPoint) -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false
    @State private var isEyeHovered = false
    @State private var isLockHovered = false

    private var canRename: Bool { !viewOnly && !row.isBackground }
    private var canShowMenu: Bool { !viewOnly && !row.isBackground && !isRenaming }

    private var rowTooltip: String {
        guard !isRenaming else { return "" }
        if canRename {
            return row.preview.isEmpty ? "双击重命名" : "\(row.preview)\n双击重命名"
        }
        return row.preview
    }

    private var lockForeground: AnyShapeStyle {
        if row.locked { return AnyShapeStyle(Color.accentColor) }
        return isLockHovered
            ? AnyShapeStyle(HierarchicalShapeStyle.primary)
            : AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    var body: some View {
        HStack(spacing: 10 * scale) {
            LayerThumbView(thumb: row.thumb, base: base)
                .opacity(row.visible ? 1 : 0.45)

            VStack(alignment: .leading, spacing: 2 * scale) {
                if isRenaming {
                    RenameTextField(
                        initialName: row.name,
                        fontSize: (Font.TextStyle.body.macPointSize * scale).rounded(),
                        onCommit: onCommitRename,
                        onCancel: onCancelRename
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(row.name)
                        .scaledFont(.body, weight: .medium)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(row.visible ? 1 : 0.45)
                        .overlay {
                            if canRename {
                                DoubleClickCatcher(action: onStartRename)
                            }
                        }
                }

                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .opacity(row.visible ? 1 : 0.45)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !viewOnly && !isRenaming {
                trailingButtons
            }
        }
        .frame(maxWidth: .infinity, minHeight: 40 * scale, alignment: .leading)
        .padding(.vertical, 2 * scale)
        .contentShape(Rectangle())
        .overlay {
            if canShowMenu {
                Color.clear
                    .onRightClick { view, point in
                        onRightClick(view, point)
                    }
            }
        }
        .onHover { isHovered = $0 }
        .onChange(of: isRenaming) { _, renaming in
            if renaming {
                isEyeHovered = false
                isLockHovered = false
            }
        }
        .help(rowTooltip)
    }

    private var trailingButtons: some View {
        let buttonSize = 22 * scale
        let buttonCorner = 5 * scale
        let showEye = isHovered || !row.visible
        let showLock = isHovered || row.locked

        return HStack(spacing: 2 * scale) {
            Button(action: onToggleVisible) {
                Image(systemName: row.visible ? "eye" : "eye.slash")
                    .scaledFont(.callout)
                    .foregroundStyle(isEyeHovered ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .frame(width: buttonSize, height: buttonSize)
                    .background(
                        RoundedRectangle(cornerRadius: buttonCorner, style: .continuous)
                            .fill(Color.primary.opacity(isEyeHovered ? 0.08 : 0))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .onHover { isEyeHovered = $0 }
            .opacity(showEye ? 1 : 0)
            .allowsHitTesting(showEye)
            .help(row.visible ? "隐藏（V）" : "显示（V）")
            .accessibilityLabel(row.visible ? "隐藏" : "显示")

            if !row.isBackground {
                Button(action: onToggleLocked) {
                    Image(systemName: row.locked ? "lock.fill" : "lock.open")
                        .scaledFont(.callout)
                        .foregroundStyle(lockForeground)
                        .frame(width: buttonSize, height: buttonSize)
                        .background(
                            RoundedRectangle(cornerRadius: buttonCorner, style: .continuous)
                                .fill(Color.primary.opacity(isLockHovered ? 0.08 : 0))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .onHover { isLockHovered = $0 }
                .opacity(showLock ? 1 : 0)
                .allowsHitTesting(showLock)
                .help(row.locked ? "解锁" : "锁定")
                .accessibilityLabel(row.locked ? "解锁" : "锁定")
            } else {
                // Keep every row's visibility icon aligned in one column.
                Color.clear
                    .frame(width: buttonSize, height: buttonSize)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Inline Rename

/// Catches plain left double-clicks on the layer name without touching single
/// clicks, modifier clicks or drags, so `List` selection and `.onMove` stay native.
private struct DoubleClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    final class CatcherView: NSView {
        var action: (() -> Void)?

        private static func isPlainDoubleClick(_ event: NSEvent?) -> Bool {
            guard let event, event.type == .leftMouseDown, event.clickCount == 2 else { return false }
            return event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            Self.isPlainDoubleClick(NSApp.currentEvent) ? super.hitTest(point) : nil
        }

        override func mouseDown(with event: NSEvent) {
            if Self.isPlainDoubleClick(event) {
                action?()
            } else {
                super.mouseDown(with: event)
            }
        }
    }
}

/// Inline NSTextField that focuses with all text selected, respects IME
/// composition, commits on Return or focus loss, and cancels cleanly on Escape.
private struct RenameTextField: NSViewRepresentable {
    let initialName: String
    let fontSize: CGFloat
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCommit: onCommit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.stringValue = initialName
        field.delegate = context.coordinator
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.focusRingType = .default
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    func updateNSView(_ field: FocusingTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        if field.font != font {
            field.font = font
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FocusingTextField, context: Context) -> CGSize? {
        let height = nsView.fittingSize.height
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = max(proposed, 40)
        } else {
            width = min(max(nsView.fittingSize.width, 80), 200)
        }
        return CGSize(width: width, height: height)
    }

    static func dismantleNSView(_ field: FocusingTextField, coordinator: Coordinator) {
        coordinator.finished = true
        field.delegate = nil
    }

    final class FocusingTextField: NSTextField {
        private var didFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !didFocus, let window else { return }
            didFocus = true
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.makeFirstResponder(self)
                self.currentEditor()?.selectAll(nil)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onCommit: (String) -> Void
        var onCancel: () -> Void
        var finished = false

        init(onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !finished else { return }
            finished = true
            let value = (obj.object as? NSTextField)?.stringValue ?? ""
            onCommit(value)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !finished else { return true }
                finished = true
                onCommit(textView.string)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !finished else { return true }
                finished = true
                onCancel()
                return true
            }
            return false
        }
    }
}

// MARK: - Thumbnails

private struct LayerThumbView: View {
    let thumb: EditorThumb
    let base: URL

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let size = 32 * scale
        let shape = RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)

        LayerThumbCheckerboard(tileSize: CGFloat(5 * scale))
            .frame(width: size, height: size)
            .overlay {
                thumbContent
                    .frame(width: size, height: size)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.separatorLine, lineWidth: 1))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var thumbContent: some View {
        switch thumb {
        case .background(let color, let image):
            if let image, !image.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ThumbImageView(rawURL: image, base: base)
            } else if let color, let parsed = parseCSSColor(color) {
                parsed
            }

        case .image(let url):
            ThumbImageView(rawURL: url, base: base)

        case .text(let char, let color, let background):
            let displayChar = char.isEmpty ? "T" : char
            let fg = parseCSSColor(color) ?? .gray
            ZStack {
                if let background, let bg = parseCSSColor(background) {
                    bg
                }
                Text(displayChar)
                    .font(.system(size: (14 * scale).rounded(), weight: .black, design: .serif))
                    .foregroundStyle(fg)
                    .shadow(color: .black.opacity(0.25), radius: 0.5, x: 0, y: 0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

        case .shape(let shapeKind, let fill, let rounded):
            let fillColor = parseCSSColor(fill) ?? .gray
            let shapeSize = 20 * scale
            Group {
                switch shapeKind {
                case "ellipse":
                    Circle().fill(fillColor)
                case "triangle":
                    TriangleShape().fill(fillColor)
                default:
                    RoundedRectangle(cornerRadius: rounded ? 3 * scale : 0, style: .continuous)
                        .fill(fillColor)
                }
            }
            .frame(width: shapeSize, height: shapeSize)

        case .line(let color, let dashed, let arrow):
            let lineColor = parseCSSColor(color) ?? .gray
            Canvas { context, size in
                let y = size.height / 2
                let leftX = size.width * 3 / 20
                let rightX = size.width * 17 / 20
                let hasRightArrow = arrow == "end" || arrow == "both"
                let hasLeftArrow = arrow == "both"
                let strokeWidth = CGFloat(2 * scale)
                let headLength = CGFloat(4.5 * scale)
                let headHalfHeight = CGFloat(3.25 * scale)

                let shaftStart = hasLeftArrow ? leftX + headLength * 0.6 : leftX
                let shaftEnd = hasRightArrow ? rightX - headLength * 0.6 : rightX

                var linePath = Path()
                linePath.move(to: CGPoint(x: shaftStart, y: y))
                linePath.addLine(to: CGPoint(x: shaftEnd, y: y))
                let strokeStyle = StrokeStyle(
                    lineWidth: strokeWidth,
                    lineCap: .butt,
                    dash: dashed ? [CGFloat(3 * scale), CGFloat(2 * scale)] : []
                )
                context.stroke(linePath, with: .color(lineColor), style: strokeStyle)

                if hasRightArrow {
                    var head = Path()
                    head.move(to: CGPoint(x: rightX, y: y))
                    head.addLine(to: CGPoint(x: rightX - headLength, y: y - headHalfHeight))
                    head.addLine(to: CGPoint(x: rightX - headLength, y: y + headHalfHeight))
                    head.closeSubpath()
                    context.fill(head, with: .color(lineColor))
                }

                if hasLeftArrow {
                    var head = Path()
                    head.move(to: CGPoint(x: leftX, y: y))
                    head.addLine(to: CGPoint(x: leftX + headLength, y: y - headHalfHeight))
                    head.addLine(to: CGPoint(x: leftX + headLength, y: y + headHalfHeight))
                    head.closeSubpath()
                    context.fill(head, with: .color(lineColor))
                }
            }

        case .group:
            let cell = 8 * scale
            let gap = 2 * scale
            let cellShape = RoundedRectangle(cornerRadius: 2 * scale, style: .continuous)
            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    cellShape.fill(HierarchicalShapeStyle.primary).frame(width: cell, height: cell)
                    cellShape.fill(HierarchicalShapeStyle.tertiary).frame(width: cell, height: cell)
                }
                HStack(spacing: gap) {
                    cellShape.fill(HierarchicalShapeStyle.tertiary).frame(width: cell, height: cell)
                    cellShape.fill(HierarchicalShapeStyle.primary).frame(width: cell, height: cell)
                }
            }
        }
    }
}

private struct ThumbImageView: View {
    let rawURL: String
    let base: URL

    var body: some View {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: "data:", options: [.anchored, .caseInsensitive]) != nil {
            DataURLImageView(rawURL: trimmed)
        } else if let url = resolveThumbURL(trimmed, base: base) {
            RemoteImage(
                url: url,
                contentMode: .fill,
                cached: true,
                failure: AnyView(
                    Image(systemName: "photo")
                        .scaledFont(.caption)
                        .foregroundStyle(.tertiary)
                )
            ) {
                Color.clear
            }
        }
    }
}

private struct DataURLImageView: View {
    let rawURL: String
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .task(id: rawURL) {
            let raw = rawURL
            let data = await Task.detached(priority: .userInitiated) {
                decodeDataURLBytes(raw)
            }.value
            guard !Task.isCancelled, let data else {
                if !Task.isCancelled { image = nil }
                return
            }
            let decoded = await RemoteImageLoader.decode(data)
            if !Task.isCancelled {
                image = decoded
            }
        }
    }
}

private struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct LayerThumbCheckerboard: View {
    var tileSize: CGFloat = 5

    var body: some View {
        Canvas { context, size in
            let step = max(tileSize, 2)
            let cols = max(0, Int(ceil(size.width / step)))
            let rows = max(0, Int(ceil(size.height / step)))
            var path = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    path.addRect(CGRect(
                        x: CGFloat(col) * step,
                        y: CGFloat(row) * step,
                        width: step,
                        height: step
                    ))
                }
            }
            context.fill(path, with: .color(Color.primary.opacity(0.07)))
        }
        .background(Color(nsColor: .secondarySystemBackground))
    }
}

private func resolveThumbURL(_ trimmed: String, base: URL) -> URL? {
    guard !trimmed.isEmpty else { return nil }
    let resolved: URL?
    let lower = trimmed.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
        resolved = URL(string: trimmed)
    } else {
        resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL
    }
    guard let url = resolved,
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
        return nil
    }
    return url
}

private func decodeDataURLBytes(_ raw: String) -> Data? {
    guard let comma = raw.firstIndex(of: ",") else { return nil }
    let header = raw[raw.startIndex..<comma].lowercased()
    let payload = String(raw[raw.index(after: comma)...])
    if header.contains(";base64") {
        if let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
            return data
        }
        if let unescaped = payload.removingPercentEncoding {
            return Data(base64Encoded: unescaped, options: .ignoreUnknownCharacters)
        }
        return nil
    }
    if let decoded = payload.removingPercentEncoding {
        return decoded.data(using: .utf8)
    }
    return payload.data(using: .utf8)
}

private func parseCSSColor(_ raw: String) -> Color? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !s.isEmpty else { return nil }
    if s == "transparent" { return .clear }

    if s.hasPrefix("#") {
        let hex = String(s.dropFirst())
        guard hex.allSatisfy(\.isHexDigit), let value = UInt64(hex, radix: 16) else { return nil }
        switch hex.count {
        case 3:
            let r = Double((value >> 8) & 0xF) / 15.0
            let g = Double((value >> 4) & 0xF) / 15.0
            let b = Double(value & 0xF) / 15.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
        case 4:
            let r = Double((value >> 12) & 0xF) / 15.0
            let g = Double((value >> 8) & 0xF) / 15.0
            let b = Double((value >> 4) & 0xF) / 15.0
            let a = Double(value & 0xF) / 15.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
        default:
            return nil
        }
    }

    let inner: Substring
    if s.hasPrefix("rgba("), s.hasSuffix(")") {
        inner = s.dropFirst(5).dropLast()
    } else if s.hasPrefix("rgb("), s.hasSuffix(")") {
        inner = s.dropFirst(4).dropLast()
    } else {
        return nil
    }

    let rgbTokens: [String]
    let alphaToken: String?

    if inner.contains(",") {
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3 || parts.count == 4, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        rgbTokens = Array(parts.prefix(3))
        alphaToken = parts.count == 4 ? parts[3] : nil
    } else {
        let slashParts = inner.split(separator: "/", omittingEmptySubsequences: false)
        guard slashParts.count == 1 || slashParts.count == 2 else { return nil }
        let colorParts = slashParts[0].split(whereSeparator: \.isWhitespace).map(String.init)
        guard colorParts.count == 3 else { return nil }
        rgbTokens = colorParts
        if slashParts.count == 2 {
            let trimmedAlpha = slashParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedAlpha.isEmpty else { return nil }
            alphaToken = trimmedAlpha
        } else {
            alphaToken = nil
        }
    }

    guard let r = parseCSSChannel(rgbTokens[0]),
          let g = parseCSSChannel(rgbTokens[1]),
          let b = parseCSSChannel(rgbTokens[2]) else { return nil }

    let a: Double
    if let alphaToken {
        guard let parsedAlpha = parseCSSAlpha(alphaToken) else { return nil }
        a = parsedAlpha
    } else {
        a = 1
    }
    return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
}

private func parseCSSChannel(_ token: String) -> Double? {
    if token.hasSuffix("%") {
        guard let v = Double(token.dropLast()), v.isFinite else { return nil }
        return min(max(v / 100.0, 0), 1)
    }
    guard let v = Double(token), v.isFinite else { return nil }
    return min(max(v / 255.0, 0), 1)
}

private func parseCSSAlpha(_ token: String) -> Double? {
    if token.hasSuffix("%") {
        guard let v = Double(token.dropLast()), v.isFinite else { return nil }
        return min(max(v / 100.0, 0), 1)
    }
    guard let v = Double(token), v.isFinite else { return nil }
    return min(max(v, 0), 1)
}
