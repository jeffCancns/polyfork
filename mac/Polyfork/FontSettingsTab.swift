import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 设置 › 字体: the fonts Polyfork offers, on the Mac that runs it. Add your own
/// .ttf / .otf files, star the ones you use so they lead the font picker, and
/// hide the ones you never put on a cover. Shares its list with the picker in
/// the text properties, so a change here shows there at once.
struct FontSettingsTab: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all, favorites, hidden, added
        var id: Self { self }
        var title: String {
            switch self {
            case .all: String(localized: "全部")
            case .favorites: String(localized: "已收藏")
            case .hidden: String(localized: "已隐藏")
            case .added: String(localized: "我添加的")
            }
        }
    }

    private enum Note: Equatable {
        case working(String)
        case done(String)
        case failed(String)
    }

    /// The server takes font files up to this size (`maxAssetBytes`).
    private static let maxBytes = 32 << 20
    private static let fontTypes: [UTType] = ["ttf", "otf"].compactMap { UTType(filenameExtension: $0) }

    private var server = Server.shared
    private var store = FontListStore.shared
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var importing = false
    @State private var adding = false
    @State private var rescanning = false
    @State private var dropTargeted = false
    @State private var note: Note?

    private var shown: [FontInfo] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let matching = store.fonts.filter { font in
            switch filter {
            case .all: break
            case .favorites: guard font.isFavorite else { return false }
            case .hidden: guard font.isHidden else { return false }
            case .added: guard font.source == "user" else { return false }
            }
            guard !q.isEmpty else { return true }
            return font.family.localizedCaseInsensitiveContains(q)
                || (font.aliases ?? []).contains { $0.localizedCaseInsensitiveContains(q) }
        }
        // Starred first, hidden last; the server's order within each.
        func rank(_ font: FontInfo) -> Int { font.isFavorite ? 0 : font.isHidden ? 2 : 1 }
        return matching.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("显示", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 8)
                TextField("搜索字体", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }

            list
                .frame(height: 340)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(dropTargeted ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: dropTargeted ? 2 : 1)
                }
                .dropDestination(for: URL.self) { urls, _ in
                    let fonts = urls.filter { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
                    guard !fonts.isEmpty else { return false }
                    add(fonts)
                    return true
                } isTargeted: { dropTargeted = $0 }

            HStack(spacing: 8) {
                Button("添加字体…") { importing = true }
                    .disabled(server.baseURL == nil || adding)
                Button("重新扫描") { Task { await rescan() } }
                    .disabled(server.baseURL == nil || rescanning || adding)
                    .help("读一遍这台 Mac 的字体文件夹，刚装的字体就会出现")
                Spacer(minLength: 8)
                noteView
            }

            Text("可以添加 .ttf 或 .otf 文件，每个不超过 32 MB，也可以把文件拖到列表上。添加的字体存在这台 Mac 的 Polyfork 数据里，编辑器和 AI 都能用。收藏的字体排在字体选择器最前面，隐藏的不会出现在选择器里。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 520)
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.fontTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty { add(urls) }
        }
        .task(id: server.baseURL) {
            guard let base = server.baseURL else { return }
            await store.load(base: base, open: true)
        }
    }

    @ViewBuilder
    private var list: some View {
        if server.baseURL == nil {
            placeholder("Polyfork 服务还没启动", systemImage: "bolt.horizontal.circle", detail: "服务启动后这里会列出字体。")
        } else if store.loading && store.fonts.isEmpty {
            ProgressView("正在读取字体…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
        } else if shown.isEmpty {
            emptyState
        } else {
            List(shown) { font in
                FontSettingsRow(
                    font: font,
                    preview: store.previewFont(family: font.family, aliases: font.aliases, size: 15),
                    onFavorite: { Task { await setPref(font, favorite: !font.isFavorite) } },
                    onHide: { Task { await setPref(font, hidden: !font.isHidden) } }
                )
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            placeholder("没有找到「\(query)」", systemImage: "magnifyingglass", detail: "中文名和英文名都能搜。")
        } else {
            switch filter {
            case .all:
                placeholder("没有读到字体", systemImage: "textformat", detail: "点「重新扫描」再试一次。")
            case .favorites:
                placeholder("还没有收藏的字体", systemImage: "star", detail: "点字体右边的星标收藏，它会排在字体选择器最前面。")
            case .hidden:
                placeholder("没有隐藏的字体", systemImage: "eye.slash", detail: "用不上的字体可以隐藏，字体选择器里就不会再出现。")
            case .added:
                placeholder("还没有添加字体", systemImage: "plus.circle", detail: "点「添加字体…」，或者把 .ttf、.otf 文件拖到这里。")
            }
        }
    }

    private func placeholder(_ title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(detail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var noteView: some View {
        switch note {
        case .working(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .done(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
                .lineLimit(1)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .lineLimit(2)
                .help(text)
        case nil:
            EmptyView()
        }
    }

    // MARK: Actions

    private func setPref(_ font: FontInfo, favorite: Bool? = nil, hidden: Bool? = nil) async {
        guard let base = server.baseURL else { return }
        if let error = await store.setPref(base: base, family: font.family, favorite: favorite, hidden: hidden) {
            note = .failed(error)
        }
    }

    private func rescan() async {
        guard let base = server.baseURL else { return }
        rescanning = true
        note = .working(String(localized: "正在扫描…"))
        let error = await store.rescan(base: base)
        rescanning = false
        note = error.map { .failed($0) } ?? .done(String(localized: "共 \(store.fonts.count) 个字体"))
    }

    private func add(_ urls: [URL]) {
        guard let base = server.baseURL, !adding else { return }
        adding = true
        Task {
            var added: [String] = []
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                note = .working(urls.count > 1 ? String(localized: "正在添加 \(index + 1)/\(urls.count)") : String(localized: "正在添加…"))
                if let problem = Self.problem(with: url) {
                    failures.append(problem)
                    continue
                }
                do {
                    added.append(try await store.upload(base: base, file: url))
                } catch {
                    failures.append(Self.explain(error, file: url))
                }
            }
            adding = false
            // Show what was added. A family the Mac already has stays listed as
            // a system font, so search for it rather than switch to 我添加的.
            if let last = added.last {
                filter = .all
                query = added.count == 1 ? last : ""
            }
            if let first = failures.first {
                let rest = failures.count > 1 ? String(localized: "（另有 \(failures.count - 1) 个没加上）") : ""
                note = .failed(added.isEmpty ? first + rest : String(localized: "已添加 \(added.count) 个；\(first)\(rest)"))
            } else if added.count == 1 {
                note = .done(String(localized: "已添加「\(added[0])」"))
            } else if !added.isEmpty {
                note = .done(String(localized: "已添加 \(added.count) 个字体"))
            }
        }
    }

    /// What is wrong with a file before it is sent, in words for the person adding it.
    private static func problem(with url: URL) -> String? {
        let name = url.lastPathComponent
        switch url.pathExtension.lowercased() {
        case "ttf", "otf": break
        case "ttc": return String(localized: "「\(name)」是字体合集，要先拆成单个 .ttf 或 .otf")
        default: return String(localized: "「\(name)」不是 .ttf 或 .otf 字体")
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > maxBytes { return String(localized: "「\(name)」超过 32 MB") }
        return nil
    }

    /// The server answers in English for scripts; say the common cases plainly.
    private static func explain(_ error: Error, file url: URL) -> String {
        let name = url.lastPathComponent
        let message = error.localizedDescription
        if message.contains("collection") { return String(localized: "「\(name)」是字体合集，要先拆成单个 .ttf 或 .otf") }
        if message.contains("family name") { return String(localized: "读不出「\(name)」的字体名，文件可能损坏了") }
        if message.contains("32 MB") { return String(localized: "「\(name)」超过 32 MB") }
        if message.contains(".ttf and .otf") { return String(localized: "「\(name)」不是 .ttf 或 .otf 字体") }
        return String(localized: "「\(name)」没加上：\(message)")
    }
}

/// One family: its name set in itself, its other name below, and the star and eye.
private struct FontSettingsRow: View {
    let font: FontInfo
    let preview: Font?
    let onFavorite: () -> Void
    let onHide: () -> Void

    private var title: String { chineseName(of: font) ?? font.family }
    private var subtitle: String {
        var parts: [String] = []
        if title != font.family { parts.append(font.family) }
        if font.source == "user" { parts.append(String(localized: "我添加的")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(preview ?? .system(size: 15))
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .opacity(font.isHidden ? 0.45 : 1)
            Spacer(minLength: 8)
            Button(action: onFavorite) {
                Image(systemName: font.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(font.isFavorite ? Color.yellow : Color.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help(font.isFavorite ? "取消收藏" : "收藏：排在字体选择器最前面")
            .accessibilityLabel(font.isFavorite ? String(localized: "取消收藏\(title)") : String(localized: "收藏\(title)"))
            Button(action: onHide) {
                Image(systemName: font.isHidden ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help(font.isHidden ? "在字体选择器里显示" : "在字体选择器里隐藏")
            .accessibilityLabel(font.isHidden ? String(localized: "显示\(title)") : String(localized: "隐藏\(title)"))
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button(font.isFavorite ? "取消收藏" : "收藏", action: onFavorite)
            Button(font.isHidden ? "在字体选择器里显示" : "在字体选择器里隐藏", action: onHide)
            Divider()
            Button("拷贝字体名称") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(font.family, forType: .string)
            }
        }
    }
}
