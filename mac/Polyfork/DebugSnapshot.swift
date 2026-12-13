#if DEBUG
import AppKit
import WebKit

/// Development aid, for checking the windows without screen-recording rights:
///   Polyfork.app/Contents/MacOS/Polyfork -DVAppearance dark -DVSnapshot /path/out.png [-DVOpen /editor/p_x] [-DVSettings 1 [-DVSettingsTab fonts]]
/// renders the app's windows into PNGs (out.png, out-2.png, …) a few seconds after launch, then quits.
@MainActor
enum DebugSnapshot {
    static func setUp() {
        let d = UserDefaults.standard
        switch d.string(forKey: "DVAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        guard let out = d.string(forKey: "DVSnapshot") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            // Frontmost, so web pages count as visible and keep drawing.
            NSApp.activate()
            if let path = d.string(forKey: "DVOpen") { Router.shared.open(path) }
            if d.bool(forKey: "DVSettings") {
                NSApp.activate()
                Router.shared.openSettings?()
            }
            try? await Task.sleep(for: .seconds(d.string(forKey: "DVOpen") == nil ? 2 : 6))
            // -DVScroll <y>: scroll the native page (the biggest scroll view without a web view) first.
            if d.object(forKey: "DVScroll") != nil {
                let y = d.double(forKey: "DVScroll")
                for window in NSApp.windows {
                    let pages = scrollViews(in: window.contentView?.superview).filter { webViews(in: $0).isEmpty }
                    if let page = pages.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
                        page.contentView.scroll(to: NSPoint(x: 0, y: y))
                        page.reflectScrolledClipView(page.contentView)
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
            // -DVEval <js>: print what the script returns in every web view (diagnostics).
            if let js = d.string(forKey: "DVEval") {
                for window in NSApp.windows {
                    for web in webViews(in: window.contentView?.superview ?? NSView()) {
                        let r = try? await web.evaluateJavaScript(js)
                        print("eval:", web.frame.size, "windowVisible:", window.occlusionState.contains(.visible), "web.isHidden:", web.isHiddenOrHasHiddenAncestor, r ?? "nil")
                    }
                }
                // Let the page's state reach the native chrome and anything it loads.
                try? await Task.sleep(for: .seconds(2))
            }
            var n = 0
            for window in NSApp.windows where window.isVisible && window.frame.width > 200 {
                n += 1
                let url = n == 1 ? URL(fileURLWithPath: out) : URL(fileURLWithPath: out.replacingOccurrences(of: ".png", with: "-\(n).png"))
                if let data = await render(window) { try? data.write(to: url) }
                // The sidebar sits on system glass, which caching skips: render its
                // scroll view (the one with no web view in it) on its own.
                for (i, scroll) in scrollViews(in: window.contentView?.superview).enumerated() where webViews(in: scroll).isEmpty {
                    let v = scroll.documentView ?? scroll
                    print("scroll \(i): \(v.frame.size)")
                    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out.replacingOccurrences(of: ".png", with: "-side\(n)-\(i).png")))
                    }
                }
            }
            // A sheet can hold up terminate(_:); this is only a screenshot run.
            Server.shared.stop()
            exit(0)
        }
    }

    private static func render(_ window: NSWindow) async -> Data? {
        guard let frame = window.contentView?.superview else { return nil }
        let bounds = frame.bounds
        guard let rep = frame.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        // Web content draws in another process: lay each web view's own snapshot
        // inside it first, so native chrome floating over the page draws on top.
        var stand: [NSView] = []
        for web in webViews(in: frame) {
            guard let image = try? await web.takeSnapshot(configuration: nil) else { continue }
            let view = NSImageView(frame: web.bounds)
            view.image = image
            view.imageScaling = .scaleAxesIndependently
            web.addSubview(view)
            stand.append(view)
        }
        frame.cacheDisplay(in: bounds, to: rep)
        stand.forEach { $0.removeFromSuperview() }
        return rep.representation(using: .png, properties: [:])
    }

    private static func scrollViews(in view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        if let s = view as? NSScrollView { return [s] }
        return view.subviews.flatMap(scrollViews)
    }

    private static func webViews(in view: NSView) -> [WKWebView] {
        if let web = view as? WKWebView { return [web] }
        return view.subviews.flatMap(webViews)
    }
}
#endif
