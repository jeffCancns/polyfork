import AppKit
import SwiftUI

// The iPhone app's shared views (ios/Polyfork) name UIKit's semantic colors,
// as in Color(.secondarySystemBackground). These are their nearest macOS
// counterparts, so those files compile here unchanged. Each resolves per
// appearance, so light and dark both stay right.
extension NSColor {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    static var systemBackground: NSColor { .windowBackgroundColor }
    static var secondarySystemBackground: NSColor {
        dynamic(light: NSColor(white: 0, alpha: 0.045), dark: NSColor(white: 1, alpha: 0.07))
    }
    static var systemGroupedBackground: NSColor { .windowBackgroundColor }
    static var secondarySystemGroupedBackground: NSColor { .controlBackgroundColor }
    static var tertiarySystemFill: NSColor { .quaternaryLabelColor }
    static var systemGray3: NSColor { .tertiaryLabelColor }
    static var systemGray4: NSColor { .quaternaryLabelColor }
    static var systemGray5: NSColor {
        dynamic(light: NSColor(white: 0.9, alpha: 1), dark: NSColor(white: 0.23, alpha: 1))
    }
    static var systemGray6: NSColor {
        dynamic(light: NSColor(white: 0.95, alpha: 1), dark: NSColor(white: 0.17, alpha: 1))
    }
}
