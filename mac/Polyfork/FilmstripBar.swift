import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The native board strip at the bottom of the editor window: horizontal
/// thumbnails with active ring, inline rename, drag-to-reorder and context menu,
/// or a slim pager bar when folded.
struct FilmstripBar: View {
    let model: EditorModel

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open: Bool
    @State private var renamingID: String?
    @State private var draggingID: String?
    @State private var dropTargetID: String?
    @State private var dropInsertionIndex: Int?

    init(model: EditorModel) {
        self.model = model
        let defaultOpen = (UserDefaults.standard.object(forKey: "editor.filmstripOpen") as? Bool) ?? true
        _open = State(initialValue: defaultOpen)
    }

    private var uiScale: CGFloat { CGFloat(scale) }
    private var boards: [EditorBoard] { model.state.boards }

    private var activeIndex: Int {
        boards.firstIndex(where: { $0.id == model.state.board }) ?? 0
    }

    private var visibleInsertionIndex: Int? {
        guard let dropAt = dropInsertionIndex else { return nil }
        if let draggingID,
           let from = boards.firstIndex(where: { $0.id == draggingID }) {
            let to = dropAt > from ? dropAt - 1 : dropAt
            if to == from { return nil }
        }
        return dropAt
    }

    var body: some View {
        if model.connected, !boards.isEmpty {
            barContent
        }
    }

    private var barContent: some View {
        VStack(spacing: 0) {
            Divider()
            if open {
                openStrip
            } else {
                foldedBar
            }
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
        .onHover { _ in
            if draggingID != nil && NSEvent.pressedMouseButtons == 0 {
                clearDragState()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            clearDragState()
        }
        .onChange(of: model.state.viewOnly) { _, viewOnly in
            if viewOnly {
                renamingID = nil
                clearDragState()
            }
        }
        .onChange(of: boards) { _, next in
            if let renamingID, !next.contains(where: { $0.id == renamingID }) {
                self.renamingID = nil
            }
            if let draggingID, !next.contains(where: { $0.id == draggingID }) {
                clearDragState()
            }
        }
        .onDisappear {
            renamingID = nil
            clearDragState()
        }
    }

    // MARK: - Open Strip

    private var openStrip: some View {
        let s = uiScale
        let thumbHeight = (76 * s).rounded()
        let labelHeight = max((22 * s).rounded(), 22)
        let tileSpacing = (12 * s).rounded()
        let verticalSpacing = (4 * s).rounded()
        let topPadding = (8 * s).rounded()
        let bottomPadding = (8 * s).rounded()
        let stripHeight = topPadding + (thumbHeight + 4) + verticalSpacing + labelHeight + bottomPadding
        let markerWidth = max((3 * s).rounded(), 2)
        let isDraggingInStrip = dropInsertionIndex != nil
        let editorModel = model
        let handleDrop: @MainActor @Sendable (String, Int) -> Void = { draggedID, dropAt in
            Self.performBoardMove(model: editorModel, draggedID: draggedID, dropAt: dropAt)
        }

        return HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: tileSpacing) {
                        ForEach(Array(boards.enumerated()), id: \.element.id) { index, board in
                            let thumbWidth = thumbWidth(for: board)
                            let tileWidth = max(thumbWidth + 4, (60 * s).rounded())
                            let isActive = board.id == model.state.board
                            let isRenaming = renamingID == board.id

                            BoardTileView(
                                board: board,
                                index: index,
                                isActive: isActive,
                                thumb: model.thumbs[board.id],
                                thumbWidth: thumbWidth,
                                thumbHeight: thumbHeight,
                                tileWidth: tileWidth,
                                labelHeight: labelHeight,
                                verticalSpacing: verticalSpacing,
                                viewOnly: model.state.viewOnly,
                                isRenaming: isRenaming,
                                isDragging: isDraggingInStrip && draggingID == board.id,
                                showLeadingMarker: visibleInsertionIndex == index,
                                showTrailingMarker: index == boards.count - 1 && visibleInsertionIndex == boards.count,
                                tileSpacing: tileSpacing,
                                markerWidth: markerWidth,
                                onSelect: {
                                    endActiveRename()
                                    selectBoard(board.id)
                                },
                                onStartRename: {
                                    startRename(board.id)
                                },
                                onCommitRename: { newName in
                                    commitRename(board.id, newName: newName)
                                },
                                onCancelRename: {
                                    cancelRename(board.id)
                                },
                                onDragStart: {
                                    endActiveRename()
                                    draggingID = board.id
                                }
                            )
                            .boardDropTarget(
                                enabled: !model.state.viewOnly,
                                delegate: BoardDropDelegate(
                                    target: .tile(id: board.id, index: index, width: tileWidth),
                                    draggingID: $draggingID,
                                    dropTargetID: $dropTargetID,
                                    dropInsertionIndex: $dropInsertionIndex,
                                    onDropBoard: handleDrop
                                )
                            )
                            .contextMenu {
                                boardContextMenu(for: board)
                            }
                            .id(board.id)
                        }

                        if !model.state.viewOnly {
                            AddBoardTile(
                                thumbHeight: thumbHeight,
                                labelHeight: labelHeight,
                                verticalSpacing: verticalSpacing
                            ) {
                                endActiveRename()
                                Task { await model.addBoard() }
                            }
                            .boardDropTarget(
                                enabled: true,
                                delegate: BoardDropDelegate(
                                    target: .end(count: boards.count),
                                    draggingID: $draggingID,
                                    dropTargetID: $dropTargetID,
                                    dropInsertionIndex: $dropInsertionIndex,
                                    onDropBoard: handleDrop
                                )
                            )
                        }
                    }
                    .padding(.horizontal, (12 * s).rounded())
                    .padding(.top, topPadding)
                    .padding(.bottom, bottomPadding)
                }
                .onChange(of: model.state.board, initial: true) { old, next in
                    guard !next.isEmpty else { return }
                    if old == next {
                        proxy.scrollTo(next)
                    } else {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            proxy.scrollTo(next)
                        }
                    }
                }
                .onChange(of: boards.map(\.id)) { _, ids in
                    let active = model.state.board
                    guard !active.isEmpty, ids.contains(active) else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        proxy.scrollTo(active)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .padding(.vertical, (10 * s).rounded())

            BarIconButton(
                systemName: "chevron.down",
                label: "收起画板",
                help: "收起",
                buttonSize: (26 * s).rounded()
            ) {
                endActiveRename()
                setOpen(false)
            }
            .padding(.horizontal, (8 * s).rounded())
        }
        .frame(maxWidth: .infinity)
        .frame(height: stripHeight)
    }

    // MARK: - Folded Bar

    private var foldedBar: some View {
        let s = uiScale
        let buttonSize = (22 * s).rounded()

        return HStack(spacing: (4 * s).rounded()) {
            Color.clear
                .frame(width: buttonSize, height: 1)
                .accessibilityHidden(true)

            Spacer(minLength: (8 * s).rounded())

            BarIconButton(
                systemName: "chevron.left",
                label: "上一个画板",
                help: "上一个画板（⌥←）",
                buttonSize: buttonSize,
                disabled: activeIndex <= 0
            ) {
                selectBoard(at: activeIndex - 1)
            }

            Text("画板 \(activeIndex + 1) / \(boards.count)")
                .scaledFont(.callout, weight: .medium, monospacedDigits: true)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, (6 * s).rounded())
                .accessibilityLabel("第 \(activeIndex + 1) 个画板，共 \(boards.count) 个")

            BarIconButton(
                systemName: "chevron.right",
                label: "下一个画板",
                help: "下一个画板（⌥→）",
                buttonSize: buttonSize,
                disabled: activeIndex >= boards.count - 1
            ) {
                selectBoard(at: activeIndex + 1)
            }

            Spacer(minLength: (8 * s).rounded())

            BarIconButton(
                systemName: "chevron.up",
                label: "展开画板",
                help: "展开画板",
                buttonSize: buttonSize
            ) {
                setOpen(true)
            }
        }
        .padding(.horizontal, (10 * s).rounded())
        .frame(maxWidth: .infinity)
        .frame(height: (30 * s).rounded())
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func boardContextMenu(for board: EditorBoard) -> some View {
        if !model.state.viewOnly && renamingID != board.id {
            let currentIndex = boards.firstIndex(where: { $0.id == board.id })
            let isFirst = currentIndex == nil || currentIndex == 0
            let isLast = currentIndex == nil || currentIndex == boards.count - 1
            let isOnlyBoard = boards.count <= 1

            Button {
                startRename(board.id)
            } label: {
                Label("重命名", systemImage: "pencil")
            }

            Button {
                endActiveRename()
                Task { await model.duplicateBoard(board.id) }
            } label: {
                Label("复制画板", systemImage: "plus.square.on.square")
            }

            Button {
                endActiveRename()
                Task {
                    guard let idx = model.state.boards.firstIndex(where: { $0.id == board.id }) else { return }
                    await model.addBoard(at: idx + 2)
                }
            } label: {
                Label("在后面新建", systemImage: "plus.rectangle")
            }

            Divider()

            Button {
                endActiveRename()
                Task {
                    guard let idx = model.state.boards.firstIndex(where: { $0.id == board.id }), idx > 0 else { return }
                    await model.moveBoard(board.id, to: idx)
                }
            } label: {
                Label("前移", systemImage: "arrow.left")
            }
            .disabled(isFirst)

            Button {
                endActiveRename()
                Task {
                    guard let idx = model.state.boards.firstIndex(where: { $0.id == board.id }),
                          idx < model.state.boards.count - 1 else { return }
                    await model.moveBoard(board.id, to: idx + 2)
                }
            } label: {
                Label("后移", systemImage: "arrow.right")
            }
            .disabled(isLast)

            Divider()

            Button(role: .destructive) {
                endActiveRename()
                Task {
                    guard model.state.boards.count > 1 else { return }
                    await model.removeBoard(board.id)
                }
            } label: {
                Label("删除画板", systemImage: "trash")
            }
            .disabled(isOnlyBoard)
        }
    }

    // MARK: - Actions & Sizing

    private func setOpen(_ next: Bool) {
        if !next {
            clearDragState()
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            open = next
        }
    }

    private func selectBoard(_ id: String) {
        guard id != model.state.board else { return }
        Task { await model.selectBoard(id) }
    }

    private func selectBoard(at index: Int) {
        guard boards.indices.contains(index) else { return }
        selectBoard(boards[index].id)
    }

    private func startRename(_ id: String) {
        guard !model.state.viewOnly else { return }
        if renamingID == id { return }
        endActiveRename()
        renamingID = id
    }

    private func commitRename(_ id: String, newName: String) {
        if renamingID == id {
            renamingID = nil
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let board = boards.first(where: { $0.id == id }),
              trimmed != board.name else { return }
        Task { await model.renameBoard(id, to: trimmed) }
    }

    private func cancelRename(_ id: String) {
        if renamingID == id {
            renamingID = nil
        }
    }

    private func endActiveRename() {
        guard renamingID != nil else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        renamingID = nil
    }

    private func clearDragState() {
        draggingID = nil
        dropTargetID = nil
        dropInsertionIndex = nil
    }

    private func thumbWidth(for board: EditorBoard) -> CGFloat {
        let s = uiScale
        let h = (76 * s).rounded()
        let minW = (36 * s).rounded()
        let maxW = (160 * s).rounded()

        if let image = model.thumbs[board.id],
           image.size.width > 0,
           image.size.height > 0 {
            let ratio = image.size.width / image.size.height
            return min(max((h * ratio).rounded(), minW), maxW)
        }

        if let cw = model.state.canvas["width"].double,
           let ch = model.state.canvas["height"].double,
           cw > 0, ch > 0 {
            let ratio = CGFloat(cw / ch)
            return min(max((h * ratio).rounded(), minW), maxW)
        }

        return h
    }

    @MainActor
    private static func performBoardMove(model: EditorModel, draggedID: String, dropAt: Int) {
        guard !model.state.viewOnly else { return }
        let boards = model.state.boards
        guard let from = boards.firstIndex(where: { $0.id == draggedID }) else { return }
        let clampedDrop = min(max(dropAt, 0), boards.count)
        let to = clampedDrop > from ? clampedDrop - 1 : clampedDrop
        guard to != from else { return }
        Task { await model.moveBoard(draggedID, to: to + 1) }
    }
}

// MARK: - Board Tile

private struct BoardTileView: View {
    let board: EditorBoard
    let index: Int
    let isActive: Bool
    let thumb: NSImage?
    let thumbWidth: CGFloat
    let thumbHeight: CGFloat
    let tileWidth: CGFloat
    let labelHeight: CGFloat
    let verticalSpacing: CGFloat
    let viewOnly: Bool
    let isRenaming: Bool
    let isDragging: Bool
    let showLeadingMarker: Bool
    let showTrailingMarker: Bool
    let tileSpacing: CGFloat
    let markerWidth: CGFloat
    let onSelect: () -> Void
    let onStartRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onDragStart: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    private var uiScale: CGFloat { CGFloat(scale) }
    private var canRename: Bool { !viewOnly }

    var body: some View {
        let s = uiScale
        let cornerRadius = 8 * s
        let thumbShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let ringShape = RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
        let renameWidth = max((88 * s).rounded(), tileWidth)

        VStack(spacing: verticalSpacing) {
            ZStack {
                Color(nsColor: .secondarySystemBackground)

                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在加载缩略图")
                }
            }
            .frame(width: thumbWidth, height: thumbHeight)
            .overlay(alignment: .topLeading) {
                Text("\(index + 1)")
                    .scaledFont(.caption2, weight: .semibold, monospacedDigits: true)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5 * s)
                    .padding(.vertical, 1.5 * s)
                    .background(
                        RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
                            .fill(Color.black.opacity(0.65))
                    )
                    .padding(4 * s)
                    .accessibilityHidden(true)
            }
            .clipShape(thumbShape)
            .overlay(
                thumbShape.strokeBorder(
                    Color.separatorLine.opacity(isHovered && !isActive ? 0.95 : 0.55),
                    lineWidth: 1
                )
            )
            .padding(2)
            .overlay(
                ringShape.strokeBorder(
                    isActive ? Color.accentColor : Color.clear,
                    lineWidth: 2
                )
            )
            .contentShape(ringShape)
            .onTapGesture(perform: onSelect)
            .boardDraggable(enabled: !viewOnly, id: board.id, onStart: onDragStart)
            .help(board.name)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("画板 \(index + 1)，\(board.name)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityAction { onSelect() }

            if isRenaming {
                BoardRenameTextField(
                    initialName: board.name,
                    fontSize: (Font.TextStyle.caption.macPointSize * s).rounded(),
                    onCommit: onCommitRename,
                    onCancel: onCancelRename
                )
                .frame(width: renameWidth, height: labelHeight)
            } else {
                Text(board.name)
                    .scaledFont(.caption, weight: isActive ? .semibold : .regular)
                    .foregroundStyle(isActive ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: tileWidth, minHeight: labelHeight, maxHeight: labelHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
                    .overlay {
                        if canRename {
                            BoardDoubleClickCatcher(action: onStartRename)
                        }
                    }
                    .help(viewOnly ? board.name : "\(board.name)\n双击重命名")
            }
        }
        .frame(width: isRenaming ? renameWidth : tileWidth)
        .opacity(isDragging ? 0.4 : 1)
        .overlay(alignment: .topLeading) {
            if showLeadingMarker {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: markerWidth, height: thumbHeight + 4)
                    .offset(x: -(tileSpacing / 2 + markerWidth / 2))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if showTrailingMarker {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: markerWidth, height: thumbHeight + 4)
                    .offset(x: tileSpacing / 2 + markerWidth / 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { isHovered = $0 }
    }
}

// MARK: - Add Board Tile

private struct AddBoardTile: View {
    let thumbHeight: CGFloat
    let labelHeight: CGFloat
    let verticalSpacing: CGFloat
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    private var uiScale: CGFloat { CGFloat(scale) }

    private var foregroundStyle: AnyShapeStyle {
        isHovered
            ? AnyShapeStyle(Color.accentColor)
            : AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    var body: some View {
        let s = uiScale
        let width = (56 * s).rounded()
        let shape = RoundedRectangle(cornerRadius: 8 * s, style: .continuous)

        Button(action: action) {
            VStack(spacing: verticalSpacing) {
                ZStack {
                    shape.fill(isHovered ? Color.accentColor.opacity(0.06) : Color.clear)
                    Image(systemName: "plus")
                        .scaledFont(.title3, weight: .medium)
                        .foregroundStyle(foregroundStyle)
                }
                .frame(width: width, height: thumbHeight)
                .overlay(
                    shape.strokeBorder(
                        isHovered ? Color.accentColor : Color.separatorLine.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1, dash: [4 * s, 3 * s])
                    )
                )
                .padding(2)

                Text("新建")
                    .scaledFont(.caption)
                    .foregroundStyle(foregroundStyle)
                    .lineLimit(1)
                    .frame(minHeight: labelHeight, maxHeight: labelHeight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("新建画板")
        .accessibilityLabel("新建画板")
    }
}

// MARK: - Bar Icon Button

private struct BarIconButton: View {
    let systemName: String
    let label: String
    let help: String
    let buttonSize: CGFloat
    var disabled = false
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    private var uiScale: CGFloat { CGFloat(scale) }

    private var iconStyle: HierarchicalShapeStyle {
        if disabled { return .quaternary }
        return isHovered ? .primary : .secondary
    }

    var body: some View {
        let s = uiScale
        let shape = RoundedRectangle(cornerRadius: 5 * s, style: .continuous)

        Button(action: action) {
            Image(systemName: systemName)
                .scaledFont(.callout, weight: .medium)
                .foregroundStyle(iconStyle)
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    shape.fill(Color.primary.opacity(isHovered && !disabled ? 0.08 : 0))
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .onChange(of: disabled) { _, isDisabled in
            if isDisabled { isHovered = false }
        }
        .help(help)
        .accessibilityLabel(label)
    }
}

// MARK: - Drag & Drop

private enum BoardDragPayload {
    static let prefix = "polyfork-board:"

    static func encode(_ id: String) -> String {
        prefix + id
    }

    static func decode(_ raw: String) -> String? {
        guard raw.hasPrefix(prefix) else { return nil }
        let id = String(raw.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}

private extension View {
    @ViewBuilder
    func boardDraggable(enabled: Bool, id: String, onStart: @escaping () -> Void) -> some View {
        if enabled {
            onDrag {
                onStart()
                return NSItemProvider(object: BoardDragPayload.encode(id) as NSString)
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func boardDropTarget<D: DropDelegate>(enabled: Bool, delegate: D) -> some View {
        if enabled {
            onDrop(of: [.utf8PlainText], delegate: delegate)
        } else {
            self
        }
    }
}

@MainActor
private struct BoardDropDelegate: DropDelegate {
    enum Target {
        case tile(id: String, index: Int, width: CGFloat)
        case end(count: Int)

        var targetID: String {
            switch self {
            case .tile(let id, _, _): id
            case .end: "__end__"
            }
        }

        func insertionIndex(for info: DropInfo) -> Int {
            switch self {
            case .tile(_, let index, let width):
                info.location.x < width / 2 ? index : index + 1
            case .end(let count):
                count
            }
        }
    }

    let target: Target
    let draggingID: Binding<String?>
    let dropTargetID: Binding<String?>
    let dropInsertionIndex: Binding<Int?>
    let onDropBoard: @MainActor @Sendable (String, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingID.wrappedValue != nil && info.hasItemsConforming(to: [.utf8PlainText])
    }

    func dropEntered(info: DropInfo) {
        updateTarget(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard draggingID.wrappedValue != nil else { return DropProposal(operation: .forbidden) }
        updateTarget(info: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID.wrappedValue == target.targetID {
            dropTargetID.wrappedValue = nil
            dropInsertionIndex.wrappedValue = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let dropAt = target.insertionIndex(for: info)
        let activeDraggedID = draggingID.wrappedValue
        draggingID.wrappedValue = nil
        dropTargetID.wrappedValue = nil
        dropInsertionIndex.wrappedValue = nil

        guard activeDraggedID != nil,
              let provider = info.itemProviders(for: [.utf8PlainText]).first else {
            return false
        }

        let handleDrop = onDropBoard
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier) { data, _ in
            guard let data,
                  let raw = String(data: data, encoding: .utf8),
                  let decoded = BoardDragPayload.decode(raw) else { return }
            Task { @MainActor in
                handleDrop(decoded, dropAt)
            }
        }
        return true
    }

    private func updateTarget(info: DropInfo) {
        guard draggingID.wrappedValue != nil else { return }
        dropTargetID.wrappedValue = target.targetID
        dropInsertionIndex.wrappedValue = target.insertionIndex(for: info)
    }
}

// MARK: - Inline Rename

/// Catches plain left double-clicks on a board name without delaying single
/// clicks, right-clicks, or drags.
private struct BoardDoubleClickCatcher: NSViewRepresentable {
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

/// Inline NSTextField that selects all text on focus, respects IME composition,
/// commits on Return or focus loss, and cancels cleanly on Escape.
private struct BoardRenameTextField: NSViewRepresentable {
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
        field.alignment = .center
        field.controlSize = .small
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
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    func updateNSView(_ field: FocusingTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        if field.font != font {
            field.font = font
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FocusingTextField, context: Context) -> CGSize? {
        let height = nsView.fittingSize.height
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = max(proposed, 48)
        } else {
            width = min(max(nsView.fittingSize.width, 84), 180)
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
                if window.makeFirstResponder(self) {
                    self.currentEditor()?.selectAll(nil)
                    return
                }
                // Context menu dismissal may finish a tick later.
                try? await Task.sleep(for: .milliseconds(30))
                guard self.window === window else { return }
                if window.makeFirstResponder(self) {
                    self.currentEditor()?.selectAll(nil)
                }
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
