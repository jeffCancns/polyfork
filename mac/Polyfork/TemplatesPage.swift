import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The native macOS template library: covers kept as references and works moved in.
struct TemplatesPage: View {
    let api: API
    var initialSelection: String? = nil

    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale

    @State private var templates: [Project] = []
    @State private var tags: [TagCount] = []
    @State private var query = ""
    @State private var selectedTag = ""
    @State private var selectedID: String?
    @State private var appliedInitialSelection = false

    @State private var hasLoaded = false
    @State private var isReloading = false
    @State private var lastReloadAt: Date?
    @State private var initialError: String?
    @State private var banner: Banner?

    @State private var loadSeq = 0
    @State private var lastFetchedQuery = ""

    @State private var savingRemaining = 0
    @State private var creatingID: String?
    @State private var isDropTargeted = false

    @State private var showingFileImporter = false
    @State private var showingLinkSheet = false
    @State private var deleteTarget: Project?

    @State private var windowRef = TemplateWindowRef()

    private var isSaving: Bool { savingRemaining > 0 }
    private var isCreating: Bool { creatingID != nil }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedTemplate: Project? {
        guard let selectedID else { return nil }
        return templates.first { $0.id == selectedID }
    }

    private var inspectorPresented: Binding<Bool> {
        Binding(
            get: { selectedTemplate != nil },
            set: { isPresented in
                if !isPresented {
                    selectedID = nil
                }
            }
        )
    }

    var body: some View {
        Group {
            if let initialError, !hasLoaded {
                ContentUnavailableView {
                    Label("无法加载模板", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(initialError)
                        .scaledFont(.body)
                } actions: {
                    Button {
                        self.initialError = nil
                        Task { await reload(force: true) }
                    } label: {
                        Text("重试")
                            .scaledFont(.body)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        headerRow

                        if !tags.isEmpty {
                            tagFilterRow
                        }

                        titleRow
                        contentSection
                    }
                    .frame(maxWidth: 1360, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 24)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .overlay {
            if isDropTargeted {
                dropOverlay
            }
        }
        .navigationTitle("模板")
        .searchable(text: $query, prompt: "搜名称、标签、备注")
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
        .banner($banner)
        .inspector(isPresented: inspectorPresented) {
            Group {
                if let template = selectedTemplate {
                    TemplateInspector(
                        template: template,
                        thumbnailURL: api.thumbnailURL(template),
                        allTags: tags,
                        isCreating: isCreating,
                        isCreatingThis: creatingID == template.id,
                        onClose: { selectedID = nil },
                        onOpenPreview: { router.open("/editor/\(template.id)") },
                        onUseTemplate: { Task { await useTemplate(template) } },
                        onEditTemplate: { router.open("/editor/\(template.id)?edit") },
                        onCommit: { id, patch in
                            await commitPatch(id: id, patch: patch)
                        },
                        onCopiedCommand: { banner = .done("已拷贝命令") },
                        onMoveToWorks: { Task { await moveToWorks(template) } },
                        onRequestDelete: { deleteTarget = template }
                    )
                }
            }
            .inspectorColumnWidth(min: 280, ideal: min(440, max(280, CGFloat(320 * scale))), max: 440)
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onPasteCommand(of: [.png, .tiff, .jpeg, .image, .url, .plainText]) { providers in
            Task { await handlePaste(providers) }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await saveURLs(urls, allowRemote: false) }
            case .failure(let error):
                banner = Banner(text: "收藏失败：\(error.localizedDescription)", isError: true)
            }
        }
        .sheet(isPresented: $showingLinkSheet) {
            AddTemplateFromLinkSheet { url, fields in
                Task { await saveLink(url: url, extraFields: fields) }
            }
        }
        .confirmationDialog(
            "删除「\(deleteTarget?.name ?? "")」？",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { target in
            Button("删除", role: .destructive) {
                Task { await deleteTemplate(target) }
            }
            Button("取消", role: .cancel) {
                deleteTarget = nil
            }
        } message: { _ in
            Text("模板和它的全部图层都会删除，不能撤销。照着它做的作品不受影响。")
        }
        .background(
            TemplateWindowFinder(windowRef: windowRef)
        )
        .task {
            await reload(force: true)
        }
        .task(id: FilterKey(query: trimmedQuery, tag: selectedTag)) {
            guard hasLoaded else { return }
            let q = trimmedQuery
            let t = selectedTag
            if q != lastFetchedQuery, !q.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            await fetchTemplates(query: q, tag: t)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            handleActivation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if let window = notification.object as? NSWindow,
               windowRef.number == nil || window.windowNumber == windowRef.number {
                handleActivation()
            }
        }
    }

    // MARK: - Sections

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("模板")
                .scaledFont(.largeTitle, weight: .bold)

            Spacer(minLength: 12)

            Button {
                showingLinkSheet = true
            } label: {
                Text("从链接添加…")
                    .scaledFont(.body)
            }
            .buttonStyle(.bordered)
            .disabled(isSaving)

            Button {
                showingFileImporter = true
            } label: {
                HStack(spacing: 6) {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(isSaving ? "收藏中… 还剩 \(savingRemaining)" : "收藏封面")
                        .scaledFont(.body, weight: .medium)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving)
            .help("也可以直接把图片拖进来，或者 ⌘V 粘贴")
        }
    }

    private var tagFilterRow: some View {
        TemplateFlowLayout(spacing: 8) {
            TemplateTagChip(
                label: "全部",
                count: nil,
                isSelected: selectedTag.isEmpty
            ) {
                selectedTag = ""
            }

            ForEach(tags, id: \.name) { item in
                TemplateTagChip(
                    label: item.name,
                    count: item.count,
                    isSelected: selectedTag == item.name
                ) {
                    selectedTag = (selectedTag == item.name) ? "" : item.name
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("按标签筛选")
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(selectedTag.isEmpty ? "全部模板" : "#\(selectedTag)")
                .scaledFont(.title2, weight: .semibold)

            if hasLoaded {
                let countText = trimmedQuery.isEmpty
                    ? "\(templates.count) 个"
                    : "\(templates.count) 个匹配「\(trimmedQuery)」"
                Text(countText)
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var contentSection: some View {
        if !hasLoaded {
            TemplatePlaceholderGrid(minColumnWidth: CGFloat(220 * scale))
        } else if templates.isEmpty {
            if !trimmedQuery.isEmpty || !selectedTag.isEmpty {
                TemplateEmptyPanel {
                    Text("没有匹配的模板。")
                }
            } else {
                TemplateEmptyPanel {
                    emptyLibraryText
                }
            }
        } else {
            TemplateMasonryLayout(minColumnWidth: CGFloat(220 * scale), spacing: 16) {
                ForEach(templates) { template in
                    TemplateTile(
                        template: template,
                        thumbnailURL: api.thumbnailURL(template),
                        isSelected: selectedID == template.id,
                        isBusy: creatingID == template.id,
                        onSelect: { selectedID = template.id },
                        onOpen: { router.open("/editor/\(template.id)") }
                    )
                    .contextMenu { templateContextMenu(for: template) }
                }
            }
        }
    }

    private var emptyLibraryText: Text {
        let command: Text = Text(verbatim: "polyfork tpl add")
            .font(.system(size: (12 * scale).rounded(), design: .monospaced))
            .foregroundStyle(Color.primary)
        return Text("模板库还是空的。看到喜欢的封面，存下来拖进这里，或者复制图片后按 ⌘V；自己的作品也可以在作品页移进来。也可以在 Claude Code 里用 \(command) 收藏。")
    }

    private var dropOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
            RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(0.65),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                )
            VStack(spacing: 8) {
                Image(systemName: "photo.badge.plus")
                    .scaledFont(.largeTitle)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(selectedTag.isEmpty ? "松开鼠标，收藏到模板库" : "松开鼠标，收藏到模板库（打上 #\(selectedTag)）")
                    .scaledFont(.title3, weight: .semibold)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(24)
        }
        .padding(16)
        .allowsHitTesting(false)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func templateContextMenu(for template: Project) -> some View {
        Button {
            Task { await useTemplate(template) }
        } label: {
            Label("用这个模板新建", systemImage: "plus.square.on.square")
        }
        .disabled(isCreating)

        Button {
            router.open("/editor/\(template.id)?edit")
        } label: {
            Label("编辑封面", systemImage: "pencil")
        }

        Divider()

        Button {
            Task { await moveToWorks(template) }
        } label: {
            Label("移回作品", systemImage: "arrow.uturn.backward")
        }

        Button(role: .destructive) {
            deleteTarget = template
        } label: {
            Label("删除…", systemImage: "trash")
        }
    }

    // MARK: - Data & Actions

    private func handleActivation() {
        guard hasLoaded,
              !showingFileImporter,
              !showingLinkSheet,
              deleteTarget == nil,
              !isSaving else {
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

        loadSeq += 1
        let mine = loadSeq
        let activeQuery = trimmedQuery
        let activeTag = selectedTag
        lastFetchedQuery = activeQuery

        do {
            async let fetchedTemplates = api.templates(query: activeQuery, tag: activeTag)
            async let fetchedTags = api.projectTags(kind: "template")

            let (list, tagList) = try await (fetchedTemplates, fetchedTags)
            applyTags(tagList)
            if mine == loadSeq {
                applyTemplates(list)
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

    private func fetchTemplates(query: String, tag: String) async {
        loadSeq += 1
        let mine = loadSeq
        lastFetchedQuery = query

        do {
            let list = try await api.templates(query: query, tag: tag)
            guard mine == loadSeq else { return }
            applyTemplates(list)
        } catch is CancellationError {
            return
        } catch {
            guard mine == loadSeq else { return }
            banner = .error(error)
        }
    }

    private func reloadTags() async {
        do {
            let tagList = try await api.projectTags(kind: "template")
            applyTags(tagList)
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func applyTags(_ fetched: [TagCount]) {
        tags = fetched
        if !selectedTag.isEmpty && !fetched.contains(where: { $0.name == selectedTag }) {
            selectedTag = ""
        }
    }

    private func applyTemplates(_ fetched: [Project]) {
        templates = fetched
        if !appliedInitialSelection, selectedID == nil, let initial = initialSelection, !initial.isEmpty {
            if fetched.contains(where: { $0.id == initial }) {
                selectedID = initial
                appliedInitialSelection = true
            }
        } else if let current = selectedID, !fetched.contains(where: { $0.id == current }) {
            selectedID = nil
        }
    }

    private func useTemplate(_ template: Project) async {
        guard !isCreating else { return }
        creatingID = template.id
        defer { creatingID = nil }
        do {
            let created = try await api.useTemplate(template)
            router.open("/editor/\(created.id)")
        } catch {
            banner = .error(error)
        }
    }

    private func commitPatch(id: String, patch: TemplatePatch) async -> Bool {
        guard !patch.isEmpty else { return true }
        do {
            try await api.updateProject(id, patch.payload)
            if let index = templates.firstIndex(where: { $0.id == id }) {
                templates[index] = applying(patch, to: templates[index])
            }
            await reloadTags()
            return true
        } catch {
            banner = .error(error)
            return false
        }
    }

    private func applying(_ patch: TemplatePatch, to project: Project) -> Project {
        Project(
            id: project.id,
            name: patch.name ?? project.name,
            width: project.width,
            height: project.height,
            revision: project.revision,
            updatedAt: project.updatedAt,
            kind: project.kind,
            tags: patch.tags ?? project.tags,
            note: patch.note ?? project.note,
            link: patch.link ?? project.link,
            source: patch.source ?? project.source,
            author: patch.author ?? project.author,
            likes: patch.likes ?? project.likes
        )
    }

    private func moveToWorks(_ template: Project) async {
        do {
            try await api.updateProject(template.id, ["kind": "design"])
            templates.removeAll { $0.id == template.id }
            if selectedID == template.id {
                selectedID = nil
            }
            banner = .done("已移回作品")
            await reload(force: true, suppressErrorBanner: true)
        } catch {
            banner = .error(error)
        }
    }

    private func deleteTemplate(_ template: Project) async {
        do {
            try await api.deleteProject(template.id)
            templates.removeAll { $0.id == template.id }
            if selectedID == template.id {
                selectedID = nil
            }
            banner = .done("已删除「\(template.name)」")
            await reload(force: true, suppressErrorBanner: true)
        } catch {
            banner = .error(error)
        }
    }

    // MARK: - Saving Covers

    private func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let valid = urls.filter { url in
            if url.isFileURL {
                return Self.isImageFileURL(url)
            }
            return Self.validatedHTTPURL(url.absoluteString) != nil
        }
        guard !valid.isEmpty else { return false }
        Task { await saveURLs(valid, allowRemote: true) }
        return true
    }

    private func saveURLs(_ urls: [URL], allowRemote: Bool) async {
        var sources: [SaveSource] = []
        var readFailure: Error?
        for url in urls {
            if url.isFileURL {
                do {
                    if let payload = try await Self.readImageFile(url) {
                        sources.append(.image(payload))
                    }
                } catch {
                    if readFailure == nil { readFailure = error }
                }
            } else if allowRemote, let ref = Self.validatedHTTPURL(url.absoluteString) {
                sources.append(.ref(ref))
            }
        }
        if sources.isEmpty {
            if let readFailure {
                banner = Banner(text: "收藏失败：\(readFailure.localizedDescription)", isError: true)
            }
            return
        }
        await saveSources(sources, extraFields: [:])
    }

    private func saveLink(url: String, extraFields: [String: String]) async {
        guard let validURL = Self.validatedHTTPURL(url) else { return }
        await saveSources([.ref(validURL)], extraFields: extraFields)
    }

    private func handlePaste(_ providers: [NSItemProvider]) async {
        var sources: [SaveSource] = []
        for provider in providers {
            if let source = await extractPasteSource(from: provider) {
                sources.append(source)
            }
        }
        guard !sources.isEmpty else { return }
        await saveSources(sources, extraFields: [:])
    }

    private func extractPasteSource(from provider: NSItemProvider) async -> SaveSource? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let data = await Self.loadData(from: provider, typeIdentifier: UTType.fileURL.identifier),
               let url = Self.urlFromData(data),
               url.isFileURL {
                if let payload = try? await Self.readImageFile(url) {
                    return .image(payload)
                }
                return nil
            }
        }

        let directImageTypes: [(UTType, String, String)] = [
            (.png, "cover.png", "image/png"),
            (.jpeg, "cover.jpg", "image/jpeg"),
            (.webP, "cover.webp", "image/webp"),
            (.gif, "cover.gif", "image/gif")
        ]
        for (type, filename, mime) in directImageTypes {
            if provider.hasItemConformingToTypeIdentifier(type.identifier),
               let data = await Self.loadData(from: provider, typeIdentifier: type.identifier),
               !data.isEmpty {
                return .image(LocalImagePayload(data: data, filename: filename, mime: mime))
            }
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier),
           let data = await Self.loadData(from: provider, typeIdentifier: UTType.tiff.identifier),
           !data.isEmpty {
            if let png = await Self.convertToPNG(data) {
                return .image(LocalImagePayload(data: png, filename: "cover.png", mime: "image/png"))
            }
            return .image(LocalImagePayload(data: data, filename: "cover.tiff", mime: "image/tiff"))
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let data = await Self.loadData(from: provider, typeIdentifier: UTType.image.identifier),
           !data.isEmpty {
            if let png = await Self.convertToPNG(data) {
                return .image(LocalImagePayload(data: png, filename: "cover.png", mime: "image/png"))
            }
            return .image(LocalImagePayload(data: data, filename: "cover.png", mime: "image/png"))
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let data = await Self.loadData(from: provider, typeIdentifier: UTType.url.identifier),
           let url = Self.urlFromData(data),
           let ref = Self.validatedHTTPURL(url.absoluteString) {
            return .ref(ref)
        }

        for textType in [UTType.utf8PlainText, UTType.plainText] {
            if provider.hasItemConformingToTypeIdentifier(textType.identifier),
               let data = await Self.loadData(from: provider, typeIdentifier: textType.identifier),
               let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
               let ref = Self.validatedHTTPURL(text) {
                return .ref(ref)
            }
        }

        return nil
    }

    private func saveSources(_ sources: [SaveSource], extraFields: [String: String]) async {
        guard !sources.isEmpty else { return }

        var fields = extraFields
        if !selectedTag.isEmpty, (fields["tags"] ?? "").isEmpty {
            fields["tags"] = selectedTag
        }

        var leftInBatch = sources.count
        savingRemaining += leftInBatch
        defer {
            if leftInBatch > 0 {
                savingRemaining = max(0, savingRemaining - leftInBatch)
            }
        }

        var savedCount = 0
        var lastSaved: Project?
        var failure: Error?

        for source in sources {
            do {
                let created: Project
                switch source {
                case .image(let payload):
                    created = try await api.templateFromImage(
                        data: payload.data,
                        filename: payload.filename,
                        mime: payload.mime,
                        fields: fields
                    )
                case .ref(let ref):
                    created = try await api.templateFromImage(ref: ref, fields: fields)
                }
                lastSaved = created
                savedCount += 1
                leftInBatch -= 1
                savingRemaining = max(0, savingRemaining - 1)
            } catch {
                failure = error
                break
            }
        }

        if leftInBatch > 0 {
            savingRemaining = max(0, savingRemaining - leftInBatch)
            leftInBatch = 0
        }

        await reload(force: true, suppressErrorBanner: failure != nil)

        if let lastSaved, templates.contains(where: { $0.id == lastSaved.id }) {
            selectedID = lastSaved.id
        }

        if let failure {
            if savedCount > 0 {
                banner = Banner(
                    text: "已收藏 \(savedCount) 个，其余收藏失败：\(failure.localizedDescription)",
                    isError: true
                )
            } else {
                banner = Banner(text: "收藏失败：\(failure.localizedDescription)", isError: true)
            }
        } else if savedCount > 0 {
            banner = .done("已收藏 \(savedCount) 个")
        }
    }

    // MARK: - Static Utilities

    private static func isImageFileURL(_ url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .image) ?? false
    }

    private static func readImageFile(_ url: URL) async throws -> LocalImagePayload? {
        try await Task.detached(priority: .userInitiated) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            let values = try? url.resourceValues(forKeys: [.contentTypeKey, .nameKey])
            let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
            guard let type, type.conforms(to: .image) else { return nil }

            let data = try Data(contentsOf: url)
            let mime = type.preferredMIMEType ?? "image/png"
            let resolvedName = values?.name ?? url.lastPathComponent
            let filename = resolvedName.isEmpty ? "cover.png" : resolvedName
            return LocalImagePayload(data: data, filename: filename, mime: mime)
        }.value
    }

    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func convertToPNG(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            if let rep = NSBitmapImageRep(data: data),
               let png = rep.representation(using: .png, properties: [:]) {
                return png
            }
            if let image = NSImage(data: data),
               let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff) {
                return rep.representation(using: .png, properties: [:])
            }
            return nil
        }.value
    }

    private static func urlFromData(_ data: Data) -> URL? {
        if let url = URL(dataRepresentation: data, relativeTo: nil) {
            return url
        }
        if let string = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            return URL(string: string)
        }
        return nil
    }

    fileprivate static func validatedHTTPURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Supporting Types

private struct FilterKey: Equatable {
    let query: String
    let tag: String
}

private struct TemplatePatch: Sendable {
    var name: String?
    var tags: [String]?
    var source: String?
    var author: String?
    var likes: Int?
    var link: String?
    var note: String?

    var payload: [String: Any] {
        var dict: [String: Any] = [:]
        if let name { dict["name"] = name }
        if let tags { dict["tags"] = tags }
        if let source { dict["source"] = source }
        if let author { dict["author"] = author }
        if let likes { dict["likes"] = likes }
        if let link { dict["link"] = link }
        if let note { dict["note"] = note }
        return dict
    }

    var isEmpty: Bool { payload.isEmpty }
}

private struct LocalImagePayload: Sendable {
    let data: Data
    let filename: String
    let mime: String
}

private enum SaveSource: Sendable {
    case image(LocalImagePayload)
    case ref(String)
}

// MARK: - Tag Chips

private struct TemplateTagChip: View {
    let label: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(label)
                    .scaledFont(.callout, weight: isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                if let count {
                    Text("\(count)")
                        .scaledFont(.caption, monospacedDigits: true)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12 * scale)
            .padding(.vertical, 5 * scale)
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
    }
}

// MARK: - Masonry Tile

private struct TemplateTile: View {
    let template: Project
    let thumbnailURL: URL
    let isSelected: Bool
    let isBusy: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var lastClickAt: Date?

    private var aspectRatio: CGFloat {
        if template.width > 0 && template.height > 0 {
            return CGFloat(template.width) / CGFloat(template.height)
        }
        return 3.0 / 4.0
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        let templateTags = template.tags ?? []
        let author = (template.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let likes = template.likes ?? 0

        Button {
            let now = Date()
            if let last = lastClickAt, now.timeIntervalSince(last) <= NSEvent.doubleClickInterval {
                lastClickAt = nil
                onSelect()
                onOpen()
            } else {
                lastClickAt = now
                onSelect()
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                shape
                    .fill(Color(nsColor: .secondarySystemBackground))
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay {
                        RemoteImage(
                            url: thumbnailURL,
                            contentMode: .fill,
                            failure: AnyView(TemplateBlankBoard(width: template.width, height: template.height))
                        ) {
                            Color.clear
                        }
                    }
                    .overlay {
                        if isBusy {
                            ZStack {
                                shape
                                    .fill(.regularMaterial)
                                    .opacity(0.65)
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            Color.separatorLine.opacity(isHovered ? 0.9 : 0.45),
                            lineWidth: isSelected ? 0 : 1
                        )
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: Radius.thumb + 2, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: 2)
                                .padding(-2)
                        }
                    }
                    .shadow(
                        color: .black.opacity(isHovered ? 0.14 : 0.03),
                        radius: isHovered ? 10 : 2,
                        y: isHovered ? 4 : 1
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(template.name)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !templateTags.isEmpty {
                        Text(templateTags.map { "#\($0)" }.joined(separator: " "))
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if !author.isEmpty || likes > 0 {
                        HStack(spacing: 6) {
                            if !author.isEmpty {
                                Text(author)
                                    .scaledFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if likes > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "heart")
                                        .scaledFont(.caption2)
                                        .accessibilityHidden(true)
                                    Text(likes, format: .number)
                                        .scaledFont(.caption, monospacedDigits: true)
                                }
                                .foregroundStyle(.secondary)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("点赞数 \(likes)")
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                lastClickAt = nil
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("点按查看详情，双击打开编辑")
        .accessibilityAction(named: "打开编辑", onOpen)
    }
}

// MARK: - Inspector

private struct TemplateInspector: View {
    private enum Field: Hashable {
        case name
        case tags
        case source
        case author
        case likes
        case link
        case note
    }

    private struct Baseline: Equatable {
        var id: String
        var name: String
        var tags: [String]
        var source: String
        var author: String
        var likes: Int
        var link: String
        var note: String

        init(template: Project) {
            id = template.id
            name = template.name
            tags = template.tags ?? []
            source = template.source ?? ""
            author = template.author ?? ""
            likes = template.likes ?? 0
            link = template.link ?? ""
            note = template.note ?? ""
        }
    }

    let template: Project
    let thumbnailURL: URL
    let allTags: [TagCount]
    let isCreating: Bool
    let isCreatingThis: Bool
    let onClose: () -> Void
    let onOpenPreview: () -> Void
    let onUseTemplate: () -> Void
    let onEditTemplate: () -> Void
    let onCommit: @MainActor (String, TemplatePatch) async -> Bool
    let onCopiedCommand: () -> Void
    let onMoveToWorks: () -> Void
    let onRequestDelete: () -> Void

    @Environment(\.interfaceScale) private var scale

    @State private var baseline: Baseline
    @State private var nameText: String
    @State private var tagsText: String
    @State private var sourceText: String
    @State private var authorText: String
    @State private var likesText: String
    @State private var linkText: String
    @State private var noteText: String

    @State private var inFlightCount: [Field: Int] = [:]
    @State private var isPreviewHovered = false
    @State private var isCloseHovered = false
    @State private var isNameHovered = false
    @FocusState private var focusedField: Field?

    init(
        template: Project,
        thumbnailURL: URL,
        allTags: [TagCount],
        isCreating: Bool,
        isCreatingThis: Bool,
        onClose: @escaping () -> Void,
        onOpenPreview: @escaping () -> Void,
        onUseTemplate: @escaping () -> Void,
        onEditTemplate: @escaping () -> Void,
        onCommit: @escaping @MainActor (String, TemplatePatch) async -> Bool,
        onCopiedCommand: @escaping () -> Void,
        onMoveToWorks: @escaping () -> Void,
        onRequestDelete: @escaping () -> Void
    ) {
        self.template = template
        self.thumbnailURL = thumbnailURL
        self.allTags = allTags
        self.isCreating = isCreating
        self.isCreatingThis = isCreatingThis
        self.onClose = onClose
        self.onOpenPreview = onOpenPreview
        self.onUseTemplate = onUseTemplate
        self.onEditTemplate = onEditTemplate
        self.onCommit = onCommit
        self.onCopiedCommand = onCopiedCommand
        self.onMoveToWorks = onMoveToWorks
        self.onRequestDelete = onRequestDelete

        let initial = Baseline(template: template)
        _baseline = State(initialValue: initial)
        _nameText = State(initialValue: initial.name)
        _tagsText = State(initialValue: initial.tags.joined(separator: "，"))
        _sourceText = State(initialValue: initial.source)
        _authorText = State(initialValue: initial.author)
        _likesText = State(initialValue: initial.likes > 0 ? String(initial.likes) : "")
        _linkText = State(initialValue: initial.link)
        _noteText = State(initialValue: initial.note)
    }

    private var currentParsedTags: [String] {
        Self.parseTags(tagsText)
    }

    private var tagSuggestions: [TagCount] {
        let existing = Set(currentParsedTags)
        return Array(allTags.filter { !existing.contains($0.name) }.prefix(12))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text(verbatim: "\(template.width) × \(template.height)")
                        .scaledFont(.caption, monospacedDigits: true)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .scaledFont(.caption, weight: .semibold)
                            .foregroundStyle(isCloseHovered ? .primary : .secondary)
                            .frame(width: 24 * scale, height: 24 * scale)
                            .background(
                                Circle().fill(Color.primary.opacity(isCloseHovered ? 0.08 : 0))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isCloseHovered = $0 }
                    .help("关闭")
                    .accessibilityLabel("关闭详情")
                }

                previewButton
                nameField
                actionButtons
                tagsSection
                metadataSection
                commandSection
                Divider()
                bottomActions
            }
            .padding(16)
            .padding(.bottom, 20)
        }
        .onChange(of: focusedField) { oldField, _ in
            if let oldField {
                commitField(oldField, targetID: template.id)
            }
        }
        .onChange(of: template) { oldTemplate, newTemplate in
            if oldTemplate.id != newTemplate.id {
                if let activeField = focusedField {
                    commitField(activeField, targetID: oldTemplate.id)
                }
                focusedField = nil
                loadAll(from: newTemplate)
            } else {
                syncUnfocusedFields(from: newTemplate)
            }
        }
        .onDisappear {
            if let activeField = focusedField {
                commitField(activeField, targetID: template.id)
            }
        }
    }

    private var previewButton: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        return Button(action: onOpenPreview) {
            ZStack {
                shape
                    .fill(Color(nsColor: .secondarySystemBackground))
                RemoteImage(
                    url: thumbnailURL,
                    contentMode: .fit,
                    failure: AnyView(TemplateBlankBoard(width: template.width, height: template.height))
                ) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                .padding(12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 200 * scale)
            .overlay(
                shape.strokeBorder(Color.separatorLine.opacity(isPreviewHovered ? 0.9 : 0.45), lineWidth: 1)
            )
            .contentShape(shape)
        }
        .buttonStyle(Pressable())
        .onHover { isPreviewHovered = $0 }
        .help("打开编辑")
        .accessibilityLabel("打开编辑 \(template.name)")
    }

    private var nameField: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return TextField("模板名称", text: $nameText)
            .textFieldStyle(.plain)
            .scaledFont(.title3, weight: .semibold)
            .focused($focusedField, equals: .name)
            .onSubmit {
                commitField(.name, targetID: template.id)
                focusedField = nil
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                shape.fill(
                    focusedField == .name
                        ? Color(nsColor: .textBackgroundColor)
                        : (isNameHovered ? Color(nsColor: .secondarySystemBackground) : Color.clear)
                )
            )
            .overlay(
                shape.strokeBorder(
                    focusedField == .name
                        ? Color.accentColor
                        : (isNameHovered ? Color.separatorLine.opacity(0.7) : Color.clear),
                    lineWidth: focusedField == .name ? 1.5 : 1
                )
            )
            .onHover { isNameHovered = $0 }
            .accessibilityLabel("模板名称")
    }

    private var actionButtons: some View {
        VStack(spacing: 8) {
            Button(action: onUseTemplate) {
                HStack(spacing: 6) {
                    if isCreatingThis {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(isCreatingThis ? "新建中…" : "用这个模板新建")
                        .scaledFont(.body, weight: .medium)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isCreating)
            .help("把这个模板整份复制成一个新作品，在副本上改")

            Button(action: onEditTemplate) {
                Text("编辑封面")
                    .scaledFont(.body)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .help("直接编辑模板本身")
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标签")
                .scaledFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)

            TextField("逗号分隔，如 科技，封面", text: $tagsText)
                .textFieldStyle(.roundedBorder)
                .scaledFont(.body)
                .focused($focusedField, equals: .tags)
                .onSubmit {
                    commitField(.tags, targetID: template.id)
                    focusedField = nil
                }

            if !tagSuggestions.isEmpty {
                TemplateFlowLayout(spacing: 6) {
                    ForEach(tagSuggestions, id: \.name) { suggestion in
                        SuggestionTagChip(name: suggestion.name) {
                            addSuggestionTag(suggestion.name)
                        }
                    }
                }
            }
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                labeledField("来源", placeholder: "如 小红书", text: $sourceText, field: .source)
                labeledField("作者", placeholder: "", text: $authorText, field: .author)
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("点赞")
                        .scaledFont(.caption, weight: .medium)
                        .foregroundStyle(.secondary)

                    TextField("0", text: $likesText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body, monospacedDigits: true)
                        .focused($focusedField, equals: .likes)
                        .onChange(of: likesText) { _, newValue in
                            let filtered = newValue.filter(\.isNumber)
                            if filtered != newValue {
                                likesText = filtered
                            }
                        }
                        .onSubmit {
                            commitField(.likes, targetID: template.id)
                            focusedField = nil
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text("链接")
                            .scaledFont(.caption, weight: .medium)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if let validLink = TemplatesPage.validatedHTTPURL(linkText),
                           let url = URL(string: validLink) {
                            Button {
                                _ = NSWorkspace.shared.open(url)
                            } label: {
                                Text("↗")
                                    .scaledFont(.caption, weight: .semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .help("打开链接")
                            .accessibilityLabel("打开链接")
                        }
                    }

                    TextField("https://…", text: $linkText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body)
                        .focused($focusedField, equals: .link)
                        .onSubmit {
                            commitField(.link, targetID: template.id)
                            focusedField = nil
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("备注")
                    .scaledFont(.caption, weight: .medium)
                    .foregroundStyle(.secondary)

                TextField("记下配色、排版亮点…", text: $noteText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .scaledFont(.body)
                    .lineLimit(3...6)
                    .focused($focusedField, equals: .note)
                    .onSubmit {
                        commitField(.note, targetID: template.id)
                        focusedField = nil
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func labeledField(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        field: Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .scaledFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)

            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .scaledFont(.body)
                .focused($focusedField, equals: field)
                .onSubmit {
                    commitField(field, targetID: template.id)
                    focusedField = nil
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var commandSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "ID \(template.id)")
                .scaledFont(.caption, design: .monospaced)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Text(verbatim: "在 Claude Code 里照着做：polyfork tpl use \(template.id)")
                .scaledFont(.caption, design: .monospaced)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                let command = "polyfork tpl use \(template.id)"
                _ = NSPasteboard.general.clearContents()
                _ = NSPasteboard.general.setString(command, forType: .string)
                onCopiedCommand()
            } label: {
                Label("拷贝命令", systemImage: "doc.on.doc")
                    .scaledFont(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var bottomActions: some View {
        HStack(spacing: 8) {
            Button(action: onMoveToWorks) {
                Text("移回作品")
                    .scaledFont(.body)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button(role: .destructive, action: onRequestDelete) {
                Text("删除模板…")
                    .scaledFont(.body)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Field Sync & Commit

    private func loadAll(from project: Project) {
        let next = Baseline(template: project)
        inFlightCount = [:]
        baseline = next
        nameText = next.name
        tagsText = next.tags.joined(separator: "，")
        sourceText = next.source
        authorText = next.author
        likesText = next.likes > 0 ? String(next.likes) : ""
        linkText = next.link
        noteText = next.note
    }

    private func canSync(_ field: Field) -> Bool {
        focusedField != field && (inFlightCount[field] ?? 0) == 0
    }

    private func syncUnfocusedFields(from project: Project) {
        let next = Baseline(template: project)
        if canSync(.name) {
            baseline.name = next.name
            nameText = next.name
        }
        if canSync(.tags) {
            baseline.tags = next.tags
            tagsText = next.tags.joined(separator: "，")
        }
        if canSync(.source) {
            baseline.source = next.source
            sourceText = next.source
        }
        if canSync(.author) {
            baseline.author = next.author
            authorText = next.author
        }
        if canSync(.likes) {
            baseline.likes = next.likes
            likesText = next.likes > 0 ? String(next.likes) : ""
        }
        if canSync(.link) {
            baseline.link = next.link
            linkText = next.link
        }
        if canSync(.note) {
            baseline.note = next.note
            noteText = next.note
        }
    }

    private func runCommit(
        field: Field,
        targetID: String,
        patch: TemplatePatch,
        revert: @escaping @MainActor () -> Void
    ) {
        inFlightCount[field, default: 0] += 1
        Task {
            let ok = await onCommit(targetID, patch)
            if baseline.id == targetID {
                let remaining = max(0, (inFlightCount[field] ?? 1) - 1)
                if remaining == 0 {
                    inFlightCount.removeValue(forKey: field)
                } else {
                    inFlightCount[field] = remaining
                }
                if !ok {
                    revert()
                }
            }
        }
    }

    private func addSuggestionTag(_ tagName: String) {
        var next = currentParsedTags
        guard !next.contains(tagName) else { return }
        next.append(tagName)
        let previous = baseline.tags
        baseline.tags = next
        tagsText = next.joined(separator: "，")
        runCommit(field: .tags, targetID: template.id, patch: TemplatePatch(tags: next)) {
            baseline.tags = previous
            tagsText = previous.joined(separator: "，")
        }
    }

    private func commitField(_ field: Field, targetID: String) {
        switch field {
        case .name:
            let trimmed = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                nameText = baseline.name
                return
            }
            guard trimmed != baseline.name else {
                if nameText != trimmed { nameText = trimmed }
                return
            }
            let previous = baseline.name
            baseline.name = trimmed
            nameText = trimmed
            runCommit(field: .name, targetID: targetID, patch: TemplatePatch(name: trimmed)) {
                baseline.name = previous
                nameText = previous
            }

        case .tags:
            let parsed = Self.parseTags(tagsText)
            guard parsed != baseline.tags else { return }
            let previous = baseline.tags
            baseline.tags = parsed
            tagsText = parsed.joined(separator: "，")
            runCommit(field: .tags, targetID: targetID, patch: TemplatePatch(tags: parsed)) {
                baseline.tags = previous
                tagsText = previous.joined(separator: "，")
            }

        case .source:
            let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != baseline.source else { return }
            let previous = baseline.source
            baseline.source = trimmed
            sourceText = trimmed
            runCommit(field: .source, targetID: targetID, patch: TemplatePatch(source: trimmed)) {
                baseline.source = previous
                sourceText = previous
            }

        case .author:
            let trimmed = authorText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != baseline.author else { return }
            let previous = baseline.author
            baseline.author = trimmed
            authorText = trimmed
            runCommit(field: .author, targetID: targetID, patch: TemplatePatch(author: trimmed)) {
                baseline.author = previous
                authorText = previous
            }

        case .likes:
            let trimmed = likesText.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed: Int
            if trimmed.isEmpty {
                parsed = 0
            } else if let n = Int(trimmed), n >= 0 {
                parsed = n
            } else {
                likesText = baseline.likes > 0 ? String(baseline.likes) : ""
                return
            }
            guard parsed != baseline.likes else { return }
            let previous = baseline.likes
            baseline.likes = parsed
            likesText = parsed > 0 ? String(parsed) : ""
            runCommit(field: .likes, targetID: targetID, patch: TemplatePatch(likes: parsed)) {
                baseline.likes = previous
                likesText = previous > 0 ? String(previous) : ""
            }

        case .link:
            let trimmed = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != baseline.link else { return }
            let previous = baseline.link
            baseline.link = trimmed
            linkText = trimmed
            runCommit(field: .link, targetID: targetID, patch: TemplatePatch(link: trimmed)) {
                baseline.link = previous
                linkText = previous
            }

        case .note:
            let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != baseline.note else { return }
            let previous = baseline.note
            baseline.note = trimmed
            noteText = trimmed
            runCommit(field: .note, targetID: targetID, patch: TemplatePatch(note: trimmed)) {
                baseline.note = previous
                noteText = previous
            }
        }
    }

    private static func parseTags(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，、")
        var seen = Set<String>()
        var result: [String] = []
        for part in raw.components(separatedBy: separators) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

private struct SuggestionTagChip: View {
    let name: String
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("+ \(name)")
                .scaledFont(.caption)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .lineLimit(1)
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 3 * scale)
                .background(
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .overlay(Capsule().fill(Color.primary.opacity(isHovered ? 0.06 : 0)))
                        .overlay(Capsule().strokeBorder(Color.separatorLine.opacity(isHovered ? 0.85 : 0.45), lineWidth: 1))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(Pressable())
        .onHover { isHovered = $0 }
    }
}

// MARK: - Add From Link Sheet

private struct AddTemplateFromLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.interfaceScale) private var scale

    let onAdd: (String, [String: String]) -> Void

    @State private var urlText = ""
    @State private var sourceText = ""
    @State private var authorText = ""
    @State private var likesText = ""
    @State private var noteText = ""
    @State private var submitted = false
    @FocusState private var focusedField: SheetField?

    private enum SheetField {
        case url
        case source
        case author
        case likes
        case note
    }

    private var validURL: String? {
        TemplatesPage.validatedHTTPURL(urlText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("从链接添加")
                .scaledFont(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("图片地址")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("https://…", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .scaledFont(.body)
                    .focused($focusedField, equals: .url)
                    .onSubmit { submit() }
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("来源")
                        .scaledFont(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("选填，如 小红书", text: $sourceText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body)
                        .focused($focusedField, equals: .source)
                        .onSubmit { submit() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text("作者")
                        .scaledFont(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("选填", text: $authorText)
                        .textFieldStyle(.roundedBorder)
                        .scaledFont(.body)
                        .focused($focusedField, equals: .author)
                        .onSubmit { submit() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("点赞")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("选填", text: $likesText)
                    .textFieldStyle(.roundedBorder)
                    .scaledFont(.body, monospacedDigits: true)
                    .focused($focusedField, equals: .likes)
                    .onChange(of: likesText) { _, newValue in
                        let filtered = newValue.filter(\.isNumber)
                        if filtered != newValue {
                            likesText = filtered
                        }
                    }
                    .onSubmit { submit() }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("备注")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("选填", text: $noteText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .scaledFont(.body)
                    .lineLimit(2...4)
                    .focused($focusedField, equals: .note)
            }

            HStack(spacing: 8) {
                Spacer()
                Button(role: .cancel) {
                    dismiss()
                } label: {
                    Text("取消")
                        .scaledFont(.body)
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    submit()
                } label: {
                    Text("添加")
                        .scaledFont(.body, weight: .medium)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(validURL == nil)
            }
        }
        .padding(20)
        .frame(width: 420 * scale)
        .onAppear {
            focusedField = .url
        }
    }

    private func submit() {
        guard !submitted, let url = validURL else { return }
        submitted = true

        var fields: [String: String] = [:]
        let source = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty { fields["source"] = source }
        let author = authorText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty { fields["author"] = author }
        let likes = likesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(likes), n > 0 { fields["likes"] = String(n) }
        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { fields["note"] = note }

        dismiss()
        onAdd(url, fields)
    }
}

// MARK: - Placeholders & Empty States

private struct TemplateBlankBoard: View {
    let width: Int
    let height: Int

    var body: some View {
        GeometryReader { geo in
            let w = CGFloat(width > 0 ? width : 3)
            let h = CGFloat(height > 0 ? height : 4)
            let k = min(geo.size.width / w, geo.size.height / h)
            let label = width > 0 && height > 0 ? "\(width)×\(height)" : "空白模板"
            Text(verbatim: label)
                .scaledFont(.caption, monospacedDigits: true)
                .foregroundStyle(Color.black.opacity(0.45))
                .frame(width: w * k, height: h * k)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("空白模板，\(width) × \(height)")
    }
}

private struct TemplatePlaceholderGrid: View {
    let minColumnWidth: CGFloat

    @Environment(\.interfaceScale) private var scale
    private let ratios: [CGFloat] = [0.75, 1.0, 0.68, 1.33, 0.8, 0.65, 1.0, 0.75]

    var body: some View {
        TemplateMasonryLayout(minColumnWidth: minColumnWidth, spacing: 16) {
            ForEach(Array(ratios.enumerated()), id: \.offset) { _, ratio in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .aspectRatio(ratio, contentMode: .fit)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 110 * scale, height: 12 * scale)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 68 * scale, height: 9 * scale)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取模板")
    }
}

private struct TemplateEmptyPanel<Content: View>: View {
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
            .padding(.vertical, 36)
            .background(shape.fill(Color(nsColor: .secondarySystemBackground).opacity(0.45)))
            .overlay(
                shape.strokeBorder(
                    Color.separatorLine.opacity(0.8),
                    style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                )
            )
    }
}

// MARK: - Layouts & Window Helpers

private struct TemplateFlowLayout: Layout {
    var spacing: CGFloat = 8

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

private struct TemplateMasonryLayout: Layout {
    var minColumnWidth: CGFloat
    var spacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let availableWidth = resolvedWidth(from: proposal)
        guard !subviews.isEmpty else {
            return CGSize(width: availableWidth, height: 0)
        }

        let columns = columnCount(for: availableWidth)
        let colWidth = columnWidth(for: availableWidth, columns: columns)
        var columnHeights = Array(repeating: CGFloat(0), count: columns)
        var columnCounts = Array(repeating: 0, count: columns)
        let childProposal = ProposedViewSize(width: colWidth, height: nil)

        for subview in subviews {
            let col = shortestColumn(in: columnHeights)
            let size = subview.sizeThatFits(childProposal)
            let localY = columnCounts[col] > 0 ? columnHeights[col] + spacing : 0
            columnHeights[col] = localY + size.height
            columnCounts[col] += 1
        }

        return CGSize(width: availableWidth, height: columnHeights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }

        let availableWidth = max(bounds.width, 1)
        let columns = columnCount(for: availableWidth)
        let colWidth = columnWidth(for: availableWidth, columns: columns)
        var columnHeights = Array(repeating: CGFloat(0), count: columns)
        var columnCounts = Array(repeating: 0, count: columns)
        let childProposal = ProposedViewSize(width: colWidth, height: nil)

        for subview in subviews {
            let col = shortestColumn(in: columnHeights)
            let size = subview.sizeThatFits(childProposal)
            let x = bounds.minX + CGFloat(col) * (colWidth + spacing)
            let localY = columnCounts[col] > 0 ? columnHeights[col] + spacing : 0
            subview.place(
                at: CGPoint(x: x, y: bounds.minY + localY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: colWidth, height: size.height)
            )
            columnHeights[col] = localY + size.height
            columnCounts[col] += 1
        }
    }

    private func resolvedWidth(from proposal: ProposedViewSize) -> CGFloat {
        if let width = proposal.width, width.isFinite, width > 0 {
            return width
        }
        return max(minColumnWidth, 1)
    }

    private func columnCount(for width: CGFloat) -> Int {
        let minWidth = max(minColumnWidth, 1)
        let raw = ((width + spacing) / (minWidth + spacing)).rounded(.down)
        guard raw.isFinite else { return 1 }
        return max(1, Int(raw))
    }

    private func columnWidth(for width: CGFloat, columns: Int) -> CGFloat {
        max(1, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    private func shortestColumn(in heights: [CGFloat]) -> Int {
        var bestIndex = 0
        var bestHeight = heights[0]
        for idx in 1..<heights.count {
            if heights[idx] < bestHeight {
                bestHeight = heights[idx]
                bestIndex = idx
            }
        }
        return bestIndex
    }
}

@MainActor
private final class TemplateWindowRef {
    var number: Int?
}

private struct TemplateWindowFinder: NSViewRepresentable {
    let windowRef: TemplateWindowRef

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.windowRef = windowRef
        return view
    }

    func updateNSView(_ nsView: FinderView, context: Context) {
        nsView.windowRef = windowRef
    }

    final class FinderView: NSView {
        var windowRef: TemplateWindowRef?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowRef?.number = window?.windowNumber
        }
    }
}
