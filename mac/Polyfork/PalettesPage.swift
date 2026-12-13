import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The native macOS palettes page: gallery of saved palettes and full detail editor.
struct PalettesPage: View {
    let api: API
    var initialPalette: String?
    var initialProject: String?

    @Environment(\.interfaceScale) private var scale

    @State private var palettes: [Palette] = []
    @State private var projects: [Project] = []
    @State private var selectedProjectID = ""

    @State private var hasLoaded = false
    @State private var isReloading = false
    @State private var lastReloadAt: Date?
    @State private var initialError: String?
    @State private var banner: Banner?
    @State private var didOpenInitialPalette = false

    @State private var query = ""
    @State private var detail: PaletteDetailState?
    @State private var imageRevision = 0

    @State private var isAnalyzingNew = false
    @State private var isReanalyzing = false
    @State private var isSaving = false
    @State private var isApplying = false
    @State private var isDeleting = false

    @State private var showingFileImporter = false
    @State private var importMode: ImageImportMode = .createDraft
    @State private var deleteTarget: DeletePaletteTarget?
    @State private var confirmDiscard = false

    @State private var windowRef = PaletteWindowRef()

    private let maxImageBytes = 20 * 1024 * 1024

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredPalettes: [Palette] {
        let q = trimmedQuery
        guard !q.isEmpty else { return palettes }
        return palettes.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var selectedProject: Project? {
        projects.first { $0.id == selectedProjectID }
    }

    private var isDetailBusy: Bool {
        isSaving || isReanalyzing || isApplying || isDeleting
    }

    var body: some View {
        Group {
            if let initialError, !hasLoaded {
                ContentUnavailableView {
                    Label("无法加载配色", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(initialError)
                        .scaledFont(.callout)
                } actions: {
                    Button("重试") {
                        self.initialError = nil
                        Task { await reload(force: true) }
                    }
                    .scaledFont(.body)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !hasLoaded, let initialPalette, !initialPalette.isEmpty {
                VStack(spacing: 10 * scale) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取配色…")
                        .scaledFont(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if detail != nil {
                PaletteDetailView(
                    api: api,
                    detail: Binding(
                        get: { detail ?? PaletteDetailState.emptyPlaceholder },
                        set: { newValue in
                            guard detail != nil else { return }
                            detail = newValue
                        }
                    ),
                    projects: projects,
                    selectedProjectID: $selectedProjectID,
                    selectedProject: selectedProject,
                    imageRevision: imageRevision,
                    isSaving: isSaving,
                    isReanalyzing: isReanalyzing,
                    isApplying: isApplying,
                    isBusy: isDetailBusy,
                    onBack: requestCloseDetail,
                    onPickImage: {
                        importMode = .replaceOriginal
                        showingFileImporter = true
                    },
                    onReanalyze: { Task { await reanalyzeCurrentImage() } },
                    onSave: { Task { await saveDetail() } },
                    onApply: {
                        guard let id = detail?.paletteID, let project = selectedProject else { return }
                        Task { await applyPalette(id, to: project) }
                    },
                    onCopyHex: { hex in
                        copyToPasteboard(hex, bannerText: "已复制 \(hex)")
                    },
                    onRequestDelete: {
                        guard let current = detail, let id = current.paletteID else { return }
                        deleteTarget = DeletePaletteTarget(id: id, name: current.savedName)
                    }
                )
            } else {
                PaletteGalleryView(
                    api: api,
                    palettes: palettes,
                    filteredPalettes: filteredPalettes,
                    projects: projects,
                    selectedProjectID: $selectedProjectID,
                    selectedProject: selectedProject,
                    hasLoaded: hasLoaded,
                    trimmedQuery: trimmedQuery,
                    imageRevision: imageRevision,
                    isAnalyzing: isAnalyzingNew,
                    onAddFromImage: {
                        importMode = .createDraft
                        showingFileImporter = true
                    },
                    onDropImageURL: { url in
                        Task { await analyzeNewImageURL(url) }
                    },
                    onOpenPalette: { palette in
                        detail = PaletteDetailState(palette: palette)
                    },
                    onCopyPaletteHexes: { palette in
                        let joined = PaletteColors.roles
                            .map { palette.colors[keyPath: $0.key] }
                            .joined(separator: " ")
                        copyToPasteboard(joined, bannerText: "已复制色值")
                    },
                    onApplyPalette: { palette, project in
                        Task { await applyPalette(palette.id, to: project) }
                    },
                    onRequestDelete: { palette in
                        deleteTarget = DeletePaletteTarget(id: palette.id, name: palette.name)
                    }
                )
            }
        }
        .navigationTitle("配色")
        .searchable(text: $query, prompt: "搜索配色")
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
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.png, .jpeg, .gif, .webP]
        ) { result in
            handleFileImport(result)
        }
        .confirmationDialog(
            "删除「\(deleteTarget?.name ?? "")」？",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { target in
            Button("删除", role: .destructive) {
                Task { await deletePalette(target) }
            }
            Button("取消", role: .cancel) {
                deleteTarget = nil
            }
        } message: { _ in
            Text("删除后不能撤销。")
        }
        .confirmationDialog(
            "放弃未保存的修改？",
            isPresented: $confirmDiscard,
            titleVisibility: .visible
        ) {
            Button("放弃", role: .destructive) {
                detail = nil
            }
            Button("取消", role: .cancel) {}
        }
        .background(
            PaletteWindowFinder(windowRef: windowRef)
        )
        .task {
            await reload(force: true)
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

    // MARK: - Data & Actions

    private func handleActivation() {
        guard hasLoaded,
              deleteTarget == nil,
              !confirmDiscard,
              !showingFileImporter,
              !isAnalyzingNew,
              !isDetailBusy else {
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

        do {
            async let fetchedPalettes = api.palettes()
            async let fetchedProjects = api.projects()
            let (loadedPalettes, loadedProjects) = try await (fetchedPalettes, fetchedProjects)

            palettes = loadedPalettes
            projects = loadedProjects
            reconcileSelectedProject(with: loadedProjects)

            if let current = detail, !current.isDirty, let id = current.paletteID,
               let refreshed = loadedPalettes.first(where: { $0.id == id }) {
                detail = PaletteDetailState(palette: refreshed, keepingSessionID: current.sessionID)
            }

            if !didOpenInitialPalette, let rawID = initialPalette, !rawID.isEmpty {
                didOpenInitialPalette = true
                if let found = loadedPalettes.first(where: { $0.id == rawID }) {
                    detail = PaletteDetailState(palette: found)
                } else {
                    do {
                        let fetched = try await api.palette(rawID)
                        detail = PaletteDetailState(palette: fetched)
                    } catch is CancellationError {
                        return
                    } catch {
                        banner = .error(error)
                    }
                }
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

    private func reconcileSelectedProject(with loaded: [Project]) {
        if !selectedProjectID.isEmpty, loaded.contains(where: { $0.id == selectedProjectID }) {
            return
        }
        if let initialProject, loaded.contains(where: { $0.id == initialProject }) {
            selectedProjectID = initialProject
        } else {
            selectedProjectID = loaded.first?.id ?? ""
        }
    }

    private func requestCloseDetail() {
        guard let current = detail, !isDetailBusy, !confirmDiscard, deleteTarget == nil else { return }
        if current.isDirty {
            confirmDiscard = true
        } else {
            detail = nil
        }
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            switch importMode {
            case .createDraft:
                Task { await analyzeNewImageURL(url) }
            case .replaceOriginal:
                Task { await replaceDetailImageURL(url) }
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            banner = .error(error)
        }
    }

    private func analyzeNewImageURL(_ url: URL) async {
        guard !isAnalyzingNew else { return }
        isAnalyzingNew = true
        defer { isAnalyzingNew = false }

        do {
            let picked = try await loadPickedImage(from: url, maxBytes: maxImageBytes)
            let suggested = try await api.analyzePalette(
                image: picked.data,
                filename: picked.filename,
                mime: picked.mime
            )
            detail = PaletteDetailState(draft: suggested, image: picked)
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func replaceDetailImageURL(_ url: URL) async {
        guard let sessionID = detail?.sessionID, !isDetailBusy else { return }
        do {
            let picked = try await loadPickedImage(from: url, maxBytes: maxImageBytes)
            guard detail?.sessionID == sessionID else { return }
            detail?.pendingImage = picked
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func reanalyzeCurrentImage() async {
        guard let current = detail, !isDetailBusy else { return }
        let sessionID = current.sessionID
        isReanalyzing = true
        defer { isReanalyzing = false }

        do {
            let imageData: Data
            let filename: String
            let mime: String

            if let pending = current.pendingImage {
                imageData = pending.data
                filename = pending.filename
                mime = pending.mime
            } else if let remoteURL = current.remoteImageURL(using: api) {
                let (data, response) = try await URLSession.shared.data(from: remoteURL)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw APIError(message: "原图读取失败")
                }
                imageData = data
                let detectedMime = sniffImageMIME(data)
                    ?? validImageMIME(http.mimeType)
                    ?? mimeFromExtension(remoteURL)
                    ?? "image/png"
                mime = detectedMime
                filename = remoteURL.lastPathComponent.isEmpty
                    ? defaultFilename(for: detectedMime)
                    : remoteURL.lastPathComponent
            } else {
                throw APIError(message: "请先上传原图")
            }

            let analyzed = try await api.analyzePalette(image: imageData, filename: filename, mime: mime)
            guard detail?.sessionID == sessionID else { return }
            detail?.colors = analyzed.colors
            banner = .done("已重新提色，预览后保存")
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func saveDetail() async {
        guard let current = detail, !isDetailBusy else { return }
        guard paletteValidationMessage(for: current) == nil else { return }
        guard current.isNewDraft || current.isDirty else { return }

        let sessionID = current.sessionID
        let trimmedName = current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let oldRemoteURL = current.remoteImageURL(using: api)
        let hadReplacementImage = current.pendingImage != nil

        isSaving = true
        defer { isSaving = false }

        do {
            let saved: Palette
            if let id = current.paletteID {
                saved = try await api.updatePalette(
                    id,
                    name: trimmedName,
                    colors: current.colors,
                    image: current.pendingImage?.data,
                    filename: current.pendingImage?.filename ?? "image.png",
                    mime: current.pendingImage?.mime ?? "image/png"
                )
            } else {
                saved = try await api.createPalette(
                    name: trimmedName,
                    colors: current.colors,
                    image: current.pendingImage?.data,
                    filename: current.pendingImage?.filename ?? "image.png",
                    mime: current.pendingImage?.mime ?? "image/png"
                )
            }

            if hadReplacementImage {
                if let oldRemoteURL {
                    RemoteImageLoader.session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: oldRemoteURL))
                }
                if let newRemoteURL = api.paletteImageURL(saved) {
                    RemoteImageLoader.session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: newRemoteURL))
                }
                imageRevision += 1
            }

            if detail?.sessionID == sessionID {
                detail = PaletteDetailState(palette: saved, keepingSessionID: sessionID)
            }
            if let index = palettes.firstIndex(where: { $0.id == saved.id }) {
                palettes[index] = saved
            } else {
                palettes.insert(saved, at: 0)
            }

            banner = .done("已保存")
            await reload(force: true, suppressErrorBanner: true)
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func applyPalette(_ paletteID: String, to project: Project) async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }

        do {
            try await api.applyPalette(paletteID, to: project.id)
            banner = .done("已应用到「\(project.name)」")
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func deletePalette(_ target: DeletePaletteTarget) async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }

        var failed = false
        do {
            try await api.deletePalette(target.id)
            palettes.removeAll { $0.id == target.id }
            if detail?.paletteID == target.id {
                detail = nil
            }
            banner = .done("已删除「\(target.name)」")
        } catch is CancellationError {
            return
        } catch {
            failed = true
            banner = .error(error)
        }
        await reload(force: true, suppressErrorBanner: failed)
    }

    private func copyToPasteboard(_ text: String, bannerText: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        banner = .done(bannerText)
    }
}

// MARK: - Supporting Models

private enum ImageImportMode {
    case createDraft
    case replaceOriginal
}

private struct DeletePaletteTarget {
    let id: String
    let name: String
}

private struct PickedImage: Equatable {
    let id = UUID()
    let data: Data
    let filename: String
    let mime: String
    let preview: NSImage?

    static func == (lhs: PickedImage, rhs: PickedImage) -> Bool {
        lhs.id == rhs.id && lhs.filename == rhs.filename && lhs.mime == rhs.mime && lhs.data == rhs.data
    }
}

private struct PaletteDetailState: Equatable {
    let sessionID: UUID
    var paletteID: String?
    var savedName: String
    var savedColors: PaletteColors
    var savedImageUrl: String
    var name: String
    var colors: PaletteColors
    var pendingImage: PickedImage?

    init(palette: Palette, keepingSessionID: UUID = UUID()) {
        self.sessionID = keepingSessionID
        self.paletteID = palette.id
        self.savedName = palette.name
        self.savedColors = palette.colors
        self.savedImageUrl = palette.imageUrl
        self.name = palette.name
        self.colors = palette.colors
        self.pendingImage = nil
    }

    init(draft: PaletteDraft, image: PickedImage) {
        self.sessionID = UUID()
        self.paletteID = nil
        self.savedName = draft.name
        self.savedColors = draft.colors
        self.savedImageUrl = ""
        self.name = draft.name
        self.colors = draft.colors
        self.pendingImage = image
    }

    static let emptyPlaceholder = PaletteDetailState(
        palette: Palette(
            id: "",
            name: "",
            imageUrl: "",
            bg: "#ffffff",
            text: "#111111",
            highlight: "#e85d04",
            text2: "#666666",
            accent: "#3a86ff"
        )
    )

    var isNewDraft: Bool { paletteID == nil }

    var isDirty: Bool {
        if isNewDraft { return true }
        return pendingImage != nil || name != savedName || colors != savedColors
    }

    var displayTitle: String {
        if isNewDraft { return "新增配色" }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? savedName : trimmed
    }

    func remoteImageURL(using api: API) -> URL? {
        guard !savedImageUrl.isEmpty else { return nil }
        let proxy = Palette(
            id: paletteID ?? "",
            name: savedName,
            imageUrl: savedImageUrl,
            bg: savedColors.bg,
            text: savedColors.text,
            highlight: savedColors.highlight,
            text2: savedColors.text2,
            accent: savedColors.accent
        )
        return api.paletteImageURL(proxy)
    }
}

private enum PaletteImageError: LocalizedError {
    case tooLarge
    case unsupportedType
    case unreadable

    var errorDescription: String? {
        switch self {
        case .tooLarge: "图片不能超过 20 MB"
        case .unsupportedType: "仅支持 PNG、JPEG、GIF 或 WebP 图片"
        case .unreadable: "无法读取这张图片"
        }
    }
}

private struct LoadedImagePayload: Sendable {
    let data: Data
    let filename: String
    let mime: String
}

// MARK: - Gallery

private struct PaletteGalleryView: View {
    let api: API
    let palettes: [Palette]
    let filteredPalettes: [Palette]
    let projects: [Project]
    @Binding var selectedProjectID: String
    let selectedProject: Project?
    let hasLoaded: Bool
    let trimmedQuery: String
    let imageRevision: Int
    let isAnalyzing: Bool
    let onAddFromImage: () -> Void
    let onDropImageURL: (URL) -> Void
    let onOpenPalette: (Palette) -> Void
    let onCopyPaletteHexes: (Palette) -> Void
    let onApplyPalette: (Palette, Project) -> Void
    let onRequestDelete: (Palette) -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isDropTargeted = false

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 180 * scale), spacing: 16)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if !hasLoaded {
                    PalettePlaceholderGrid(columns: columns, count: 6)
                } else if palettes.isEmpty {
                    PaletteEmptyPanel {
                        Text("还没有配色。点「从图片新增」，或者把喜欢的图片拖进来，自动提取五种颜色。")
                    }
                } else if filteredPalettes.isEmpty {
                    PaletteEmptyPanel {
                        Text("没有找到「\(trimmedQuery)」相关的配色。")
                    }
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(filteredPalettes) { palette in
                            PaletteGridTile(
                                palette: palette,
                                imageURL: api.paletteImageURL(palette),
                                imageRevision: imageRevision,
                                action: { onOpenPalette(palette) }
                            )
                            .contextMenu { tileContextMenu(for: palette) }
                        }
                    }
                }
            }
            .frame(maxWidth: 1360, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .dropDestination(for: URL.self) { items, _ in
            guard !isAnalyzing, let url = items.first, url.isFileURL else { return false }
            onDropImageURL(url)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .overlay {
            if isDropTargeted {
                dropOverlay
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("配色")
                .scaledFont(.largeTitle, weight: .bold)

            Spacer(minLength: 12)

            if !projects.isEmpty {
                ProjectPickerMenu(projects: projects, selectedProjectID: $selectedProjectID)
            }

            Button(action: onAddFromImage) {
                HStack(spacing: 6) {
                    if isAnalyzing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(isAnalyzing ? "解析中…" : "从图片新增")
                        .scaledFont(.body, weight: .medium)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isAnalyzing)
        }
    }

    private var dropOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        return ZStack {
            shape.fill(Color.accentColor.opacity(0.08))
            shape.strokeBorder(
                Color.accentColor,
                style: StrokeStyle(lineWidth: 2, dash: [8, 5])
            )
            VStack(spacing: 8) {
                Image(systemName: "photo.badge.plus")
                    .scaledFont(.title, weight: .medium)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("松开鼠标，用这张图提取配色")
                    .scaledFont(.headline)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.regularMaterial, in: shape)
        }
        .padding(16)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func tileContextMenu(for palette: Palette) -> some View {
        Button {
            onOpenPalette(palette)
        } label: {
            Label("打开", systemImage: "arrow.up.forward.square")
        }

        Button {
            onCopyPaletteHexes(palette)
        } label: {
            Label("复制色值", systemImage: "doc.on.doc")
        }

        if let project = selectedProject {
            Button {
                onApplyPalette(palette, project)
            } label: {
                Label("应用到「\(project.name)」", systemImage: "paintpalette")
            }
        }

        Divider()

        Button(role: .destructive) {
            onRequestDelete(palette)
        } label: {
            Label("删除…", systemImage: "trash")
        }
    }
}

private struct PaletteGridTile: View {
    let palette: Palette
    let imageURL: URL?
    let imageRevision: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    Color.clear
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay {
                            if let imageURL {
                                RemoteImage(
                                    url: imageURL,
                                    contentMode: .fill,
                                    failure: AnyView(PaletteCover(colors: palette.colors, name: palette.name))
                                ) {
                                    Rectangle()
                                        .fill(Color(nsColor: .secondarySystemBackground))
                                }
                                .id("\(imageURL.absoluteString)-\(imageRevision)")
                            } else {
                                PaletteCover(colors: palette.colors, name: palette.name)
                            }
                        }
                        .clipped()

                    HStack(spacing: 0) {
                        ForEach(0..<PaletteColors.roles.count, id: \.self) { index in
                            let role = PaletteColors.roles[index]
                            colorFromHex(palette.colors[keyPath: role.key])
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(height: 20 * scale)
                }
                .background(Color(nsColor: .secondarySystemBackground))
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        Color.separatorLine.opacity(isHovered ? 0.95 : 0.45),
                        lineWidth: 1
                    )
                )
                .shadow(
                    color: .black.opacity(isHovered ? 0.12 : 0.03),
                    radius: isHovered ? 10 : 2,
                    y: isHovered ? 4 : 1
                )
                .offset(y: isHovered && !reduceMotion ? -2 : 0)

                Text(palette.name)
                    .scaledFont(.subheadline, weight: .semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        .accessibilityLabel(palette.name)
        .accessibilityHint("打开配色详情")
    }
}

private struct ProjectPickerMenu: View {
    let projects: [Project]
    @Binding var selectedProjectID: String

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HStack(spacing: 6) {
            Text("应用到")
                .scaledFont(.subheadline)
                .foregroundStyle(.secondary)
            Picker("应用到", selection: $selectedProjectID) {
                ForEach(projects) { project in
                    Text(project.name)
                        .scaledFont(.body)
                        .tag(project.id)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .scaledFont(.body)
            // Its own width: a wider frame centres the menu and leaves a gap after the label.
            .fixedSize()
        }
    }
}

private struct PalettePlaceholderGrid: View {
    let columns: [GridItem]
    let count: Int

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) {
                        Color(nsColor: .secondarySystemBackground)
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        Color(nsColor: .secondarySystemBackground)
                            .opacity(0.7)
                            .frame(height: 20 * scale)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))

                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 110 * scale, height: 12 * scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取配色")
    }
}

private struct PaletteEmptyPanel<Content: View>: View {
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

// MARK: - Detail View

private struct PaletteDetailView: View {
    let api: API
    @Binding var detail: PaletteDetailState
    let projects: [Project]
    @Binding var selectedProjectID: String
    let selectedProject: Project?
    let imageRevision: Int
    let isSaving: Bool
    let isReanalyzing: Bool
    let isApplying: Bool
    let isBusy: Bool
    let onBack: () -> Void
    let onPickImage: () -> Void
    let onReanalyze: () -> Void
    let onSave: () -> Void
    let onApply: () -> Void
    let onCopyHex: (String) -> Void
    let onRequestDelete: () -> Void

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                topBar

                TwoColumnLayout(threshold: 680 * scale, spacing: 24, mode: .editor(scale: scale)) {
                    PaletteOriginalColumn(
                        pendingImage: detail.pendingImage,
                        remoteImageURL: detail.remoteImageURL(using: api),
                        imageRevision: imageRevision,
                        isReanalyzing: isReanalyzing,
                        isBusy: isBusy,
                        onPickImage: onPickImage,
                        onReanalyze: onReanalyze
                    )

                    PaletteEditorCard(
                        detail: $detail,
                        selectedProject: selectedProject,
                        isSaving: isSaving,
                        isApplying: isApplying,
                        isBusy: isBusy,
                        onSave: onSave,
                        onApply: onApply,
                        onCopyHex: onCopyHex,
                        onRequestDelete: onRequestDelete
                    )
                }

                PaletteExamplesSection(colors: detail.colors)
            }
            .frame(maxWidth: 1360, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .id(detail.sessionID)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 14) {
            BackChipButton(title: "‹ 配色", disabled: isBusy, action: onBack)

            Text(detail.displayTitle)
                .scaledFont(.title, weight: .bold)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 12)

            if !projects.isEmpty {
                ProjectPickerMenu(projects: projects, selectedProjectID: $selectedProjectID)
            }
        }
    }
}

private struct BackChipButton: View {
    let title: String
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            Text(title)
                .scaledFont(.subheadline, weight: .medium)
                .foregroundStyle(isHovered && !disabled ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
                .overlay(shape.fill(Color.primary.opacity(isHovered && !disabled ? 0.05 : 0)))
                .overlay(shape.strokeBorder(Color.separatorLine.opacity(isHovered && !disabled ? 0.9 : 0.5), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(Pressable())
        .disabled(disabled)
        .keyboardShortcut(.escape, modifiers: [])
        .onHover { isHovered = $0 }
        .accessibilityLabel("返回配色列表")
    }
}

private struct PaletteOriginalColumn: View {
    let pendingImage: PickedImage?
    let remoteImageURL: URL?
    let imageRevision: Int
    let isReanalyzing: Bool
    let isBusy: Bool
    let onPickImage: () -> Void
    let onReanalyze: () -> Void

    @Environment(\.interfaceScale) private var scale

    private var hasImage: Bool {
        pendingImage != nil || remoteImageURL != nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            Group {
                if let pendingImage {
                    if let preview = pendingImage.preview {
                        Image(nsImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 360 * scale)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo")
                                .scaledFont(.title2)
                                .foregroundStyle(.secondary)
                            Text(pendingImage.filename)
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220 * scale)
                    }
                } else if let remoteImageURL {
                    RemoteImage(
                        url: remoteImageURL,
                        contentMode: .fit,
                        failure: AnyView(
                            VStack(spacing: 8) {
                                Image(systemName: "photo")
                                    .scaledFont(.title2)
                                    .foregroundStyle(.tertiary)
                                Text("原图加载失败")
                                    .scaledFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220 * scale)
                        )
                    ) {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 220 * scale)
                    }
                    .id("\(remoteImageURL.absoluteString)-\(imageRevision)")
                    .frame(maxWidth: .infinity, maxHeight: 360 * scale)
                } else {
                    VStack(spacing: 12) {
                        Text("暂无原图")
                            .scaledFont(.callout)
                            .foregroundStyle(.secondary)

                        Button(action: onPickImage) {
                            Text("上传原图")
                                .scaledFont(.body)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240 * scale)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
            .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.55), lineWidth: 1))
            .clipShape(shape)

            if hasImage {
                HStack(spacing: 10) {
                    Button(action: onPickImage) {
                        Text("更换原图")
                            .scaledFont(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy)

                    Button(action: onReanalyze) {
                        HStack(spacing: 6) {
                            if isReanalyzing {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(isReanalyzing ? "提色中…" : "按原图重新提色")
                                .scaledFont(.subheadline)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy)

                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct PaletteEditorCard: View {
    @Binding var detail: PaletteDetailState
    let selectedProject: Project?
    let isSaving: Bool
    let isApplying: Bool
    let isBusy: Bool
    let onSave: () -> Void
    let onApply: () -> Void
    let onCopyHex: (String) -> Void
    let onRequestDelete: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isTrashHovered = false

    private var validation: String? {
        paletteValidationMessage(for: detail)
    }

    private var canSave: Bool {
        !isBusy && validation == nil && (detail.isNewDraft || detail.isDirty)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        VStack(alignment: .leading, spacing: 16) {
            PaletteCover(colors: detail.colors, name: detail.name)
                .clipShape(cardShape)
                .overlay(cardShape.strokeBorder(Color.separatorLine.opacity(0.45), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("名称")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    let trimmedCount = detail.name.trimmingCharacters(in: .whitespacesAndNewlines).count
                    if trimmedCount > 100 {
                        Text("\(trimmedCount)/120")
                            .scaledFont(.caption2, monospacedDigits: true)
                            .foregroundStyle(trimmedCount > 120 ? Color.red : Color.secondary)
                    }
                }

                TextField("输入配色名称", text: $detail.name)
                    .textFieldStyle(.roundedBorder)
                    .scaledFont(.body)
                    .disabled(isBusy)
                    .accessibilityLabel("配色名称")
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<PaletteColors.roles.count, id: \.self) { index in
                    let role = PaletteColors.roles[index]
                    PaletteRoleRow(
                        label: role.label,
                        hex: Binding(
                            get: { detail.colors[keyPath: role.key] },
                            set: { detail.colors[keyPath: role.key] = $0 }
                        ),
                        disabled: isBusy,
                        onCopy: {
                            onCopyHex(detail.colors[keyPath: role.key])
                        }
                    )
                }
            }

            if let validation {
                Text(validation)
                    .scaledFont(.caption)
                    .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 10) {
                Button(action: onSave) {
                    HStack(spacing: 6) {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isSaving ? "保存中…" : "保存")
                            .scaledFont(.body, weight: .medium)
                    }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(!canSave)
                .keyboardShortcut("s", modifiers: .command)

                if !detail.isNewDraft, let project = selectedProject {
                    Button(action: onApply) {
                        HStack(spacing: 6) {
                            if isApplying {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text("应用到「\(project.name)」")
                                .scaledFont(.body)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy || detail.isDirty)
                    .help(detail.isDirty ? "请先保存修改" : "将这组配色应用到「\(project.name)」")
                }

                Spacer(minLength: 4)

                if !detail.isNewDraft {
                    Button(role: .destructive, action: onRequestDelete) {
                        Image(systemName: "trash")
                            .scaledFont(.callout, weight: .medium)
                            .foregroundStyle(Color.red)
                            .frame(width: 28 * scale, height: 28 * scale)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isTrashHovered && !isBusy ? Color.red.opacity(0.12) : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    .onHover { isTrashHovered = $0 }
                    .help("删除配色")
                    .accessibilityLabel("删除配色")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardShape.fill(Color(nsColor: .secondarySystemBackground)))
        .overlay(cardShape.strokeBorder(Color.separatorLine.opacity(0.6), lineWidth: 1))
    }
}

private struct PaletteRoleRow: View {
    let label: String
    @Binding var hex: String
    let disabled: Bool
    let onCopy: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isCopyHovered = false

    private var isValid: Bool {
        isValidHexColor(hex)
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { colorFromHex(hex) },
            set: { newColor in
                guard let nextHex = hexFromColor(newColor) else { return }
                if hex.caseInsensitiveCompare(nextHex) != .orderedSame {
                    hex = nextHex
                }
            }
        )
    }

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        HStack(spacing: 10) {
            ColorPicker(label, selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
                .disabled(disabled)

            Text(label)
                .scaledFont(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 62 * scale, alignment: .leading)

            TextField("#000000", text: $hex)
                .textFieldStyle(.plain)
                .scaledFont(.callout, design: .monospaced)
                .foregroundStyle(isValid ? Color.primary : Color.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    fieldShape.fill(
                        isValid ? Color(nsColor: .textBackgroundColor) : Color.red.opacity(0.06)
                    )
                )
                .overlay(
                    fieldShape.strokeBorder(
                        isValid ? Color.separatorLine.opacity(0.8) : Color.red.opacity(0.85),
                        lineWidth: isValid ? 1 : 1.5
                    )
                )
                .disabled(disabled)
                .accessibilityLabel("\(label)色值")

            Button(action: onCopy) {
                Image(systemName: "doc.on.doc")
                    .scaledFont(.callout)
                    .foregroundStyle(isCopyHovered && !hex.isEmpty ? .primary : .secondary)
                    .frame(width: 28 * scale, height: 28 * scale)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isCopyHovered && !hex.isEmpty ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(hex.isEmpty)
            .onHover { isCopyHovered = $0 }
            .help("复制 \(hex)")
            .accessibilityLabel("复制\(label) \(hex)")
        }
    }
}

// MARK: - Cover Mock

private struct PaletteCover: View {
    let colors: PaletteColors
    var name: String = "配色"

    var body: some View {
        let title = paletteShortName(name)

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
                        colorFromHex(colors.bg)

                        RoundedRectangle(cornerRadius: min(blockW, blockH) * 0.25, style: .continuous)
                            .fill(colorFromHex(colors.highlight))
                            .frame(width: blockW, height: blockH)
                            .rotationEffect(.degrees(12))
                            .position(
                                x: w * 1.05 - blockW / 2,
                                y: h * 0.12 + blockH / 2
                            )

                        Circle()
                            .fill(colorFromHex(colors.accent))
                            .frame(width: dotDiameter, height: dotDiameter)
                            .position(
                                x: w * 0.86 - dotDiameter / 2,
                                y: h * 0.88 - dotDiameter / 2
                            )

                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                                .font(.system(size: fontSize, weight: .black, design: .serif))
                                .foregroundStyle(colorFromHex(colors.text))
                                .lineLimit(2)
                                .lineSpacing(fontSize * 0.25)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: w * 0.72, alignment: .leading)

                            Capsule()
                                .fill(colorFromHex(colors.text2))
                                .frame(width: w * 0.44, height: barHeight)
                                .padding(.top, h * 0.06)

                            Capsule()
                                .fill(colorFromHex(colors.text2))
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

// MARK: - Example Designs

private struct PaletteExamplesSection: View {
    let colors: PaletteColors

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("示例设计")
                    .scaledFont(.title3, weight: .semibold)
                Text("根据这组配色设计的其他页面")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 20) {
                TwoColumnLayout(threshold: 500, spacing: 18, mode: .proportional(16.0 / 9.0, 1.0)) {
                    ExampleFigure(title: "幻灯片", ratioLabel: "16:9") {
                        SlideExampleArt(colors: colors)
                    }

                    ExampleFigure(title: "社交卡片", ratioLabel: "1:1") {
                        SocialExampleArt(colors: colors)
                    }
                }

                TwoColumnLayout(threshold: 500, spacing: 18, mode: .proportional(3.0 / 4.0, 16.0 / 9.0)) {
                    ExampleFigure(title: "竖版封面", ratioLabel: "3:4") {
                        PosterExampleArt(colors: colors)
                    }

                    ExampleFigure(title: "数据卡片", ratioLabel: "16:9") {
                        DataExampleArt(colors: colors)
                    }
                }
            }
        }
    }
}

private struct ExampleFigure<Art: View>: View {
    let title: String
    let ratioLabel: String
    let art: Art

    init(title: String, ratioLabel: String, @ViewBuilder art: () -> Art) {
        self.title = title
        self.ratioLabel = ratioLabel
        self.art = art()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        VStack(alignment: .leading, spacing: 8) {
            art
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.5), lineWidth: 1))

            HStack(spacing: 5) {
                Text(title)
                    .scaledFont(.caption, weight: .medium)
                    .foregroundStyle(.secondary)
                Text(ratioLabel)
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title) \(ratioLabel)")
        }
    }
}

private struct HighlightedExampleLine: View {
    let prefix: String
    let marked: String
    let suffix: String
    let colors: PaletteColors
    let fontSize: CGFloat
    var weight: Font.Weight = .bold
    var design: Font.Design = .default

    var body: some View {
        let markStyle = paletteHighlightPresentation(colors)
        let font = Font.system(size: max(fontSize, 8), weight: weight, design: design)
        let textColor = colorFromHex(colors.text)

        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if !prefix.isEmpty {
                Text(prefix)
                    .font(font)
                    .foregroundStyle(textColor)
            }

            if let bg = markStyle.background {
                Text(marked)
                    .font(font)
                    .foregroundStyle(markStyle.foreground)
                    .padding(.horizontal, max(fontSize * 0.14, 2))
                    .padding(.vertical, max(fontSize * 0.03, 1))
                    .background(
                        RoundedRectangle(cornerRadius: max(fontSize * 0.16, 2), style: .continuous)
                            .fill(bg)
                    )
                    .padding(.horizontal, max(fontSize * 0.04, 1))
            } else {
                Text(marked)
                    .font(font)
                    .foregroundStyle(markStyle.foreground)
            }

            if !suffix.isEmpty {
                Text(suffix)
                    .font(font)
                    .foregroundStyle(textColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

private struct SlideExampleArt: View {
    let colors: PaletteColors

    var body: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height

                    ZStack {
                        colorFromHex(colors.bg)

                        VStack(alignment: .leading, spacing: 0) {
                            Circle()
                                .fill(colorFromHex(colors.accent))
                                .frame(width: max(h * 0.05, 5), height: max(h * 0.05, 5))

                            Spacer(minLength: h * 0.06)

                            HighlightedExampleLine(
                                prefix: "让",
                                marked: "灵感",
                                suffix: "成为日常",
                                colors: colors,
                                fontSize: w * 0.072,
                                weight: .bold
                            )

                            Text("从一抹色彩，开始新的表达。")
                                .font(.system(size: max(w * 0.031, 7)))
                                .foregroundStyle(colorFromHex(colors.text2))
                                .lineLimit(1)
                                .padding(.top, h * 0.05)

                            Spacer(minLength: h * 0.06)

                            HStack {
                                Spacer()
                                Text("01")
                                    .font(.system(size: max(w * 0.032, 7), weight: .semibold, design: .monospaced))
                                    .foregroundStyle(colorFromHex(colors.accent))
                            }
                        }
                        .padding(.horizontal, w * 0.09)
                        .padding(.vertical, h * 0.13)
                    }
                    .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("16:9 幻灯片示例")
    }
}

private struct SocialExampleArt: View {
    let colors: PaletteColors

    var body: some View {
        Color.clear
            .aspectRatio(1.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width

                    ZStack {
                        colorFromHex(colors.bg)

                        VStack(alignment: .leading, spacing: 0) {
                            Text("每周灵感")
                                .font(.system(size: max(w * 0.044, 7), weight: .medium))
                                .foregroundStyle(colorFromHex(colors.text2))

                            Spacer(minLength: w * 0.04)

                            Text("“")
                                .font(.system(size: max(w * 0.18, 14), weight: .bold, design: .serif))
                                .foregroundStyle(colorFromHex(colors.highlight))
                                .frame(height: max(w * 0.13, 12), alignment: .topLeading)

                            VStack(alignment: .leading, spacing: w * 0.025) {
                                Text("好的设计，")
                                    .font(.system(size: max(w * 0.092, 9), weight: .bold))
                                    .foregroundStyle(colorFromHex(colors.text))
                                    .lineLimit(1)

                                HighlightedExampleLine(
                                    prefix: "让日常",
                                    marked: "有光",
                                    suffix: "。",
                                    colors: colors,
                                    fontSize: w * 0.092,
                                    weight: .bold
                                )
                            }

                            Text("记录值得分享的每一个瞬间")
                                .font(.system(size: max(w * 0.042, 7)))
                                .foregroundStyle(colorFromHex(colors.text2))
                                .lineLimit(1)
                                .padding(.top, w * 0.055)

                            Spacer(minLength: w * 0.06)

                            HStack(spacing: w * 0.025) {
                                Capsule()
                                    .fill(colorFromHex(colors.accent))
                                    .frame(width: max(w * 0.065, 8), height: max(w * 0.014, 2))
                                Text("设计与生活")
                                    .font(.system(size: max(w * 0.039, 7), weight: .medium))
                                    .foregroundStyle(colorFromHex(colors.text2))
                                    .lineLimit(1)
                            }
                        }
                        .padding(w * 0.10)
                    }
                    .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("1:1 社交卡片示例")
    }
}

private struct PosterExampleArt: View {
    let colors: PaletteColors

    var body: some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height

                    ZStack {
                        colorFromHex(colors.bg)

                        VStack(alignment: .leading, spacing: 0) {
                            Text("生活观察 / 第七期")
                                .font(.system(size: max(w * 0.048, 7), weight: .medium))
                                .foregroundStyle(colorFromHex(colors.text2))
                                .lineLimit(1)

                            VStack(alignment: .leading, spacing: h * 0.015) {
                                Text("留一点")
                                    .font(.system(size: max(w * 0.105, 9), weight: .bold))
                                    .foregroundStyle(colorFromHex(colors.text))
                                    .lineLimit(1)

                                HighlightedExampleLine(
                                    prefix: "",
                                    marked: "想象",
                                    suffix: "的空间",
                                    colors: colors,
                                    fontSize: w * 0.105,
                                    weight: .bold
                                )
                            }
                            .padding(.top, h * 0.045)

                            RoundedRectangle(cornerRadius: max(w * 0.07, 6), style: .continuous)
                                .fill(colorFromHex(colors.highlight))
                                .frame(maxWidth: .infinity)
                                .frame(height: h * 0.28)
                                .overlay(alignment: .bottomTrailing) {
                                    Circle()
                                        .fill(colorFromHex(colors.bg))
                                        .frame(width: h * 0.11, height: h * 0.11)
                                        .padding(w * 0.06)
                                }
                                .padding(.top, h * 0.065)

                            Text("慢下来，发现平凡里的美。")
                                .font(.system(size: max(w * 0.048, 7)))
                                .foregroundStyle(colorFromHex(colors.text2))
                                .lineLimit(1)
                                .padding(.top, h * 0.055)

                            Spacer(minLength: h * 0.04)

                            HStack(spacing: w * 0.025) {
                                Circle()
                                    .fill(colorFromHex(colors.accent))
                                    .frame(width: max(w * 0.032, 4), height: max(w * 0.032, 4))
                                Text("色彩手记 · 2026")
                                    .font(.system(size: max(w * 0.044, 7), weight: .medium))
                                    .foregroundStyle(colorFromHex(colors.text2))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, w * 0.095)
                        .padding(.vertical, h * 0.075)
                    }
                    .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("3:4 竖版封面示例")
    }
}

private struct DataExampleArt: View {
    let colors: PaletteColors

    private let barHeights: [CGFloat] = [0.42, 0.65, 0.54, 0.86, 1.0]

    var body: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let chartHeight = h * 0.29

                    ZStack {
                        colorFromHex(colors.bg)

                        VStack(alignment: .leading, spacing: 0) {
                            Text("灵感档案 / 本月回顾")
                                .font(.system(size: max(w * 0.027, 7), weight: .medium))
                                .foregroundStyle(colorFromHex(colors.text2))
                                .lineLimit(1)

                            HighlightedExampleLine(
                                prefix: "每一天，都有",
                                marked: "新发现",
                                suffix: "",
                                colors: colors,
                                fontSize: w * 0.06,
                                weight: .bold
                            )
                            .padding(.top, h * 0.035)

                            Spacer(minLength: h * 0.05)

                            HStack(alignment: .bottom, spacing: w * 0.06) {
                                VStack(alignment: .leading, spacing: h * 0.015) {
                                    Text("28")
                                        .font(.system(size: max(h * 0.24, 14), weight: .bold).monospacedDigit())
                                        .foregroundStyle(colorFromHex(colors.text))
                                        .lineLimit(1)

                                    Text("灵感记录")
                                        .font(.system(size: max(w * 0.027, 7)))
                                        .foregroundStyle(colorFromHex(colors.text2))
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 8)

                                HStack(alignment: .bottom, spacing: w * 0.018) {
                                    ForEach(0..<barHeights.count, id: \.self) { index in
                                        let isLatest = index == barHeights.count - 1
                                        RoundedRectangle(cornerRadius: max(w * 0.008, 2), style: .continuous)
                                            .fill(colorFromHex(isLatest ? colors.highlight : colors.text2))
                                            .frame(
                                                width: max(w * 0.044, 6),
                                                height: max(chartHeight * barHeights[index], 6)
                                            )
                                    }
                                }
                                .frame(height: chartHeight, alignment: .bottom)
                            }

                            Spacer(minLength: h * 0.05)

                            HStack(spacing: w * 0.016) {
                                Circle()
                                    .fill(colorFromHex(colors.accent))
                                    .frame(width: max(w * 0.015, 4), height: max(w * 0.015, 4))
                                Text("把观察，变成创作的起点")
                                    .font(.system(size: max(w * 0.027, 7)))
                                    .foregroundStyle(colorFromHex(colors.text2))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, w * 0.08)
                        .padding(.vertical, h * 0.11)
                    }
                    .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("16:9 数据卡片示例")
    }
}

// MARK: - Color, Presentation & Image Helpers

private func isValidHexColor(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard bytes.count == 7, bytes[0] == UInt8(ascii: "#") else { return false }
    return bytes[1...].allSatisfy { b in
        (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
            || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "f"))
            || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "F"))
    }
}

private func parseHexRGB(_ hex: String) -> (r: Double, g: Double, b: Double)? {
    guard isValidHexColor(hex) else { return nil }
    guard let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return (r, g, b)
}

private func colorFromHex(_ hex: String) -> Color {
    guard let rgb = parseHexRGB(hex) else { return .gray }
    return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
}

private func hexFromColor(_ color: Color) -> String? {
    guard let nsColor = NSColor(color).usingColorSpace(.sRGB) else { return nil }
    let r = Int((min(max(nsColor.redComponent, 0), 1) * 255).rounded())
    let g = Int((min(max(nsColor.greenComponent, 0), 1) * 255).rounded())
    let b = Int((min(max(nsColor.blueComponent, 0), 1) * 255).rounded())
    return String(format: "#%02x%02x%02x", r, g, b)
}

private func paletteShortName(_ name: String) -> String {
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

private struct HighlightPresentation {
    let foreground: Color
    let background: Color?
}

private func relativeLuminance(of hex: String) -> Double {
    guard let rgb = parseHexRGB(hex) else { return 0 }
    func linearize(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linearize(rgb.r) + 0.7152 * linearize(rgb.g) + 0.0722 * linearize(rgb.b)
}

private func paletteHighlightPresentation(_ colors: PaletteColors) -> HighlightPresentation {
    let a = relativeLuminance(of: colors.bg)
    let b = relativeLuminance(of: colors.highlight)
    let contrast = (max(a, b) + 0.05) / (min(a, b) + 0.05)
    if contrast >= 3 {
        return HighlightPresentation(foreground: colorFromHex(colors.highlight), background: nil)
    } else {
        return HighlightPresentation(foreground: colorFromHex(colors.text), background: colorFromHex(colors.highlight))
    }
}

private func paletteValidationMessage(for detail: PaletteDetailState) -> String? {
    let trimmedName = detail.name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedName.isEmpty { return "请输入名称" }
    if trimmedName.count > 120 { return "名称不能超过 120 个字" }
    for role in PaletteColors.roles {
        if !isValidHexColor(detail.colors[keyPath: role.key]) {
            return "\(role.label)须为 #RRGGBB 色值"
        }
    }
    return nil
}

private func sniffImageMIME(_ data: Data) -> String? {
    let bytes = [UInt8](data.prefix(12))
    if bytes.count >= 8,
       bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
       bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A {
        return "image/png"
    }
    if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
        return "image/jpeg"
    }
    if bytes.count >= 4, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
        return "image/gif"
    }
    if bytes.count >= 12,
       bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
       bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
        return "image/webp"
    }
    return nil
}

private func validImageMIME(_ raw: String?) -> String? {
    guard let lower = raw?.lowercased() else { return nil }
    switch lower {
    case "image/png", "image/jpeg", "image/gif", "image/webp":
        return lower
    case "image/jpg":
        return "image/jpeg"
    default:
        return nil
    }
}

private func mimeFromExtension(_ url: URL) -> String? {
    guard !url.pathExtension.isEmpty,
          let type = UTType(filenameExtension: url.pathExtension) else {
        return nil
    }
    if type.conforms(to: .png) { return "image/png" }
    if type.conforms(to: .jpeg) { return "image/jpeg" }
    if type.conforms(to: .gif) { return "image/gif" }
    if type.conforms(to: .webP) { return "image/webp" }
    return nil
}

private func defaultFilename(for mime: String) -> String {
    switch mime {
    case "image/jpeg": "image.jpg"
    case "image/gif": "image.gif"
    case "image/webp": "image.webp"
    default: "image.png"
    }
}

@MainActor
private func loadPickedImage(from url: URL, maxBytes: Int) async throws -> PickedImage {
    let payload: LoadedImagePayload = try await Task.detached(priority: .userInitiated) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) {
            if values.isDirectory == true {
                throw PaletteImageError.unsupportedType
            }
            if let fileSize = values.fileSize, fileSize > maxBytes {
                throw PaletteImageError.tooLarge
            }
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PaletteImageError.unreadable
        }

        if data.count > maxBytes {
            throw PaletteImageError.tooLarge
        }

        guard let mime = sniffImageMIME(data) ?? mimeFromExtension(url) else {
            throw PaletteImageError.unsupportedType
        }

        let filename = url.lastPathComponent.isEmpty ? defaultFilename(for: mime) : url.lastPathComponent
        return LoadedImagePayload(data: data, filename: filename, mime: mime)
    }.value

    let preview = await RemoteImageLoader.decode(payload.data)
    return PickedImage(data: payload.data, filename: payload.filename, mime: payload.mime, preview: preview)
}

// MARK: - Layout & Window Helpers

private struct TwoColumnLayout: Layout {
    enum Mode {
        case editor(scale: Double)
        case proportional(CGFloat, CGFloat)
    }

    var threshold: CGFloat
    var spacing: CGFloat = 20
    var mode: Mode

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth: CGFloat = if let w = proposal.width, w.isFinite, w > 0 { w } else { threshold }
        guard subviews.count == 2 else {
            var height: CGFloat = 0
            for (index, subview) in subviews.enumerated() {
                if index > 0 { height += spacing }
                height += subview.sizeThatFits(ProposedViewSize(width: totalWidth, height: nil)).height
            }
            return CGSize(width: totalWidth, height: height)
        }

        if totalWidth >= threshold {
            let (firstW, secondW) = columnWidths(for: totalWidth)
            let firstSize = subviews[0].sizeThatFits(ProposedViewSize(width: firstW, height: nil))
            let secondSize = subviews[1].sizeThatFits(ProposedViewSize(width: secondW, height: nil))
            return CGSize(width: totalWidth, height: max(firstSize.height, secondSize.height))
        } else {
            let firstSize = subviews[0].sizeThatFits(ProposedViewSize(width: totalWidth, height: nil))
            let secondSize = subviews[1].sizeThatFits(ProposedViewSize(width: totalWidth, height: nil))
            return CGSize(width: totalWidth, height: firstSize.height + spacing + secondSize.height)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = max(bounds.width, 0)
        guard subviews.count == 2 else {
            var y = bounds.minY
            for subview in subviews {
                let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                subview.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: size.height)
                )
                y += size.height + spacing
            }
            return
        }

        if width >= threshold {
            let (firstW, secondW) = columnWidths(for: width)
            let firstSize = subviews[0].sizeThatFits(ProposedViewSize(width: firstW, height: nil))
            let secondSize = subviews[1].sizeThatFits(ProposedViewSize(width: secondW, height: nil))
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: firstW, height: firstSize.height)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX + firstW + spacing, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: secondW, height: secondSize.height)
            )
        } else {
            let firstSize = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let secondSize = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: firstSize.height)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + firstSize.height + spacing),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: secondSize.height)
            )
        }
    }

    private func columnWidths(for totalWidth: CGFloat) -> (CGFloat, CGFloat) {
        let available = max(totalWidth - spacing, 0)
        switch mode {
        case .editor(let scale):
            let preferredRight = available * 0.45
            let minRight = min(340 * CGFloat(scale), available * 0.55)
            let maxRight = min(460 * CGFloat(scale), available * 0.55)
            let rightW = min(max(preferredRight, minRight), max(minRight, maxRight))
            return (max(available - rightW, 0), rightW)
        case .proportional(let firstRatio, let secondRatio):
            let sum = max(firstRatio + secondRatio, 0.001)
            let firstW = available * (firstRatio / sum)
            return (firstW, max(available - firstW, 0))
        }
    }
}

private final class PaletteWindowRef {
    var number: Int?
}

private struct PaletteWindowFinder: NSViewRepresentable {
    let windowRef: PaletteWindowRef

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.windowRef = windowRef
        return view
    }

    func updateNSView(_ nsView: FinderView, context: Context) {
        nsView.windowRef = windowRef
    }

    final class FinderView: NSView {
        var windowRef: PaletteWindowRef?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowRef?.number = window?.windowNumber
        }
    }
}
