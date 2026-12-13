import SwiftUI

/// The library pages in the main window's sidebar.
enum Page: String, CaseIterable, Identifiable {
    case works, templates, library, palettes

    var id: String { rawValue }

    var path: String {
        switch self {
        case .works: "/"
        case .templates: "/templates"
        case .library: "/library"
        case .palettes: "/palettes"
        }
    }

    var label: String {
        switch self {
        case .works: "作品"
        case .templates: "模板"
        case .library: "素材"
        case .palettes: "配色"
        }
    }

    var symbol: String {
        switch self {
        case .works: "square.grid.2x2"
        case .templates: "rectangle.on.rectangle"
        case .library: "photo.on.rectangle"
        case .palettes: "paintpalette"
        }
    }

    /// The page a path belongs to (deeper paths such as /palettes/x included).
    static func of(_ path: String) -> Page? {
        let p = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        if p == "/" || p.isEmpty { return .works }
        return allCases.first { $0 != .works && (p == $0.path || p.hasPrefix($0.path + "/")) }
    }
}

/// Where each window is, and the moves between them.
@MainActor @Observable
final class Router {
    static let shared = Router()

    /// The main window's page (path with query).
    var mainPath = "/"
    /// Set by the main window, which has SwiftUI's openWindow at hand.
    @ObservationIgnored var openWindow: OpenWindowAction?
    @ObservationIgnored var openSettings: OpenSettingsAction?

    /// Shows a path in the window it belongs to: a work in its editor window,
    /// anything else in the main window.
    func open(_ path: String) {
        if WindowKind.editor.owns(path) {
            openWindow?(id: "editor", value: path)
        } else {
            mainPath = path
            openWindow?(id: "main")
        }
    }

    /// polyfork://editor/p_xxx?b=yyy (or polyfork://p_xxx?b=yyy) → /editor/p_xxx?b=yyy
    func open(link: URL) {
        guard let c = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return }
        var p = ((c.host ?? "") + c.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if p.hasPrefix("p_") { p = "editor/" + p }
        open("/" + p + (c.query.map { "?" + $0 } ?? ""))
    }
}
