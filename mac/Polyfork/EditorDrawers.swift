import AppKit
import SwiftUI

/// The floating material-library and palette drawer on the leading edge of the
/// editor canvas. Shows nothing when `model.state.drawer` is nil.
struct EditorDrawer: View {
    let model: EditorModel

    @Environment(Router.self) private var router: Router?
    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mode: DrawerMode? {
        model.state.drawer.flatMap(DrawerMode.init(rawValue:))
    }

    private var palettesPath: String {
        let projectID = model.state.projectID
        guard !projectID.isEmpty else { return "/palettes" }
        var components = URLComponents()
        components.path = "/palettes"
        components.queryItems = [URLQueryItem(name: "project", value: projectID)]
        return components.string ?? "/palettes?project=\(projectID)"
    }

    var body: some View {
        Group {
            if let mode {
                drawerPanel(for: mode)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: mode)
    }

    private func drawerPanel(for mode: DrawerMode) -> some View {
        let cornerRadius = 14 * CGFloat(scale)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return VStack(spacing: 0) {
            DrawerHeader(
                title: mode.title,
                subtitle: mode.subtitle,
                linkTitle: mode == .palette ? "管理配色" : "管理素材库",
                onOpenLink: {
                    openRoute(mode == .palette ? palettesPath : "/library")
                },
                onClose: {
                    Task { await model.closeDrawer() }
                }
            )

            Divider()

            if mode == .palette {
                PaletteDrawerContent(
                    model: model,
                    onOpenManage: { openRoute(palettesPath) },
                    onOpenDetail: { paletteID in
                        openRoute(paletteDetailPath(for: paletteID))
                    }
                )
            } else {
                MaterialDrawerContent(
                    model: model,
                    mode: mode,
                    onOpenLibrary: { openRoute("/library") }
                )
            }
        }
        .frame(width: 380 * scale)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.65), lineWidth: 1))
        .shadow(
            color: .black.opacity(0.16),
            radius: 18 * CGFloat(scale),
            x: 0,
            y: 6 * CGFloat(scale)
        )
        .padding(.vertical, 12 * scale)
        .padding(.leading, 12 * scale)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mode.title)
    }

    private func openRoute(_ path: String) {
        (router ?? Router.shared).open(path)
    }

    private func paletteDetailPath(for paletteID: String) -> String {
        var components = URLComponents()
        components.path = "/palettes/\(paletteID)"
        if !model.state.projectID.isEmpty {
            components.queryItems = [URLQueryItem(name: "project", value: model.state.projectID)]
        }
        return components.string ?? "/palettes/\(paletteID)"
    }
}

// MARK: - Drawer Mode & Header

private enum DrawerMode: String, Equatable {
    case library
    case replace
    case background
    case palette

    var title: String {
        switch self {
        case .library: "素材库"
        case .replace: "替换图片"
        case .background: "选择背景"
        case .palette: "配色"
        }
    }

    var subtitle: String? {
        switch self {
        case .replace: "选一张素材替换当前图片"
        case .library, .background, .palette: nil
        }
    }
}

private struct DrawerHeader: View {
    let title: String
    let subtitle: String?
    let linkTitle: String
    let onOpenLink: () -> Void
    let onClose: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isLinkHovered = false
    @State private var isCloseHovered = false

    var body: some View {
        HStack(alignment: subtitle == nil ? .center : .top, spacing: 8 * scale) {
            VStack(alignment: .leading, spacing: 2 * scale) {
                Text(title)
                    .scaledFont(.title3, weight: .semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)

                if let subtitle {
                    Text(subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 6 * scale)

            Button(action: onOpenLink) {
                HStack(spacing: 3 * scale) {
                    Text(linkTitle)
                        .scaledFont(.caption, weight: .medium)
                    Image(systemName: "arrow.up.right")
                        .scaledFont(.caption2, weight: .semibold)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(isLinkHovered ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 6 * scale)
                .padding(.vertical, 4 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color.primary.opacity(isLinkHovered ? 0.06 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isLinkHovered = $0 }
            .help(linkTitle)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .scaledFont(.caption, weight: .semibold)
                    .foregroundStyle(isCloseHovered ? .primary : .secondary)
                    .frame(width: 24 * scale, height: 24 * scale)
                    .background(
                        Circle()
                            .fill(Color.primary.opacity(isCloseHovered ? 0.1 : 0))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { isCloseHovered = $0 }
            .keyboardShortcut(.cancelAction)
            .help("关闭（Esc）")
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 14 * scale)
        .padding(.vertical, 12 * scale)
    }
}

// MARK: - Material Library Drawer

private struct MaterialDrawerContent: View {
    let model: EditorModel
    let mode: DrawerMode
    let onOpenLibrary: () -> Void

    private static let lastCategoryKey = "editor.libraryCategory"

    @Environment(\.interfaceScale) private var scale

    @State private var categories: [LibraryCategory] = []
    @State private var selectedCategoryID: String? = nil
    @State private var query = ""
    @State private var items: [LibraryItem]? = nil
    @State private var errorMessage: String? = nil

    @State private var loadedMode: DrawerMode? = nil
    @State private var isLoadingItems = false
    @State private var lastFetchedQuery = ""
    @State private var categoryRequestID = 0
    @State private var retryCount = 0
    @State private var isSilentRefreshing = false
    @State private var lastRefreshAt: Date? = nil
    @State private var windowRef = DrawerWindowRef()

    private struct ItemTaskKey: Equatable {
        let loadedMode: DrawerMode?
        let categoryID: String?
        let query: String
        let retryCount: Int
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isReady: Bool {
        loadedMode == mode
    }

    private var totalCount: Int {
        categories.reduce(0) { $0 + $1.count }
    }

    private var searchPlaceholder: String {
        mode == .background ? "搜索素材" : "搜名称、标签、说明，比如：指向"
    }

    private var itemTaskKey: ItemTaskKey {
        ItemTaskKey(
            loadedMode: loadedMode,
            categoryID: selectedCategoryID,
            query: trimmedQuery,
            retryCount: retryCount
        )
    }

    private var gridColumns: [GridItem] {
        let spacing = 10 * CGFloat(scale)
        return [
            GridItem(.flexible(), spacing: spacing),
            GridItem(.flexible(), spacing: spacing),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8 * scale) {
                DrawerSearchField(
                    placeholder: searchPlaceholder,
                    text: $query,
                    accessibilityLabel: "搜索素材",
                    isLoading: isLoadingItems && items != nil
                )

                categoryChips
            }
            .padding(.horizontal, 14 * scale)
            .padding(.vertical, 10 * scale)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    gridBody
                }
                .padding(14 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footer
        }
        .background(DrawerWindowFinder(windowRef: windowRef))
        .task(id: model.state.drawer) {
            await loadCategoriesForCurrentMode()
        }
        .task(id: itemTaskKey) {
            await loadItems(for: itemTaskKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard isReady, !isSilentRefreshing else { return }
            Task { await silentRefresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard isReady, !isSilentRefreshing,
                  let window = notification.object as? NSWindow,
                  windowRef.number == nil || window.windowNumber == windowRef.number else { return }
            Task { await silentRefresh() }
        }
    }

    @ViewBuilder
    private var categoryChips: some View {
        if !isReady && categories.isEmpty && errorMessage == nil {
            HStack(spacing: 6 * scale) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: CGFloat(48 + index * 10) * CGFloat(scale), height: 24 * scale)
                }
            }
            .accessibilityHidden(true)
        } else if isReady || !categories.isEmpty {
            DrawerFlowLayout(spacing: 6 * CGFloat(scale)) {
                DrawerCategoryChip(
                    title: "全部",
                    count: totalCount,
                    isSelected: selectedCategoryID == nil
                ) {
                    selectCategory(nil)
                }

                ForEach(categories) { category in
                    DrawerCategoryChip(
                        title: category.name,
                        count: category.count,
                        isSelected: selectedCategoryID == category.id
                    ) {
                        selectCategory(category.id)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("素材分类")
        }
    }

    @ViewBuilder
    private var gridBody: some View {
        if let errorMessage {
            DrawerErrorState(message: errorMessage, onRetry: retryLoad)
        } else if !isReady || items == nil {
            DrawerMaterialPlaceholderGrid(columns: gridColumns, count: 6)
        } else if let items, items.isEmpty {
            if !trimmedQuery.isEmpty {
                DrawerEmptyState(
                    message: "没有匹配的素材。",
                    primaryActionTitle: "清除搜索",
                    onPrimaryAction: { query = "" },
                    secondaryActionTitle: "去素材库添加",
                    onSecondaryAction: onOpenLibrary
                )
            } else {
                DrawerEmptyState(
                    message: selectedCategoryID == nil ? "素材库还是空的。" : "这个分类还是空的。",
                    primaryActionTitle: "去素材库添加",
                    onPrimaryAction: onOpenLibrary
                )
            }
        } else if let items, let base = model.base {
            let api = API(base: base)
            LazyVGrid(columns: gridColumns, spacing: 12 * CGFloat(scale)) {
                ForEach(items) { item in
                    DrawerMaterialTile(
                        item: item,
                        thumbnailURL: api.itemThumbURL(item),
                        mode: mode
                    ) {
                        Task { await model.pickMaterial(item) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if mode == .background {
            Button {
                Task { await model.uploadBackground() }
            } label: {
                Label {
                    Text("从本地上传…")
                        .scaledFont(.callout, weight: .medium)
                } icon: {
                    Image(systemName: "arrow.up.doc")
                        .scaledFont(.callout)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 14 * scale)
            .padding(.vertical, 10 * scale)
        } else {
            Text(mode == .replace ? "点一张图替换选中的图片，新图按原比例放进原来的位置。" : "点一下素材即可插入到画布。")
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14 * scale)
                .padding(.vertical, 9 * scale)
        }
    }

    // MARK: - Actions & Loading

    private func selectCategory(_ id: String?) {
        selectedCategoryID = id
        errorMessage = nil
        if mode == .library {
            UserDefaults.standard.set(id ?? "", forKey: Self.lastCategoryKey)
        }
    }

    private func retryLoad() {
        errorMessage = nil
        if !isReady {
            Task { await loadCategoriesForCurrentMode() }
        } else {
            retryCount += 1
        }
    }

    private func loadCategoriesForCurrentMode() async {
        let targetMode = mode
        categoryRequestID += 1
        let requestID = categoryRequestID

        loadedMode = nil
        categories = []
        items = nil
        errorMessage = nil
        query = ""
        lastFetchedQuery = ""
        isLoadingItems = false

        guard let base = model.base else {
            errorMessage = "服务尚未就绪"
            return
        }
        let api = API(base: base)

        let storedCategory: String?
        if targetMode == .background {
            storedCategory = nil
        } else {
            let saved = UserDefaults.standard.string(forKey: Self.lastCategoryKey) ?? ""
            storedCategory = saved.isEmpty ? nil : saved
        }
        selectedCategoryID = storedCategory

        do {
            let fetchedCategories = try await api.categories()
            guard !Task.isCancelled, categoryRequestID == requestID, mode == targetMode else { return }

            let resolvedCategory: String?
            if targetMode == .background {
                // Default to the 背景 shelf when present so portraits never flash first.
                resolvedCategory = fetchedCategories.first(where: { $0.name == "背景" })?.id
            } else if let storedCategory, fetchedCategories.contains(where: { $0.id == storedCategory }) {
                resolvedCategory = storedCategory
            } else {
                resolvedCategory = nil
                if targetMode == .library, storedCategory != nil {
                    UserDefaults.standard.set("", forKey: Self.lastCategoryKey)
                }
            }

            categories = fetchedCategories
            selectedCategoryID = resolvedCategory
            loadedMode = targetMode
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, categoryRequestID == requestID, mode == targetMode else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadItems(for key: ItemTaskKey) async {
        guard let targetMode = key.loadedMode, targetMode == mode else { return }
        guard let base = model.base else {
            errorMessage = "服务尚未就绪"
            return
        }

        errorMessage = nil
        if key.query != lastFetchedQuery && !key.query.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }

        isLoadingItems = true
        defer { isLoadingItems = false }

        let api = API(base: base)
        do {
            let fetched = try await api.items(category: key.categoryID, query: key.query, limit: 200)
            guard !Task.isCancelled, mode == targetMode else { return }
            items = fetched
            lastFetchedQuery = key.query
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, mode == targetMode else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func silentRefresh() async {
        guard isReady, !isSilentRefreshing, let base = model.base else { return }
        if let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < 0.4 { return }
        let targetMode = mode
        let activeCategory = selectedCategoryID
        let activeQuery = trimmedQuery
        isSilentRefreshing = true
        defer {
            isSilentRefreshing = false
            lastRefreshAt = Date()
        }

        let api = API(base: base)
        do {
            async let catsTask = api.categories()
            async let itemsTask = api.items(category: activeCategory, query: activeQuery, limit: 200)
            let (cats, fetchedItems) = try await (catsTask, itemsTask)
            guard !Task.isCancelled, mode == targetMode else { return }

            categories = cats
            if let activeCategory, !cats.contains(where: { $0.id == activeCategory }) {
                selectedCategoryID = nil
                if targetMode == .library {
                    UserDefaults.standard.set("", forKey: Self.lastCategoryKey)
                }
            } else if selectedCategoryID == activeCategory, trimmedQuery == activeQuery {
                items = fetchedItems
                errorMessage = nil
            }
        } catch {
            // Keep showing existing data if background refresh fails.
        }
    }
}

private struct DrawerCategoryChip: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4 * scale) {
                Text(title)
                    .scaledFont(.subheadline, weight: isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                Text(verbatim: "\(count)")
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10 * scale)
            .padding(.vertical, 4 * scale)
            .background {
                if isSelected {
                    Capsule().fill(Color.accentColor)
                } else {
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .overlay(
                            Capsule().fill(Color.primary.opacity(isHovered ? 0.06 : 0))
                        )
                        .overlay(
                            Capsule().strokeBorder(Color.separatorLine.opacity(isHovered ? 0.85 : 0.45), lineWidth: 1)
                        )
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(Pressable())
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(title)，\(count) 个")
    }
}

private struct DrawerMaterialTile: View {
    let item: LibraryItem
    let thumbnailURL: URL
    let mode: DrawerMode
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var tooltip: String {
        switch mode {
        case .background: "\(item.name)\n设为画布背景"
        case .replace: "\(item.name)\n点一下替换选中的图片"
        case .library, .palette: "\(item.name)\n点一下插入到画布"
        }
    }

    var body: some View {
        let radius = 10 * CGFloat(scale)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 6 * scale) {
                DrawerCheckerboard(tileSize: CGFloat(8 * scale))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: thumbnailURL, contentMode: .fit) {
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        }
                        .padding(8 * scale)
                    }
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            isHovered ? Color.accentColor : Color.separatorLine.opacity(0.45),
                            lineWidth: isHovered ? 2 : 1
                        )
                    )
                    .shadow(
                        color: .black.opacity(isHovered ? 0.12 : 0.03),
                        radius: isHovered ? 8 * CGFloat(scale) : 2 * CGFloat(scale),
                        y: isHovered ? 3 * CGFloat(scale) : 1 * CGFloat(scale)
                    )
                    .offset(y: isHovered && !reduceMotion ? -1.5 * CGFloat(scale) : 0)

                Text(item.name)
                    .scaledFont(.subheadline, weight: .medium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 2 * scale)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .help(tooltip)
        .accessibilityLabel(item.name)
    }
}

private struct DrawerMaterialPlaceholderGrid: View {
    let columns: [GridItem]
    let count: Int

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12 * CGFloat(scale)) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6 * scale) {
                    RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .aspectRatio(1, contentMode: .fit)

                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 88 * scale, height: 10 * scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取素材")
    }
}

private struct DrawerCheckerboard: View {
    var tileSize: CGFloat = 8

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
            context.fill(path, with: .color(Color.primary.opacity(0.035)))
        }
        .background(Color(nsColor: .secondarySystemBackground))
    }
}

// MARK: - Palette Drawer

private struct PaletteDrawerContent: View {
    let model: EditorModel
    let onOpenManage: () -> Void
    let onOpenDetail: (String) -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var palettes: [Palette] = []
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var query = ""

    @State private var applyingID: String? = nil
    @State private var appliedID: String? = nil
    @State private var appliedToken = 0
    @State private var loadRequestID = 0
    @State private var lastRefreshAt: Date? = nil
    @State private var windowRef = DrawerWindowRef()

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredPalettes: [Palette] {
        let q = trimmedQuery
        guard !q.isEmpty else { return palettes }
        return palettes.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var gridColumns: [GridItem] {
        let spacing = 12 * CGFloat(scale)
        return [
            GridItem(.flexible(), spacing: spacing),
            GridItem(.flexible(), spacing: spacing),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            DrawerSearchField(
                placeholder: "搜索配色",
                text: $query,
                accessibilityLabel: "搜索配色"
            )
            .padding(.horizontal, 14 * scale)
            .padding(.vertical, 10 * scale)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    contentBody
                }
                .padding(14 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DrawerWindowFinder(windowRef: windowRef))
        .task(id: model.state.drawer) {
            await loadPalettes(reset: true)
        }
        .task(id: appliedToken) {
            guard appliedToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                appliedID = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard hasLoaded, !isLoading else { return }
            Task { await loadPalettes(reset: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard hasLoaded, !isLoading,
                  let window = notification.object as? NSWindow,
                  windowRef.number == nil || window.windowNumber == windowRef.number else { return }
            Task { await loadPalettes(reset: false) }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if let errorMessage, !hasLoaded {
            DrawerErrorState(message: errorMessage) {
                Task { await loadPalettes(reset: true) }
            }
        } else if !hasLoaded {
            DrawerPalettePlaceholderGrid(columns: gridColumns, count: 6)
        } else if palettes.isEmpty {
            DrawerEmptyState(
                message: "暂无配色。",
                primaryActionTitle: "去管理配色",
                onPrimaryAction: onOpenManage
            )
        } else if filteredPalettes.isEmpty {
            DrawerEmptyState(
                message: "没有找到「\(trimmedQuery)」相关的配色。",
                primaryActionTitle: "清除搜索",
                onPrimaryAction: { query = "" }
            )
        } else if let base = model.base {
            let api = API(base: base)
            LazyVGrid(columns: gridColumns, spacing: 14 * CGFloat(scale)) {
                ForEach(filteredPalettes) { palette in
                    DrawerPaletteTile(
                        palette: palette,
                        imageURL: api.paletteImageURL(palette),
                        isApplying: applyingID == palette.id,
                        isAnyApplying: applyingID != nil,
                        isApplied: appliedID == palette.id,
                        onApply: { apply(palette) },
                        onOpenDetail: { onOpenDetail(palette.id) },
                        onCopyHexes: { copyHexes(of: palette) }
                    )
                }
            }
        }
    }

    private func loadPalettes(reset: Bool) async {
        if !reset, let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < 0.4 { return }
        loadRequestID += 1
        let requestID = loadRequestID

        if reset {
            hasLoaded = false
            palettes = []
            errorMessage = nil
            query = ""
            applyingID = nil
            appliedID = nil
        }

        guard let base = model.base else {
            if !hasLoaded {
                errorMessage = "服务尚未就绪"
            }
            return
        }

        isLoading = true
        defer {
            if loadRequestID == requestID {
                isLoading = false
                lastRefreshAt = Date()
            }
        }

        let api = API(base: base)
        do {
            let loaded = try await api.palettes()
            guard !Task.isCancelled, loadRequestID == requestID else { return }
            palettes = loaded
            hasLoaded = true
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadRequestID == requestID else { return }
            if !hasLoaded {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func apply(_ palette: Palette) {
        guard applyingID == nil else { return }
        applyingID = palette.id
        Task {
            let ok = await model.applyPalette(palette.id)
            applyingID = nil
            guard ok else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                appliedID = palette.id
            }
            appliedToken += 1
            AccessibilityNotification.Announcement("已应用配色「\(palette.name)」").post()
        }
    }

    private func copyHexes(of palette: Palette) {
        let joined = PaletteColors.roles
            .map { palette.colors[keyPath: $0.key] }
            .joined(separator: " ")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(joined, forType: .string)
        AccessibilityNotification.Announcement("已复制色值").post()
    }
}

private struct DrawerPaletteTile: View {
    let palette: Palette
    let imageURL: URL?
    let isApplying: Bool
    let isAnyApplying: Bool
    let isApplied: Bool
    let onApply: () -> Void
    let onOpenDetail: () -> Void
    let onCopyHexes: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var borderColor: Color {
        if isApplied { return Color.green.opacity(0.85) }
        if isHovered { return Color.accentColor.opacity(0.85) }
        return Color.separatorLine.opacity(0.45)
    }

    var body: some View {
        let radius = 10 * CGFloat(scale)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(alignment: .leading, spacing: 6 * scale) {
            VStack(spacing: 0) {
                Color.clear
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay {
                        if let imageURL {
                            RemoteImage(
                                url: imageURL,
                                contentMode: .fill,
                                failure: AnyView(DrawerPaletteCover(colors: palette.colors, name: palette.name))
                            ) {
                                Rectangle()
                                    .fill(Color(nsColor: .secondarySystemBackground))
                            }
                        } else {
                            DrawerPaletteCover(colors: palette.colors, name: palette.name)
                        }
                    }
                    .clipped()

                HStack(spacing: 0) {
                    ForEach(0..<PaletteColors.roles.count, id: \.self) { index in
                        let role = PaletteColors.roles[index]
                        drawerColorFromHex(palette.colors[keyPath: role.key])
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 18 * scale)
            }
            .background(Color(nsColor: .secondarySystemBackground))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    borderColor,
                    lineWidth: (isApplied || isHovered) ? 1.5 : 1
                )
            )
            .shadow(
                color: .black.opacity(isHovered ? 0.12 : 0.03),
                radius: isHovered ? 8 * CGFloat(scale) : 2 * CGFloat(scale),
                y: isHovered ? 3 * CGFloat(scale) : 1 * CGFloat(scale)
            )
            .offset(y: isHovered && !reduceMotion ? -1.5 * CGFloat(scale) : 0)

            Text(palette.name)
                .scaledFont(.subheadline, weight: .semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 2 * scale)
                .help(palette.name)

            Button(action: onApply) {
                if isApplied {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "checkmark")
                            .scaledFont(.caption, weight: .semibold)
                            .accessibilityHidden(true)
                        Text("已应用")
                            .scaledFont(.caption, weight: .medium)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.green)
                    .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 4 * scale) {
                        if isApplying {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(isApplying ? "应用中…" : "应用")
                            .scaledFont(.caption, weight: .medium)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isAnyApplying)
            .help("将「\(palette.name)」应用到当前画板")
            .accessibilityLabel(isApplied ? "\(palette.name)，已应用" : "应用配色「\(palette.name)」")
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .contextMenu {
            Button {
                onApply()
            } label: {
                Label("应用到当前画板", systemImage: "paintpalette")
            }
            .disabled(isAnyApplying)

            Button {
                onOpenDetail()
            } label: {
                Label("查看详情", systemImage: "arrow.up.forward.square")
            }

            Button {
                onCopyHexes()
            } label: {
                Label("复制色值", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct DrawerPaletteCover: View {
    let colors: PaletteColors
    var name: String = "配色"

    var body: some View {
        let title = drawerPaletteShortName(name)

        Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let titleFactor: CGFloat = title.count > 12 ? 0.07 : (title.count > 8 ? 0.08 : 0.10)
                    let fontSize = max(w * titleFactor, 8)
                    let barHeight = max(w * 0.015, 1.5)
                    let blockW = w * 0.40
                    let blockH = h * 0.55
                    let dotDiameter = h * 0.21

                    ZStack(alignment: .leading) {
                        drawerColorFromHex(colors.bg)

                        RoundedRectangle(cornerRadius: min(blockW, blockH) * 0.25, style: .continuous)
                            .fill(drawerColorFromHex(colors.highlight))
                            .frame(width: blockW, height: blockH)
                            .rotationEffect(.degrees(12))
                            .position(
                                x: w * 1.05 - blockW / 2,
                                y: h * 0.12 + blockH / 2
                            )

                        Circle()
                            .fill(drawerColorFromHex(colors.accent))
                            .frame(width: dotDiameter, height: dotDiameter)
                            .position(
                                x: w * 0.86 - dotDiameter / 2,
                                y: h * 0.88 - dotDiameter / 2
                            )

                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                                .font(.system(size: fontSize, weight: .black, design: .serif))
                                .foregroundStyle(drawerColorFromHex(colors.text))
                                .lineLimit(2)
                                .lineSpacing(fontSize * 0.25)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: w * 0.72, alignment: .leading)

                            Capsule()
                                .fill(drawerColorFromHex(colors.text2))
                                .frame(width: w * 0.44, height: barHeight)
                                .padding(.top, h * 0.06)

                            Capsule()
                                .fill(drawerColorFromHex(colors.text2))
                                .frame(width: w * 0.30, height: barHeight)
                                .padding(.top, h * 0.035)
                        }
                        .padding(w * 0.10)
                    }
                    .clipped()
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("封面预览，\(title)")
    }
}

private struct DrawerPalettePlaceholderGrid: View {
    let columns: [GridItem]
    let count: Int

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14 * CGFloat(scale)) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6 * scale) {
                    VStack(spacing: 0) {
                        Color(nsColor: .secondarySystemBackground)
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        Color(nsColor: .secondarySystemBackground)
                            .opacity(0.7)
                            .frame(height: 18 * scale)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10 * scale, style: .continuous))

                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 92 * scale, height: 11 * scale)

                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(height: 22 * scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取配色")
    }
}

// MARK: - Shared Drawer Controls & States

private struct DrawerSearchField: View {
    let placeholder: String
    @Binding var text: String
    let accessibilityLabel: String
    var isLoading: Bool = false

    @Environment(\.interfaceScale) private var scale
    @FocusState private var isFocused: Bool
    @State private var isClearHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)

        HStack(spacing: 6 * scale) {
            Image(systemName: "magnifyingglass")
                .scaledFont(.callout)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .scaledFont(.callout)
                .focused($isFocused)
                .accessibilityLabel(accessibilityLabel)

            if isLoading {
                ProgressView()
                    .controlSize(.mini)
            } else if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(.callout)
                        .foregroundStyle(isClearHovered ? .primary : .secondary)
                        .frame(width: 18 * scale, height: 18 * scale)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isClearHovered = $0 }
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 9 * scale)
        .padding(.vertical, 6 * scale)
        .background(shape.fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        .overlay(
            shape.strokeBorder(
                isFocused ? Color.accentColor.opacity(0.85) : Color.separatorLine.opacity(0.75),
                lineWidth: isFocused ? 1.5 : 1
            )
        )
    }
}

private struct DrawerEmptyState: View {
    let message: String
    var primaryActionTitle: String? = nil
    var onPrimaryAction: (() -> Void)? = nil
    var secondaryActionTitle: String? = nil
    var onSecondaryAction: (() -> Void)? = nil

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)

        VStack(spacing: 10 * scale) {
            Text(message)
                .scaledFont(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if primaryActionTitle != nil || secondaryActionTitle != nil {
                HStack(spacing: 8 * scale) {
                    if let title = primaryActionTitle, let action = onPrimaryAction {
                        Button(action: action) {
                            Text(title)
                                .scaledFont(.caption, weight: .medium)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if let title = secondaryActionTitle, let action = onSecondaryAction {
                        Button(action: action) {
                            Text(title)
                                .scaledFont(.caption, weight: .medium)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18 * scale)
        .padding(.vertical, 28 * scale)
        .background(shape.fill(Color(nsColor: .secondarySystemBackground).opacity(0.45)))
        .overlay(
            shape.strokeBorder(
                Color.separatorLine.opacity(0.75),
                style: StrokeStyle(lineWidth: 1, dash: [6, 4])
            )
        )
    }
}

private struct DrawerErrorState: View {
    let message: String
    let onRetry: () -> Void

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)

        VStack(spacing: 10 * scale) {
            Image(systemName: "exclamationmark.triangle")
                .scaledFont(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(message)
                .scaledFont(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onRetry) {
                Text("重试")
                    .scaledFont(.caption, weight: .medium)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18 * scale)
        .padding(.vertical, 24 * scale)
        .background(shape.fill(Color(nsColor: .secondarySystemBackground).opacity(0.45)))
        .overlay(
            shape.strokeBorder(Color.separatorLine.opacity(0.75), lineWidth: 1)
        )
    }
}

// MARK: - Layout & Color Helpers

private struct DrawerFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let childProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            if x > 0 && x + size.width > maxWidth + 0.5 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            maxRowWidth = max(maxRowWidth, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        let resolvedWidth: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            resolvedWidth = proposed
        } else {
            resolvedWidth = maxRowWidth
        }
        return CGSize(width: resolvedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let childProposal = ProposedViewSize(width: bounds.width, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            if x > bounds.minX && x + size.width > bounds.maxX + 0.5 {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private func drawerIsValidHexColor(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard bytes.count == 7, bytes[0] == UInt8(ascii: "#") else { return false }
    return bytes[1...].allSatisfy { b in
        (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
            || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "f"))
            || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "F"))
    }
}

private func drawerColorFromHex(_ hex: String) -> Color {
    guard drawerIsValidHexColor(hex),
          let value = UInt32(hex.dropFirst(), radix: 16) else {
        return .gray
    }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
}

private func drawerPaletteShortName(_ name: String) -> String {
    let firstPart = name.components(separatedBy: "｜").first?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    var title = firstPart.isEmpty ? "配色" : firstPart
    if title.count > 14 {
        let parts = title.components(separatedBy: "×").prefix(2)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        title = parts.joined(separator: " × ")
    }
    if title.count > 14 {
        let truncated = String(title.prefix(13))
            .replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return "\(truncated)…"
    }
    return title
}

@MainActor
private final class DrawerWindowRef {
    var number: Int?
}

private struct DrawerWindowFinder: NSViewRepresentable {
    let windowRef: DrawerWindowRef

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.windowRef = windowRef
        return view
    }

    func updateNSView(_ nsView: FinderView, context: Context) {
        nsView.windowRef = windowRef
    }

    final class FinderView: NSView {
        var windowRef: DrawerWindowRef?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowRef?.number = window?.windowNumber
        }
    }
}
