import SwiftUI

/// Where a cover ends up, and how that place shows it. Sizes come from the Mac
/// (`/api/canvas-presets`); this only groups them and says how to preview them.
struct Platform: Identifiable, Hashable {
    let id: String
    let name: String
    let overseas: Bool
    let symbol: String
    let presets: [String]
    let scenes: [PreviewScene]
    let tip: String

    static let all: [Platform] = [
        Platform(id: "douyin", name: String(localized: "抖音"), overseas: false, symbol: "music.note", presets: ["douyin-3-4"], scenes: [.profileGrid],
                 tip: String(localized: "封面在主页按 3:4 显示，左下角会盖上播放量，别把字放在底边。")),
        Platform(id: "xhs", name: String(localized: "小红书"), overseas: false, symbol: "book.closed", presets: ["xhs-3-4", "xhs-1-1", "xhs-4-3"], scenes: [.waterfall],
                 tip: String(localized: "发现页是两列小卡片，标题字要大到手机上一眼能读。")),
        Platform(id: "bili", name: String(localized: "B站"), overseas: false, symbol: "tv", presets: ["bili-16-9"], scenes: [.videoGrid],
                 tip: String(localized: "左下角会盖上播放量，右下角会盖上时长，别把字放在底边。")),
        Platform(id: "channels", name: String(localized: "视频号"), overseas: false, symbol: "video", presets: ["wx-9-16"], scenes: [.player],
                 tip: String(localized: "右侧和底部会盖上按钮和文案，重点放在画面中上部。")),
        Platform(id: "mp", name: String(localized: "公众号"), overseas: false, symbol: "doc.richtext", presets: ["mp-900-383"], scenes: [.article],
                 tip: String(localized: "头图很扁，只放一个主体和一句短标题。")),
        Platform(id: "youtube", name: "YouTube", overseas: true, symbol: "play.rectangle", presets: ["yt-16-9"], scenes: [.videoFeed],
                 tip: String(localized: "右下角会盖上视频时长；缩略图在手机上很小，字要少而大。")),
        Platform(id: "tiktok", name: "TikTok", overseas: true, symbol: "music.note.list", presets: ["tiktok-9-16"], scenes: [.player, .profileGrid],
                 tip: String(localized: "主页网格只显示中间约 3:4 的部分，右侧按钮会盖住画面右边。")),
        Platform(id: "instagram", name: "Instagram", overseas: true, symbol: "camera", presets: ["ig-reels-9-16", "ig-4-5"], scenes: [.profileGrid, .player],
                 tip: String(localized: "主页网格统一裁成 3:4，Reels 上下会被裁掉一截。")),
    ]

    static func named(_ id: String?) -> Platform? { all.first { $0.id == id } }

    /// The platform a canvas was most likely made for, by preset size.
    static func guess(width: Double, height: Double, presets: [CanvasPreset]) -> Platform {
        let aspect = width / max(height, 1)
        func match(_ fits: (CanvasPreset) -> Bool) -> Platform? {
            all.first { platform in presets.contains { platform.presets.contains($0.key) && fits($0) } }
        }
        // The exact size first: 抖音 and 小红书 covers are both 3:4, at different sizes.
        if let exact = match({ Double($0.width) == width && Double($0.height) == height }) { return exact }
        if abs(aspect - 3 / 4) < 0.02 { return named("xhs")! }
        return match { abs(Double($0.width) / Double($0.height) - aspect) < 0.02 }
            ?? (aspect >= 1.2 ? named("youtube")! : aspect <= 0.7 ? named("channels")! : named("xhs")!)
    }
}

/// The places a platform shows a cover; each is drawn by `PlatformPreview`.
enum PreviewScene: String, Hashable {
    case player, profileGrid, waterfall, videoGrid, videoFeed, article

    var title: String {
        switch self {
        case .player: String(localized: "播放页")
        case .profileGrid: String(localized: "个人主页")
        case .waterfall: String(localized: "发现页")
        case .videoGrid, .videoFeed: String(localized: "首页推荐")
        case .article: String(localized: "订阅消息")
        }
    }

    /// The shape the scene crops a cover to.
    var aspect: Double {
        switch self {
        case .player: 9 / 16
        case .profileGrid, .waterfall: 3 / 4
        case .videoGrid, .videoFeed: 16 / 9
        case .article: 900 / 383
        }
    }

    /// The shape the scene shows a cover of these proportions in: 小红书's
    /// notes keep the cover's own from 3:4 to 4:3.
    func aspect(showing cover: Double) -> Double {
        self == .waterfall ? min(max(cover, 3 / 4), 4 / 3) : aspect
    }

    /// Whether interface chrome sits on top of the cover.
    var hasOverlays: Bool { self != .article && self != .waterfall }
}

extension CanvasPreset {
    /// "YouTube 缩略图 16:9" → "YouTube 缩略图".
    var shortName: String {
        // The Mac sends the Chinese name; the app's strings carry its translations.
        let name = Bundle.main.localizedString(forKey: self.name, value: self.name, table: nil)
        let trimmed = name.replacingOccurrences(of: #"\s*[\d.]+\s*:\s*[\d.]+\s*$"#, with: "", options: .regularExpression)
        return trimmed.isEmpty ? name : trimmed
    }

    var ratio: String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(width, height)
        let (a, b) = (width / g, height / g)
        return a <= 32 && b <= 32 ? "\(a):\(b)" : String(format: "%.2f:1", Double(width) / Double(height))
    }
}

/// A small outline in the canvas's own proportions.
struct RatioGlyph: View {
    let width: Double
    let height: Double
    var side: CGFloat = 30

    var body: some View {
        let scale = side / max(width, height)
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: 1.5)
            .frame(width: max(width * scale, 6), height: max(height * scale, 6))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

#if os(iOS)
/// New work: a template from the Mac's library, or a blank canvas at the size
/// a platform asks for.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let onCreated: (Project, Platform?) -> Void

    @State private var presets: [CanvasPreset] = []
    @State private var templates: [Project] = []
    @State private var busy: String?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if !templates.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(templates) { template in
                                    Button { Task { await use(template) } } label: { TemplateTile(template: template) }
                                        .buttonStyle(Pressable())
                                        .disabled(busy != nil)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } header: {
                        Text(String(localized: "我的模板"))
                    } footer: {
                        Text(String(localized: "复制一份成为新作品，模板本身不会被改动。"))
                    }
                }

                ForEach([false, true], id: \.self) { overseas in
                    Section(overseas ? String(localized: "海外平台") : String(localized: "国内平台")) {
                        ForEach(Platform.all.filter { $0.overseas == overseas }) { platform in
                            ForEach(platform.presets.compactMap { key in presets.first { $0.key == key } }) { preset in
                                Button { Task { await create(preset, platform) } } label: { PresetRow(preset: preset, busy: busy == preset.key) }
                                    .tint(.primary)
                                    .disabled(busy != nil)
                            }
                        }
                    }
                }

                if !otherPresets.isEmpty {
                    Section(String(localized: "其他尺寸")) {
                        ForEach(otherPresets) { preset in
                            Button { Task { await create(preset, nil) } } label: { PresetRow(preset: preset, busy: busy == preset.key) }
                                .tint(.primary)
                                .disabled(busy != nil)
                        }
                    }
                }

                Section {
                } footer: {
                    Text(String(localized: "尺寸按各平台目前推荐的规格。平台规则会调整，发布前以平台的上传提示为准。"))
                }
            }
            .overlay {
                if loading && presets.isEmpty {
                    ProgressView()
                } else if let error, presets.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "读不到尺寸"), systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: {
                        Button(String(localized: "重试")) { Task { await load() } }.buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle(String(localized: "新建作品"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { dismiss() } }
            }
            .alert(String(localized: "没能新建"), isPresented: Binding(get: { error != nil && !presets.isEmpty }, set: { if !$0 { error = nil } })) {
                Button(String(localized: "好")) { error = nil }
            } message: { Text(error ?? "") }
            .task { await load() }
        }
    }

    private var otherPresets: [CanvasPreset] {
        let known = Set(Platform.all.flatMap(\.presets))
        return presets.filter { !known.contains($0.key) }
    }

    private func load() async {
        guard let api = app.api else { return }
        loading = true
        defer { loading = false }
        do {
            async let p = api.presets()
            async let t = api.templates()
            presets = try await p
            templates = (try? await t) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func create(_ preset: CanvasPreset, _ platform: Platform?) async {
        guard let api = app.api else { return }
        busy = preset.key
        defer { busy = nil }
        do {
            let project = try await api.createProject(preset: preset, name: preset.shortName)
            dismiss()
            onCreated(project, platform)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func use(_ template: Project) async {
        guard let api = app.api else { return }
        busy = template.id
        defer { busy = nil }
        do {
            let project = try await api.useTemplate(template)
            dismiss()
            onCreated(project, nil)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct PresetRow: View {
    let preset: CanvasPreset
    let busy: Bool

    var body: some View {
        HStack(spacing: 14) {
            RatioGlyph(width: Double(preset.width), height: Double(preset.height))
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.shortName).foregroundStyle(Color.primary)
                Text(verbatim: "\(preset.width) × \(preset.height) · \(preset.ratio)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            if busy { ProgressView() }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "新建这个尺寸的空白作品"))
    }
}

private struct TemplateTile: View {
    @Environment(AppModel.self) private var app
    let template: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color(.secondarySystemBackground)
                .frame(width: 104, height: 104)
                .overlay {
                    if let api = app.api {
                        RemoteImage(url: api.thumbnailURL(template)) { ProgressView() }.padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
            // Two lines, so a long name (or the largest text sizes) still reads.
            Text(template.name)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2, reservesSpace: false)
                .multilineTextAlignment(.leading)
                .frame(width: 104, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "用这个模板新建作品"))
    }
}
#endif
