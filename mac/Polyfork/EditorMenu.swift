import AppKit
import SwiftUI

extension View {
    /// Calls `action` on a right-click (or a control-click) with the view
    /// clicked and the point in it, for a menu built after the click: one
    /// whose items the page has to be asked for. Other clicks pass through.
    func onRightClick(_ action: @escaping (NSView, NSPoint) -> Void) -> some View {
        overlay(RightClickCatcher(action: action))
    }
}

private struct RightClickCatcher: NSViewRepresentable {
    let action: (NSView, NSPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.action = action
        return v
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: ((NSView, NSPoint) -> Void)?

        private static func isMenuClick(_ e: NSEvent?) -> Bool {
            guard let e else { return false }
            return e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
        }

        // Only the clicks that open a menu land here; the rest reach the view below.
        override func hitTest(_ point: NSPoint) -> NSView? {
            Self.isMenuClick(NSApp.currentEvent) ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) {
            action?(self, convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            if Self.isMenuClick(event) { action?(self, convert(event.locationInWindow, from: nil)) } else { super.mouseDown(with: event) }
        }
    }
}

/// Shows the page's right-click menu as a native one at `point` in `view`,
/// and runs the item picked.
@MainActor
func popUpEditorMenu(_ items: [EditorMenuItem], in view: NSView, at point: NSPoint, run: @escaping (EditorMenuItem) -> Void) {
    guard !items.isEmpty else { return }
    let menu = NSMenu()
    menu.autoenablesItems = false
    let target = MenuTarget(run)
    for item in items {
        if item.separator {
            // No separator first, last or twice in a row.
            if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
            continue
        }
        let m = NSMenuItem(title: item.label, action: #selector(MenuTarget.pick(_:)), keyEquivalent: "")
        m.target = target
        m.representedObject = item
        m.isEnabled = !item.disabled
        let (key, mods) = keyEquivalent(item.keys)
        m.keyEquivalent = key
        m.keyEquivalentModifierMask = mods
        if item.danger {
            m.attributedTitle = NSAttributedString(string: item.label, attributes: [
                .foregroundColor: NSColor.systemRed,
                .font: NSFont.menuFont(ofSize: 0),
            ])
        }
        menu.addItem(m)
    }
    if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
    // The menu holds its target only weakly; keep it alive while it is open.
    objc_setAssociatedObject(menu, &MenuTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
    menu.popUp(positioning: nil, at: point, in: view)
}

private final class MenuTarget: NSObject {
    nonisolated(unsafe) static var key = 0
    let run: (EditorMenuItem) -> Void
    init(_ run: @escaping (EditorMenuItem) -> Void) { self.run = run }
    @objc func pick(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? EditorMenuItem { run(item) }
    }
}

/// "⇧⌘]" → ("]", [.shift, .command]); "⌫" → delete; "V" → "v". Shown beside
/// the item, as menus show shortcuts; the page's own keys still do the work.
private func keyEquivalent(_ keys: String) -> (String, NSEvent.ModifierFlags) {
    var mods: NSEvent.ModifierFlags = []
    var rest = ""
    for ch in keys {
        switch ch {
        case "⌘": mods.insert(.command)
        case "⇧": mods.insert(.shift)
        case "⌥": mods.insert(.option)
        case "⌃": mods.insert(.control)
        default: rest.append(ch)
        }
    }
    switch rest {
    case "": return ("", [])
    case "⌫": return ("\u{8}", mods)
    case "⌦": return ("\u{7F}", mods)
    default:
        // A capital would read as ⇧ plus the letter.
        return (rest.count == 1 ? rest.lowercased() : "", mods)
    }
}
