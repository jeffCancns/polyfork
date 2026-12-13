import AppKit
import SwiftUI

/// The native macOS home page: quick-create platform sizes, recent works, and templates.
struct WorksView: View {
    let api: API

    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale
    @AppStorage("setupCardDismissed") private var setupCardDismissed = false

    @State private var presets: [CanvasPreset] = []
    @State private var allProjects: [Project] = []
    @State private var searchResults: [Project]?
    @State private var searchResultsQuery = ""
    @State private var templates: [Project] = []

    @State private var hasLoaded = false
    @State private var isReloading = false
    @State private var lastReloadAt: Date?
    @State private var initialError: String?
    @State private var banner: Banner?

    @State private var query = ""
    @State private var worksExpanded = false
    @State private var templatesExpanded = false
    @State private var creatingID: String?

    @State private var setupStatus = Setup.status()
    @State private var installingSetup: SetupTarget?

    @State private var showingCustomSize = false
    @State private var previewTarget: PreviewTarget?
    @State private var previewPlatformID = Platform.all[0].id

    @State private var renameTarget: Project?
    @State private var renameText = ""
    @State private var deleteTarget: DeleteTarget?

    @State private var windowRef = WindowRef()

    private let collapsedLimit = 10
    private var cardColumns: [GridItem] { [GridItem(.adaptive(minimum: 180 * scale), spacing: 20)] }

    private var isCreating: Bool { creatingID != nil }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showSetupCard: Bool {
        !setupCardDismissed && (!setupStatus.cli || !setupStatus.skill)
    }

    private var filteredProjects: [Project] {
        let q = trimmedQuery
        guard !q.isEmpty else { return allProjects }
        let source: [Project]
        if let searchResults, !searchResultsQuery.isEmpty,
           q.localizedCaseInsensitiveContains(searchResultsQuery) {
            source = searchResults
        } else {
            source = allProjects
        }
        return source.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var presetGroups: [PresetGroup] {
        let domesticKeys = Set(Platform.all.filter { !$0.overseas }.flatMap(\.presets))
        let overseasKeys = Set(Platform.all.filter { $0.overseas }.flatMap(\.presets))

        // In the platforms' own order (抖音 first, as on the web page and the iPhone).
        let order = Platform.all.flatMap(\.presets)
        let rank: (CanvasPreset) -> Int = { order.firstIndex(of: $0.key) ?? .max }
        let domestic = presets.filter { domesticKeys.contains($0.key) }.sorted { rank($0) < rank($1) }
        let overseas = presets.filter { overseasKeys.contains($0.key) && !domesticKeys.contains($0.key) }.sorted { rank($0) < rank($1) }
        let other = presets.filter { !domesticKeys.contains($0.key) && !overseasKeys.contains($0.key) }

        var groups: [PresetGroup] = []
        if !domestic.isEmpty {
            groups.append(PresetGroup(id: "domestic", title: "国内平台", presets: domestic, includesCustom: false))
        }
        if !overseas.isEmpty {
            groups.append(PresetGroup(id: "overseas", title: "海外平台", presets: overseas, includesCustom: false))
        }
        groups.append(PresetGroup(id: "other", title: "其他", presets: other, includesCustom: true))
        return groups
    }

    var body: some View {
        Group {
            if let initialError, !hasLoaded {
                ContentUnavailableView {
                    Label("无法加载作品", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(initialError)
                } actions: {
                    Button("重试") {
                        self.initialError = nil
                        Task { await reload(force: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        Text("作品")
                            .scaledFont(.largeTitle, weight: .bold)

                        if showSetupCard {
                            SetupCard(
                                status: setupStatus,
                                installing: installingSetup,
                                onInstallCLI: { Task { await installSetup(.cli) } },
                                onInstallSkill: { Task { await installSetup(.skill) } },
                                onDismiss: {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                        setupCardDismissed = true
                                    }
                                }
                            )
                        }

                        newSection
                        recentSection
                        templatesSection
                    }
                    .frame(maxWidth: 1360, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 24)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("作品")
        .searchable(text: $query, prompt: "搜索作品")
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
        .sheet(item: $previewTarget) { target in
            MacPlatformPreview(
                source: PlatformPreviewSource(
                    title: target.title,
                    canvas: target.canvas,
                    platform: previewPlatformID,
                    cover: { nil },
                    pick: { previewPlatformID = $0 },
                    close: {
                        if previewTarget?.id == target.id {
                            previewTarget = nil
                        }
                    },
                    action: PlatformPreviewSource.Action(
                        label: "用这个尺寸新建",
                        disabled: isCreating,
                        run: {
                            if previewTarget?.id == target.id {
                                previewTarget = nil
                            }
                            Task { await createFromPreset(target.preset) }
                        }
                    )
                )
            )
            .environment(\.interfaceScale, scale)
        }
        .sheet(isPresented: $showingCustomSize) {
            CustomSizeSheet { width, height in
                Task { await createCustom(width: width, height: height) }
            }
        }
        .alert(
            "重命名",
            isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } }),
            presenting: renameTarget
        ) { project in
            TextField("作品名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("好") {
                let text = renameText
                Task { await renameProject(project, to: text) }
            }
        }
        .confirmationDialog(
            "删除「\(deleteTarget?.project.name ?? "")」？",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { target in
            Button("删除", role: .destructive) {
                Task { await deleteProject(target) }
            }
            Button("取消", role: .cancel) {
                deleteTarget = nil
            }
        } message: { target in
            Text(target.isTemplate ? "模板和它的全部图层都会删除，不能撤销。" : "作品和它的全部图层都会删除，不能撤销。")
        }
        .background(
            WindowFinder(windowRef: windowRef)
        )
        .onAppear {
            setupStatus = Setup.status()
        }
        .task {
            await reload(force: true)
            #if DEBUG
            // -DVPreview <preset key> / -DVCustomSize 1: open those sheets (for screenshots).
            if let key = UserDefaults.standard.string(forKey: "DVPreview"), let preset = presets.first(where: { $0.key == key }) { openPreview(for: preset) }
            if UserDefaults.standard.bool(forKey: "DVCustomSize") { showingCustomSize = true }
            #endif
        }
        .task(id: trimmedQuery) {
            guard hasLoaded else { return }
            let q = trimmedQuery
            if !q.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            await refreshProjects(for: q)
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

    private var newSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "新建", subtitle: "按各平台推荐的尺寸新建空白作品")

            if !hasLoaded && presets.isEmpty {
                PlaceholderPresetRow()
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(presetGroups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .scaledFont(.subheadline, weight: .medium)
                                .foregroundStyle(.secondary)

                            FlowLayout(spacing: 12) {
                                ForEach(group.presets) { preset in
                                    PresetTile(
                                        preset: preset,
                                        isBusy: creatingID == preset.key,
                                        disabled: isCreating,
                                        onCreate: { Task { await createFromPreset(preset) } },
                                        onPreview: { openPreview(for: preset) }
                                    )
                                }

                                if group.includesCustom {
                                    CustomSizeTile(
                                        isBusy: creatingID == "custom",
                                        disabled: isCreating,
                                        action: { showingCustomSize = true }
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        let isSearching = !trimmedQuery.isEmpty
        let matches = filteredProjects
        let visible = (isSearching || worksExpanded) ? matches : Array(matches.prefix(collapsedLimit))
        let subtitle = hasLoaded ? "\(matches.count) 个设计" : nil

        return VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "最近", subtitle: subtitle)

            if !hasLoaded {
                PlaceholderCardGrid(columns: cardColumns, count: 5, accessibilityLabel: "正在读取作品")
            } else if matches.isEmpty {
                if isSearching {
                    EmptyPanel {
                        Text("没有名字里带「\(trimmedQuery)」的作品。")
                    }
                } else {
                    EmptyPanel {
                        emptyWorksText
                    }
                }
            } else {
                LazyVGrid(columns: cardColumns, spacing: 20) {
                    ForEach(visible) { project in
                        ProjectCard(
                            project: project,
                            thumbnailURL: api.thumbnailURL(project),
                            accessibilityHint: "打开作品",
                            isBusy: false,
                            disabled: false,
                            action: { router.open("/editor/\(project.id)") }
                        )
                        .contextMenu { workContextMenu(for: project) }
                    }
                }

                if !isSearching && matches.count > collapsedLimit {
                    ExpandButton(expanded: worksExpanded) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            worksExpanded.toggle()
                        }
                    }
                }
            }
        }
    }

    private var templatesSection: some View {
        let visible = templatesExpanded ? templates : Array(templates.prefix(collapsedLimit))
        let subtitle = hasLoaded ? "\(templates.count) 个模板" : nil

        return VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "模板库", subtitle: subtitle) {
                TrailingLinkButton(title: "打开模板库") {
                    router.open("/templates")
                }
            }

            if !hasLoaded {
                PlaceholderCardGrid(columns: cardColumns, count: 5, accessibilityLabel: "正在读取模板")
            } else if templates.isEmpty {
                EmptyPanel {
                    Text("还没有模板。在作品上右键选「移到模板库」。")
                }
            } else {
                LazyVGrid(columns: cardColumns, spacing: 20) {
                    ForEach(visible) { template in
                        ProjectCard(
                            project: template,
                            thumbnailURL: api.thumbnailURL(template),
                            accessibilityHint: "用这个模板新建作品",
                            isBusy: creatingID == template.id,
                            disabled: isCreating,
                            action: { Task { await useTemplate(template) } }
                        )
                        .contextMenu { templateContextMenu(for: template) }
                    }
                }

                if templates.count > collapsedLimit {
                    ExpandButton(expanded: templatesExpanded) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            templatesExpanded.toggle()
                        }
                    }
                }
            }
        }
    }

    private var emptyWorksText: Text {
        let command: Text = Text(verbatim: "polyfork new")
            .font(.system(size: (12 * scale).rounded(), design: .monospaced))
            .foregroundStyle(Color.primary)
        return Text("还没有作品。选上面一个尺寸开始，或者在 Claude Code 里用 \(command) 创建。")
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func workContextMenu(for project: Project) -> some View {
        Button {
            router.open("/editor/\(project.id)")
        } label: {
            Label("打开", systemImage: "arrow.up.forward.square")
        }

        Button {
            renameText = project.name
            renameTarget = project
        } label: {
            Label("重命名…", systemImage: "pencil")
        }

        Button {
            Task { await duplicateProject(project) }
        } label: {
            Label("复制一份", systemImage: "plus.square.on.square")
        }

        Button {
            Task { await moveProject(project, toKind: "template", message: "已移到模板库") }
        } label: {
            Label("移到模板库", systemImage: "star")
        }

        Divider()

        Button(role: .destructive) {
            deleteTarget = DeleteTarget(project: project, isTemplate: false)
        } label: {
            Label("删除…", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func templateContextMenu(for template: Project) -> some View {
        Button {
            Task { await useTemplate(template) }
        } label: {
            Label("用这个模板新建", systemImage: "plus.square.on.square")
        }
        .disabled(isCreating)

        Button {
            router.open("/editor/\(template.id)")
        } label: {
            Label("编辑模板", systemImage: "pencil")
        }

        Button {
            Task { await moveProject(template, toKind: "design", message: "已移回作品") }
        } label: {
            Label("移回作品", systemImage: "arrow.uturn.backward")
        }

        Divider()

        Button(role: .destructive) {
            deleteTarget = DeleteTarget(project: template, isTemplate: true)
        } label: {
            Label("删除…", systemImage: "trash")
        }
    }

    // MARK: - Data & Actions

    private func handleActivation() {
        setupStatus = Setup.status()
        guard hasLoaded,
              previewTarget == nil,
              !showingCustomSize,
              renameTarget == nil,
              deleteTarget == nil else {
            return
        }
        Task { await reload(force: false) }
    }

    private func fetchSearchProjects(for query: String) async throws -> [Project]? {
        query.isEmpty ? nil : try await api.projects(query: query)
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

        setupStatus = Setup.status()
        let activeQuery = trimmedQuery
        do {
            async let fetchedPresets = api.presets()
            async let fetchedProjects = api.projects(query: "")
            async let fetchedTemplates = api.templates()
            async let fetchedSearch = fetchSearchProjects(for: activeQuery)

            let (p, all, t, searched) = try await (fetchedPresets, fetchedProjects, fetchedTemplates, fetchedSearch)
            presets = p
            allProjects = all
            templates = t
            if trimmedQuery == activeQuery {
                searchResults = searched
                searchResultsQuery = activeQuery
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

    private func refreshProjects(for query: String) async {
        if query.isEmpty {
            searchResults = nil
            searchResultsQuery = ""
        }
        do {
            let fetched = try await api.projects(query: query)
            guard trimmedQuery == query else { return }
            if query.isEmpty {
                allProjects = fetched
                searchResults = nil
                searchResultsQuery = ""
            } else {
                searchResults = fetched
                searchResultsQuery = query
            }
        } catch is CancellationError {
            return
        } catch {
            banner = .error(error)
        }
    }

    private func openPreview(for preset: CanvasPreset) {
        let platformID = Platform.all.first { $0.presets.contains(preset.key) }?.id ?? Platform.all[0].id
        previewPlatformID = platformID
        previewTarget = PreviewTarget(
            preset: preset,
            title: preset.shortName,
            canvas: CGSize(width: preset.width, height: preset.height)
        )
    }

    private func createFromPreset(_ preset: CanvasPreset) async {
        guard !isCreating else { return }
        creatingID = preset.key
        defer { creatingID = nil }
        do {
            let project = try await api.createProject(preset: preset, name: preset.shortName)
            router.open("/editor/\(project.id)")
            await reload(force: true)
        } catch {
            banner = .error(error)
        }
    }

    private func createCustom(width: Int, height: Int) async {
        guard !isCreating else { return }
        creatingID = "custom"
        defer { creatingID = nil }
        do {
            let project = try await api.createProject(width: width, height: height, name: "未命名设计")
            router.open("/editor/\(project.id)")
            await reload(force: true)
        } catch {
            banner = .error(error)
        }
    }

    private func useTemplate(_ template: Project) async {
        guard !isCreating else { return }
        creatingID = template.id
        defer { creatingID = nil }
        do {
            let project = try await api.useTemplate(template)
            router.open("/editor/\(project.id)")
            await reload(force: true)
        } catch {
            banner = .error(error)
        }
    }

    private func runAction(_ doneMessage: String, _ work: () async throws -> Void) async {
        var failed = false
        do {
            try await work()
            banner = .done(doneMessage)
        } catch {
            failed = true
            banner = .error(error)
        }
        await reload(force: true, suppressErrorBanner: failed)
    }

    private func renameProject(_ project: Project, to rawName: String) async {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != project.name else { return }
        await runAction("已重命名为「\(name)」") {
            try await api.renameProject(project.id, to: name)
        }
    }

    private func duplicateProject(_ project: Project) async {
        await runAction("已复制「\(project.name)」") {
            _ = try await api.duplicateProject(project.id)
        }
    }

    private func moveProject(_ project: Project, toKind kind: String, message: String) async {
        await runAction(message) {
            try await api.setKind(project.id, kind)
        }
    }

    private func deleteProject(_ target: DeleteTarget) async {
        if target.isTemplate {
            templates.removeAll { $0.id == target.project.id }
        } else {
            allProjects.removeAll { $0.id == target.project.id }
            searchResults?.removeAll { $0.id == target.project.id }
        }
        await runAction("已删除「\(target.project.name)」") {
            try await api.deleteProject(target.project.id)
        }
    }

    private func installSetup(_ target: SetupTarget) async {
        guard installingSetup == nil else { return }
        installingSetup = target
        defer { installingSetup = nil }

        let result: Setup.Result
        switch target {
        case .cli:
            result = await Setup.installCLI()
        case .skill:
            result = await Setup.installSkill()
        }

        setupStatus = Setup.status()
        if result.ok {
            if let message = result.message, !message.isEmpty {
                banner = .done(message)
            }
        } else if let message = result.message, !message.isEmpty {
            banner = Banner(text: message, isError: true)
        }
    }
}

// MARK: - Supporting Types

private enum SetupTarget {
    case cli
    case skill
}

private struct PresetGroup: Identifiable {
    let id: String
    let title: String
    let presets: [CanvasPreset]
    let includesCustom: Bool
}

private struct PreviewTarget: Identifiable {
    let id = UUID()
    let preset: CanvasPreset
    let title: String
    let canvas: CGSize
}

private struct DeleteTarget {
    let project: Project
    let isTemplate: Bool
}

// MARK: - First-run Setup Card

private struct SetupCard: View {
    let status: Setup.Status
    let installing: SetupTarget?
    let onInstallCLI: () -> Void
    let onInstallSkill: () -> Void
    let onDismiss: () -> Void

    @State private var dismissHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("让 Agent 也能用 Polyfork")
                    .scaledFont(.headline)
                Text("装好命令行工具和 Agent skill，Claude Code、Codex 就能直接改这里的作品。")
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                installButton(
                    title: "安装命令行工具",
                    installedTitle: "命令行工具已安装",
                    installed: status.cli,
                    isProminent: !status.cli,
                    isRunning: installing == .cli,
                    action: onInstallCLI
                )

                installButton(
                    title: "安装 Agent skill",
                    installedTitle: "Agent skill 已安装",
                    installed: status.skill,
                    isProminent: status.cli && !status.skill,
                    isRunning: installing == .skill,
                    action: onInstallSkill
                )

                Spacer(minLength: 8)

                Button("以后再说", action: onDismiss)
                    .buttonStyle(.plain)
                    .scaledFont(.subheadline)
                    .foregroundStyle(dismissHovered ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(dismissHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
                    .onHover { dismissHovered = $0 }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                .fill(Color(nsColor: .secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                .strokeBorder(Color.separatorLine.opacity(0.6), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func installButton(
        title: String,
        installedTitle: String,
        installed: Bool,
        isProminent: Bool,
        isRunning: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let label = HStack(spacing: 6) {
            if isRunning {
                ProgressView()
                    .controlSize(.small)
            } else if installed {
                Image(systemName: "checkmark")
                    .scaledFont(.caption, weight: .semibold)
                    .accessibilityHidden(true)
            }
            Text(installed ? installedTitle : title)
        }

        if isProminent {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .disabled(installed || installing != nil)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .disabled(installed || installing != nil)
        }
    }
}

// MARK: - Section Header

private struct SectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    init(title: String, subtitle: String?, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    init(title: String, subtitle: String?) where Trailing == EmptyView {
        self.title = title
        self.subtitle = subtitle
        self.trailing = EmptyView()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .scaledFont(.title2, weight: .semibold)
            if let subtitle {
                Text(subtitle)
                    .scaledFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

// MARK: - Preset & Custom Tiles

private struct PresetTile: View {
    let preset: CanvasPreset
    let isBusy: Bool
    let disabled: Bool
    let onCreate: () -> Void
    let onPreview: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false
    @State private var isPreviewHovered = false
    @FocusState private var isPreviewFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        ZStack(alignment: .topTrailing) {
            Button(action: onCreate) {
                VStack(spacing: 12) {
                    ZStack {
                        RatioGlyph(width: Double(preset.width), height: Double(preset.height), side: 40 * scale)
                            .opacity(isBusy ? 0.25 : 1)
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }

                    VStack(spacing: 2) {
                        Text(preset.shortName)
                            .scaledFont(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(verbatim: "\(preset.width) × \(preset.height)")
                            .scaledFont(.caption, monospacedDigits: true)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
                .frame(width: 150 * scale, height: 132 * scale)
                .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
                .overlay(shape.fill(Color.primary.opacity(isHovered && !disabled ? 0.04 : 0)))
                .overlay(shape.strokeBorder(Color.separatorLine.opacity(isHovered && !disabled ? 0.9 : 0.45), lineWidth: 1))
                .shadow(
                    color: .black.opacity(isHovered && !disabled ? 0.08 : 0.02),
                    radius: isHovered && !disabled ? 8 : 2,
                    y: isHovered && !disabled ? 3 : 1
                )
                .contentShape(shape)
            }
            .buttonStyle(Pressable())
            .disabled(disabled)
            .opacity(disabled && !isBusy ? 0.6 : 1)
            .accessibilityLabel("\(preset.shortName)，\(preset.width) × \(preset.height)")
            .accessibilityHint("新建这个尺寸的空白作品")

            Button(action: onPreview) {
                Image(systemName: "eye")
                    .scaledFont(.callout, weight: .medium)
                    .foregroundStyle(isPreviewHovered ? .primary : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(isPreviewHovered ? Color.primary.opacity(0.12) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focused($isPreviewFocused)
            .onHover { isPreviewHovered = $0 }
            .opacity(isHovered || isPreviewHovered || isPreviewFocused ? 1 : 0.45)
            .padding(6)
            .help("在平台上预览")
            .accessibilityLabel("在平台上预览\(preset.shortName)")
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isPreviewHovered)
    }
}

private struct CustomSizeTile: View {
    let isBusy: Bool
    let disabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        Button(action: action) {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            Color.secondary.opacity(0.65),
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                        .frame(width: 32, height: 32)
                        .overlay {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "plus")
                                    .scaledFont(.title3, weight: .medium)
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

                VStack(spacing: 2) {
                    Text("自定义")
                        .scaledFont(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("任意尺寸")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 16)
            .frame(width: 150 * scale, height: 132 * scale)
            .background(shape.fill(Color(nsColor: .secondarySystemBackground).opacity(isHovered && !disabled ? 0.9 : 0.45)))
            .overlay(
                shape.strokeBorder(
                    Color.separatorLine.opacity(isHovered && !disabled ? 1 : 0.75),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(Pressable())
        .disabled(disabled)
        .opacity(disabled && !isBusy ? 0.6 : 1)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .accessibilityLabel("自定义尺寸")
        .accessibilityHint("输入宽高新建空白作品")
    }
}

// MARK: - Project & Template Card

private struct ProjectCard: View {
    let project: Project
    let thumbnailURL: URL
    let accessibilityHint: String
    let isBusy: Bool
    let disabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                shape
                    .fill(Color(nsColor: .secondarySystemBackground))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: thumbnailURL, contentMode: .fit, failure: AnyView(BlankBoard(width: project.width, height: project.height))) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        }
                        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                        .padding(16)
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
                            Color.separatorLine.opacity(isHovered && !disabled ? 0.95 : 0.45),
                            lineWidth: 1
                        )
                    )
                    .shadow(
                        color: .black.opacity(isHovered && !disabled ? 0.12 : 0.03),
                        radius: isHovered && !disabled ? 10 : 2,
                        y: isHovered && !disabled ? 4 : 1
                    )
                    .offset(y: isHovered && !disabled && !reduceMotion ? -2 : 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(project.updatedAt, format: .relative(presentation: .named))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .disabled(disabled)
        .opacity(disabled && !isBusy ? 0.6 : 1)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        .accessibilityHint(accessibilityHint)
    }
}

// MARK: - Placeholders & Empty States

/// A work with nothing drawn yet has no thumbnail: a white page in its
/// proportions, with its size, as the web page shows it.
private struct BlankBoard: View {
    let width: Int
    let height: Int

    var body: some View {
        GeometryReader { geo in
            let k = min(geo.size.width / CGFloat(max(width, 1)), geo.size.height / CGFloat(max(height, 1)))
            Text(verbatim: "\(width)×\(height)")
                .scaledFont(.caption, monospacedDigits: true)
                .foregroundStyle(Color.black.opacity(0.45))
                .frame(width: CGFloat(width) * k, height: CGFloat(height) * k)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("空白作品，\(width) × \(height)")
    }
}

private struct PlaceholderPresetRow: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        FlowLayout(spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                    .fill(Color(nsColor: .secondarySystemBackground))
                    .frame(width: 150 * scale, height: 132 * scale)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在读取画布尺寸")
    }
}

private struct PlaceholderCardGrid: View {
    let columns: [GridItem]
    let count: Int
    let accessibilityLabel: String

    var body: some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .aspectRatio(1, contentMode: .fit)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 100, height: 12)
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                        .frame(width: 60, height: 9)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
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

// MARK: - Small Controls

private struct ExpandButton: View {
    let expanded: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack {
            Spacer()
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(expanded ? "收起" : "展开全部")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .scaledFont(.caption, weight: .semibold)
                        .accessibilityHidden(true)
                }
                .scaledFont(.subheadline)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(nsColor: .secondarySystemBackground))
                )
                .overlay(
                    Capsule()
                        .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.separatorLine.opacity(isHovered ? 0.9 : 0.5), lineWidth: 1)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            Spacer()
        }
    }
}

private struct TrailingLinkButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.right")
                    .scaledFont(.caption, weight: .semibold)
                    .accessibilityHidden(true)
            }
            .scaledFont(.subheadline)
            .foregroundStyle(isHovered ? .primary : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
        }
        .buttonStyle(.borderless)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Custom Size Sheet

private struct CustomSizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Int, Int) -> Void

    @State private var widthText = "1080"
    @State private var heightText = "1080"
    @State private var submitted = false
    @FocusState private var focusedField: Field?

    private enum Field { case width, height }

    private var parsedWidth: Int? { Int(widthText.trimmingCharacters(in: .whitespaces)) }
    private var parsedHeight: Int? { Int(heightText.trimmingCharacters(in: .whitespaces)) }

    private var validSize: (width: Int, height: Int)? {
        guard let w = parsedWidth, let h = parsedHeight,
              (1...8000).contains(w), (1...8000).contains(h) else {
            return nil
        }
        return (w, h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text("自定义尺寸")
                    .scaledFont(.headline)
                Spacer()
                if let size = validSize {
                    RatioGlyph(width: Double(size.width), height: Double(size.height), side: 24)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                sizeField(title: "宽", text: $widthText, field: .width)
                Text("×")
                    .foregroundStyle(.secondary)
                    .frame(height: 22)
                    .accessibilityHidden(true)
                sizeField(title: "高", text: $heightText, field: .height)
            }

            Text("范围 1 – 8000 像素")
                .scaledFont(.caption)
                .foregroundStyle(validSize == nil ? Color.orange : Color.secondary)

            HStack(spacing: 8) {
                Spacer()
                Button("取消", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("新建") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(validSize == nil)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear { focusedField = .width }
    }

    private func sizeField(title: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(.subheadline)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .scaledFont(.body, monospacedDigits: true)
                .focused($focusedField, equals: field)
                .onSubmit { submit() }
        }
    }

    private func submit() {
        guard !submitted, let size = validSize else { return }
        submitted = true
        dismiss()
        onCreate(size.width, size.height)
    }
}

// MARK: - Layout & Window Helpers

private struct FlowLayout: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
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
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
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

private final class WindowRef {
    var number: Int?
}

private struct WindowFinder: NSViewRepresentable {
    let windowRef: WindowRef

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.windowRef = windowRef
        return view
    }

    func updateNSView(_ nsView: FinderView, context: Context) {
        nsView.windowRef = windowRef
    }

    final class FinderView: NSView {
        var windowRef: WindowRef?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowRef?.number = window?.windowNumber
        }
    }
}
