import AppKit
import SwiftUI

/// What `MacPlatformPreview` shows and reports back: a work's live board from
/// the editor, or a preset size with a stand-in cover from the works page.
struct PlatformPreviewSource {
    var title: String
    var canvas: CGSize?
    var platform: String
    var cover: () async throws -> URL?
    var pick: (String) -> Void
    var close: () -> Void
    var action: Action? = nil

    struct Action {
        var label: String
        var disabled: Bool
        var run: () -> Void
    }
}

extension PlatformPreviewSource {
    @MainActor
    static func editor(_ model: EditorModel) -> PlatformPreviewSource {
        let canvas: CGSize? = {
            guard let width = model.state.canvas["width"].double,
                  let height = model.state.canvas["height"].double,
                  width.isFinite, height.isFinite,
                  width > 0, height > 0 else {
                return nil
            }
            return CGSize(width: width, height: height)
        }()

        return PlatformPreviewSource(
            title: model.state.name,
            canvas: canvas,
            platform: model.state.platform,
            cover: { try await model.boardPreviewFile() },
            pick: { id in
                Task { @MainActor in
                    await model.pickPlatform(id)
                }
            },
            close: {
                Task { @MainActor in
                    guard model.state.platformPreview else { return }
                    await model.closePlatformPreview()
                }
            }
        )
    }
}

/// The native platform preview sheet, shared by the editor window and the works
/// page: loads the cover once (or draws the stand-in when nil) and places it
/// into each platform's phone screen (or all platforms side by side), mirroring
/// `PlatformPreviewSheet` and `web/PlatformPreview.tsx`.
struct MacPlatformPreview: View {
    let source: PlatformPreviewSource

    @Environment(\.dismiss) private var dismiss
    @Environment(\.interfaceScale) private var envScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue

    @State private var selectedID: String?
    @State private var pendingPlatformPick: String?
    @State private var pendingPickResetTask: Task<Void, Never>?
    @State private var scene: PreviewScene?
    @State private var showOverlays = false
    @State private var coverURL: URL?
    @State private var loadingCover = true
    @State private var coverError: String?
    @State private var loadNonce = 0
    @State private var closing = false

    private static let allPlatformsID = "all"
    private static let domesticPlatforms: [Platform] = Platform.all.filter { !$0.overseas }
    private static let overseasPlatforms: [Platform] = Platform.all.filter { $0.overseas }

    private var effectiveScale: Double {
        envScale != 1 ? envScale : InterfaceSize.from(interfaceSize).rawValue
    }

    private var uiScale: CGFloat {
        CGFloat(effectiveScale)
    }

    private var currentSelectionID: String {
        selectedID ?? Self.resolvedSelection(for: source.platform)
    }

    private var selectedPlatform: Platform? {
        guard currentSelectionID != Self.allPlatformsID else { return nil }
        return Platform.named(currentSelectionID) ?? Platform.all[0]
    }

    private var trimmedTitle: String {
        source.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sheetTitle: String {
        trimmedTitle.isEmpty ? "平台预览" : "平台预览 · \(trimmedTitle)"
    }

    private var workTitle: String {
        trimmedTitle.isEmpty ? "未命名设计" : trimmedTitle
    }

    private var coverAspect: Double {
        canvasSize.map { Double($0.width) / max(Double($0.height), 1) } ?? 3 / 4
    }

    private var canvasSize: CGSize? {
        guard let canvas = source.canvas,
              canvas.width.isFinite, canvas.height.isFinite,
              canvas.width > 0, canvas.height > 0 else {
            return nil
        }
        return canvas
    }

    private var canvasDimensionText: String? {
        guard let canvas = canvasSize else { return nil }
        return "\(Int(canvas.width.rounded())) × \(Int(canvas.height.rounded()))"
    }

    private var sidebarSelection: Binding<String?> {
        Binding(
            get: { currentSelectionID },
            set: { next in
                guard let next else { return }
                selectPlatform(next)
            }
        )
    }

    private var overlaysBinding: Binding<Bool> {
        Binding(
            get: { showOverlays },
            set: { next in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                    showOverlays = next
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HStack(spacing: 0) {
                platformSidebar
                Divider()
                detailArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, idealWidth: 980, minHeight: 660, idealHeight: 720)
        .environment(\.interfaceScale, effectiveScale)
        .onExitCommand { close() }
        .onAppear {
            let initial = Self.resolvedSelection(for: source.platform)
            selectedID = initial
            if let platform = Platform.named(initial) {
                scene = platform.scenes[0]
            } else {
                scene = nil
            }
            #if DEBUG
            showOverlays = UserDefaults.standard.bool(forKey: "DVOverlays")
            if let platform = Platform.named(initial),
               let rawScene = UserDefaults.standard.string(forKey: "DVScene"),
               let debugScene = PreviewScene(rawValue: rawScene),
               platform.scenes.contains(debugScene) {
                scene = debugScene
            }
            #endif
        }
        .onChange(of: source.platform) { _, next in
            let resolved = Self.resolvedSelection(for: next)
            if let pending = pendingPlatformPick {
                if resolved == pending {
                    pendingPlatformPick = nil
                    pendingPickResetTask?.cancel()
                    pendingPickResetTask = nil
                } else {
                    return
                }
            }
            if resolved != currentSelectionID {
                selectedID = resolved
                scene = Platform.named(resolved)?.scenes.first
            }
        }
        .task(id: loadNonce) {
            await loadCover()
        }
        .onDisappear {
            pendingPickResetTask?.cancel()
            pendingPickResetTask = nil
            cleanupCoverFile()
            if !closing {
                closing = true
                source.close()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12 * uiScale) {
            Text(sheetTitle)
                .scaledFont(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if let dimensions = canvasDimensionText {
                Text(verbatim: dimensions)
                    .scaledFont(.footnote, monospacedDigits: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            Spacer(minLength: 12 * uiScale)

            if let action = source.action {
                HStack(spacing: 8 * uiScale) {
                    Button {
                        close()
                    } label: {
                        Text("完成")
                            .scaledFont(.body, weight: .medium)
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .fixedSize()

                    Button {
                        action.run()
                    } label: {
                        Text(action.label)
                            .scaledFont(.body, weight: .medium)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(action.disabled)
                    .fixedSize()
                }
            } else {
                Button {
                    close()
                } label: {
                    Text("完成")
                        .scaledFont(.body, weight: .medium)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .fixedSize()
            }
        }
        .padding(.horizontal, 20 * uiScale)
        .padding(.vertical, 12 * uiScale)
    }

    // MARK: - Sidebar

    private var platformSidebar: some View {
        List(selection: sidebarSelection) {
            Section {
                sidebarRow(title: "全部平台", symbol: "square.grid.2x2")
                    .tag(Self.allPlatformsID)
            }

            Section {
                ForEach(Self.domesticPlatforms) { platform in
                    sidebarRow(title: platform.name, symbol: platform.symbol)
                        .tag(platform.id)
                }
            } header: {
                Text("国内平台")
                    .scaledFont(.subheadline, weight: .medium)
            }

            Section {
                ForEach(Self.overseasPlatforms) { platform in
                    sidebarRow(title: platform.name, symbol: platform.symbol)
                        .tag(platform.id)
                }
            } header: {
                Text("海外平台")
                    .scaledFont(.subheadline, weight: .medium)
            }
        }
        .listStyle(.sidebar)
        .frame(width: (204 * uiScale).rounded())
        .accessibilityLabel("平台列表")
    }

    private func sidebarRow(title: String, symbol: String) -> some View {
        Label {
            Text(title)
                .scaledFont(.body)
        } icon: {
            Image(systemName: symbol)
                .scaledFont(.body)
        }
        .lineLimit(1)
    }

    // MARK: - Detail Area

    private var detailArea: some View {
        VStack(spacing: 0) {
            if let coverError, !loadingCover {
                coverErrorBar(coverError)
            }

            if loadingCover {
                loadingView
            } else if let platform = selectedPlatform {
                singlePlatformView(platform)
            } else {
                allPlatformsView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .secondarySystemBackground))
    }

    private var loadingView: some View {
        VStack(spacing: 10 * uiScale) {
            ProgressView()
                .controlSize(.regular)
            Text("正在渲染画板预览…")
                .scaledFont(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func coverErrorBar(_ message: String) -> some View {
        HStack(spacing: 8 * uiScale) {
            Image(systemName: "exclamationmark.triangle.fill")
                .scaledFont(.callout)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text("没能渲染当前画板：\(message)（已显示占位封面）")
                .scaledFont(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8 * uiScale)

            Button {
                loadNonce += 1
            } label: {
                Text("重试")
                    .scaledFont(.footnote, weight: .medium)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 14 * uiScale)
        .padding(.vertical, 8 * uiScale)
        .background(
            RoundedRectangle(cornerRadius: 10 * uiScale, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10 * uiScale, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal, 20 * uiScale)
        .padding(.top, 12 * uiScale)
    }

    private func singlePlatformView(_ platform: Platform) -> some View {
        let currentScene = activeScene(for: platform)
        return VStack(spacing: 12 * uiScale) {
            if platform.scenes.count > 1 {
                Picker(selection: sceneBinding(for: platform)) {
                    ForEach(platform.scenes, id: \.self) { item in
                        Text(item.title)
                            .scaledFont(.callout)
                            .tag(item)
                    }
                } label: {
                    Text("位置")
                        .scaledFont(.callout)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: (260 * uiScale).rounded())
                .accessibilityLabel("预览位置")
            }

            PhoneScreen(dark: currentScene == .player) {
                PlatformScene(
                    scene: currentScene,
                    platform: platform,
                    title: workTitle,
                    cover: coverURL,
                    showOverlays: showOverlays,
                    coverAspect: coverAspect
                )
            }
            .padding(.horizontal, 24 * uiScale)
            .padding(.vertical, 6 * uiScale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: currentScene)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: platform.id)

            VStack(alignment: .leading, spacing: 8 * uiScale) {
                if currentScene.hasOverlays {
                    Toggle(isOn: overlaysBinding) {
                        Text("标出会被遮挡的地方")
                            .scaledFont(.callout)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let warning = cropWarning(for: platform, scene: currentScene) {
                    HStack(alignment: .firstTextBaseline, spacing: 6 * uiScale) {
                        Image(systemName: "crop")
                            .scaledFont(.footnote, weight: .medium)
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(warning)
                            .scaledFont(.footnote)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10 * uiScale)
                    .padding(.vertical, 6 * uiScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8 * uiScale, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                    .accessibilityElement(children: .combine)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6 * uiScale) {
                    Image(systemName: "lightbulb")
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(platform.tip)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: (520 * uiScale).rounded(), alignment: .leading)
        }
        .padding(.horizontal, 24 * uiScale)
        .padding(.vertical, 16 * uiScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var allPlatformsView: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14 * uiScale, alignment: .top), count: 4)
        return VStack(spacing: 0) {
            GeometryReader { geo in
                let availableHeight = max(geo.size.height - 40 * uiScale, 360)
                let idealPhoneHeight = min(max((availableHeight - 130 * uiScale) / 2, 170), 250)
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16 * uiScale) {
                        ForEach(Platform.all) { platform in
                            let mainScene = platform.scenes[0]
                            AllPlatformCard(
                                platform: platform,
                                scene: mainScene,
                                title: workTitle,
                                cover: coverURL,
                                showOverlays: showOverlays,
                                hasCropWarning: cropWarning(for: platform, scene: mainScene) != nil,
                                hasCanvasSize: canvasSize != nil,
                                coverAspect: coverAspect,
                                phoneHeight: idealPhoneHeight
                            ) {
                                selectPlatform(platform.id)
                            }
                        }
                    }
                    .padding(.horizontal, 22 * uiScale)
                    .padding(.vertical, 16 * uiScale)
                    .frame(minHeight: geo.size.height, alignment: .center)
                }
            }

            Divider()

            HStack(spacing: 12 * uiScale) {
                Toggle(isOn: overlaysBinding) {
                    Text("标出会被遮挡的地方")
                        .scaledFont(.callout)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Spacer(minLength: 8 * uiScale)

                Text("点按任意平台查看详细预览")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 20 * uiScale)
            .padding(.vertical, 10 * uiScale)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers & Actions

    private static func resolvedSelection(for raw: String) -> String {
        if raw == allPlatformsID { return allPlatformsID }
        if let platform = Platform.named(raw) { return platform.id }
        return Platform.all[0].id
    }

    private func activeScene(for platform: Platform) -> PreviewScene {
        if let scene, platform.scenes.contains(scene) {
            return scene
        }
        return platform.scenes[0]
    }

    private func sceneBinding(for platform: Platform) -> Binding<PreviewScene> {
        Binding(
            get: { activeScene(for: platform) },
            set: { scene = $0 }
        )
    }

    /// Said when the scene crops a noticeable part of the canvas away (mirrors `PlatformPreviewSheet`).
    private func cropWarning(for platform: Platform, scene: PreviewScene) -> String? {
        guard let canvas = canvasSize else { return nil }
        let aspect = Double(canvas.width) / max(Double(canvas.height), 1)
        let target = scene.aspect(showing: aspect)
        guard abs(aspect - target) / target > 0.06 else { return nil }
        let lost = Int(((1 - min(aspect, target) / max(aspect, target)) * 100).rounded())
        let edges = aspect > target ? "左右" : "上下"
        return "这张图的比例和\(platform.name)\(scene.title)不一样，\(edges)会被裁掉约 \(lost)%。"
    }

    private func selectPlatform(_ id: String) {
        let resolved = Self.resolvedSelection(for: id)
        let changed = resolved != currentSelectionID
        selectedID = resolved
        scene = Platform.named(resolved)?.scenes.first
        guard changed || source.platform != resolved else { return }
        pendingPlatformPick = resolved
        pendingPickResetTask?.cancel()
        pendingPickResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if pendingPlatformPick == resolved {
                pendingPlatformPick = nil
            }
        }
        source.pick(resolved)
    }

    private func loadCover() async {
        loadingCover = true
        coverError = nil
        do {
            let url = try await source.cover()
            if Task.isCancelled {
                if let url {
                    try? FileManager.default.removeItem(at: url)
                }
                return
            }
            if let previous = coverURL, previous != url {
                try? FileManager.default.removeItem(at: previous)
            }
            coverURL = url
            loadingCover = false
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            cleanupCoverFile()
            coverError = error.localizedDescription
            loadingCover = false
        }
    }

    private func cleanupCoverFile() {
        guard let url = coverURL else { return }
        coverURL = nil
        try? FileManager.default.removeItem(at: url)
    }

    private func close() {
        guard !closing else { return }
        closing = true
        source.close()
        dismiss()
    }
}

// MARK: - All-Platforms Grid Card

private struct AllPlatformCard: View {
    let platform: Platform
    let scene: PreviewScene
    let title: String
    let cover: URL?
    let showOverlays: Bool
    let hasCropWarning: Bool
    let hasCanvasSize: Bool
    let coverAspect: Double
    let phoneHeight: CGFloat
    let onSelect: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var uiScale: CGFloat {
        CGFloat(scale)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: Radius.thumb * uiScale, style: .continuous)
        Button(action: onSelect) {
            VStack(spacing: 8 * uiScale) {
                PhoneScreen(dark: scene == .player) {
                    PlatformScene(
                        scene: scene,
                        platform: platform,
                        title: title,
                        cover: cover,
                        showOverlays: showOverlays,
                        coverAspect: coverAspect
                    )
                }
                .frame(height: phoneHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .scaleEffect(isHovered && !reduceMotion ? 1.03 : 1)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isHovered)

                VStack(spacing: 2 * uiScale) {
                    HStack(alignment: .firstTextBaseline, spacing: 5 * uiScale) {
                        Text(platform.name)
                            .scaledFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text(scene.title)
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                    if hasCanvasSize {
                        Text(hasCropWarning ? "比例不同，会被裁切" : "比例合适")
                            .scaledFont(.caption)
                            .foregroundStyle(hasCropWarning ? Color.orange : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8 * uiScale)
            .padding(.vertical, 10 * uiScale)
            .background(
                cardShape.fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
            )
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("只看\(platform.name)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint("查看\(platform.name)的详细预览")
    }

    private var accessibilityTitle: String {
        var parts = [platform.name, scene.title]
        if hasCanvasSize {
            parts.append(hasCropWarning ? "比例不同，会被裁切" : "比例合适")
        }
        return parts.joined(separator: "，")
    }
}
