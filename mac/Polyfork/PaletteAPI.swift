import Foundation

/// The five colours a palette gives a design, as #RRGGBB.
struct PaletteColors: Codable, Hashable {
    var bg: String
    var text: String
    var highlight: String
    var text2: String
    var accent: String

    /// The roles in the order the editor lists them, with their names.
    static let roles: [(key: WritableKeyPath<PaletteColors, String>, label: String)] = [
        (\.bg, String(localized: "背景色")), (\.text, String(localized: "主文字色")), (\.highlight, String(localized: "高亮色")), (\.text2, String(localized: "次文字色")), (\.accent, String(localized: "点缀色")),
    ]
}

/// A saved palette; `imageUrl` is a server path ("/assets/…") or empty.
struct Palette: Decodable, Identifiable, Hashable {
    let id: String
    var name: String
    var imageUrl: String
    var bg: String
    var text: String
    var highlight: String
    var text2: String
    var accent: String

    var colors: PaletteColors {
        get { PaletteColors(bg: bg, text: text, highlight: highlight, text2: text2, accent: accent) }
        set { bg = newValue.bg; text = newValue.text; highlight = newValue.highlight; text2 = newValue.text2; accent = newValue.accent }
    }
}

/// What analysing a picture suggests: a name and the five colours, not yet saved.
struct PaletteDraft: Decodable, Hashable {
    var name: String
    var bg: String
    var text: String
    var highlight: String
    var text2: String
    var accent: String

    var colors: PaletteColors { PaletteColors(bg: bg, text: text, highlight: highlight, text2: text2, accent: accent) }
}

// The palette endpoints. Mac only: the iPhone app has no palette page.
extension API {
    private struct PaletteReply: Decodable { let palette: Palette }
    private struct Done: Decodable {}

    func palettes() async throws -> [Palette] {
        struct R: Decodable { let palettes: [Palette] }
        return try await get("api/palettes", as: R.self).palettes
    }

    func palette(_ id: String) async throws -> Palette {
        try await get("api/palettes/\(id)", as: PaletteReply.self).palette
    }

    /// The palette's original picture, or nil when it has none.
    func paletteImageURL(_ p: Palette) -> URL? {
        let path = p.imageUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? nil : url(path)
    }

    /// Suggests a palette from a picture (PNG, JPEG, GIF or WebP, up to 20 MB) without saving it.
    func analyzePalette(image: Data, filename: String, mime: String) async throws -> PaletteDraft {
        struct R: Decodable { let palette: PaletteDraft }
        return try await send(multipart("POST", "api/palettes/analyze", fields: [:], image: image, filename: filename, mime: mime), as: R.self).palette
    }

    /// Saves a new palette, with its original picture when given.
    func createPalette(name: String, colors: PaletteColors, image: Data? = nil, filename: String = "image.png", mime: String = "image/png") async throws -> Palette {
        try await savePalette("POST", "api/palettes", name: name, colors: colors, image: image, filename: filename, mime: mime)
    }

    /// Renames or recolours a palette; a picture replaces its original.
    func updatePalette(_ id: String, name: String, colors: PaletteColors, image: Data? = nil, filename: String = "image.png", mime: String = "image/png") async throws -> Palette {
        try await savePalette("PATCH", "api/palettes/\(id)", name: name, colors: colors, image: image, filename: filename, mime: mime)
    }

    func deletePalette(_ id: String) async throws {
        _ = try await json("DELETE", "api/palettes/\(id)", [:], as: Done.self)
    }

    /// Recolours a project's board (the first when `board` is nil) with a saved palette.
    func applyPalette(_ id: String, to project: String, board: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let board { body["board"] = board }
        _ = try await json("POST", "api/projects/\(project)/palettes/\(id)/apply", body, as: Done.self)
    }

    private func savePalette(_ method: String, _ path: String, name: String, colors: PaletteColors, image: Data?, filename: String, mime: String) async throws -> Palette {
        let fields: [String: Any] = ["name": name, "bg": colors.bg, "text": colors.text, "highlight": colors.highlight, "text2": colors.text2, "accent": colors.accent]
        guard let image else { return try await json(method, path, fields, as: PaletteReply.self).palette }
        let encoded = String(data: try JSONSerialization.data(withJSONObject: fields), encoding: .utf8) ?? "{}"
        return try await send(multipart(method, path, fields: ["palette": encoded], image: image, filename: filename, mime: mime), as: PaletteReply.self).palette
    }

    private func multipart(_ method: String, _ path: String, fields: [String: String], image: Data, filename: String, mime: String) -> URLRequest {
        let boundary = "polyfork-\(UUID().uuidString)"
        var body = Data()
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(image)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: url(path))
        r.httpMethod = method
        r.timeoutInterval = 120
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return r
    }
}
