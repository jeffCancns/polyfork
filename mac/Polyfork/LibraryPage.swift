import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The native macOS asset library: categories on the left, asset grid in the
/// middle, and the selected asset's inspector on the right.
struct LibraryPage: View {
    let api: API

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale

    @State private var categories: [LibraryCategory] = []
    @State private var selectedCategoryID: String?
    @State private var items: [LibraryItem] = []
    @State private var selectedItem: LibraryItem?

    @State private var query = ""
    @State private var lastFetchedQuery = ""

    @State private var hasLoaded = false
    @State private var isReloading = false
    @State private var lastReloadAt: Date?
    @State private var initialError: String?
    @State private var banner: Banner?

    @State private var uploadTargetCategory: LibraryCategory?
    @State private var showingFileImporter = false
    @State private var uploadProgress: UploadProgress?
    @State private var isDropTargeted = false

    @State private var viewingItem: LibraryItem?
    @State private var categoryAlert: CategoryAlert?
    @State private var categoryAlertText = ""
    @State private var deleteConfirm: DeleteConfirm?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var queryKey: QueryKey {
        QueryKey(categoryID: selectedCategoryID, query: trimmedQuery)
    }

    private var currentCategory: LibraryCategory? {
        guard let selectedCategoryID else { return nil }
        return categories.first { $0.id == selectedCategoryID }
    }

    private var totalCount: Int {
        categories.reduce(0) { $0 + $1.count }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 140 * scale), spacing: 16)]
    }

    private var inspectorPresented: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { presented in
                if !presented {
                    selectedItem = nil
                }
            }
        )
    }

    var body: some View {
        Group {
            if let initialError, !hasLoaded {
                ContentUnavailableView {
                    Label {
                        Text("无法加载素材")
                            .scaledFont(.title2, weight: .semibold)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                } description: {
                    Text(initialError)
                        .scaledFont(.callout)
                } actions: {
                    Button {
                        self.initialError = nil
                        Task { await reload(force: true) }
                    } label: {
                        Text("重试")
                            .scaledFont(.body, weight: .medium)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Text("素材")
                        .scaledFont(.largeTitle, weight: .bold)
                        .padding(.horizontal, 24)
                        .padding(.top, 20)

                    HStack(alignment: .top, spacing: 16) {
                        categoriesColumn
                        gridColumn
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .banner($banner)
        .inspector(isPresented: inspectorPresented) {
            Group {
                if let item = selectedItem {
                    LibraryItemInspector(
                        api: api,
                        item: item,
                        categories: categories,
                        resolvedCategoryID: resolvedCategoryID(for: item),
                        categoryName: categoryName(for: item),
                        onOpenLargeView: { viewingItem = item },
                        onUpdateName: { target, newName in
                            await updateItemName(target, to: newName)
                        },
                        onChangeCategory: { target, category in
                            await moveItem(target, to: category)
                        },
                        onUpdateTags: { target, newTags in
                            await updateItemTags(target, to: newTags)
                        },
                        onCopyCommand: {
                            copyToPasteboard("polyfork lib insert \(item.id)", message: "已拷贝命令")
                        },
                        onDelete: {
                            deleteConfirm = .item(item)
                        },
                        onClose: {
                            selectedItem = nil
                        }
                    )
                }
            }
            .inspectorColumnWidth(min: 260, ideal: min(max(300 * scale, 260), 420), max: 420)
        }
        .navigationTitle("素材")
        .searchable(text: $query, prompt: "搜名称、标签、说明")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await reload(force: true) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新")
                .accessibilityLabel("刷新")
                .disabled(isReloading)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .sheet(item: $viewingItem) { item in
            LibraryItemPreviewSheet(
                item: item,
                categoryName: categoryName(for: item),
                imageURL: api.itemImageURL(item)
            )
        }
        .alert(
            categoryAlert?.title ?? "",
            isPresented: Binding(get: { categoryAlert != nil }, set: { if !$0 { categoryAlert = nil } }),
            presenting: categoryAlert
        ) { action in
            TextField("分类名称", text: $categoryAlertText)
            Button("取消", role: .cancel) {
                categoryAlert = nil
                categoryAlertText = ""
            }
            Button(action.confirmLabel) {
                let text = categoryAlertText
                categoryAlert = nil
                categoryAlertText = ""
                switch action {
                case .create:
                    Task { await createCategory(named: text) }
                case .rename(let category):
                    Task { await renameCategory(category, to: text) }
                }
            }
        }
        .confirmationDialog(
            deleteConfirm?.title ?? "",
            isPresented: Binding(get: { deleteConfirm != nil }, set: { if !$0 { deleteConfirm = nil } }),
            titleVisibility: .visible,
            presenting: deleteConfirm
        ) { target in
            Button("删除", role: .destructive) {
                deleteConfirm = nil
                switch target {
                case .category(let category):
                    Task { await deleteCategory(category) }
                case .item(let item):
                    Task { await deleteItem(item) }
                }
            }
            Button("取消", role: .cancel) {
                deleteConfirm = nil
            }
        } message: { target in
            if case .item = target {
                Text("只是从素材库里拿掉，已经用在设计里的图片不受影响。")
            }
        }
        .task {
            await reload(force: true)
            #if DEBUG
            // Screenshots: -DVCategory <name> picks a category, -DVSelectFirst 1 its first item.
            let d = UserDefaults.standard
            if let name = d.string(forKey: "DVCategory"), let found = categories.first(where: { $0.name == name }) {
                selectedCategoryID = found.id
                await reloadItems(categoryID: found.id, query: "")
            }
            if d.bool(forKey: "DVSelectFirst") { selectedItem = items.first }
            #endif
        }
        .task(id: queryKey) {
            guard hasLoaded else { return }
            let key = queryKey
            if key.query != lastFetchedQuery && !key.query.isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            await reloadItems(categoryID: key.categoryID, query: key.query)
        }
        .task(id: selectedItem?.id) {
            guard let id = selectedItem?.id else { return }
            await loadItemDetail(id: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            handleActivation()
        }
    }

    // MARK: - Columns

    private var categoriesColumn: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text("分类")
                        .scaledFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                        .padding(.bottom, 6)

                    if !hasLoaded && categories.isEmpty {
                        ForEach(0..<5, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                                .frame(height: 30 * scale)
                        }
                    } else {
                        CategoryRow(
                            title: "全部",
                            count: totalCount,
                            selected: selectedCategoryID == nil
                        ) {
                            selectedCategoryID = nil
                        }

                        ForEach(categories) { category in
                            CategoryRow(
                                title: category.name,
                                count: category.count,
                                selected: selectedCategoryID == category.id
                            ) {
                                selectedCategoryID = category.id
                            }
                            .contextMenu {
                                categoryContextMenu(for: category)
                            }
                        }

                        NewCategoryButton {
                            categoryAlertText = ""
                            categoryAlert = .create
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(10)
            }

            Text("右键分类可以改名或删除。")
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .frame(width: 200 * scale)
        .frame(maxHeight: .infinity)
        .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
        .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.6), lineWidth: 1))
        .clipShape(shape)
    }

    private var gridColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            gridHeader

            if let progress = uploadProgress {
                uploadProgressBar(progress)
            }

            ScrollView {
                gridContent
                    .padding(.top, 2)
                    .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .overlay {
            if isDropTargeted {
                dropOverlay
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isDropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private var gridHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(currentCategory?.name ?? "全部素材")
                .scaledFont(.title2, weight: .semibold)
                .lineLimit(1)

            if hasLoaded {
                Text("\(items.count) 个")
                    .scaledFont(.subheadline, monospacedDigits: true)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            uploadControl
        }
    }

    @ViewBuilder
    private var uploadControl: some View {
        if let current = currentCategory {
            Button {
                uploadTargetCategory = current
                showingFileImporter = true
            } label: {
                Label {
                    Text("上传素材")
                        .scaledFont(.body, weight: .medium)
                } icon: {
                    Image(systemName: "plus")
                        .scaledFont(.subheadline, weight: .semibold)
                }
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .disabled(uploadProgress != nil)
            .help("上传图片到「\(current.name)」")
        } else {
            Menu {
                Section("上传到…") {
                    ForEach(categories) { category in
                        Button(category.name) {
                            // As on the web: show the category the pictures go to.
                            selectedCategoryID = category.id
                            uploadTargetCategory = category
                            showingFileImporter = true
                        }
                    }
                }
            } label: {
                Label {
                    Text("上传素材")
                        .scaledFont(.body, weight: .medium)
                } icon: {
                    Image(systemName: "plus")
                        .scaledFont(.subheadline, weight: .semibold)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .disabled(categories.isEmpty || uploadProgress != nil)
            .help("选择分类并上传图片")
        }
    }

    private func uploadProgressBar(_ progress: UploadProgress) -> some View {
        HStack(spacing: 10) {
            ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
                .frame(maxWidth: 220 * scale)

            Text("正在上传 \(progress.current)/\(progress.total)")
                .scaledFont(.footnote, monospacedDigits: true)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .secondarySystemBackground))
        )
    }

    @ViewBuilder
    private var gridContent: some View {
        if !hasLoaded {
            PlaceholderLibraryGrid(columns: gridColumns, count: 12)
        } else if items.isEmpty {
            if !trimmedQuery.isEmpty {
                EmptyPanel {
                    Text("没有找到「\(trimmedQuery)」相关的素材。")
                }
            } else if selectedCategoryID != nil {
                EmptyPanel {
                    Text("这个分类还是空的。点「上传素材」，或者把图片拖进来。")
                }
            } else {
                EmptyPanel {
                    emptyLibraryText
                }
            }
        } else {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(items) { item in
                    LibraryItemCell(
                        item: item,
                        thumbnailURL: api.itemThumbURL(item),
                        isSelected: selectedItem?.id == item.id,
                        onSelect: { selectedItem = item },
                        onOpen: {
                            selectedItem = item
                            viewingItem = item
                        }
                    )
                    .contextMenu {
                        itemContextMenu(for: item)
                    }
                }
            }
        }
    }

    private var emptyLibraryText: Text {
        let command: Text = Text(verbatim: "polyfork lib add")
            .font(.system(size: (12 * scale).rounded(), design: .monospaced))
            .foregroundStyle(Color.primary)
        return Text("素材库还是空的。先选一个分类，再把图片拖进来。也可以在 Claude Code 里用 \(command) 批量导入。")
    }

    private var dropOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        let canDrop = currentCategory != nil
        let message = currentCategory.map { "松手上传到「\($0.name)」" } ?? "先在左边选一个分类"

        return ZStack {
            shape
                .fill(canDrop ? Color.accentColor.opacity(0.08) : Color(nsColor: .secondarySystemBackground).opacity(0.85))
            shape
                .strokeBorder(
                    canDrop ? Color.accentColor : Color.secondary,
                    style: StrokeStyle(lineWidth: 2, dash: [8, 5])
                )
            VStack(spacing: 8) {
                Image(systemName: canDrop ? "arrow.down.doc" : "folder")
                    .scaledFont(.title, weight: .medium)
                    .foregroundStyle(canDrop ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(message)
                    .scaledFont(.headline)
                    .foregroundStyle(canDrop ? Color.accentColor : Color.secondary)
            }
            .padding(20)
        }
        .padding(4)
        .allowsHitTesting(false)
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func categoryContextMenu(for category: LibraryCategory) -> some View {
        Button {
            categoryAlertText = category.name
            categoryAlert = .rename(category)
        } label: {
            Label("重命名…", systemImage: "pencil")
        }

        Divider()

        if category.count > 0 {
            Button(role: .destructive) {} label: {
                Label("删除分类…", systemImage: "trash")
            }
            .disabled(true)
            .help("分类里还有素材，先移走或删掉")
        } else {
            Button(role: .destructive) {
                deleteConfirm = .category(category)
            } label: {
                Label("删除分类…", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func itemContextMenu(for item: LibraryItem) -> some View {
        let currentID = resolvedCategoryID(for: item)
        let otherCategories = categories.filter { category in
            if let currentID {
                return category.id != currentID
            }
            return category.name != item.category && category.id != item.category
        }

        Button {
            selectedItem = item
            viewingItem = item
        } label: {
            Label("查看大图", systemImage: "arrow.up.left.and.arrow.down.right")
        }

        if !otherCategories.isEmpty {
            Menu {
                ForEach(otherCategories) { target in
                    Button(target.name) {
                        Task { await moveItem(item, to: target) }
                    }
                }
            } label: {
                Label("移到分类", systemImage: "folder")
            }
        }

        Button {
            copyToPasteboard(item.id, message: "已复制 ID")
        } label: {
            Label("复制 ID", systemImage: "doc.on.doc")
        }

        Divider()

        Button(role: .destructive) {
            deleteConfirm = .item(item)
        } label: {
            Label("从素材库删除…", systemImage: "trash")
        }
    }

    // MARK: - Data & Actions

    private func handleActivation() {
        guard hasLoaded,
              uploadProgress == nil,
              viewingItem == nil,
              !showingFileImporter,
              categoryAlert == nil,
              deleteConfirm == nil else {
            return
        }
        Task { await reload(force: false) }
    }

    private func reload(force: Bool, suppressErrorBanner: Bool = false) async {
        if !force {
            guard hasLoaded, !isReloading else { return }
            if let lastReloadAt, Date().timeIntervalSince(lastReloadAt) < 0.4 { return }
        }
        isReloading = true
        defer {
            isReloading = false
            lastReloadAt = Date()
        }

        let activeCategoryID = selectedCategoryID
        let activeQuery = trimmedQuery
        do {
            async let fetchedCategories = api.categories()
            async let fetchedItems = api.items(category: activeCategoryID, query: activeQuery)
            let (cats, list) = try await (fetchedCategories, fetchedItems)
            categories = cats

            if let activeCategoryID, !cats.contains(where: { $0.id == activeCategoryID }) {
                selectedCategoryID = nil
                let fallbackItems = try await api.items(category: nil, query: activeQuery)
                if selectedCategoryID == nil && trimmedQuery == activeQuery {
                    items = fallbackItems
                    lastFetchedQuery = activeQuery
                    syncSelection(with: fallbackItems)
                }
            } else if selectedCategoryID == activeCategoryID && trimmedQuery == activeQuery {
                items = list
                lastFetchedQuery = activeQuery
                syncSelection(with: list)
            }
            hasLoaded = true
            initialError = nil
        } catch is CancellationError {
            return
        } catch {
            if !hasLoaded {
                initialError = error.localizedDescription
            } else if !suppressErrorBanner {
                banner = .error(error)
            }
        }
    }

    private func reloadItems(categoryID: String?, query: String) async {
        do {
            let list = try await api.items(category: categoryID, query: query)
            guard selectedCategoryID == categoryID && trimmedQuery == query else { return }
            items = list
            lastFetchedQuery = query
            syncSelection(with: list)
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func reloadCategories() async {
        do {
            categories = try await api.categories()
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func loadItemDetail(id: String) async {
        do {
            let detail = try await api.item(id)
            guard selectedItem?.id == id else { return }
            selectedItem = detail
            replaceItem(detail)
        } catch is CancellationError {
            return
        } catch {
            // Keep showing the list item already selected if detail fetch fails.
        }
    }

    private func syncSelection(with list: [LibraryItem]) {
        guard let current = selectedItem else { return }
        if let refreshed = list.first(where: { $0.id == current.id }) {
            selectedItem = mergeItemDetail(fresh: refreshed, existing: current)
        } else {
            selectedItem = nil
        }
    }

    private func mergeItemDetail(fresh: LibraryItem, existing: LibraryItem) -> LibraryItem {
        var merged = fresh
        if merged.categoryId == nil { merged.categoryId = existing.categoryId }
        if merged.tags == nil { merged.tags = existing.tags }
        if merged.description == nil { merged.description = existing.description }
        return merged
    }

    private func replaceItem(_ updated: LibraryItem) {
        if let index = items.firstIndex(where: { $0.id == updated.id }) {
            items[index] = updated
        }
        if selectedItem?.id == updated.id {
            selectedItem = updated
        }
        if viewingItem?.id == updated.id {
            viewingItem = updated
        }
    }

    private func resolvedCategoryID(for item: LibraryItem) -> String? {
        if let categoryId = item.categoryId, categories.contains(where: { $0.id == categoryId }) {
            return categoryId
        }
        return categories.first { $0.name == item.category || $0.id == item.category }?.id
    }

    private func categoryName(for item: LibraryItem) -> String {
        if let categoryId = item.categoryId,
           let found = categories.first(where: { $0.id == categoryId }) {
            return found.name
        }
        return categories.first { $0.name == item.category || $0.id == item.category }?.name ?? item.category
    }

    private func createCategory(named rawName: String) async {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let created = try await api.createCategory(name)
            selectedCategoryID = created.id
            await reload(force: true)
            banner = .done("已新建分类「\(created.name)」")
        } catch {
            banner = .error(error)
        }
    }

    private func renameCategory(_ category: LibraryCategory, to rawName: String) async {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != category.name else { return }
        do {
            try await api.renameCategory(category.id, to: name)
            await reload(force: true)
            banner = .done("已重命名为「\(name)」")
        } catch {
            banner = .error(error)
        }
    }

    private func deleteCategory(_ category: LibraryCategory) async {
        do {
            try await api.deleteCategory(category.id)
            if selectedCategoryID == category.id {
                selectedCategoryID = nil
            }
            await reload(force: true)
            banner = .done("已删除分类「\(category.name)」")
        } catch {
            banner = .error(error)
        }
    }

    @discardableResult
    private func updateItemName(_ item: LibraryItem, to rawName: String) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name else { return false }
        do {
            let updated = try await api.updateItem(item.id, name: name)
            let merged = mergeItemDetail(fresh: updated, existing: item)
            replaceItem(merged)
            banner = .done("已保存")
            return true
        } catch {
            banner = .error(error)
            return false
        }
    }

    @discardableResult
    private func updateItemTags(_ item: LibraryItem, to tags: [String]) async -> Bool {
        guard tags != (item.tags ?? []) else { return false }
        do {
            let updated = try await api.updateItem(item.id, tags: tags)
            var merged = mergeItemDetail(fresh: updated, existing: item)
            merged.tags = updated.tags ?? tags
            replaceItem(merged)
            banner = .done("已保存")
            return true
        } catch {
            banner = .error(error)
            return false
        }
    }

    private func moveItem(_ item: LibraryItem, to target: LibraryCategory) async {
        do {
            let updated = try await api.updateItem(item.id, category: target.id)
            var merged = mergeItemDetail(fresh: updated, existing: item)
            merged.categoryId = updated.categoryId ?? target.id

            if let activeCategoryID = selectedCategoryID, activeCategoryID != target.id {
                items.removeAll { $0.id == item.id }
                if selectedItem?.id == item.id {
                    selectedItem = nil
                }
                if viewingItem?.id == item.id {
                    viewingItem = merged
                }
            } else {
                replaceItem(merged)
            }

            banner = .done("已移到「\(target.name)」")
            await reloadCategories()
        } catch {
            banner = .error(error)
        }
    }

    private func deleteItem(_ item: LibraryItem) async {
        items.removeAll { $0.id == item.id }
        if selectedItem?.id == item.id {
            selectedItem = nil
        }
        if viewingItem?.id == item.id {
            viewingItem = nil
        }
        do {
            try await api.deleteItem(item.id)
            banner = .done("已删除「\(item.name)」")
            await reloadCategories()
        } catch {
            banner = .error(error)
            await reload(force: true, suppressErrorBanner: true)
        }
    }

    private func handleFileImport(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty, let target = uploadTargetCategory else { return }
            Task { await upload(urls: urls, to: target) }
        case .failure(let error):
            banner = .error(error)
        }
    }

    private func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let imageURLs = urls.filter(Self.isImageFileURL)
        guard !imageURLs.isEmpty, uploadProgress == nil else { return false }
        guard let target = currentCategory else {
            banner = Banner(text: "先在左边选一个分类，再把图片拖进来", isError: true)
            return false
        }
        Task { await upload(urls: imageURLs, to: target) }
        return true
    }

    private func upload(urls: [URL], to target: LibraryCategory) async {
        guard uploadProgress == nil, !urls.isEmpty else { return }
        let total = urls.count
        uploadProgress = UploadProgress(current: 1, completed: 0, total: total)
        var failures = 0
        var lastError: String?

        for (index, url) in urls.enumerated() {
            uploadProgress = UploadProgress(current: index + 1, completed: index, total: total)
            do {
                let payload = try await Task.detached(priority: .userInitiated) {
                    try Self.readImageFile(at: url)
                }.value
                try await api.upload(
                    image: payload.data,
                    filename: payload.filename,
                    mime: payload.mime,
                    category: target.id,
                    source: nil,
                    trim: true
                )
            } catch {
                failures += 1
                lastError = error.localizedDescription
            }
            uploadProgress = UploadProgress(current: min(index + 2, total), completed: index + 1, total: total)
        }

        uploadProgress = nil
        if failures == 0 {
            banner = .done("已上传 \(total) 张")
        } else {
            let detail = lastError ?? "未知错误"
            banner = Banner(text: "有 \(failures) 张没上传成功：\(detail)", isError: true)
        }
        await reload(force: true)
    }

    private func copyToPasteboard(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        banner = .done(message)
    }

    nonisolated private static func readImageFile(at url: URL) throws -> ImagePayload {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try Data(contentsOf: url)
        let filename = url.lastPathComponent.isEmpty ? "image.png" : url.lastPathComponent
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.preferredMIMEType
            ?? "image/png"
        return ImagePayload(data: data, filename: filename, mime: mime)
    }

    private static func isImageFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
            return true
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType {
            return type.conforms(to: .image)
        }
        return false
    }
}

// MARK: - Supporting Types

private struct QueryKey: Equatable {
    let categoryID: String?
    let query: String
}

private struct UploadProgress {
    let current: Int
    let completed: Int
    let total: Int
}

private struct ImagePayload: Sendable {
    let data: Data
    let filename: String
    let mime: String
}

private enum CategoryAlert {
    case create
    case rename(LibraryCategory)

    var title: String {
        switch self {
        case .create: "新建分类"
        case .rename: "重命名分类"
        }
    }

    var confirmLabel: String {
        switch self {
        case .create: "创建"
        case .rename: "好"
        }
    }
}

private enum DeleteConfirm {
    case category(LibraryCategory)
    case item(LibraryItem)

    var title: String {
        switch self {
        case .category(let category): "删除分类「\(category.name)」？"
        case .item(let item): "删除「\(item.name)」？"
        }
    }
}

// MARK: - Categories Column Controls

private struct CategoryRow: View {
    let title: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * scale) {
                Text(title)
                    .scaledFont(.body, weight: selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(verbatim: "\(count)")
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 30 * scale)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .fill(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(isHovered ? 0.06 : 0)))
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(title)，\(count) 个")
    }
}

private struct NewCategoryButton: View {
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6 * scale) {
                Image(systemName: "plus")
                    .scaledFont(.callout, weight: .medium)
                    .accessibilityHidden(true)
                Text("新建分类")
                    .scaledFont(.body)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 30 * scale)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.06 : 0))
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Library Grid Cell

private struct LibraryItemCell: View {
    let item: LibraryItem
    let thumbnailURL: URL
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var lastClickAt: Date = .distantPast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        Button {
            handleClick()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                CheckerboardBackground()
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: thumbnailURL, contentMode: .fit) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        }
                        .padding(10)
                    }
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            isSelected ? Color.accentColor : Color.separatorLine.opacity(isHovered ? 0.95 : 0.45),
                            lineWidth: isSelected ? 2 : 1
                        )
                    )
                    .shadow(
                        color: .black.opacity(isHovered || isSelected ? 0.1 : 0.03),
                        radius: isHovered || isSelected ? 8 : 2,
                        y: isHovered || isSelected ? 3 : 1
                    )
                    .offset(y: isHovered && !reduceMotion ? -2 : 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(verbatim: "\(item.width) × \(item.height)")
                        .scaledFont(.caption, monospacedDigits: true)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(item.name)，\(item.width) × \(item.height)")
        .accessibilityHint("点击查看详情，双击查看大图")
    }

    private func handleClick() {
        let event = NSApplication.shared.currentEvent
        let isDoubleClick: Bool
        if let event, event.type == .leftMouseUp {
            isDoubleClick = event.clickCount == 2
        } else {
            isDoubleClick = isSelected && Date().timeIntervalSince(lastClickAt) <= NSEvent.doubleClickInterval
        }
        onSelect()
        if isDoubleClick {
            lastClickAt = .distantPast
            onOpen()
        } else {
            lastClickAt = Date()
        }
    }
}

private struct CheckerboardBackground: View {
    var tileSize: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let cols = max(0, Int(ceil(size.width / tileSize)))
            let rows = max(0, Int(ceil(size.height / tileSize)))
            var path = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    path.addRect(CGRect(
                        x: CGFloat(col) * tileSize,
                        y: CGFloat(row) * tileSize,
                        width: tileSize,
                        height: tileSize
                    ))
                }
            }
            context.fill(path, with: .color(Color.primary.opacity(0.035)))
        }
        .background(Color(nsColor: .secondarySystemBackground))
    }
}

// MARK: - Inspector

private struct LibraryItemInspector: View {
    let api: API
    let item: LibraryItem
    let categories: [LibraryCategory]
    let resolvedCategoryID: String?
    let categoryName: String
    let onOpenLargeView: () -> Void
    let onUpdateName: (LibraryItem, String) async -> Bool
    let onChangeCategory: (LibraryItem, LibraryCategory) async -> Void
    let onUpdateTags: (LibraryItem, [String]) async -> Bool
    let onCopyCommand: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var nameText: String
    @State private var tagsText: String
    @State private var savingName: PendingEdit<String>?
    @State private var savingTags: PendingEdit<[String]>?
    @State private var isCloseHovered = false
    @State private var isExpandHovered = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case name
        case tags
    }

    private struct PendingEdit<Value: Equatable>: Equatable {
        let id: String
        let value: Value
    }

    private static let tagSeparators = CharacterSet(charactersIn: ",，、")

    init(
        api: API,
        item: LibraryItem,
        categories: [LibraryCategory],
        resolvedCategoryID: String?,
        categoryName: String,
        onOpenLargeView: @escaping () -> Void,
        onUpdateName: @escaping (LibraryItem, String) async -> Bool,
        onChangeCategory: @escaping (LibraryItem, LibraryCategory) async -> Void,
        onUpdateTags: @escaping (LibraryItem, [String]) async -> Bool,
        onCopyCommand: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.api = api
        self.item = item
        self.categories = categories
        self.resolvedCategoryID = resolvedCategoryID
        self.categoryName = categoryName
        self.onOpenLargeView = onOpenLargeView
        self.onUpdateName = onUpdateName
        self.onChangeCategory = onChangeCategory
        self.onUpdateTags = onUpdateTags
        self.onCopyCommand = onCopyCommand
        self.onDelete = onDelete
        self.onClose = onClose
        _nameText = State(initialValue: item.name)
        _tagsText = State(initialValue: Self.formatTags(item.tags))
    }

    private var categorySelection: Binding<String> {
        Binding(
            get: { resolvedCategoryID ?? "" },
            set: { newID in
                guard newID != resolvedCategoryID,
                      let target = categories.first(where: { $0.id == newID }) else {
                    return
                }
                let currentItem = item
                Task { await onChangeCategory(currentItem, target) }
            }
        )
    }

    var body: some View {
        let previewShape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text(verbatim: "\(categoryName) · \(item.width) × \(item.height)")
                        .scaledFont(.caption, monospacedDigits: true)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button {
                        commitName(for: item)
                        commitTags(for: item)
                        onClose()
                    } label: {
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
                    .help("关闭检查器")
                    .accessibilityLabel("关闭检查器")
                }

                ZStack(alignment: .topTrailing) {
                    CheckerboardBackground()
                        .overlay {
                            RemoteImage(url: api.itemImageURL(item), contentMode: .fit) {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            .padding(12)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 240 * scale)
                        .clipShape(previewShape)
                        .overlay(
                            previewShape.strokeBorder(Color.separatorLine.opacity(0.5), lineWidth: 1)
                        )

                    Button(action: onOpenLargeView) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .scaledFont(.caption, weight: .semibold)
                            .foregroundStyle(isExpandHovered ? .primary : .secondary)
                            .frame(width: 26 * scale, height: 26 * scale)
                            .background(
                                Circle()
                                    .fill(Color(nsColor: .systemBackground).opacity(isExpandHovered ? 0.92 : 0.75))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isExpandHovered = $0 }
                    .padding(8)
                    .help("查看大图")
                    .accessibilityLabel("查看大图")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("名称")
                        .scaledFont(.caption, weight: .medium)
                        .foregroundStyle(.secondary)

                    TextField("素材名称", text: $nameText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body)
                        .focused($focusedField, equals: .name)
                        .onSubmit {
                            commitName(for: item)
                        }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("分类")
                        .scaledFont(.caption, weight: .medium)
                        .foregroundStyle(.secondary)

                    if categories.isEmpty {
                        Text(categoryName)
                            .scaledFont(.body)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("分类", selection: categorySelection) {
                            if resolvedCategoryID == nil {
                                Text(categoryName).tag("")
                            }
                            ForEach(categories) { category in
                                Text(category.name).tag(category.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .scaledFont(.body)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("标签")
                        .scaledFont(.caption, weight: .medium)
                        .foregroundStyle(.secondary)

                    TextField("比如：指向，惊讶", text: $tagsText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body)
                        .focused($focusedField, equals: .tags)
                        .onSubmit {
                            commitTags(for: item)
                        }
                }

                if let description = item.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !description.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("说明")
                            .scaledFont(.caption, weight: .medium)
                            .foregroundStyle(.secondary)

                        Text(description)
                            .scaledFont(.callout)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(nsColor: .secondarySystemBackground))
                            )
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "ID \(item.id)")
                        .scaledFont(.caption, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Text(verbatim: "在 Claude Code 里插入：polyfork lib insert \(item.id)")
                        .scaledFont(.caption, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: onCopyCommand) {
                        Label {
                            Text("拷贝命令")
                                .scaledFont(.caption, weight: .medium)
                        } icon: {
                            Image(systemName: "doc.on.doc")
                                .scaledFont(.caption)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 2)
                }

                Divider()

                Button(role: .destructive, action: onDelete) {
                    Label {
                        Text("从素材库删除…")
                            .scaledFont(.subheadline, weight: .medium)
                    } icon: {
                        Image(systemName: "trash")
                            .scaledFont(.subheadline)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
        }
        .onChange(of: focusedField) { oldField, newField in
            if oldField == .name && newField != .name {
                commitName(for: item)
            } else if oldField == .tags && newField != .tags {
                commitTags(for: item)
            }
        }
        .onChange(of: item) { oldItem, newItem in
            if oldItem.id != newItem.id {
                commitName(for: oldItem)
                commitTags(for: oldItem)
                nameText = newItem.name
                tagsText = Self.formatTags(newItem.tags)
                focusedField = nil
            } else {
                if savingName?.id != newItem.id && (focusedField != .name || nameText == oldItem.name) {
                    nameText = newItem.name
                }
                if savingTags?.id != newItem.id && (focusedField != .tags || tagsText == Self.formatTags(oldItem.tags)) {
                    tagsText = Self.formatTags(newItem.tags)
                }
            }
        }
    }

    private func commitName(for targetItem: LibraryItem) {
        let trimmed = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if item.id == targetItem.id {
                nameText = targetItem.name
            }
            return
        }
        guard trimmed != targetItem.name else {
            if item.id == targetItem.id {
                nameText = targetItem.name
            }
            return
        }
        let edit = PendingEdit(id: targetItem.id, value: trimmed)
        guard savingName != edit else { return }
        savingName = edit
        Task {
            let ok = await onUpdateName(targetItem, trimmed)
            if savingName == edit {
                savingName = nil
            }
            if !ok && item.id == targetItem.id && focusedField != .name {
                nameText = item.name
            }
        }
    }

    private func commitTags(for targetItem: LibraryItem) {
        let parsed = Self.parseTags(tagsText)
        let current = targetItem.tags ?? []
        guard parsed != current else {
            if item.id == targetItem.id {
                tagsText = Self.formatTags(current)
            }
            return
        }
        let edit = PendingEdit(id: targetItem.id, value: parsed)
        guard savingTags != edit else { return }
        savingTags = edit
        Task {
            let ok = await onUpdateTags(targetItem, parsed)
            if savingTags == edit {
                savingTags = nil
            }
            if item.id == targetItem.id && focusedField != .tags {
                tagsText = ok ? Self.formatTags(parsed) : Self.formatTags(item.tags)
            }
        }
    }

    private static func parseTags(_ text: String) -> [String] {
        text.components(separatedBy: tagSeparators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func formatTags(_ tags: [String]?) -> String {
        (tags ?? []).joined(separator: "，")
    }
}

// MARK: - Large View Sheet

private struct LibraryItemPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: LibraryItem
    let categoryName: String
    let imageURL: URL

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(item.name)
                    .scaledFont(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            ZStack {
                Color(white: 0.12)
                RemoteImage(url: imageURL, contentMode: .fit) {
                    ProgressView()
                        .controlSize(.regular)
                }
                .padding(24)
            }
            .environment(\.colorScheme, .dark)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 12) {
                Text(verbatim: "\(categoryName) · \(item.width) × \(item.height)")
                    .scaledFont(.footnote, monospacedDigits: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .scaledFont(.body, weight: .medium)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(minWidth: 640, idealWidth: 780, minHeight: 480, idealHeight: 600)
        .navigationTitle(item.name)
        .onExitCommand { dismiss() }
    }
}

// MARK: - Placeholders & Empty States

private struct PlaceholderLibraryGrid: View {
    let columns: [GridItem]
    let count: Int

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .aspectRatio(1, contentMode: .fit)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 96 * scale, height: 11 * scale)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 58 * scale, height: 9 * scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取素材")
    }
}

private struct EmptyPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        content
            .scaledFont(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .background(shape.fill(Color(nsColor: .secondarySystemBackground).opacity(0.45)))
            .overlay(
                shape.strokeBorder(
                    Color.separatorLine.opacity(0.8),
                    style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                )
            )
    }
}
