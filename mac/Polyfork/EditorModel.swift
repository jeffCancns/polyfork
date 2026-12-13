#if os(macOS)
import AppKit
/// A board thumbnail: NSImage on the Mac, UIImage on iOS.
typealias EditorImage = NSImage
#else
import UIKit
typealias EditorImage = UIImage
#endif
import Observation
import WebKit

/// What the editor page reports to the app: everything the native toolbar and
/// layer panel show. Sent by `web/src/editor/nativeBridge.ts` whenever it changes.
struct EditorState: Decodable, Equatable {
    var projectID = ""
    /// The board on show (board_xxx).
    var board = ""
    var name = ""
    var isTemplate = false
    /// A template opened for viewing: browsing only.
    var viewOnly = false
    var ready = false
    /// saved, saving, dirty or error.
    var saveState = "saved"
    var canUndo = false
    var canRedo = false
    /// Percent.
    var zoom = 100
    var selected: [String] = []
    var rows: [EditorLayerRow] = []
    var libraryOpen = false
    var paletteOpen = false
    var exportOpen = false
    /// 使用此模板 is copying the template.
    var starting = false
    /// properties (the native panel) or comments (the web's AI panel).
    var rightPanel = "properties"
    /// Boards in the work: more than one offers exporting them all.
    var boardCount = 1
    /// Every board in order (thumbnails come separately, in EditorModel.thumbs).
    var boards: [EditorBoard] = []
    /// The AI edit conversation, as the page keeps it.
    var ai = EditorAI()
    /// The open drawer: library (insert), replace, background, palette, or nil.
    var drawer: String?
    /// Where the selection comment box goes, or nil to hide it.
    var commentFrame: EditorCommentFrame?
    /// The picture the crop sheet is open for, or nil.
    var crop: EditorCrop?
    /// A template on view with nothing selected: its cover's facts, or nil.
    var cover: EditorCoverInfo?
    /// Pictures are being dragged over the canvas.
    var dropping = false
    /// The shortcut sheet is up.
    var help = false
    /// The platform preview is up.
    var platformPreview = false
    /// The platform id this work is previewed on.
    var platform = ""
    /// The board's canvas: width, height, background, backgroundImage…
    var canvas: JSONValue = .null
    /// Every selected layer in full (the document's own JSON), back to front.
    var selection: [JSONValue] = []

    private enum CodingKeys: String, CodingKey {
        case projectID, board, name, isTemplate, viewOnly, ready, saveState, canUndo, canRedo, zoom, selected, rows
        case libraryOpen, paletteOpen, exportOpen, starting, rightPanel, boardCount, boards, ai, drawer, commentFrame, crop, cover, dropping, help, platformPreview, platform, canvas, selection
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        projectID = v(.projectID, ""); board = v(.board, ""); name = v(.name, "")
        isTemplate = v(.isTemplate, false); viewOnly = v(.viewOnly, false); ready = v(.ready, false)
        saveState = v(.saveState, "saved"); canUndo = v(.canUndo, false); canRedo = v(.canRedo, false)
        zoom = v(.zoom, 100); selected = v(.selected, []); rows = v(.rows, [])
        libraryOpen = v(.libraryOpen, false); paletteOpen = v(.paletteOpen, false); exportOpen = v(.exportOpen, false)
        starting = v(.starting, false); rightPanel = v(.rightPanel, "properties"); boardCount = v(.boardCount, 1); boards = v(.boards, []); ai = v(.ai, EditorAI()); drawer = try? c.decodeIfPresent(String.self, forKey: .drawer)
        commentFrame = try? c.decodeIfPresent(EditorCommentFrame.self, forKey: .commentFrame)
        crop = try? c.decodeIfPresent(EditorCrop.self, forKey: .crop)
        cover = try? c.decodeIfPresent(EditorCoverInfo.self, forKey: .cover)
        dropping = v(.dropping, false)
        help = v(.help, false); platformPreview = v(.platformPreview, false); platform = v(.platform, "")
        canvas = v(.canvas, .null); selection = v(.selection, [])
    }
}

/// Any JSON value: the document's layers and canvas as the page has them,
/// whose fields depend on the layer's kind.
enum JSONValue: Decodable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    /// A field of an object; .null when absent or not an object.
    subscript(key: String) -> JSONValue {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    var string: String? { if case .string(let s) = self { return s }; return nil }
    var double: Double? { if case .number(let n) = self { return n }; return nil }
    var int: Int? { double.map { Int($0.rounded()) } }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    var isNull: Bool { self == .null }

    /// Back to Foundation types, to send in a command.
    var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let b): b
        case .number(let n): n
        case .string(let s): s
        case .array(let a): a.map(\.any)
        case .object(let o): o.mapValues(\.any)
        }
    }
}

/// Where a template's cover came from, shown while viewing the template.
struct EditorCoverInfo: Decodable, Equatable {
    var source: String?
    var author: String?
    var likes: Double?
    var link: String?
    var note: String?
    var tags: [String]?
}

/// An image layer to crop: its picture and its current crop window, in the
/// picture's natural pixels (nil = uncropped).
struct EditorCrop: Decodable, Equatable, Identifiable {
    struct Window: Codable, Equatable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }
    var id: String
    /// Relative (/assets/…) or absolute.
    var url: String
    var crop: Window?
    /// The canvas's width / height, offered as a ratio preset.
    var canvasRatio: Double
}

/// The selection's frame for the comment box, in page (CSS) pixels: left,
/// top, right, bottom are inside the stage (whose size is width × height),
/// and the stage itself starts at stageX, stageY in the page. Multiply by the
/// web view's pageZoom for view points.
struct EditorCommentFrame: Decodable, Equatable {
    var left: Double
    var top: Double
    var right: Double
    var bottom: Double
    var width: Double
    var height: Double
    var stageX: Double
    var stageY: Double
}

/// The AI edit panel's state (the web's useEditComments).
struct EditorAI: Decodable, Equatable {
    var comments: [EditorComment] = []
    var providers: [EditorAIProvider] = []
    /// The chosen provider id (codex, claude, gemini).
    var provider = "codex"
    var error = ""
    var loaded = false
    var sending = false
    var cancelling = false
    /// A comment is being worked on.
    var running = false
    /// Some AI is installed.
    var available = false
    /// What a new comment is about: the selected layers' names, or 整个画板.
    var target = String(localized: "整个画板")
}

struct EditorAIProvider: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
    var available: Bool
}

/// One request to the AI and its answer.
struct EditorComment: Decodable, Equatable, Identifiable {
    var id: String
    var boardId: String
    var layerIds: [String]
    /// What it was about, in words.
    var target: String
    var text: String
    var provider: String
    /// running, done, failed, cancelled or needs_info.
    var status: String
    var reply: String
    /// ISO 8601.
    var createdAt: String
}

/// A board of the work, for the board strip.
struct EditorBoard: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
}

/// One row of the layer panel, front to back; the last is the virtual 背景.
struct EditorLayerRow: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
    /// text, image, shape, group or background.
    var type: String
    var visible: Bool
    var locked: Bool
    /// The second line: 文字 · 已锁定 and so on. Empty for a visible background.
    var subtitle: String
    /// A longer summary for the tooltip.
    var preview: String
    var thumb: EditorThumb

    var isBackground: Bool { type == "background" }
}

/// What the row's small picture shows.
enum EditorThumb: Decodable, Equatable {
    case background(color: String?, image: String?)
    case image(url: String)
    case text(char: String, color: String, background: String?)
    /// shape is rect, ellipse or triangle.
    case shape(shape: String, fill: String, rounded: Bool)
    /// arrow is none, end or both.
    case line(color: String, dashed: Bool, arrow: String)
    case group

    private enum Key: String, CodingKey { case kind, color, image, url, char, background, shape, fill, rounded, dashed, arrow }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "background":
            self = .background(color: try c.decodeIfPresent(String.self, forKey: .color),
                               image: try c.decodeIfPresent(String.self, forKey: .image))
        case "image":
            self = .image(url: try c.decode(String.self, forKey: .url))
        case "text":
            self = .text(char: try c.decode(String.self, forKey: .char),
                         color: try c.decode(String.self, forKey: .color),
                         background: try c.decodeIfPresent(String.self, forKey: .background))
        case "shape":
            self = .shape(shape: try c.decode(String.self, forKey: .shape),
                          fill: try c.decode(String.self, forKey: .fill),
                          rounded: try c.decode(Bool.self, forKey: .rounded))
        case "line":
            self = .line(color: try c.decode(String.self, forKey: .color),
                         dashed: try c.decode(Bool.self, forKey: .dashed),
                         arrow: try c.decode(String.self, forKey: .arrow))
        default:
            self = .group
        }
    }
}

/// One entry of the right-click menu, as the page builds it for the current selection.
struct EditorMenuItem: Decodable, Identifiable {
    var separator = false
    var label = ""
    /// The shortcut, already written for display (⌘C).
    var keys = ""
    var danger = false
    var disabled = false
    /// Its place in the page's list: what `runMenuItem` sends back.
    var id = 0

    private enum Key: String, CodingKey { case separator, label, keys, danger, disabled }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        separator = try c.decodeIfPresent(Bool.self, forKey: .separator) ?? false
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        keys = try c.decodeIfPresent(String.self, forKey: .keys) ?? ""
        danger = try c.decodeIfPresent(Bool.self, forKey: .danger) ?? false
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
    }
}

/// The add tools of the toolbar.
enum EditorTool: String { case text, rect, ellipse }

/// The four kinds of line in the 直线 menu.
enum EditorLine: String, CaseIterable, Identifiable {
    case solid, dashed, arrow, double
    var id: String { rawValue }
    var label: String {
        switch self {
        case .solid: String(localized: "实线")
        case .dashed: String(localized: "虚线")
        case .arrow: String(localized: "单向箭头")
        case .double: String(localized: "双向箭头")
        }
    }
}

/// The editor page's state and the calls into it, shared by the native
/// toolbar, the layer panel and the page itself.
///
/// The page sends its state through the `polyforkEditor` message handler; the
/// app calls `window.polyforkEditor.call(action, args)`, which answers with
/// whatever the page's handler returns. A call before the page is up does
/// nothing and returns nil.
@MainActor @Observable
final class EditorModel {
    private(set) var state = EditorState()
    /// The page has sent its state at least once: the editor is on screen.
    private(set) var connected = false
    /// Each board's picture (200 px wide), by board id, as the page draws them.
    private(set) var thumbs: [String: EditorImage] = [:]
    @ObservationIgnored private var thumbSources: [String: String] = [:]
    /// iOS: a long press on the canvas asks for this menu; the view shows it
    /// (the Mac pops it up itself). Cleared by whoever shows it.
    var canvasMenu: CanvasMenu?
    struct CanvasMenu: Identifiable {
        let id = UUID()
        let target: String?
        let items: [EditorMenuItem]
        /// Where it was asked for, in page (CSS) pixels.
        let x: Double
        let y: Double
    }
    /// The last failed call, for a banner. Cleared by whoever shows it.
    var error: String?
    /// A notice the page raised (copied, saved, a failure), for the window's banner.
    var notice: Banner?

    @ObservationIgnored weak var web: WKWebView?
    /// The local server, for uploads.
    @ObservationIgnored var base: URL?

    /// A new message from the page.
    func receive(_ json: String) {
        guard let data = json.data(using: .utf8) else { return }
        // The board thumbnails come on their own: {"kind":"thumbs","thumbs":{id: dataURL}}.
        if json.hasPrefix("{\"kind\":\"thumbs\"") {
            receiveThumbs(data)
            return
        }
        // A notice from the page: {"kind":"notice","notice":{"kind":"error"|"info","text":…}}.
        if json.hasPrefix("{\"kind\":\"notice\"") {
            struct M: Decodable { struct N: Decodable { let kind: String; let text: String }; let notice: N }
            if let m = try? JSONDecoder().decode(M.self, from: data) {
                notice = Banner(text: m.notice.text, isError: m.notice.kind == "error")
            }
            return
        }
        // A right-click on the canvas: {"kind":"contextMenu","target":id|null,"x":…,"y":…} (page px).
        if json.hasPrefix("{\"kind\":\"contextMenu\"") {
            showCanvasMenu(data)
            return
        }
        do {
            let next = try JSONDecoder().decode(EditorState.self, from: data)
            if next != state { state = next }
            connected = true
        } catch {
            #if DEBUG
            print("EditorModel: bad state", error)
            #endif
        }
    }

    /// Shows the page's right-click menu natively at the pointer. The page has
    /// already selected what was clicked; the items come from it, so they
    /// match the selection.
    private func showCanvasMenu(_ data: Data) {
        struct M: Decodable { let target: String?; let x: Double; let y: Double }
        guard let m = try? JSONDecoder().decode(M.self, from: data), let web else { return }
        Task { @MainActor in
            let items = await menuItems(for: m.target)
            #if os(iOS)
            _ = web
            canvasMenu = CanvasMenu(target: m.target, items: items, x: m.x, y: m.y)
            #else
            let z = web.pageZoom
            let y = web.isFlipped ? m.y * z : web.bounds.height - m.y * z
            popUpEditorMenu(items, in: web, at: NSPoint(x: m.x * z, y: y)) { [weak self] item in
                Task { await self?.runMenuItem(item, for: m.target) }
            }
            #endif
        }
    }

    private func receiveThumbs(_ data: Data) {
        struct M: Decodable { let thumbs: [String: String] }
        guard let m = try? JSONDecoder().decode(M.self, from: data) else { return }
        var next = thumbs
        for (id, url) in m.thumbs where thumbSources[id] != url {
            thumbSources[id] = url
            if let comma = url.firstIndex(of: ","), let bytes = Data(base64Encoded: String(url[url.index(after: comma)...])),
               let image = EditorImage(data: bytes) {
                next[id] = image
            }
        }
        if next != thumbs { thumbs = next }
    }

    /// The page went away (a reload, a crash): nothing it said still holds.
    func reset() {
        connected = false
        state = EditorState()
        thumbs = [:]
        thumbSources = [:]
    }

    // MARK: Boards

    func selectBoard(_ id: String) async { await run(["type": "selectBoard", "id": id]) }
    /// Adds a board; `index` is 1-based (where it lands), nil for the end.
    func addBoard(at index: Int? = nil) async {
        var cmd: [String: Any] = ["type": "addBoard"]
        if let index { cmd["index"] = index }
        await run(cmd)
    }
    func duplicateBoard(_ id: String) async { await run(["type": "duplicateBoard", "id": id]) }
    func removeBoard(_ id: String) async { await run(["type": "removeBoard", "id": id]) }
    func renameBoard(_ id: String, to name: String) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != state.boards.first(where: { $0.id == id })?.name else { return }
        await run(["type": "renameBoard", "id": id, "name": n])
    }
    /// Moves a board so it lands at 1-based `index`, as the web strip does.
    func moveBoard(_ id: String, to index: Int) async { await run(["type": "moveBoard", "id": id, "index": index]) }

    /// Calls the page. Fails quietly (nil) when it is not up; a handler's
    /// error lands in `error`.
    @discardableResult
    func call(_ action: String, _ args: Any? = nil) async -> Any? {
        guard let web else { return nil }
        do {
            let value = try await web.callAsyncJavaScript(
                "if (!window.polyforkEditor) return null; return await window.polyforkEditor.call(action, args);",
                arguments: ["action": action, "args": args ?? NSNull()],
                contentWorld: .page)
            return value is NSNull ? nil : value
        } catch {
            self.error = Self.message(of: error)
            return nil
        }
    }

    private static func message(of error: Error) -> String {
        let ns = error as NSError
        if let m = ns.userInfo["WKJavaScriptExceptionMessage"] as? String { return m.replacingOccurrences(of: "Error: ", with: "") }
        return ns.localizedDescription
    }

    // MARK: Commands

    /// Runs one editor command (the same JSON the CLI and AI send).
    func run(_ command: [String: Any]) async { await call("run", command) }
    func undo() async { await run(["type": "undo"]) }
    func redo() async { await run(["type": "redo"]) }

    func select(_ ids: [String]) async { await call("select", ids) }

    /// Renames the work. Returns the name it ends up with.
    func rename(_ name: String) async -> String {
        (await call("rename", name) as? String) ?? state.name
    }

    func add(_ tool: EditorTool) async { await call("tool", tool.rawValue) }
    func addLine(_ kind: EditorLine) async { await call("line", kind.rawValue) }
    /// Opens the file picker for pictures to add.
    func uploadImages() async { await call("uploadImages") }

    func toggleLibrary() async { await call("library") }
    func togglePalette() async { await call("palette") }
    func toggleExport() async { await call("export") }
    func showPlatformPreview() async { await call("platformPreview") }
    func toggleHelp() async { await call("help") }

    func zoomIn() async { await call("zoomIn") }
    func zoomOut() async { await call("zoomOut") }
    func zoomToFit() async { await call("zoomFit") }
    /// 1 = 100%.
    func zoom(to scale: Double) async { await call("zoomTo", scale) }

    func editTemplate() async { await call("editTemplate") }
    func useTemplate() async { await call("useTemplate") }
    func openTemplates() async { await call("templates") }

    // MARK: Layers

    func setVisible(_ row: EditorLayerRow, _ visible: Bool) async {
        await run(["type": "setVisible", "id": row.id, "visible": visible])
    }

    func setLocked(_ row: EditorLayerRow, _ locked: Bool) async {
        await run(["type": "setLocked", "id": row.id, "locked": locked])
    }

    func renameLayer(_ row: EditorLayerRow, to name: String) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != row.name, !row.isBackground else { return }
        await run(["type": "renameLayer", "id": row.id, "name": n])
    }

    /// Moves the dragged row to just above (in front of) or below `target`,
    /// as the web panel does. Rows are front to back, the document's indices
    /// back to front; the background row takes no part.
    func move(_ dragged: String, onto target: String, above: Bool) async {
        let stack = state.rows.filter { !$0.isBackground }
        let n = stack.count
        guard dragged != target,
              let d = stack.firstIndex(where: { $0.id == dragged }),
              let t = stack.firstIndex(where: { $0.id == target }) else { return }
        let from = n - 1 - d
        let to = n - 1 - t
        let index = above ? (from < to ? to : to + 1) : (from < to ? to - 1 : to)
        guard index != from else { return }
        await run(["type": "setZIndex", "id": dragged, "index": index])
    }

    /// The right-click menu for `target` (a layer id, or nil for none). The
    /// layer should be selected first, as a right-click does.
    func menuItems(for target: String?) async -> [EditorMenuItem] {
        guard let raw = await call("menuItems", target.map { $0 as Any } ?? NSNull()),
              let data = try? JSONSerialization.data(withJSONObject: raw),
              var items = try? JSONDecoder().decode([EditorMenuItem].self, from: data) else { return [] }
        for i in items.indices { items[i].id = i }
        return items
    }

    func runMenuItem(_ item: EditorMenuItem, for target: String?) async {
        await call("menuRun", ["target": target.map { $0 as Any } ?? NSNull(), "index": item.id])
    }

    // MARK: Properties panel

    /// Runs a command and selects the layers it made (a duplicate, a group).
    func runSelect(_ command: [String: Any]) async { await call("runSelect", command) }

    /// Shows a control's value on the canvas before it is committed (while
    /// dragging a slider, say); nil cancels it. `key` is one of the page's
    /// PreviewKey names (opacity, x, y, width, height, rotation, style, …).
    func preview(_ id: String, key: String, value: Any?) async {
        await call("preview", ["id": id, "key": key, "value": value ?? NSNull()])
    }

    func showProperties() async { await call("rightPanel", "properties") }
    func showComments() async { await call("rightPanel", "comments") }
    /// Opens the material library to pick a replacement picture for an image layer.
    func pickFromLibrary(_ id: String) async { await call("pickFromLibrary", id) }
    /// Opens the library's backgrounds for the canvas.
    func pickBackground() async { await call("pickBackground") }
    func crop(_ id: String) async { await call("crop", id) }

    /// Uploads a picture to the local server; returns its /assets/ URL.
    func uploadAsset(_ data: Data, filename: String, mime: String) async throws -> String {
        guard let base else { throw URLError(.notConnectedToInternet) }
        var request = URLRequest(url: base.appendingPathComponent("api/assets"))
        request.httpMethod = "POST"
        let boundary = "dv-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let (out, response) = try await URLSession.shared.upload(for: request, from: body)
        struct R: Decodable { struct A: Decodable { let url: String }; let asset: A?; let error: String? }
        let r = try? JSONDecoder().decode(R.self, from: out)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let url = r?.asset?.url else {
            throw NSError(domain: "Polyfork", code: 1, userInfo: [NSLocalizedDescriptionKey: r?.error ?? String(localized: "上传失败")])
        }
        return url
    }

    // MARK: Shortcut sheet

    struct ShortcutSection: Identifiable {
        struct Row: Identifiable { let label: String; let keys: String; var id: String { label + keys } }
        let section: String
        let rows: [Row]
        var id: String { section }
    }

    /// The editor's keyboard shortcuts, as the page lists them.
    func shortcuts() async -> [ShortcutSection] {
        guard let raw = await call("shortcuts") as? [[String: Any]] else { return [] }
        return raw.map { s in
            ShortcutSection(section: s["section"] as? String ?? "",
                            rows: (s["rows"] as? [[String: Any]] ?? []).map {
                                .init(label: $0["label"] as? String ?? "", keys: $0["keys"] as? String ?? "")
                            })
        }
    }
    func closeHelp() async { await call("helpClose") }

    // MARK: Platform preview

    /// Remembers the platform this work is previewed on.
    func pickPlatform(_ id: String) async { await call("platformPick", id) }
    func closePlatformPreview() async { await call("platformClose") }

    /// The board on show as a PNG file (rendered by the page), for previews.
    func boardPreviewFile() async throws -> URL {
        let file = try await exportImage(ExportOptions(format: "png", scale: 1))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("polyfork-preview-\(UUID().uuidString).png")
        try file.data.write(to: url)
        return url
    }

    // MARK: Crop

    /// Crops the picture to `window` (natural pixels), or undoes any crop with nil.
    func applyCrop(_ window: EditorCrop.Window?) async {
        let arg: Any = window.map { ["x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height] } ?? NSNull()
        await call("cropApply", arg)
    }
    func cancelCrop() async { await call("cropClose") }

    // MARK: Drawers

    /// A material picked in the library drawer: inserted, or used for the
    /// picture being replaced or the background being picked, as the drawer is open for.
    func pickMaterial(_ item: LibraryItem) async {
        guard let url = item.url, !url.isEmpty else { error = String(localized: "这个素材没有图片地址"); return }
        let json: [String: Any] = ["id": item.id, "name": item.name, "url": url, "width": item.width,
                                   "height": item.height, "category": item.category]
        await call("drawerPick", json)
    }
    /// The background drawer's 从本地上传: the page opens its file picker.
    func uploadBackground() async { await call("drawerUploadBackground") }
    func closeDrawer() async { await call("drawerClose") }
    /// Applies a palette to the board on show (one undo step).
    func applyPalette(_ id: String) async -> Bool { (await call("applyPalette", id) as? Bool) ?? false }

    // MARK: AI edit panel

    /// Sends a comment about the selection (or the board); true when it went.
    @discardableResult
    func submitComment(_ text: String) async -> Bool { await submitCommentID(text) != nil }
    /// Sends a comment and returns its id (to follow its outcome), nil when it did not go.
    func submitCommentID(_ text: String) async -> String? { await call("aiSubmit", ["text": text]) as? String }
    /// Sends a failed or cancelled comment again.
    func retryComment(_ c: EditorComment) async { await call("aiSubmit", ["retryId": c.id]) }
    func cancelComment() async { await call("aiCancel") }
    func setAIProvider(_ id: String) async { await call("aiProvider", id) }
    /// A new conversation: the AI forgets the earlier comments.
    func startOverComments() async { await call("aiStartOver") }
    /// Looks for installed AIs again.
    func detectAI() async { await call("aiDetect") }

    // MARK: Export

    /// The export panel's choices, as the web panel has them.
    struct ExportOptions {
        /// png, jpeg or webp.
        var format = "png"
        /// 1, 2 or 3.
        var scale = 1
        /// 0.3…1, for jpeg and webp.
        var quality = 0.92
        var transparent = false
        var onlySelected = false
        /// The board on show, or every board as a ZIP.
        var allBoards = false
    }

    struct ExportedFile {
        let filename: String
        let mime: String
        let data: Data
    }

    /// Renders the export in the page (the canvas's own renderer, so the same
    /// pixels). Throws with the page's message when it fails.
    func exportImage(_ o: ExportOptions) async throws -> ExportedFile {
        guard let web else { throw NSError(domain: "Polyfork", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "编辑器还没准备好")]) }
        let args: [String: Any] = [
            "format": o.format, "scale": o.scale, "quality": o.quality, "transparent": o.transparent,
            "onlySelected": o.onlySelected, "scope": o.allBoards ? "all" : "current",
        ]
        let raw: Any?
        do {
            raw = try await web.callAsyncJavaScript(
                "return await window.polyforkEditor.call('exportImage', args);",
                arguments: ["args": args], contentWorld: .page)
        } catch {
            throw NSError(domain: "Polyfork", code: 1, userInfo: [NSLocalizedDescriptionKey: Self.message(of: error)])
        }
        guard let out = raw as? [String: Any], let name = out["filename"] as? String,
              let b64 = out["data"] as? String, let data = Data(base64Encoded: b64) else {
            throw NSError(domain: "Polyfork", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "导出失败")])
        }
        return ExportedFile(filename: name, mime: out["mime"] as? String ?? "", data: data)
    }

    // MARK: Link

    /// The polyfork:// link to this work and the board on show: what to hand an agent.
    var link: String {
        let short = state.board.hasPrefix("board_") ? String(state.board.dropFirst(6)) : state.board
        return "polyfork://\(state.projectID)" + (short.isEmpty ? "" : "?b=\(short)")
    }

    func copyLink() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        #else
        UIPasteboard.general.string = link
        #endif
    }
}
