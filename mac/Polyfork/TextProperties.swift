#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreText
import Observation
import SwiftUI

/// The text-layer sections of the native properties inspector, mirroring
/// `TextSections` in `web/Properties.tsx`.
struct TextProperties: View {
    let model: EditorModel
    let layer: JSONValue

    @Environment(\.interfaceScale) private var scale

    private var layerID: String { layer["id"].string ?? "" }
    private var sourceText: String { layer["text"].string ?? "" }
    private var style: JSONValue { layer["style"] }
    private var readOnly: Bool { model.state.viewOnly }

    private var fontFamily: String { style["fontFamily"].string ?? "" }
    private var fontSize: Double { jsonDouble(style["fontSize"]) ?? 48 }
    private var lineHeight: Double { jsonDouble(style["lineHeight"]) ?? 1.2 }
    private var letterSpacing: Double { letterSpacingPx(style) }
    private var fontWeight: String { normalizedFontWeight(style["fontWeight"]) }
    private var isItalic: Bool { style["fontStyle"].string == "italic" }
    private var isUnderlined: Bool { style["underline"].bool == true }
    private var isStruckThrough: Bool { style["linethrough"].bool == true }
    private var textAlign: String {
        switch style["textAlign"].string {
        case "center": "center"
        case "right": "right"
        default: "left"
        }
    }

    private var fillColor: String { nonEmptyColor(style["fill"].string) ?? "#000000" }
    private var textBackgroundColor: String? { nonEmptyColor(style["textBackgroundColor"].string) }
    private var backgroundPadding: (x: Double, y: Double) { textBackgroundPadding(style) }
    private var stroke: ParsedStroke {
        parseStroke(style["stroke"].string, fallbackWidth: jsonDouble(style["strokeWidth"]))
    }
    private var paintFirst: Bool { style["paintFirst"].bool == true }
    private var shadowValue: String? { nonEmptyString(style["shadow"].string) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            textSection
            warpSection
            colorSection
            presetsSection
            strokeAndShadowSection
        }
        .disabled(readOnly)
    }

    // MARK: - 文字

    private var textSection: some View {
        InspectorSection(String(localized: "文字")) {
            TextContentEditor(
                layerID: layerID,
                sourceText: sourceText,
                disabled: readOnly
            ) { targetID, newText in
                run(["type": "setText", "id": targetID, "text": newText])
            }

            FontPickerField(
                model: model,
                layerID: layerID,
                value: fontFamily,
                readOnly: readOnly
            ) { nextFamily in
                guard nextFamily != fontFamily else { return }
                patch(["fontFamily": nextFamily])
            }

            HStack(spacing: 8 * scale) {
                InspectorNumberField(
                    String(localized: "字号"),
                    value: fontSize,
                    min: 1,
                    onPreview: { preview("fontSize", $0) },
                    onCommit: { next in
                        guard !nearlyEqual(next, fontSize) else { return }
                        patch(["fontSize": next])
                    }
                )

                InspectorNumberField(
                    String(localized: "行高"),
                    value: lineHeight,
                    min: 0.5,
                    max: 4,
                    step: 0.05,
                    onPreview: { preview("lineHeight", $0) },
                    onCommit: { next in
                        guard !nearlyEqual(next, lineHeight) else { return }
                        patch(["lineHeight": next])
                    }
                )
            }

            InspectorNumberField(
                String(localized: "字距"),
                value: letterSpacing,
                suffix: "px",
                onPreview: { preview("letterSpacing", $0) },
                onCommit: { next in
                    guard !nearlyEqual(next, letterSpacing) else { return }
                    patch(["letterSpacing": next])
                }
            )

            InspectorSegmented(
                "",
                selection: fontWeight,
                options: [
                    ("300", String(localized: "细")),
                    ("400", String(localized: "常规")),
                    ("700", String(localized: "粗")),
                    ("900", String(localized: "黑")),
                ]
            ) { next in
                guard next != fontWeight else { return }
                patch(["fontWeight": next])
            }

            HStack(spacing: 6 * scale) {
                styleToggle(String(localized: "斜体"), isOn: isItalic) { on in
                    guard on != isItalic else { return }
                    patch(["fontStyle": on ? "italic" : "normal"])
                }
                styleToggle(String(localized: "下划线"), isOn: isUnderlined) { on in
                    guard on != isUnderlined else { return }
                    patch(["underline": on])
                }
                styleToggle(String(localized: "删除线"), isOn: isStruckThrough) { on in
                    guard on != isStruckThrough else { return }
                    patch(["linethrough": on])
                }
            }

            Picker("", selection: textAlignBinding) {
                Image(systemName: "text.alignleft")
                    .accessibilityLabel(String(localized: "左对齐"))
                    .help(String(localized: "左对齐"))
                    .tag("left")
                Image(systemName: "text.aligncenter")
                    .accessibilityLabel(String(localized: "居中"))
                    .help(String(localized: "居中"))
                    .tag("center")
                Image(systemName: "text.alignright")
                    .accessibilityLabel(String(localized: "右对齐"))
                    .help(String(localized: "右对齐"))
                    .tag("right")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            #if os(macOS)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            #else
            .controlSize(.regular)
            .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .accessibilityLabel(String(localized: "对齐方式"))
        }
    }

    private var textAlignBinding: Binding<String> {
        Binding(
            get: { textAlign },
            set: { next in
                guard next != textAlign else { return }
                patch(["textAlign": next])
            }
        )
    }

    private func styleToggle(_ title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: onToggle)) {
            Text(title)
                .scaledFont(.callout)
                .lineLimit(1)
                #if os(macOS)
                .frame(maxWidth: .infinity)
                #else
                .frame(maxWidth: .infinity, minHeight: 28)
                #endif
        }
        .toggleStyle(.button)
        #if os(macOS)
        .controlSize(.small)
        #else
        .controlSize(.regular)
        .frame(minHeight: 44)
        #endif
    }

    // MARK: - 变形

    private var warpSection: some View {
        InspectorSection(String(localized: "变形")) {
            WarpPickerField(
                layerID: layerID,
                style: style,
                readOnly: readOnly,
                onPreview: { key, value in preview(key, value) },
                onPatch: { props in patch(props) }
            )
        }
    }

    // MARK: - 颜色

    private var colorSection: some View {
        InspectorSection(String(localized: "颜色")) {
            InspectorColorField(
                String(localized: "文字"),
                color: fillColor,
                allowsAlpha: true
            ) { next in
                guard let next = nonEmptyColor(next), next != fillColor else { return }
                patch(["fill": next])
            }

            InspectorColorField(
                String(localized: "背景色"),
                color: textBackgroundColor,
                allowsAlpha: true,
                allowsClear: true
            ) { next in
                let value = nonEmptyColor(next) ?? ""
                let current = textBackgroundColor ?? ""
                guard value != current else { return }
                patch(["textBackgroundColor": value])
            }

            VStack(alignment: .leading, spacing: 4 * scale) {
                Text(String(localized: "内边距"))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8 * scale) {
                    InspectorNumberField(
                        String(localized: "横向"),
                        value: backgroundPadding.x,
                        min: 0,
                        suffix: "px",
                        onPreview: { preview("paddingX", $0) },
                        onCommit: { next in
                            guard !nearlyEqual(next, backgroundPadding.x) else { return }
                            patch(["paddingX": next])
                        }
                    )
                    .accessibilityLabel(String(localized: "横向内边距"))

                    InspectorNumberField(
                        String(localized: "纵向"),
                        value: backgroundPadding.y,
                        min: 0,
                        suffix: "px",
                        onPreview: { preview("paddingY", $0) },
                        onCommit: { next in
                            guard !nearlyEqual(next, backgroundPadding.y) else { return }
                            patch(["paddingY": next])
                        }
                    )
                    .accessibilityLabel(String(localized: "纵向内边距"))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "内边距"))
        }
    }

    // MARK: - 样式

    private var presetsSection: some View {
        InspectorSection(String(localized: "样式")) {
            let columns = [
                GridItem(.flexible(), spacing: 8 * scale),
                GridItem(.flexible(), spacing: 8 * scale),
            ]
            LazyVGrid(columns: columns, spacing: 8 * scale) {
                ForEach(textPresets) { preset in
                    TextPresetTile(preset: preset) {
                        run(["type": "applyTextPreset", "id": layerID, "preset": preset.key])
                    }
                }
            }
        }
    }

    // MARK: - 描边与投影

    private var strokeAndShadowSection: some View {
        InspectorSection(String(localized: "描边与投影")) {
            InspectorColorField(
                String(localized: "描边"),
                color: stroke.color,
                allowsAlpha: true,
                allowsClear: true
            ) { next in
                let nextColor = nonEmptyColor(next)
                guard nextColor != stroke.color else { return }
                if let color = nextColor {
                    let width = stroke.width.flatMap { $0 > 0 ? $0 : nil } ?? 4
                    patch(["stroke": "\(color):\(formatCompactNumber(width))"])
                } else {
                    patch(["stroke": ""])
                }
            }

            if stroke.color != nil {
                HStack(spacing: 8 * scale) {
                    InspectorNumberField(
                        String(localized: "粗细"),
                        value: stroke.width ?? 0,
                        min: 0,
                        onPreview: { preview("strokeWidth", $0) },
                        onCommit: { next in
                            let current = stroke.width ?? 0
                            guard !nearlyEqual(next, current) else { return }
                            if next <= 0 {
                                patch(["stroke": ""])
                            } else {
                                patch(["strokeWidth": next])
                            }
                        }
                    )

                    Toggle(isOn: Binding(
                        get: { paintFirst },
                        set: { on in
                            guard on != paintFirst else { return }
                            patch(["paintFirst": on])
                        }
                    )) {
                        Text(String(localized: "描边在字下"))
                            .scaledFont(.callout)
                            .lineLimit(1)
                    }
                    .toggleStyle(.button)
                    #if os(macOS)
                    .controlSize(.small)
                    .fixedSize()
                    #else
                    .controlSize(.regular)
                    .frame(minHeight: 44)
                    .fixedSize()
                    #endif
                }
            }

            InspectorShadowFields(
                value: shadowValue,
                fallbackColor: "rgba(0,0,0,0.5):12:0:6",
                onPreview: { preview("shadow", $0) },
                onCommit: { next in
                    let current = shadowValue ?? ""
                    guard next != current else { return }
                    patch(["shadow": next])
                }
            )
        }
    }

    // MARK: - Commands & Previews

    private func run(_ command: [String: Any]) {
        guard !readOnly, !layerID.isEmpty else { return }
        Task { await model.run(command) }
    }

    private func patch(_ props: [String: Any]) {
        guard !readOnly, !layerID.isEmpty else { return }
        let command: [String: Any] = ["type": "updateLayer", "id": layerID, "props": props]
        Task { await model.run(command) }
    }

    private func preview(_ key: String, _ value: Double?) {
        guard !readOnly, !layerID.isEmpty else { return }
        let id = layerID
        let boxed: Any? = value.map { $0 as Any }
        Task { await model.preview(id, key: key, value: boxed) }
    }

    private func preview(_ key: String, _ value: String?) {
        guard !readOnly, !layerID.isEmpty else { return }
        let id = layerID
        let boxed: Any? = value.map { $0 as Any }
        Task { await model.preview(id, key: key, value: boxed) }
    }
}

// MARK: - Text Content Editor

/// Multiline editor for the text layer's body. Holds local edits and commits
/// once on focus loss, layer switch, or dismissal, never per keystroke.
private struct TextContentEditor: View {
    let layerID: String
    let sourceText: String
    let disabled: Bool
    let onCommit: (_ id: String, _ text: String) -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var draft: String
    @State private var lastLayerID: String
    @State private var lastSyncedText: String
    @FocusState private var isFocused: Bool

    private struct SourceSnapshot: Equatable {
        let id: String
        let text: String
    }

    init(
        layerID: String,
        sourceText: String,
        disabled: Bool,
        onCommit: @escaping (_ id: String, _ text: String) -> Void
    ) {
        self.layerID = layerID
        self.sourceText = sourceText
        self.disabled = disabled
        self.onCommit = onCommit
        _draft = State(initialValue: sourceText)
        _lastLayerID = State(initialValue: layerID)
        _lastSyncedText = State(initialValue: sourceText)
    }

    var body: some View {
        let corner = CGFloat(6 * scale)
        TextEditor(text: $draft)
            .scaledFont(.body)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 6 * scale)
            .padding(.vertical, 4 * scale)
            #if os(macOS)
            .frame(height: 66 * scale)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            #else
            .frame(height: 88 * scale)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            #endif
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor.opacity(0.65) : Color.separatorLine,
                        lineWidth: isFocused ? 1.5 : 1
                    )
            )
            .focused($isFocused)
            .accessibilityLabel(String(localized: "文字内容"))
            .onChange(of: isFocused) { wasFocused, nowFocused in
                if wasFocused && !nowFocused {
                    commitIfNeeded(targetID: lastLayerID)
                }
            }
            .onChange(of: SourceSnapshot(id: layerID, text: sourceText)) { old, new in
                if old.id != new.id {
                    commitIfNeeded(targetID: old.id)
                    isFocused = false
                    lastLayerID = new.id
                    lastSyncedText = new.text
                    draft = new.text
                } else if old.text != new.text {
                    if isFocused && new.text == lastSyncedText {
                        return
                    }
                    lastSyncedText = new.text
                    draft = new.text
                }
            }
            .onDisappear {
                commitIfNeeded(targetID: lastLayerID)
            }
    }

    private func commitIfNeeded(targetID: String) {
        guard !disabled, !targetID.isEmpty, draft != lastSyncedText else { return }
        lastSyncedText = draft
        onCommit(targetID, draft)
    }
}

// MARK: - Font Picker

struct FontInfo: Decodable, Identifiable, Equatable, Sendable {
    let family: String
    let weights: [Int]?
    let italic: Bool?
    let source: String?
    let url: String?
    let aliases: [String]?
    let favorite: Bool?
    let hidden: Bool?

    var id: String { family }
    var isFavorite: Bool { favorite == true }
    var isHidden: Bool { hidden == true }
}

struct FontsResponse: Decodable, Sendable {
    let fonts: [FontInfo]
}

struct FontErrorResponse: Decodable, Sendable {
    let error: String?
}

/// Shared font list and rescan state across picker remounts (switching layers)
/// and the 字体 settings tab.
@MainActor
@Observable
final class FontListStore {
    static let shared = FontListStore()

    private enum CachedPostScriptName {
        case resolved(String)
        case missingFamilyOnly
        case missingWithAliases
    }

    private(set) var fonts: [FontInfo] = []
    private(set) var loading = false

    @ObservationIgnored private var loadedBase: URL?
    @ObservationIgnored private var rescanned = false
    @ObservationIgnored private var rescanTask: Task<[FontInfo], Error>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var postScriptCache: [String: CachedPostScriptName] = [:]

    func load(base: URL, open: Bool) async {
        if loadedBase != base {
            loadedBase = base
            rescanned = false
            rescanTask?.cancel()
            rescanTask = nil
            fonts = []
            generation += 1
        }

        let gen = generation

        if let existing = rescanTask {
            if let next = try? await existing.value, loadedBase == base, generation == gen {
                fonts = next
            }
            return
        }

        if open && !rescanned {
            loading = fonts.isEmpty
            let task = Task<[FontInfo], Error> {
                try await Self.fetchFonts(base: base, rescan: true)
            }
            rescanTask = task
            do {
                let next = try await task.value
                if loadedBase == base {
                    rescanned = true
                    rescanTask = nil
                    if generation == gen {
                        fonts = next
                    }
                }
            } catch {
                if loadedBase == base {
                    rescanTask = nil
                }
            }
            loading = false
            return
        }

        loading = fonts.isEmpty
        if let next = try? await Self.fetchFonts(base: base, rescan: false),
           loadedBase == base,
           generation == gen {
            fonts = next
        }
        loading = false
    }

    func setPref(base: URL, family: String, favorite: Bool? = nil, hidden: Bool? = nil) async -> String? {
        generation += 1
        do {
            let next = try await Self.putFontPref(base: base, family: family, favorite: favorite, hidden: hidden)
            if loadedBase == base || loadedBase == nil {
                loadedBase = base
                fonts = next
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Reads the Mac's font folders again, for fonts installed while Polyfork runs.
    func rescan(base: URL) async -> String? {
        rescanTask?.cancel()
        rescanTask = nil
        loadedBase = base
        generation += 1
        loading = fonts.isEmpty
        defer { loading = false }
        do {
            fonts = try await Self.fetchFonts(base: base, rescan: true)
            rescanned = true
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Adds a .ttf or .otf file to Polyfork's own fonts on the Mac and returns its family.
    func upload(base: URL, file: URL) async throws -> String {
        let family = try await Self.postFont(base: base, file: file)
        generation += 1
        if let next = try? await Self.fetchFonts(base: base, rescan: false) {
            loadedBase = base
            fonts = next
        }
        return family
    }

    func previewFont(family: String, aliases: [String]? = nil, size: CGFloat) -> Font? {
        let key = family.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }

        let hasAliases = !(aliases?.isEmpty ?? true)
        let postScriptName: String?

        switch postScriptCache[key] {
        case .resolved(let name):
            postScriptName = name
        case .missingWithAliases:
            postScriptName = nil
        case .missingFamilyOnly where !hasAliases:
            postScriptName = nil
        case .missingFamilyOnly, .none:
            if let resolved = Self.resolvePostScriptName(family: key, aliases: aliases) {
                postScriptCache[key] = .resolved(resolved)
                postScriptName = resolved
            } else {
                postScriptCache[key] = hasAliases ? .missingWithAliases : .missingFamilyOnly
                postScriptName = nil
            }
        }

        #if os(macOS)
        guard let postScriptName, let nsFont = NSFont(name: postScriptName, size: size) else {
            return nil
        }
        return Font(nsFont as CTFont)
        #else
        guard let postScriptName, let uiFont = UIFont(name: postScriptName, size: size) else {
            return nil
        }
        return Font(uiFont as CTFont)
        #endif
    }

    private static func resolvePostScriptName(family: String, aliases: [String]?) -> String? {
        #if os(macOS)
        if let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13) {
            return font.fontName
        }
        if let font = NSFont(name: family, size: 13) {
            return font.fontName
        }
        for alias in aliases ?? [] {
            if let font = NSFontManager.shared.font(withFamily: alias, traits: [], weight: 5, size: 13) {
                return font.fontName
            }
            if let font = NSFont(name: alias, size: 13) {
                return font.fontName
            }
        }
        return nil
        #else
        var candidates = [family]
        if let aliases {
            candidates.append(contentsOf: aliases)
        }
        let families = UIFont.familyNames
        let mandatory = NSSet(object: kCTFontFamilyNameAttribute) as CFSet
        for name in candidates {
            if let matchedFamily = families.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                let descriptor = CTFontDescriptorCreateWithAttributes([
                    kCTFontFamilyNameAttribute as String: matchedFamily,
                ] as CFDictionary)
                if let matched = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, mandatory),
                   let psName = CTFontDescriptorCopyAttribute(matched, kCTFontNameAttribute) as? String,
                   !psName.isEmpty {
                    return psName
                }
                if let first = UIFont.fontNames(forFamilyName: matchedFamily).first {
                    return first
                }
            }
            if let font = UIFont(name: name, size: 13) {
                return font.fontName
            }
            let descriptor = CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute as String: name,
            ] as CFDictionary)
            if let matched = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, mandatory),
               let psName = CTFontDescriptorCopyAttribute(matched, kCTFontNameAttribute) as? String,
               !psName.isEmpty {
                return psName
            }
        }
        return nil
        #endif
    }

    private nonisolated static func fetchFonts(base: URL, rescan: Bool) async throws -> [FontInfo] {
        var components = URLComponents(url: base.appendingPathComponent("api/fonts"), resolvingAgainstBaseURL: false)
        if rescan {
            components?.queryItems = [URLQueryItem(name: "rescan", value: "1")]
        }
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(FontErrorResponse.self, from: data))?.error
            throw NSError(domain: "Polyfork", code: status, userInfo: [NSLocalizedDescriptionKey: message ?? String(localized: "加载字体失败")])
        }
        return try JSONDecoder().decode(FontsResponse.self, from: data).fonts
    }

    private nonisolated static func postFont(base: URL, file: URL) async throws -> String {
        struct Added: Decodable { let family: String }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: file)
        let boundary = "polyfork-\(UUID().uuidString)"
        var body = Data()
        let filename = file.lastPathComponent.replacingOccurrences(of: "\"", with: "")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var request = URLRequest(url: base.appendingPathComponent("api/fonts"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (reply, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(FontErrorResponse.self, from: reply))?.error
            throw NSError(domain: "Polyfork", code: status, userInfo: [NSLocalizedDescriptionKey: message ?? String(localized: "添加字体失败")])
        }
        return try JSONDecoder().decode(Added.self, from: reply).family
    }

    private nonisolated static func putFontPref(
        base: URL,
        family: String,
        favorite: Bool?,
        hidden: Bool?
    ) async throws -> [FontInfo] {
        let url = base.appendingPathComponent("api/fonts/prefs")
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["family": family]
        if let favorite { payload["favorite"] = favorite }
        if let hidden { payload["hidden"] = hidden }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(FontErrorResponse.self, from: data))?.error
            throw NSError(domain: "Polyfork", code: status, userInfo: [NSLocalizedDescriptionKey: message ?? String(localized: "保存字体偏好失败")])
        }
        return try JSONDecoder().decode(FontsResponse.self, from: data).fonts
    }
}

private struct FontPickerField: View {
    let model: EditorModel
    let layerID: String
    let value: String
    let readOnly: Bool
    let onChange: (String) -> Void

    @Environment(\.interfaceScale) private var scale
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    private let store = FontListStore.shared
    @State private var isOpen = false
    @State private var query = ""
    @State private var showHidden = false
    @State private var isTriggerHovered = false
    @FocusState private var searchFocused: Bool

    private var currentFont: FontInfo? {
        store.fonts.first { $0.family == value }
    }

    private var displayName: String {
        guard !value.isEmpty else { return String(localized: "默认字体") }
        if let currentFont, let zh = chineseName(of: currentFont) {
            return zh
        }
        return value
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var favorites: [FontInfo] {
        store.fonts.filter { $0.isFavorite && matchesQuery($0) }
    }

    private var rest: [FontInfo] {
        store.fonts.filter { !$0.isFavorite && (showHidden || !$0.isHidden) && matchesQuery($0) }
    }

    private var hiddenCount: Int {
        store.fonts.filter(\.isHidden).count
    }

    var body: some View {
        Group {
            if readOnly {
                HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                    Text(String(localized: "字体"))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4 * scale)
                    Text(displayName)
                        .scaledFont(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8 * scale)
                .padding(.vertical, 5 * scale)
                #if os(macOS)
                .background(
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color(nsColor: .secondarySystemBackground))
                )
                #else
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )
                #endif
                .help(value.isEmpty ? String(localized: "默认字体") : value)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(localized: "字体：\(displayName)"))
            } else {
                triggerButton
                    .popover(isPresented: $isOpen, arrowEdge: .leading) {
                        popoverContent
                    }
            }
        }
        .task(id: "\(model.base?.absoluteString ?? "")|\(model.connected)") {
            guard let base = model.base else { return }
            await store.load(base: base, open: false)
        }
        .onChange(of: isOpen) { _, open in
            if open {
                guard let base = model.base else { return }
                Task { await store.load(base: base, open: true) }
            } else {
                query = ""
            }
        }
        .onChange(of: layerID) { _, _ in
            isOpen = false
            query = ""
        }
        .onChange(of: readOnly) { _, disabled in
            if disabled {
                isOpen = false
                query = ""
            }
        }
    }

    private var triggerButton: some View {
        let corner = CGFloat(6 * scale)
        let triggerSize = (Font.TextStyle.body.macPointSize * CGFloat(scale)).rounded()
        let customFont = value.isEmpty ? nil : store.previewFont(family: value, aliases: currentFont?.aliases, size: triggerSize)

        return Button {
            guard !readOnly else { return }
            isOpen.toggle()
        } label: {
            HStack(spacing: 6 * scale) {
                if let customFont {
                    Text(displayName)
                        .font(customFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(displayName)
                        .scaledFont(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 5 * scale)
            #if os(macOS)
            .frame(minHeight: 26 * scale)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            #else
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            #endif
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        isTriggerHovered ? Color.primary.opacity(0.22) : Color.separatorLine,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isTriggerHovered = $0 }
        #endif
        .help(value.isEmpty ? String(localized: "默认字体") : value)
        .accessibilityLabel(String(localized: "字体：\(displayName)"))
    }

    private var popoverContent: some View {
        let favs = favorites
        let others = rest
        let hidden = hiddenCount

        return VStack(spacing: 0) {
            #if !os(macOS)
            if horizontalSizeClass == .compact {
                HStack {
                    Text(String(localized: "字体"))
                        .scaledFont(.headline)
                    Spacer()
                    Button(String(localized: "完成")) {
                        isOpen = false
                    }
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Divider()
            }
            #endif

            HStack(spacing: 6 * scale) {
                Image(systemName: "magnifyingglass")
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)

                TextField(String(localized: "搜索字体"), text: $query)
                    .textFieldStyle(.plain)
                    .scaledFont(.body)
                    .focused($searchFocused)

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .scaledFont(.callout)
                            .foregroundStyle(.secondary)
                            #if !os(macOS)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            #endif
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "清空搜索"))
                }
            }
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 6 * scale)
            #if os(macOS)
            .background(
                RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
                    .fill(Color(nsColor: .secondarySystemBackground))
            )
            #else
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            #endif
            .padding(8 * scale)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2 * scale) {
                    if trimmedQuery.isEmpty {
                        FontDefaultRow(selected: value.isEmpty) {
                            pick("")
                        }
                    }

                    if !favs.isEmpty {
                        Text(String(localized: "收藏"))
                            .scaledFont(.caption, weight: .medium)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8 * scale)
                            .padding(.top, 6 * scale)
                            .padding(.bottom, 2 * scale)

                        ForEach(favs) { font in
                            FontPickerRow(
                                font: font,
                                selected: font.family == value,
                                store: store,
                                onSelect: { pick(font.family) },
                                onToggleFavorite: { toggleFavorite(font) },
                                onToggleHidden: { toggleHidden(font) }
                            )
                        }

                        if !others.isEmpty {
                            Divider()
                                .padding(.horizontal, 8 * scale)
                                .padding(.vertical, 4 * scale)
                        }
                    }

                    ForEach(others) { font in
                        FontPickerRow(
                            font: font,
                            selected: font.family == value,
                            store: store,
                            onSelect: { pick(font.family) },
                            onToggleFavorite: { toggleFavorite(font) },
                            onToggleHidden: { toggleHidden(font) }
                        )
                    }

                    if favs.isEmpty && others.isEmpty {
                        if store.loading {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                                Spacer()
                            }
                            .padding(.vertical, 20 * scale)
                        } else if !trimmedQuery.isEmpty {
                            Text(String(localized: "没有找到「\(query)」"))
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18 * scale)
                        }
                    }
                }
                .padding(.horizontal, 6 * scale)
                .padding(.vertical, 6 * scale)
            }

            if hidden > 0 {
                Divider()
                Button {
                    showHidden.toggle()
                } label: {
                    Text(showHidden ? String(localized: "收起隐藏的字体") : String(localized: "显示隐藏的字体（\(hidden)）"))
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7 * scale)
                        #if !os(macOS)
                        .frame(minHeight: 44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        #if os(macOS)
        .frame(width: 310 * scale, height: 380 * scale)
        .onAppear {
            searchFocused = true
        }
        #else
        .frame(
            width: horizontalSizeClass == .regular ? 320 : nil,
            height: horizontalSizeClass == .regular ? 440 : nil
        )
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    private func matchesQuery(_ font: FontInfo) -> Bool {
        let q = trimmedQuery
        guard !q.isEmpty else { return true }
        if font.family.lowercased().contains(q) { return true }
        return (font.aliases ?? []).contains { $0.lowercased().contains(q) }
    }

    private func pick(_ family: String) {
        guard !readOnly else { return }
        isOpen = false
        query = ""
        onChange(family)
    }

    private func toggleFavorite(_ font: FontInfo) {
        guard !readOnly, let base = model.base else { return }
        Task {
            if let message = await store.setPref(base: base, family: font.family, favorite: !font.isFavorite) {
                model.error = message
            }
        }
    }

    private func toggleHidden(_ font: FontInfo) {
        guard !readOnly, let base = model.base else { return }
        Task {
            if let message = await store.setPref(base: base, family: font.family, hidden: !font.isHidden) {
                model.error = message
            }
        }
    }
}

private struct FontDefaultRow: View {
    let selected: Bool
    let onSelect: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            Text(String(localized: "默认字体"))
                .scaledFont(.body)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(macOS)
                .padding(.leading, 30 * scale)
                .padding(.trailing, 8 * scale)
                .frame(height: 32 * scale)
                #else
                .padding(.leading, 48)
                .padding(.trailing, 8 * scale)
                .frame(minHeight: 44)
                #endif
                .background(
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(rowBackground)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rowBackground: Color {
        if selected { return Color.accentColor.opacity(0.14) }
        if isHovered { return Color.primary.opacity(0.06) }
        return .clear
    }
}

private struct FontPickerRow: View {
    let font: FontInfo
    let selected: Bool
    let store: FontListStore
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleHidden: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false
    @State private var isStarHovered = false
    @State private var isHideHovered = false

    private var zhName: String? { chineseName(of: font) }

    var body: some View {
        let previewSize = (15 * CGFloat(scale)).rounded()
        let customFont = store.previewFont(family: font.family, aliases: font.aliases, size: previewSize)
        #if os(macOS)
        let showStar = font.isFavorite || isHovered
        let showHide = !font.isFavorite && isHovered
        #else
        let showStar = true
        let showHide = !font.isFavorite && font.isHidden
        #endif

        HStack(spacing: 4 * scale) {
            Button(action: onToggleFavorite) {
                Image(systemName: font.isFavorite ? "star.fill" : "star")
                    .scaledFont(.callout)
                    .foregroundStyle(starForeground)
                    #if os(macOS)
                    .frame(width: 24 * scale, height: 24 * scale)
                    #else
                    .frame(width: 44, height: 44)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .onHover { isStarHovered = $0 }
            #endif
            .opacity(showStar ? 1 : 0)
            .allowsHitTesting(showStar)
            .help(font.isFavorite ? String(localized: "取消收藏") : String(localized: "收藏"))
            .accessibilityLabel(font.isFavorite ? String(localized: "取消收藏 \(font.family)") : String(localized: "收藏 \(font.family)"))

            Button(action: onSelect) {
                HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
                    if let zhName {
                        styledFontLabel(zhName, customFont: customFont)
                            .layoutPriority(1)
                        Text(font.family)
                            .scaledFont(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        styledFontLabel(font.family, customFont: customFont)
                    }
                    Spacer(minLength: 0)
                }
                #if os(macOS)
                .frame(maxWidth: .infinity, minHeight: 32 * scale, alignment: .leading)
                #else
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                #endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(font.family)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if !font.isFavorite {
                Button(action: onToggleHidden) {
                    Text(font.isHidden ? String(localized: "取消隐藏") : String(localized: "隐藏"))
                        .scaledFont(.subheadline)
                        .foregroundStyle(isHideHovered ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                        .padding(.horizontal, 6 * scale)
                        .padding(.vertical, 3 * scale)
                        #if !os(macOS)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                        .background(
                            RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
                                .fill(Color.primary.opacity(isHideHovered ? 0.08 : 0))
                        )
                }
                .buttonStyle(.plain)
                #if os(macOS)
                .onHover { isHideHovered = $0 }
                #endif
                .opacity(showHide ? 1 : 0)
                .allowsHitTesting(showHide)
                .fixedSize()
            }
        }
        .padding(.horizontal, 4 * scale)
        #if os(macOS)
        .frame(height: 32 * scale)
        #else
        .frame(minHeight: 44)
        #endif
        .background(
            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                .fill(rowBackground)
        )
        #if os(macOS)
        .onHover { isHovered = $0 }
        #else
        .contextMenu {
            Button(action: onToggleFavorite) {
                Label(font.isFavorite ? String(localized: "取消收藏") : String(localized: "收藏"), systemImage: font.isFavorite ? "star.slash" : "star")
            }
            if !font.isFavorite {
                Button(action: onToggleHidden) {
                    Label(font.isHidden ? String(localized: "取消隐藏") : String(localized: "隐藏"), systemImage: font.isHidden ? "eye" : "eye.slash")
                }
            }
        }
        #endif
    }

    @ViewBuilder
    private func styledFontLabel(_ text: String, customFont: Font?) -> some View {
        let style: HierarchicalShapeStyle = font.isHidden ? .tertiary : .primary
        if let customFont {
            Text(text)
                .font(customFont)
                .foregroundStyle(style)
                .lineLimit(1)
                .truncationMode(.tail)
        } else {
            Text(text)
                .scaledFont(.title3)
                .foregroundStyle(style)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var starForeground: AnyShapeStyle {
        if font.isFavorite { return AnyShapeStyle(Color.accentColor) }
        return isStarHovered
            ? AnyShapeStyle(HierarchicalShapeStyle.primary)
            : AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    private var rowBackground: Color {
        if selected { return Color.accentColor.opacity(0.14) }
        if isHovered { return Color.primary.opacity(0.06) }
        return .clear
    }
}

private func containsHan(_ text: String) -> Bool {
    text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
}

/// A family's Chinese name, simplified when it has one ("苹方-简", not "蘋方-簡").
func chineseName(of font: FontInfo) -> String? {
    let names = (font.aliases ?? []).filter(containsHan)
    if let simplified = names.first(where: { name in
        (name.contains(String(localized: "简")) || name.contains(String(localized: "体"))) &&
        !name.contains(String(localized: "體")) && !name.contains(String(localized: "簡"))
    }) {
        return simplified
    }
    return names.first
}

// MARK: - Warp Picker

private enum WarpKind: String, Identifiable, Equatable {
    case bulge
    case shear
    case flag
    case pinch
    case trapezoid
    case taperLeft

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bulge: String(localized: "鼓形")
        case .shear: String(localized: "斜切")
        case .flag: String(localized: "旗帜")
        case .pinch: String(localized: "梯形")
        case .trapezoid: String(localized: "左高")
        case .taperLeft: String(localized: "右高")
        }
    }

    var isWedge: Bool {
        self == .trapezoid || self == .taperLeft
    }

    /// Panel tile order after the leading「无」: matches `WARP_PANEL` in `web/warp.ts`.
    static let panelOrder: [WarpKind] = [.bulge, .shear, .flag, .pinch, .trapezoid, .taperLeft]

    /// Resolves a stored `style.warp` key (including `taperRight` alias) to a warp shape.
    /// `shear` is not a warp key and is excluded here.
    static func fromWarpKey(_ raw: String?) -> WarpKind? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw {
        case "bulge": return .bulge
        case "flag": return .flag
        case "pinch": return .pinch
        case "trapezoid", "taperRight": return .trapezoid
        case "taperLeft": return .taperLeft
        default: return nil
        }
    }

    static func defaultBias(for raw: String?) -> Double {
        guard let kind = fromWarpKey(raw) else { return 0 }
        return kind.isWedge ? -100 : 0
    }
}

private let defaultShearAngle: Double = 8

private struct WarpPickerField: View {
    let layerID: String
    let style: JSONValue
    let readOnly: Bool
    let onPreview: (String, Double?) -> Void
    let onPatch: ([String: Any]) -> Void

    @Environment(\.interfaceScale) private var scale
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var isOpen = false
    /// Chosen in the open panel: a shear dragged through 0° (which drops skewY)
    /// keeps its tile and slider visible until the panel closes.
    @State private var shearing = false
    @State private var isCardHovered = false

    private var warp: WarpKind? { WarpKind.fromWarpKey(style["warp"].string) }
    private var skewY: Double { jsonDouble(style["skewY"]) ?? 0 }
    private var warpAmount: Double { jsonDouble(style["warpAmount"]) ?? 0 }
    private var warpBias: Double { jsonDouble(style["warpBias"]) ?? WarpKind.defaultBias(for: style["warp"].string) }

    private var activeShape: WarpKind? {
        if let warp { return warp }
        if skewY != 0 || shearing { return .shear }
        return nil
    }

    private var statusText: String? {
        guard let activeShape else { return nil }
        if activeShape == .shear {
            return String(localized: "斜切 \(formatCompactNumber(skewY))°")
        }
        return activeShape.label
    }

    var body: some View {
        Button {
            guard !readOnly else { return }
            isOpen.toggle()
        } label: {
            HStack(spacing: 10 * scale) {
                ZStack {
                    #if os(macOS)
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .strokeBorder(Color.separatorLine, lineWidth: 0.5)
                        )
                    #else
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .fill(Color(uiColor: .tertiarySystemBackground))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .strokeBorder(Color.separatorLine, lineWidth: 0.5)
                        )
                    #endif

                    if let activeShape {
                        WarpIconView(kind: activeShape, width: CGFloat(28 * scale))
                            .foregroundStyle(.primary)
                    } else {
                        Text(String(localized: "无"))
                            .scaledFont(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 42 * scale, height: 30 * scale)

                Text(String(localized: "变形"))
                    .scaledFont(.body, weight: .semibold)
                    .foregroundStyle(.primary)

                Spacer(minLength: 4 * scale)

                if let statusText {
                    Text(statusText)
                        .scaledFont(.caption, monospacedDigits: true)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 6 * scale)
            #if os(macOS)
            .background(
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .fill(isCardHovered ? Color.primary.opacity(0.07) : Color(nsColor: .secondarySystemBackground))
            )
            #else
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            #endif
            .overlay(
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .strokeBorder(Color.separatorLine, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isCardHovered = $0 }
        #endif
        .popover(isPresented: $isOpen, arrowEdge: .leading) {
            popoverContent
        }
        .onChange(of: isOpen) { _, open in
            if !open { shearing = false }
        }
        .onChange(of: layerID) { _, _ in
            isOpen = false
            shearing = false
        }
        .onChange(of: readOnly) { _, disabled in
            if disabled {
                isOpen = false
                shearing = false
            }
        }
        .onChange(of: style["warp"].string) { _, newWarp in
            if WarpKind.fromWarpKey(newWarp) != nil {
                shearing = false
            }
        }
    }

    private var popoverContent: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8 * scale),
            GridItem(.flexible(), spacing: 8 * scale),
            GridItem(.flexible(), spacing: 8 * scale),
        ]

        #if os(macOS)
        return VStack(alignment: .leading, spacing: 12 * scale) {
            warpPopoverInner(columns: columns)
        }
        .padding(14 * scale)
        .frame(width: 296 * scale)
        #else
        return Group {
            if horizontalSizeClass == .regular {
                VStack(alignment: .leading, spacing: 12 * scale) {
                    warpPopoverInner(columns: columns)
                }
                .padding(16)
                .frame(width: 320)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12 * scale) {
                        warpPopoverInner(columns: columns)
                    }
                    .padding(16)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        #endif
    }

    @ViewBuilder
    private func warpPopoverInner(columns: [GridItem]) -> some View {
            HStack {
                Text(String(localized: "变形"))
                    .scaledFont(.headline)
                Spacer()
                Button {
                    isOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(.callout, weight: .medium)
                        .foregroundStyle(.secondary)
                        #if os(macOS)
                        .frame(width: 22 * scale, height: 22 * scale)
                        #else
                        .frame(width: 44, height: 44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "关闭"))
            }

            LazyVGrid(columns: columns, spacing: 8 * scale) {
                WarpTileButton(
                    kind: nil,
                    title: String(localized: "无变形"),
                    selected: activeShape == nil
                ) {
                    pick(nil)
                }

                ForEach(WarpKind.panelOrder) { kind in
                    WarpTileButton(
                        kind: kind,
                        title: kind.label,
                        selected: activeShape == kind
                    ) {
                        pick(kind)
                    }
                }
            }

            if let warp {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    InspectorSlider(
                        String(localized: "\(warp.label)强度"),
                        value: warpAmount,
                        range: -100...100,
                        step: 1,
                        display: { formatSignedInt($0) },
                        onPreview: { onPreview("warpAmount", $0) },
                        onCommit: { next in
                            guard !nearlyEqual(next, warpAmount) else { return }
                            onPatch(["warpAmount": next])
                        }
                    )

                    InspectorSlider(
                        String(localized: "相对高度"),
                        value: warpBias,
                        range: -100...100,
                        step: 1,
                        display: { formatSignedInt($0) },
                        onPreview: { onPreview("warpBias", $0) },
                        onCommit: { next in
                            guard !nearlyEqual(next, warpBias) else { return }
                            onPatch(["warpBias": next])
                        }
                    )
                }
            }

            if activeShape == .shear {
                InspectorSlider(
                    String(localized: "斜切角度"),
                    value: skewY,
                    range: -30...30,
                    step: 1,
                    display: { "\(formatSignedInt($0))°" },
                    onPreview: { value in
                        if value != nil { shearing = true }
                        onPreview("skewY", value)
                    },
                    onCommit: { next in
                        shearing = true
                        guard !nearlyEqual(next, skewY) else { return }
                        onPatch(["skewY": next])
                    }
                )
            }
    }

    private func pick(_ kind: WarpKind?) {
        guard !readOnly else { return }
        shearing = (kind == .shear)

        guard let kind else {
            if warp != nil || skewY != 0 {
                onPatch(["warp": "none", "skewY": 0])
            }
            return
        }

        if kind == .shear {
            let nextSkew = skewY != 0 ? skewY : defaultShearAngle
            if warp != nil || !nearlyEqual(skewY, nextSkew) {
                onPatch(["warp": "none", "skewY": nextSkew])
            }
            return
        }

        let nextAmount = warpAmount != 0 ? warpAmount : 30
        if warp == kind && skewY == 0 && nearlyEqual(warpAmount, nextAmount) {
            if !kind.isWedge || nearlyEqual(warpBias, -100) {
                return
            }
        }

        var props: [String: Any] = [
            "warp": kind.rawValue,
            "warpAmount": nextAmount,
            "skewY": 0,
        ]
        if kind.isWedge {
            props["warpBias"] = -100
        }
        onPatch(props)
    }
}

private struct WarpTileButton: View {
    let kind: WarpKind?
    let title: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        let corner = CGFloat(8 * scale)
        Button(action: action) {
            ZStack {
                if let kind {
                    WarpIconView(kind: kind, width: CGFloat(42 * scale))
                        .foregroundStyle(.primary)
                } else {
                    Text(String(localized: "无"))
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58 * scale)
            #if os(macOS)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color(nsColor: .secondarySystemBackground))
            )
            #else
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            #endif
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        selected ? Color.accentColor : Color.separatorLine,
                        lineWidth: selected ? 2 : 0.5
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Vector silhouette of each warp shape in a 40×24 coordinate box (`web/warp.ts`).
private struct WarpIconView: View {
    let kind: WarpKind
    let width: CGFloat

    var body: some View {
        WarpIconShape(kind: kind)
            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: width, height: width * 24 / 40)
            .accessibilityHidden(true)
    }
}

private struct WarpIconShape: Shape {
    let kind: WarpKind

    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + (x / 40) * rect.width,
                y: rect.minY + (y / 24) * rect.height
            )
        }

        var path = Path()
        switch kind {
        case .bulge:
            // M8 7 Q20 2 32 7 L32 17 Q20 22 8 17 Z
            path.move(to: p(8, 7))
            path.addQuadCurve(to: p(32, 7), control: p(20, 2))
            path.addLine(to: p(32, 17))
            path.addQuadCurve(to: p(8, 17), control: p(20, 22))
            path.closeSubpath()

        case .flag:
            // M4 8 C12 3 16 3 20 8 C24 13 28 13 36 8 L36 16 C28 21 24 21 20 16 C16 11 12 11 4 16 Z
            path.move(to: p(4, 8))
            path.addCurve(to: p(20, 8), control1: p(12, 3), control2: p(16, 3))
            path.addCurve(to: p(36, 8), control1: p(24, 13), control2: p(28, 13))
            path.addLine(to: p(36, 16))
            path.addCurve(to: p(20, 16), control1: p(28, 21), control2: p(24, 21))
            path.addCurve(to: p(4, 16), control1: p(16, 11), control2: p(12, 11))
            path.closeSubpath()

        case .pinch:
            // M10 6 L30 6 L36 18 L4 18 Z
            path.move(to: p(10, 6))
            path.addLine(to: p(30, 6))
            path.addLine(to: p(36, 18))
            path.addLine(to: p(4, 18))
            path.closeSubpath()

        case .trapezoid:
            // M5 4 L35 14 L35 20 L5 20 Z
            path.move(to: p(5, 4))
            path.addLine(to: p(35, 14))
            path.addLine(to: p(35, 20))
            path.addLine(to: p(5, 20))
            path.closeSubpath()

        case .taperLeft:
            // M5 14 L35 4 L35 20 L5 20 Z
            path.move(to: p(5, 14))
            path.addLine(to: p(35, 4))
            path.addLine(to: p(35, 20))
            path.addLine(to: p(5, 20))
            path.closeSubpath()

        case .shear:
            // M5 10 L35 4 L35 14 L5 20 Z
            path.move(to: p(5, 10))
            path.addLine(to: p(35, 4))
            path.addLine(to: p(35, 14))
            path.addLine(to: p(5, 20))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Text Presets

private struct TextPresetItem: Identifiable {
    let key: String
    let name: String
    let fill: String
    let fontSize: Double
    let fontWeight: Font.Weight
    let textBackgroundColor: String?
    let stroke: String?
    let paintFirst: Bool
    let shadow: String?
    let letterSpacing: Double

    var id: String { key }

    var letterSpacingEm: Double {
        let base = fontSize > 0 ? fontSize : defaultFontSize
        return letterSpacing / base
    }
}

/// Cover-style text presets matching `web/textPresets.ts`.
private let textPresets: [TextPresetItem] = [
    TextPresetItem(
        key: "plain-white",
        name: String(localized: "白色无衬线"),
        fill: "#ffffff",
        fontSize: 120,
        fontWeight: .bold,
        textBackgroundColor: nil,
        stroke: nil,
        paintFirst: false,
        shadow: nil,
        letterSpacing: 0
    ),
    TextPresetItem(
        key: "yellow-box",
        name: String(localized: "黄底黑字"),
        fill: "#111111",
        fontSize: 128,
        fontWeight: .heavy,
        textBackgroundColor: "#ffd500",
        stroke: nil,
        paintFirst: false,
        shadow: nil,
        letterSpacing: 0
    ),
    TextPresetItem(
        key: "red-box",
        name: String(localized: "红底白字"),
        fill: "#ffffff",
        fontSize: 120,
        fontWeight: .bold,
        textBackgroundColor: "#e5322d",
        stroke: nil,
        paintFirst: false,
        shadow: nil,
        letterSpacing: 0
    ),
    TextPresetItem(
        key: "outline-black",
        name: String(localized: "黑描边"),
        fill: "#ffffff",
        fontSize: 132,
        fontWeight: .black,
        textBackgroundColor: nil,
        stroke: "#000000",
        paintFirst: true,
        shadow: nil,
        letterSpacing: 0
    ),
    TextPresetItem(
        key: "soft-shadow",
        name: String(localized: "柔和投影"),
        fill: "#ffffff",
        fontSize: 128,
        fontWeight: .bold,
        textBackgroundColor: nil,
        stroke: nil,
        paintFirst: false,
        shadow: "rgba(0,0,0,0.55):24:4:6",
        letterSpacing: 0
    ),
    TextPresetItem(
        key: "subtitle",
        name: String(localized: "小字副标题"),
        fill: "rgba(255,255,255,0.92)",
        fontSize: 44,
        fontWeight: .medium,
        textBackgroundColor: nil,
        stroke: nil,
        paintFirst: false,
        shadow: nil,
        letterSpacing: 0.176
    ),
    TextPresetItem(
        key: "marker",
        name: String(localized: "荧光笔"),
        fill: "#1a1a1a",
        fontSize: 104,
        fontWeight: .bold,
        textBackgroundColor: "#c6f135",
        stroke: nil,
        paintFirst: false,
        shadow: nil,
        letterSpacing: 0
    ),
]

private struct TextPresetTile: View {
    let preset: TextPresetItem
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var tileBackground: Color {
        if isLight(preset.fill) && preset.textBackgroundColor == nil {
            return Color(.sRGB, red: 47.0 / 255.0, green: 74.0 / 255.0, blue: 67.0 / 255.0, opacity: 1)
        }
        return Color(.sRGB, red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 247.0 / 255.0, opacity: 1)
    }

    var body: some View {
        let corner = CGFloat(10 * scale)
        let parsedStroke = parseStroke(preset.stroke)
        let parsedShadow = parseShadow(preset.shadow)
        let fillColor = inspectorColor(preset.fill) ?? .primary
        let bgBoxColor = inspectorColor(preset.textBackgroundColor)
        let strokeColor = inspectorColor(parsedStroke.color)

        Button(action: action) {
            ZStack {
                styledPresetLabel(
                    fillColor: fillColor,
                    strokeColor: strokeColor,
                    bgBoxColor: bgBoxColor,
                    shadow: parsedShadow
                )
            }
            .padding(.horizontal, 6 * scale)
            .frame(maxWidth: .infinity)
            .frame(height: 54 * scale)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(tileBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.6) : Color.separatorLine,
                        lineWidth: isHovered ? 1 : 0.5
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .scaleEffect(isHovered && !reduceMotion ? 1.02 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(String(localized: "套用「\(preset.name)」"))
        .accessibilityLabel(String(localized: "套用「\(preset.name)」"))
    }

    @ViewBuilder
    private func styledPresetLabel(
        fillColor: Color,
        strokeColor: Color?,
        bgBoxColor: Color?,
        shadow: ParsedShadow?
    ) -> some View {
        let label = ZStack {
            if let strokeColor {
                if preset.paintFirst {
                    strokeOutline(color: strokeColor, radius: CGFloat(1.5 * scale))
                    baseText.foregroundStyle(fillColor)
                } else {
                    baseText.foregroundStyle(fillColor)
                    strokeOutline(color: strokeColor, radius: CGFloat(1.5 * scale))
                }
            } else {
                baseText.foregroundStyle(fillColor)
            }
        }
        .padding(.horizontal, CGFloat(bgBoxColor == nil ? 0 : 6 * scale))
        .padding(.vertical, CGFloat(bgBoxColor == nil ? 0 : 2 * scale))
        .background(bgBoxColor ?? .clear)

        if let shadow {
            let shadowColor = inspectorColor(shadow.color) ?? Color.black.opacity(0.55)
            label.shadow(
                color: shadowColor,
                radius: CGFloat(shadow.blur / 3 * scale),
                x: CGFloat(shadow.offsetX / 3 * scale),
                y: CGFloat(shadow.offsetY / 3 * scale)
            )
        } else {
            label
        }
    }

    private var baseText: some View {
        Text(preset.name)
            .tracking(CGFloat(preset.letterSpacingEm * 15 * scale))
            .scaledFont(.title3, weight: preset.fontWeight)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func strokeOutline(color: Color, radius: CGFloat) -> some View {
        let d = radius * 0.7071
        let offsets: [(CGFloat, CGFloat)] = [
            (radius, 0), (-radius, 0), (0, radius), (0, -radius),
            (d, d), (-d, d), (d, -d), (-d, -d),
        ]
        return ZStack {
            ForEach(Array(offsets.enumerated()), id: \.offset) { _, offset in
                baseText
                    .foregroundStyle(color)
                    .offset(x: offset.0, y: offset.1)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Style & Value Helpers

private let defaultFontSize: Double = 40

private struct ParsedStroke {
    let color: String?
    let width: Double?
}

private struct ParsedShadow {
    let color: String
    let blur: Double
    let offsetX: Double
    let offsetY: Double
}

private func jsonDouble(_ value: JSONValue) -> Double? {
    if let n = value.double, n.isFinite { return n }
    if let s = value.string?.trimmingCharacters(in: .whitespacesAndNewlines),
       !s.isEmpty,
       let n = Double(s),
       n.isFinite {
        return n
    }
    return nil
}

private func nonEmptyString(_ raw: String?) -> String? {
    guard let raw, !raw.isEmpty else { return nil }
    return raw
}

private func nonEmptyColor(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    if trimmed.isEmpty || lower == "transparent" || lower == "none" {
        return nil
    }
    return trimmed
}

private func normalizedFontWeight(_ value: JSONValue) -> String {
    switch value {
    case .string(let s):
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == "bold" { return "700" }
        if trimmed.isEmpty || trimmed == "normal" { return "400" }
        return trimmed
    case .number(let n) where n.isFinite && n > 0:
        return String(Int(n.rounded()))
    default:
        return "400"
    }
}

/// Shared with `web/render/text.ts`: explicit `letterSpacing` (px) wins;
/// legacy `charSpacing` (thousandths of an em) is converted using `fontSize`.
private func letterSpacingPx(_ style: JSONValue) -> Double {
    if !style["letterSpacing"].isNull, let px = jsonDouble(style["letterSpacing"]) {
        return px
    }
    let fs = (jsonDouble(style["fontSize"]).flatMap { $0 > 0 ? $0 : nil }) ?? defaultFontSize
    let legacy = jsonDouble(style["charSpacing"]) ?? 0
    return legacy * fs / 1000.0
}

/// Per-axis background padding (`web/render/text.ts`). Explicit zero overrides `padding`.
private func textBackgroundPadding(_ style: JSONValue) -> (x: Double, y: Double) {
    func read(_ value: JSONValue) -> Double {
        guard let n = jsonDouble(value) else { return 0 }
        return max(0, n)
    }
    let xRaw = style["paddingX"].isNull ? style["padding"] : style["paddingX"]
    let yRaw = style["paddingY"].isNull ? style["padding"] : style["paddingY"]
    return (read(xRaw), read(yRaw))
}

/// `"colour:width"` → its parts (a bare colour is 1px wide), matching `web/style.ts`.
private func parseStroke(_ raw: String?, fallbackWidth: Double? = nil) -> ParsedStroke {
    guard let raw, !raw.isEmpty else { return ParsedStroke(color: nil, width: nil) }
    if let colon = raw.lastIndex(of: ":"), colon > raw.startIndex {
        let colorPart = String(raw[..<colon])
        guard let color = nonEmptyColor(colorPart) else { return ParsedStroke(color: nil, width: nil) }
        let widthPart = String(raw[raw.index(after: colon)...])
        let parsedWidth = Double(widthPart)
        let width = (parsedWidth != nil && parsedWidth!.isFinite && parsedWidth! > 0) ? parsedWidth! : 1
        return ParsedStroke(color: color, width: width)
    }
    guard let color = nonEmptyColor(raw) else { return ParsedStroke(color: nil, width: nil) }
    let width = fallbackWidth.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
    return ParsedStroke(color: color, width: width)
}

/// `"colour:blur:offsetX:offsetY"` → its parts, matching `web/style.ts`.
private func parseShadow(_ raw: String?) -> ParsedShadow? {
    guard let raw, !raw.isEmpty else { return nil }
    let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    let color = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "rgba(0,0,0,0.6)"
    func num(_ index: Int, _ fallback: Double) -> Double {
        guard parts.indices.contains(index), let value = Double(parts[index]), value.isFinite else {
            return fallback
        }
        return value
    }
    return ParsedShadow(color: color, blur: num(1, 12), offsetX: num(2, 0), offsetY: num(3, 0))
}

/// Whether a CSS colour is light enough that it would vanish on paper (`web/Properties.tsx`).
private func isLight(_ css: String) -> Bool {
    let s = css.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let r: Double
    let g: Double
    let b: Double

    if s.hasPrefix("#") {
        let hex = String(s.dropFirst())
        guard hex.allSatisfy(\.isHexDigit), let value = UInt64(hex, radix: 16) else { return false }
        switch hex.count {
        case 3:
            r = Double(((value >> 8) & 0xF) * 17)
            g = Double(((value >> 4) & 0xF) * 17)
            b = Double((value & 0xF) * 17)
        case 6:
            r = Double((value >> 16) & 0xFF)
            g = Double((value >> 8) & 0xFF)
            b = Double(value & 0xFF)
        case 8:
            r = Double((value >> 24) & 0xFF)
            g = Double((value >> 16) & 0xFF)
            b = Double((value >> 8) & 0xFF)
        default:
            return false
        }
    } else if (s.hasPrefix("rgba(") || s.hasPrefix("rgb(")), let close = s.firstIndex(of: ")") {
        let prefixLength = s.hasPrefix("rgba(") ? 5 : 4
        let start = s.index(s.startIndex, offsetBy: prefixLength)
        let parts = s[start..<close]
            .split(separator: ",")
            .prefix(3)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3,
              let rv = Double(parts[0]), rv.isFinite,
              let gv = Double(parts[1]), gv.isFinite,
              let bv = Double(parts[2]), bv.isFinite else {
            return false
        }
        r = rv
        g = gv
        b = bv
    } else {
        return false
    }

    return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0 > 0.7
}

private func nearlyEqual(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) <= 1e-6
}

private func formatSignedInt(_ value: Double) -> String {
    let rounded = Int(value.rounded())
    return "\(rounded == 0 ? 0 : rounded)"
}

private func formatCompactNumber(_ value: Double) -> String {
    let clean = value == 0 ? 0 : value
    if clean.isFinite && clean.rounded() == clean && abs(clean) < 1e15 {
        return String(Int(clean))
    }
    var formatted = String(format: "%.4f", clean)
    while formatted.contains(".") && (formatted.hasSuffix("0") || formatted.hasSuffix(".")) {
        formatted.removeLast()
    }
    return formatted
}
