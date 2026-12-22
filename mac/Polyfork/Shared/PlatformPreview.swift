import SwiftUI

/// The cover as it will look on a platform: a phone screen laid out the way that
/// platform lays it out, with the cover cropped the way it crops it. The board
/// comes from the Mac, so an AI edit shows up here as soon as it lands.
struct PlatformPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// nil before there is a cover (a size picked on the home page): a stand-in shows.
    let cover: URL?
    let canvas: CGSize
    @Binding var platformID: String
    /// What to do with what is previewed, at the bottom: 用这个尺寸新建 on the home page.
    var action: PreviewAction? = nil

    @State private var scene: PreviewScene = .player
    @State private var showOverlays = false
    /// Shows the platform's app in dark appearance; the player is always dark.
    @AppStorage("preview.dark") private var darkApp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var platform: Platform { Platform.named(platformID) ?? Platform.all[0] }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                platformPicker
                if platform.scenes.count > 1 {
                    Picker(String(localized: "位置"), selection: $scene) {
                        ForEach(platform.scenes, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }

                PhoneScreen(dark: scene == .player || darkApp) {
                    PlatformScene(scene: scene, platform: platform, title: title, cover: cover, showOverlays: showOverlays,
                                  coverAspect: canvas.width / max(canvas.height, 1))
                }
                .padding(.horizontal, 40)
                .frame(maxHeight: .infinity)
                // Swipe across the phone to move to the next or previous platform.
                .gesture(
                    DragGesture(minimumDistance: 30)
                        .onEnded { value in
                            guard abs(value.translation.width) > 60,
                                  abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                            step(value.translation.width < 0 ? 1 : -1)
                        }
                )
                .accessibilityAction(named: String(localized: "下一个平台")) { step(1) }
                .accessibilityAction(named: String(localized: "上一个平台")) { step(-1) }
                .sensoryFeedback(.selection, trigger: platformID)
                .animation(.smooth(duration: 0.3), value: scene)
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: platformID)
                .animation(.smooth(duration: 0.2), value: darkApp)

                VStack(alignment: .leading, spacing: 10) {
                    if scene.hasOverlays {
                        Toggle(String(localized: "标出会被遮挡的地方"), isOn: $showOverlays.animation(.smooth(duration: 0.2)))
                    }
                    if scene != .player {
                        Toggle(String(localized: "深色模式"), isOn: $darkApp)
                    }
                    if let warning = cropWarning {
                        Label(warning, systemImage: "crop").foregroundStyle(.orange)
                    }
                    Label(platform.tip, systemImage: "lightbulb").foregroundStyle(.secondary)
                }
                .font(.footnote)
                .padding(.horizontal, 20)
                .padding(.bottom, action == nil ? 8 : 0)

                if let action {
                    Button {
                        dismiss()
                        action.run(platform)
                    } label: {
                        Label(action.title, systemImage: action.symbol)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(String(localized: "平台预览"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .frame(minWidth: 480, idealWidth: 520, minHeight: 760, idealHeight: 820)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } }
            }
            .onAppear {
                scene = platform.scenes[0]
                #if DEBUG
                showOverlays = UserDefaults.standard.bool(forKey: "DVOverlays")
                if let s = UserDefaults.standard.string(forKey: "DVScene").flatMap(PreviewScene.init(rawValue:)), platform.scenes.contains(s) { scene = s }
                #endif
            }
            .onChange(of: platformID) { scene = platform.scenes[0] }
        }
    }

    private func step(_ delta: Int) {
        let all = Platform.all
        guard let i = all.firstIndex(where: { $0.id == platformID }) else { return }
        platformID = all[(i + delta + all.count) % all.count].id
    }

    private var platformPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Platform.all) { p in
                        Button {
                            platformID = p.id
                        } label: {
                            Label(p.name, systemImage: p.symbol)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundStyle(p.id == platformID ? Color.white : Color.primary)
                                .background(Capsule().fill(p.id == platformID ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemGroupedBackground))))
                        }
                        .buttonStyle(Pressable())
                        .accessibilityAddTraits(p.id == platformID ? .isSelected : [])
                        .id(p.id)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(platformID, anchor: .center) }
            .onChange(of: platformID) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .padding(.top, 8)
    }

    /// Said when the scene crops a noticeable part of the canvas away.
    private var cropWarning: String? {
        let aspect = canvas.width / max(canvas.height, 1)
        let target = scene.aspect(showing: aspect)
        guard abs(aspect - target) / target > 0.06 else { return nil }
        let lost = Int(((1 - min(aspect, target) / max(aspect, target)) * 100).rounded())
        let edges = aspect > target ? String(localized: "左右") : String(localized: "上下")
        return String(localized: "这张图的比例和\(platform.name)\(scene.title)不一样，\(edges)会被裁掉约 \(lost)%。")
    }
}

/// The button under a preview, and what it does with the platform on show.
struct PreviewAction {
    let title: String
    let symbol: String
    let run: (Platform) -> Void
}

/// A phone-sized screen: the scene is laid out at a real phone's size, then
/// scaled to fit, so proportions match what people will see.
struct PhoneScreen<Content: View>: View {
    let dark: Bool
    @ViewBuilder var content: Content
    private let size = CGSize(width: 393, height: 852)

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / size.width, geo.size.height / size.height)
            VStack(spacing: 0) {
                StatusBar(dark: dark)
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: size.width, height: size.height)
            .background(dark ? Color.black : Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 54, style: .continuous))
            // Clipping hides what spills out but leaves it tappable: a cover filled
            // into a short slot reached up over the platform buttons.
            .contentShape(RoundedRectangle(cornerRadius: 54, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 54, style: .continuous).strokeBorder(Color.separatorLine, lineWidth: 2))
            .scaleEffect(scale)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(393 / 852, contentMode: .fit)
        .shadow(color: .black.opacity(0.15), radius: 20, y: 8)
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "手机预览"))
    }
}

private struct StatusBar: View {
    let dark: Bool
    var body: some View {
        HStack {
            Text("9:41").font(.system(size: 16, weight: .semibold))
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "battery.100")
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 34)
        .frame(height: 54)
        .foregroundStyle(dark ? .white : .black)
        .accessibilityHidden(true)
    }
}

/// The cover cropped to `aspect`, centred, the way platforms crop.
private struct Cover: View {
    let url: URL?
    let aspect: Double
    var corner: CGFloat = 0

    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { CoverImage(url: url) }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .accessibilityLabel(String(localized: "你的封面"))
    }
}

/// The cover itself, or a stand-in when there is none yet.
private struct CoverImage: View {
    let url: URL?
    var dark = false

    var body: some View {
        if let url {
            RemoteImage(url: url, contentMode: .fill, cached: false) { ProgressView().tint(dark ? .white : nil) }
        } else {
            ZStack {
                LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.accentColor.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(String(localized: "你的封面"))
                    .font(.headline)
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .padding(6)
            }
        }
    }
}

/// Grey stand-ins for other people's posts and for text.
private struct Filler: View {
    var aspect: Double
    var corner: CGFloat = 0
    var shade = 0
    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color(shade % 2 == 0 ? .systemGray5 : .systemGray4))
            .aspectRatio(aspect, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

private struct TextBar: View {
    var width: CGFloat
    var height: CGFloat = 10
    var body: some View {
        Capsule().fill(Color(.systemGray5)).frame(width: width, height: height).accessibilityHidden(true)
    }
}

/// Marks a region that interface chrome covers.
private struct Covered: View {
    var label: String
    var body: some View {
        Rectangle()
            .fill(Color.red.opacity(0.28))
            .overlay(Rectangle().strokeBorder(Color.red, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .overlay(alignment: .topLeading) {
                Text(label).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }
            .accessibilityLabel(String(localized: "会被遮挡：\(label)"))
    }
}

struct PlatformScene: View {
    let scene: PreviewScene
    let platform: Platform
    let title: String
    let cover: URL?
    let showOverlays: Bool
    /// The cover's width over its height, for the scenes that follow it.
    var coverAspect: Double = 3 / 4

    var body: some View {
        switch scene {
        case .player: player
        case .profileGrid: profileGrid
        case .waterfall: waterfall
        case .videoGrid: videoGrid
        case .videoFeed: videoFeed
        case .article: article
        }
    }

    // MARK: Full-screen vertical video (抖音, TikTok, 视频号, Reels)

    private var player: some View {
        ZStack {
            Color.black
            // In an overlay, so the picture's own size never widens the screen.
            Color.clear
                .overlay { CoverImage(url: cover, dark: true) }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(spacing: 0) {
                HStack(spacing: 22) {
                    Text(platform.overseas ? "Following" : String(localized: "关注")).opacity(0.7)
                    Text(platform.overseas ? "For You" : String(localized: "推荐")).fontWeight(.bold)
                }
                .font(.system(size: 17))
                .padding(.top, 6)
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "@我的账号")).font(.system(size: 16, weight: .bold))
                        Text(title).font(.system(size: 15)).lineLimit(2)
                        Label(String(localized: "原声 · 我的账号"), systemImage: "music.note").font(.system(size: 13))
                    }
                    Spacer(minLength: 16)
                    VStack(spacing: 20) {
                        Circle().fill(Color(.systemGray3)).frame(width: 46, height: 46).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        RailButton(symbol: "heart.fill", count: String(localized: "12.3万"))
                        RailButton(symbol: "ellipsis.bubble.fill", count: "1024")
                        RailButton(symbol: "bookmark.fill", count: "3562")
                        RailButton(symbol: "arrowshape.turn.up.right.fill", count: String(localized: "分享"))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 74)
            }
            .foregroundStyle(.white)
            if showOverlays {
                GeometryReader { g in
                    Covered(label: String(localized: "右侧按钮")).frame(width: 76, height: g.size.height * 0.48).position(x: g.size.width - 38, y: g.size.height * 0.62)
                    Covered(label: String(localized: "账号和文案")).frame(width: g.size.width - 90, height: 150).position(x: (g.size.width - 90) / 2, y: g.size.height - 125)
                    Covered(label: String(localized: "顶部标签")).frame(width: g.size.width, height: 44).position(x: g.size.width / 2, y: 22)
                }
            }
            VStack { Spacer(); TabBarStrip(dark: true) }
        }
    }

    // MARK: Profile grid (抖音, TikTok, Instagram)

    private var profileGrid: some View {
        ScrollView {
            VStack(spacing: 14) {
                Circle().fill(Color(.systemGray4)).frame(width: 84, height: 84).padding(.top, 10)
                Text(String(localized: "我的账号")).font(.system(size: 18, weight: .bold))
                HStack(spacing: 30) {
                    Stat(value: "128", label: platform.overseas ? "Following" : String(localized: "关注"))
                    Stat(value: String(localized: "3.2万"), label: platform.overseas ? "Followers" : String(localized: "粉丝"))
                    Stat(value: String(localized: "45.6万"), label: platform.overseas ? "Likes" : String(localized: "获赞"))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    Cover(url: cover, aspect: 3 / 4)
                        .overlay(alignment: .bottomLeading) { Views(count: String(localized: "1.2万")).padding(6) }
                        .overlay {
                            if showOverlays {
                                VStack { Spacer(); Covered(label: String(localized: "播放量")).frame(height: 30) }
                            }
                        }
                    ForEach(0..<11, id: \.self) { i in
                        Filler(aspect: 3 / 4, shade: i).overlay(alignment: .bottomLeading) { Views(count: String(localized: "\(3 + i * 7)千")).padding(6) }
                    }
                }
            }
        }
        .scrollDisabled(true)
    }

    // MARK: Two-column waterfall (小红书)

    private var waterfall: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                Text(String(localized: "关注")).foregroundStyle(.secondary)
                Text(String(localized: "发现")).fontWeight(.bold)
                Text(String(localized: "附近")).foregroundStyle(.secondary)
            }
            .font(.system(size: 17))
            .padding(.vertical, 10)
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 6) {
                    NoteCard(title: title, likes: "1024") { Cover(url: cover, aspect: PreviewScene.waterfall.aspect(showing: coverAspect)) }
                    NoteCard(title: nil, likes: "88") { Filler(aspect: 1, shade: 1) }
                }
                VStack(spacing: 6) {
                    NoteCard(title: nil, likes: "356") { Filler(aspect: 4 / 3, shade: 0) }
                    NoteCard(title: nil, likes: String(localized: "2.1万")) { Filler(aspect: 3 / 4, shade: 1) }
                }
            }
            .padding(.horizontal, 6)
            Spacer(minLength: 0)
        }
        .background(Color(.systemGray6))
    }

    // MARK: Two-column video grid (B站)

    private var videoGrid: some View {
        VStack(spacing: 0) {
            HStack(spacing: 22) {
                Text(String(localized: "直播")).foregroundStyle(.secondary)
                Text(String(localized: "推荐")).fontWeight(.bold)
                Text(String(localized: "热门")).foregroundStyle(.secondary)
                Text(String(localized: "动画")).foregroundStyle(.secondary)
            }
            .font(.system(size: 16))
            .padding(.vertical, 10)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 10) {
                VideoCard(title: title, owner: String(localized: "我的账号")) {
                    Cover(url: cover, aspect: 16 / 9)
                        .overlay(alignment: .bottom) { StatsStrip(left: String(localized: "1.2万  356"), right: "12:34") }
                        .overlay {
                            if showOverlays { VStack { Spacer(); Covered(label: String(localized: "播放量和时长")).frame(height: 30) } }
                        }
                }
                ForEach(0..<5, id: \.self) { i in
                    VideoCard(title: nil, owner: nil) {
                        Filler(aspect: 16 / 9, shade: i).overlay(alignment: .bottom) { StatsStrip(left: String(localized: "\(i + 2).3万"), right: "0\(i + 3):2\(i)") }
                    }
                }
            }
            .padding(.horizontal, 8)
            Spacer(minLength: 0)
        }
        .background(Color(.systemGray6))
    }

    // MARK: Single-column video feed (YouTube)

    private var videoFeed: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach([String(localized: "全部"), String(localized: "音乐"), String(localized: "游戏"), String(localized: "直播")], id: \.self) { chip in
                    Text(chip).font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(chip == String(localized: "全部") ? Color.primary : Color(.systemGray6)))
                        .foregroundStyle(chip == String(localized: "全部") ? Color(.systemBackground) : .primary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            FeedItem(title: title, meta: String(localized: "我的频道 · 1.2万次观看 · 3天前")) {
                Cover(url: cover, aspect: 16 / 9)
                    .overlay(alignment: .bottomTrailing) { Duration(text: "12:34").padding(8) }
                    .overlay {
                        if showOverlays {
                            GeometryReader { g in
                                Covered(label: String(localized: "时长")).frame(width: 72, height: 34).position(x: g.size.width - 36, y: g.size.height - 17)
                            }
                        }
                    }
            }
            FeedItem(title: nil, meta: nil) { Filler(aspect: 16 / 9, shade: 1) }
            Spacer(minLength: 0)
        }
    }

    // MARK: Subscription message (公众号)

    private var article: some View {
        VStack(spacing: 12) {
            Text(String(localized: "昨天 20:30")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 14)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Circle().fill(Color(.systemGray4)).frame(width: 26, height: 26)
                    Text(String(localized: "我的公众号")).font(.system(size: 14, weight: .medium))
                }
                .padding(12)
                Cover(url: cover, aspect: 900 / 383)
                Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(2).padding(12)
                Divider().padding(.leading, 12)
                ForEach(0..<2, id: \.self) { i in
                    HStack {
                        VStack(alignment: .leading, spacing: 6) { TextBar(width: 190); TextBar(width: 120) }
                        Spacer()
                        Filler(aspect: 1, corner: 4, shade: i).frame(width: 52)
                    }
                    .padding(12)
                }
            }
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 14)
            Spacer(minLength: 0)
        }
        .background(Color(.systemGray6))
    }
}

private struct RailButton: View {
    let symbol: String
    let count: String
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 30)).shadow(radius: 2)
            Text(count).font(.system(size: 12, weight: .semibold))
        }
    }
}

private struct TabBarStrip: View {
    let dark: Bool
    var body: some View {
        HStack {
            ForEach(["house.fill", "magnifyingglass", "plus.app", "envelope", "person"], id: \.self) { s in
                Image(systemName: s).font(.system(size: 22)).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(dark ? .white : .primary)
        .padding(.top, 10)
        .padding(.bottom, 26)
        .background(dark ? Color.black : Color(.systemBackground))
    }
}

private struct Stat: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 16, weight: .bold))
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private struct Views: View {
    let count: String
    var body: some View {
        Label(count, systemImage: "play").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).shadow(radius: 2)
    }
}

private struct Duration: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
    }
}

private struct StatsStrip: View {
    let left: String
    let right: String
    var body: some View {
        HStack {
            Label(left, systemImage: "play.rectangle")
            Spacer()
            Text(right).monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
    }
}

private struct NoteCard<Image: View>: View {
    let title: String?
    let likes: String
    @ViewBuilder var image: Image
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            image
            Group {
                if let title { Text(title).font(.system(size: 13, weight: .medium)).lineLimit(2) } else { TextBar(width: 120, height: 9) }
            }
            .padding(.horizontal, 8)
            HStack(spacing: 5) {
                Circle().fill(Color(.systemGray4)).frame(width: 16, height: 16)
                Text(title == nil ? String(localized: "用户") : String(localized: "我的账号")).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Label(likes, systemImage: "heart").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct VideoCard<Image: View>: View {
    let title: String?
    let owner: String?
    @ViewBuilder var image: Image
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            image
            Group {
                if let title { Text(title).font(.system(size: 13)).lineLimit(2) } else { TextBar(width: 130, height: 9) }
                if let owner { Text("UP · \(owner)").font(.system(size: 11)).foregroundStyle(.secondary) } else { TextBar(width: 70, height: 8) }
            }
            .padding(.horizontal, 6)
            Spacer(minLength: 4)
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct FeedItem<Image: View>: View {
    let title: String?
    let meta: String?
    @ViewBuilder var image: Image
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            image
            HStack(alignment: .top, spacing: 12) {
                Circle().fill(Color(.systemGray4)).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 4) {
                    if let title { Text(title).font(.system(size: 15, weight: .medium)).lineLimit(2) } else { TextBar(width: 230) }
                    if let meta { Text(meta).font(.system(size: 12)).foregroundStyle(.secondary) } else { TextBar(width: 150, height: 8) }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 18)
    }
}
