import SwiftUI

/// How big the pages are drawn: the web views' page zoom, so text, controls and
/// spacing grow together, the way ⌘+ does in Safari. ⌘+ / ⌘− / ⌘0 stay the
/// editor's canvas zoom, so this is chosen in Settings and the View menu.
enum InterfaceSize: Double, CaseIterable, Identifiable {
    case small = 0.9
    case standard = 1.0
    case large = 1.15
    case extraLarge = 1.3

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .small: String(localized: "小")
        case .standard: String(localized: "标准")
        case .large: String(localized: "大")
        case .extraLarge: String(localized: "特大")
        }
    }

    /// The sidebar's text size: 13pt at standard, scaled like the pages.
    var sidebarFont: CGFloat { (13 * rawValue).rounded() }

    /// The stored choice, falling back to standard for anything unknown.
    static func from(_ raw: Double) -> InterfaceSize {
        // The nearest step: a value written as a 32-bit float reads back as 1.2999…
        allCases.min { abs($0.rawValue - raw) < abs($1.rawValue - raw) } ?? .standard
    }
}

/// UserDefaults keys, for @AppStorage.
enum PrefKey {
    static let interfaceSize = "interfaceSize"
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}

// MARK: - 界面大小 for native pages

extension EnvironmentValues {
    /// 界面大小 as a factor (1 = standard), for native pages: text and the sizes
    /// laid out around it grow together, as the web pages do with page zoom.
    @Entry var interfaceScale: Double = 1
}

extension Font.TextStyle {
    /// The point size macOS gives this style at standard size.
    var macPointSize: CGFloat {
        #if os(macOS)
        switch self {
        case .largeTitle: 26
        case .title: 22
        case .title2: 17
        case .title3: 15
        case .headline, .body: 13
        case .callout: 12
        case .subheadline: 11
        case .footnote, .caption: 10
        case .caption2: 10
        @unknown default: 13
        }
        #else
        switch self {
        case .largeTitle: 28
        case .title: 24
        case .title2: 19
        case .title3: 17
        case .headline, .body: 15
        case .callout: 14
        case .subheadline: 13
        case .footnote, .caption: 12
        case .caption2: 11
        @unknown default: 15
        }
        #endif
    }

    /// Headlines are bold on macOS.
    var macWeight: Font.Weight { self == .headline ? .bold : .regular }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.interfaceScale) private var scale
    let style: Font.TextStyle
    let weight: Font.Weight?
    let design: Font.Design
    let monospacedDigits: Bool

    func body(content: Content) -> some View {
        var font = Font.system(size: (style.macPointSize * scale).rounded(), weight: weight ?? style.macWeight, design: design)
        if monospacedDigits { font = font.monospacedDigit() }
        return content.font(font)
    }
}

extension View {
    /// A text style at the size 界面大小 asks for.
    func scaledFont(_ style: Font.TextStyle, weight: Font.Weight? = nil, design: Font.Design = .default, monospacedDigits: Bool = false) -> some View {
        modifier(ScaledFont(style: style, weight: weight, design: design, monospacedDigits: monospacedDigits))
    }
}
