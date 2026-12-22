import Foundation

// The Mac's Polyfork server, reached through `tailscale serve`. Every call is a
// plain HTTP request to the same API the desktop editor uses (docs/API.md).

struct Project: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    let revision: Int
    let updatedAt: Date
    // What the template library keeps about a cover. Optional, so an older
    // Mac's answers still decode.
    var kind: String?
    var tags: [String]?
    var note: String?
    var link: String?
    var source: String?
    var author: String?
    var likes: Int?
}

/// A tag and how many projects carry it.
struct TagCount: Decodable, Hashable {
    let name: String
    let count: Int
}

struct Board: Decodable, Identifiable, Hashable {
    struct Canvas: Decodable, Hashable { let width: Double; let height: Double }
    let id: String
    let name: String
    let canvas: Canvas
    /// Only the count matters here: an empty board gets different suggestions.
    private struct Layer: Decodable, Hashable {}
    private let layers: [Layer]?
    var isEmpty: Bool { layers?.isEmpty ?? true }
}

/// A stock canvas size, as the Mac's "new project" offers it.
struct CanvasPreset: Decodable, Identifiable, Hashable {
    let key: String
    let name: String
    let width: Int
    let height: Int
    var id: String { key }
}

struct ProjectDocument: Decodable {
    let active: String
    let boards: [Board]
}

struct ProjectDetail: Decodable {
    let id: String
    let name: String
    let revision: Int
    let document: ProjectDocument
}

struct AIProvider: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let available: Bool
    /// ready, missing, signedOut, needsKey or unknown; absent from older servers.
    var status: String?
    /// For needsKey: the environment variable the AI's model service reads.
    var detail: String?
    /// What to run on the computer to install it, and to sign in.
    var install: String?
    var login: String?
    var site: String?

    /// How the latest edit with it went, when that says whether it works.
    struct LastEdit: Decodable, Hashable { let worked: Bool; let reply: String; let date: Date }
    var lastEdit: LastEdit?

    /// The state: a problem the server found, then how the latest edit went
    /// ("failing", or ready), then the server's word. Older servers only say
    /// whether it is installed, which is not the same as ready: "unverified".
    var state: String {
        let reported = status ?? (available ? "unverified" : "missing")
        guard ["ready", "unknown", "unverified"].contains(reported), let lastEdit else { return reported }
        return lastEdit.worked ? "ready" : "failing"
    }
    /// Worth sending a request to: ready, or the check could not tell.
    var isReady: Bool { ["ready", "unknown", "unverified"].contains(state) }
}

struct EditComment: Decodable, Identifiable, Hashable {
    let id: String
    let boardId: String
    let text: String
    let provider: String
    let session: String?
    let status: String
    let reply: String
    let createdAt: Date

    var isRunning: Bool { status == "running" }
}

struct History: Decodable { let canUndo: Bool; let canRedo: Bool }

struct LibraryCategory: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let count: Int
}

struct LibraryItem: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    /// The category's name (not its id).
    let category: String
    let width: Int
    let height: Int
    /// The category's id; optional so an older Mac's answers still decode.
    var categoryId: String?
    /// The picture's own address (/assets/…), as a layer uses it.
    var url: String?
    var tags: [String]?
    var description: String?
}

private struct Uploaded: Decodable {}
private struct ServerFailure: Decodable { let error: String? }

struct APIError: LocalizedError {
    let message: String
    /// The HTTP status, when the server answered with an error.
    var status: Int?
    var errorDescription: String? { message }
}

struct API {
    let base: URL

    /// Accepts what people type: a bare MagicDNS name gets http://, a trailing slash is dropped.
    /// Only the first word counts, so a pasted line such as `tailscale serve status`
    /// output ("http://mac.tail1234.ts.net/ |-- proxy …") still works.
    static func normalize(_ text: String) -> URL? {
        guard var s = text.split(whereSeparator: \.isWhitespace).first.map(String.init) else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            for f in [Date.ISO8601FormatStyle(includingFractionalSeconds: true), Date.ISO8601FormatStyle()] {
                if let date = try? Date(s, strategy: f) { return date }
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(s)"))
        }
        return d
    }()

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError {
            throw APIError(message: Self.describe(error))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? Self.decoder.decode(ServerFailure.self, from: data))?.error
            if status == 403, message == nil { throw APIError(message: String(localized: "Mac 拒绝了这台设备，请确认 iPhone 和 Mac 登录的是同一个 Tailscale 账号")) }
            throw APIError(message: message ?? String(localized: "Mac 返回了错误（\(status)）"), status: status)
        }
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError(message: String(localized: "Mac 上的 Polyfork 版本和这个 App 不匹配，请更新桌面版"))
        }
    }

    private static func describe(_ error: URLError) -> String {
        #if os(macOS)
        // The Mac app talks to its own server on this Mac.
        if [.cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .timedOut].contains(error.code) {
            return String(localized: "连不上 Polyfork 服务，请退出 App 再打开")
        }
        #endif
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            return String(localized: "找不到这台 Mac。请确认 iPhone 上的 Tailscale 已连接，地址拼写正确")
        case .cannotConnectToHost, .networkConnectionLost, .timedOut:
            return String(localized: "连不上 Mac。请确认 Mac 没有睡眠、Polyfork 正在运行，并已执行 tailscale serve")
        case .notConnectedToInternet:
            return String(localized: "iPhone 没有联网")
        case .appTransportSecurityRequiresSecureConnection:
            return String(localized: "这个地址只能用 HTTPS，请输入 Tailscale 的 ts.net 地址")
        default:
            return error.localizedDescription
        }
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:], as type: T.Type) async throws -> T {
        try await send(URLRequest(url: url(path, query)), as: type)
    }

    func json<T: Decodable>(_ method: String, _ path: String, _ body: [String: Any], as type: T.Type) async throws -> T {
        var r = URLRequest(url: url(path))
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(r, as: type)
    }

    // MARK: Endpoints

    func health() async throws {
        struct Health: Decodable { let ok: Bool }
        _ = try await get("api/health", as: Health.self)
    }

    func projects(query: String = "") async throws -> [Project] {
        struct R: Decodable { let projects: [Project] }
        return try await get("api/projects", query.isEmpty ? [:] : ["q": query], as: R.self).projects
    }

    func project(_ id: String) async throws -> ProjectDetail {
        struct R: Decodable { let project: ProjectDetail }
        return try await get("api/projects/\(id)", as: R.self).project
    }

    func presets() async throws -> [CanvasPreset] {
        struct R: Decodable { let presets: [CanvasPreset] }
        // An older Mac lists sizes that have since changed: the 抖音 cover as
        // 9:16 (up to 1.0.3), the 小红书 square as 1:1 (up to 1.0.5).
        let square = CanvasPreset(key: "xhs-4-3", name: "小红书方图 4:3", width: 1440, height: 1080)
        var listed = try await get("api/canvas-presets", as: R.self).presets.compactMap { p -> CanvasPreset? in
            switch p.key {
            case "douyin-9-16": CanvasPreset(key: "douyin-3-4", name: "抖音封面 3:4", width: 1080, height: 1440)
            case "xhs-4-3": square
            default: p
            }
        }
        if let i = listed.firstIndex(where: { $0.key == "xhs-1-1" }) {
            if listed.contains(where: { $0.key == "xhs-4-3" }) { listed.remove(at: i) } else { listed[i] = square }
        }
        return listed
    }

    /// The template library on the Mac: projects saved as templates.
    func templates(query: String = "", tag: String = "") async throws -> [Project] {
        struct R: Decodable { let projects: [Project] }
        var q = ["kind": "template"]
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { q["q"] = text }
        if !tag.isEmpty { q["tag"] = tag }
        return try await get("api/projects", q, as: R.self).projects
    }

    /// The tags in use on templates (or works), with how many carry each.
    func projectTags(kind: String = "template") async throws -> [TagCount] {
        struct R: Decodable { let tags: [TagCount] }
        return try await get("api/projects/tags", ["kind": kind], as: R.self).tags
    }

    /// Changes a project's metadata: any of name, kind, tags ([String]), note,
    /// link, source, author (String) and likes (Int).
    func updateProject(_ id: String, _ fields: [String: Any]) async throws {
        _ = try await json("PATCH", "api/projects/\(id)", fields, as: OK.self)
    }

    /// Keeps a picture as a template: image data, or the URL of one (`ref`).
    /// `fields` may carry name, tags (joined by commas), note, link, source, author, likes.
    func templateFromImage(data: Data? = nil, filename: String = "cover.png", mime: String = "image/png", ref: String? = nil, fields: [String: String] = [:]) async throws -> Project {
        struct R: Decodable { let project: Project }
        let boundary = "polyfork-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("kind", "template")
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) where !v.isEmpty { field(k, v) }
        if let ref { field("ref", ref) }
        if let data {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: url("api/projects/from-image"))
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return try await send(r, as: R.self).project
    }

    /// A new blank work at a preset size.
    func createProject(preset: CanvasPreset, name: String) async throws -> Project {
        struct Created: Decodable { struct P: Decodable { let id: String }; let project: P }
        let id = try await json("POST", "api/projects", ["width": preset.width, "height": preset.height, "name": name], as: Created.self).project.id
        guard let made = try await projects().first(where: { $0.id == id }) else { throw APIError(message: String(localized: "新作品已建好，但没能打开，请下拉刷新")) }
        return made
    }

    /// A new blank work at any size.
    func createProject(width: Int, height: Int, name: String) async throws -> Project {
        struct Created: Decodable { struct P: Decodable { let id: String }; let project: P }
        let id = try await json("POST", "api/projects", ["width": width, "height": height, "name": name], as: Created.self).project.id
        guard let made = try await projects().first(where: { $0.id == id }) else { throw APIError(message: String(localized: "新作品已建好，但没能打开，请刷新")) }
        return made
    }

    /// A new work copied from a template.
    func useTemplate(_ template: Project) async throws -> Project {
        struct R: Decodable { let project: Project }
        return try await json("POST", "api/projects/\(template.id)/duplicate", ["kind": "design"], as: R.self).project
    }

    func thumbnailURL(_ p: Project) -> URL { url("api/projects/\(p.id)/thumbnail", ["rev": String(p.revision)]) }

    // MARK: Project actions (the card's context menu)

    private struct OK: Decodable {}

    func renameProject(_ id: String, to name: String) async throws {
        _ = try await json("PATCH", "api/projects/\(id)", ["name": name], as: OK.self)
    }

    /// Moves a work into the template library ("template") or back ("design").
    func setKind(_ id: String, _ kind: String) async throws {
        _ = try await json("PATCH", "api/projects/\(id)", ["kind": kind], as: OK.self)
    }

    func duplicateProject(_ id: String) async throws -> Project {
        struct R: Decodable { let project: Project }
        return try await json("POST", "api/projects/\(id)/duplicate", ["kind": "design"], as: R.self).project
    }

    func deleteProject(_ id: String) async throws {
        _ = try await json("DELETE", "api/projects/\(id)", [:], as: OK.self)
    }

    /// A rendered board. `version` only defeats caches between edits.
    func boardImageURL(project: String, board: Board, longestSide: Double, version: Int) -> URL {
        let scale = min(1, longestSide / max(board.canvas.width, board.canvas.height, 1))
        return url("api/projects/\(project)/export.png", ["board": board.id, "scale": String(format: "%.3f", max(scale, 0.05)), "v": String(version)])
    }

    func exportPNG(project: String, board: String) async throws -> Data {
        let (data, response) = try await Self.session.data(from: url("api/projects/\(project)/export.png", ["board": board]))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError(message: String(localized: "导出失败，请稍后再试")) }
        return data
    }

    /// One board rendered by the Mac with the export options the editor offers.
    /// `format` is png, jpg or webp; `quality` (0.05–1) applies to jpg and webp.
    func exportImage(project: String, board: String, format: String, scale: Double, transparent: Bool = false, quality: Double? = nil) async throws -> Data {
        var q = ["board": board, "scale": String(format: "%g", scale)]
        if format == "png" && transparent { q["transparent"] = "true" }
        if let quality, format != "png" { q["quality"] = String(format: "%.2f", quality) }
        let (data, response) = try await Self.session.data(from: url("api/projects/\(project)/export.\(format)", q))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            struct Failure: Decodable { let error: String? }
            let reason = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw APIError(message: reason.map { String(localized: "导出失败：\($0)") } ?? String(localized: "导出失败，请稍后再试"))
        }
        return data
    }

    /// undo / redo: the same history stack as the Mac editor.
    func history(project: String, command: String) async throws -> History {
        struct R: Decodable { let history: History? }
        let r = try await json("POST", "api/projects/\(project)/commands", ["type": command], as: R.self)
        return r.history ?? History(canUndo: true, canRedo: false)
    }

    /// `fresh` checks again now instead of answering from the last check.
    func providers(fresh: Bool = false) async throws -> [AIProvider] {
        struct R: Decodable { let providers: [AIProvider] }
        return try await get("api/ai/providers", fresh ? ["fresh": "1"] : [:], as: R.self).providers
    }

    func comments(project: String) async throws -> [EditComment] {
        struct R: Decodable { let comments: [EditComment] }
        return try await get("api/projects/\(project)/comments", as: R.self).comments
    }

    func comment(project: String, board: String, text: String, provider: String, session: String) async throws -> EditComment {
        struct R: Decodable { let comment: EditComment }
        let body: [String: Any] = ["boardId": board, "layerIds": [String](), "text": text, "provider": provider, "session": session]
        return try await json("POST", "api/projects/\(project)/comments", body, as: R.self).comment
    }

    func cancel(project: String, comment: String) async throws {
        struct R: Decodable { let comment: EditComment }
        _ = try await json("POST", "api/projects/\(project)/comments/\(comment)/cancel", [:], as: R.self)
    }

    func categories() async throws -> [LibraryCategory] {
        struct R: Decodable { let categories: [LibraryCategory] }
        return try await get("api/library/categories", as: R.self).categories
    }

    func items(category: String?, query: String = "", limit: Int = 200) async throws -> [LibraryItem] {
        struct R: Decodable { let items: [LibraryItem] }
        var q = ["limit": String(limit)]
        if let category { q["category"] = category }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { q["q"] = text }
        return try await get("api/library/items", q, as: R.self).items
    }

    func item(_ id: String) async throws -> LibraryItem {
        struct R: Decodable { let item: LibraryItem }
        return try await get("api/library/items/\(id)", as: R.self).item
    }

    /// Changes an item's name, category (id or name) or tags; nil leaves a field as it is.
    func updateItem(_ id: String, name: String? = nil, category: String? = nil, tags: [String]? = nil) async throws -> LibraryItem {
        struct R: Decodable { let item: LibraryItem }
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let category { body["category"] = category }
        if let tags { body["tags"] = tags }
        return try await json("PATCH", "api/library/items/\(id)", body, as: R.self).item
    }

    // MARK: Library categories

    func createCategory(_ name: String) async throws -> LibraryCategory {
        struct R: Decodable { let category: LibraryCategory }
        return try await json("POST", "api/library/categories", ["name": name], as: R.self).category
    }

    func renameCategory(_ id: String, to name: String) async throws {
        _ = try await json("PATCH", "api/library/categories/\(id)", ["name": name], as: OK.self)
    }

    /// Only an empty category can be deleted; the Mac says so otherwise.
    func deleteCategory(_ id: String) async throws {
        _ = try await json("DELETE", "api/library/categories/\(id)", [:], as: OK.self)
    }

    func itemThumbURL(_ item: LibraryItem) -> URL { url("api/library/items/\(item.id)/thumb", ["w": "480"]) }

    /// The item large enough to look at full screen.
    func itemImageURL(_ item: LibraryItem) -> URL { url("api/library/items/\(item.id)/thumb", ["w": "1024"]) }

    /// Moves an item to another category.
    func moveItem(_ id: String, to category: String) async throws {
        _ = try await json("PATCH", "api/library/items/\(id)", ["category": category], as: OK.self)
    }

    /// Takes an item out of the library; designs already using its picture keep it.
    func deleteItem(_ id: String) async throws {
        _ = try await json("DELETE", "api/library/items/\(id)", [:], as: OK.self)
    }

    /// `source` makes a re-upload of the same picture to the same category a no-op;
    /// `trim` cuts a PNG's transparent margins (as the web page asks for).
    func upload(image data: Data, filename: String, mime: String, category: String, source: String?, trim: Bool = false) async throws {
        let boundary = "polyfork-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("category", category)
        if let source { field("source", source) }
        if trim { field("trim", "true") }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: url("api/library/items"))
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        _ = try await send(r, as: Uploaded.self)
    }
}
