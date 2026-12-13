import AppKit
import SwiftUI
import WebKit

/// Which window a page is in. The main window shows the library pages (works,
/// templates, assets, palettes); each work opens in an editor window of its own.
enum WindowKind: String {
    case main
    case editor

    /// Whether a path belongs in this kind of window.
    func owns(_ path: String) -> Bool {
        let editor = path.hasPrefix("/editor/")
        return self == .editor ? editor : !editor
    }
}

/// A Polyfork page from the local server in a WKWebView.
///
/// The page's own navigation (history.pushState) is reported back, so the main
/// window's sidebar follows it, and a move into the other kind of window (a work
/// opened from the home page, the editor's way back home) goes to that window
/// instead. `window.polyforkApp` gives the page the app features it used to get
/// from Electron's preload (installing the command and the skill).
struct WebPage: NSViewRepresentable {
    let base: URL
    /// The path (with query) to show; changing it moves the page there.
    let path: String
    let kind: WindowKind
    var zoom: Double = 1
    /// The page moved to a path of its own kind.
    var onNavigated: (String) -> Void = { _ in }
    /// The page asked for a path of the other kind of window.
    var onElsewhere: (String) -> Void = { _ in }
    /// For the editor: the native toolbar and layer panel's link to the page.
    var editor: EditorModel? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: Self.bridge(kind), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "polyfork")
        if editor != nil { content.add(EditorMessages(context.coordinator), contentWorld: .page, name: "polyforkEditor") }
        config.userContentController = content
        config.preferences.isElementFullscreenEnabled = true

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = false
        web.pageZoom = zoom
        // No white flash before the page paints in dark mode.
        web.setValue(false, forKey: "drawsBackground")
        #if DEBUG
        web.isInspectable = true
        #endif
        context.coordinator.web = web
        context.coordinator.shown = path
        editor?.web = web
        web.load(URLRequest(url: Self.url(base, path)))
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.page = self
        if let editor, editor.web !== web { editor.web = web }
        if web.pageZoom != zoom { web.pageZoom = zoom }
        guard path != c.shown else { return }
        c.shown = path
        // Move inside the running page rather than reloading it.
        let js = "window.__polyforkGo ? window.__polyforkGo(\(Self.jsString(path))) : location.assign(\(Self.jsString(path)))"
        web.evaluateJavaScript(js) { _, error in
            if error != nil { web.load(URLRequest(url: Self.url(self.base, self.path))) }
        }
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    static func url(_ base: URL, _ path: String) -> URL {
        URL(string: path, relativeTo: base)?.absoluteURL ?? base
    }

    static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"/\"]"
        return String(array.dropFirst().dropLast())
    }

    /// The editor defaults from 设置 › 编辑器, as the page's own storage keys
    /// and values, written as a JS object. An unset default is left out.
    static func editorDefaults() -> String {
        let d = UserDefaults.standard
        var out: [String: String] = [:]
        if let p = d.string(forKey: "editor.commentProvider"), !p.isEmpty { out["polyfork.comment-provider"] = p }
        if let open = d.object(forKey: "editor.filmstripOpen") as? Bool { out["polyfork.filmstrip"] = open ? "1" : "0" }
        let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Runs first in every page: marks it as shown by the native app, hands it
    /// `window.polyforkApp`, and reports its navigation.
    static func bridge(_ kind: WindowKind) -> String {
        """
        (() => {
          const kind = \(jsString(kind.rawValue));
          const send = (message) => window.webkit.messageHandlers.polyfork.postMessage(message);
          document.documentElement.classList.add('native-mac');
          // 设置 › 编辑器: a default takes over once each time it is changed
          // there; a choice made in the editor holds until then.
          for (const [key, value] of Object.entries(\(editorDefaults()))) {
            try {
              if (localStorage.getItem('dv.native.' + key) !== value) {
                localStorage.setItem(key, value);
                localStorage.setItem('dv.native.' + key, value);
              }
            } catch {}
          }
          window.polyforkApp = {
            platform: 'darwin',
            setupStatus: () => send({ action: 'setupStatus' }),
            installCLI: () => send({ action: 'installCLI' }),
            installSkill: () => send({ action: 'installSkill' }),
          };
          const owns = (path) => (kind === 'editor') === path.startsWith('/editor/');
          const push = history.pushState.bind(history);
          const pathOf = (url) => { const u = new URL(url ?? location.href, location.href); return u.pathname + u.search; };
          history.pushState = function (state, title, url) {
            const path = pathOf(url);
            if (url != null && !owns(path)) { send({ action: 'elsewhere', path }); return; }
            push(state, title, url);
            send({ action: 'navigated', path });
          };
          addEventListener('popstate', () => send({ action: 'navigated', path: pathOf() }));
          // The app moves the page (its sidebar) without reloading it.
          window.__polyforkGo = (path) => { push(null, '', path); dispatchEvent(new PopStateEvent('popstate')); };
        })();
        """
    }

    /// Passes the editor page's state messages on to its model. Its own
    /// object, so the coordinator is not retained twice by the controller.
    final class EditorMessages: NSObject, WKScriptMessageHandler {
        weak var coordinator: Coordinator?
        init(_ coordinator: Coordinator) { self.coordinator = coordinator }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let json = message.body as? String else { return }
            MainActor.assumeIsolated { coordinator?.page.editor?.receive(json) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply, WKDownloadDelegate {
        var page: WebPage
        weak var web: WKWebView?
        /// The path the page is on, as far as the app knows.
        var shown = ""

        init(_ page: WebPage) { self.page = page }

        private func isLocal(_ url: URL?) -> Bool {
            guard let url else { return false }
            if url.scheme == "blob" || url.scheme == "data" || url.scheme == "about" { return true }
            return url.host == page.base.host && url.port == page.base.port
        }

        private func pathOf(_ url: URL) -> String {
            var p = url.path.isEmpty ? "/" : url.path
            if let q = url.query { p += "?" + q }
            return p
        }

        // MARK: Messages from the page

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
            guard let body = message.body as? [String: Any], let action = body["action"] as? String else {
                replyHandler(nil, "bad message")
                return
            }
            let path = body["path"] as? String ?? "/"
            switch action {
            case "navigated":
                shown = path
                page.onNavigated(path)
                replyHandler(nil, nil)
            case "elsewhere":
                page.onElsewhere(path)
                replyHandler(nil, nil)
            case "setupStatus":
                let s = Setup.status()
                replyHandler(["cli": s.cli, "skill": s.skill], nil)
            case "installCLI", "installSkill":
                Task { @MainActor in
                    let r = action == "installCLI" ? await Setup.installCLI() : await Setup.installSkill()
                    var out: [String: Any] = ["ok": r.ok]
                    if let m = r.message { out["message"] = m }
                    if let d = r.detail { out["detail"] = d }
                    replyHandler(out, nil)
                }
            default:
                replyHandler(nil, "unknown action \(action)")
            }
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.shouldPerformDownload { return .download }
            guard let url = action.request.url else { return .cancel }
            if !isLocal(url) {
                NSWorkspace.shared.open(url)
                return .cancel
            }
            // A full page load (a plain link) into the other kind of window.
            if action.targetFrame?.isMainFrame == true, url.scheme?.hasPrefix("http") == true {
                let p = pathOf(url)
                if !page.kind.owns(p) {
                    page.onElsewhere(p)
                    return .cancel
                }
            }
            return .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            response.canShowMIMEType ? .allow : .download
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        /// A new page load: the editor's state comes again once it is up.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            page.editor?.reset()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let url = webView.url { shown = pathOf(url) }
        }

        /// The page's process went away (memory pressure, a crash): load it again.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.load(URLRequest(url: WebPage.url(page.base, shown.isEmpty ? page.path : shown)))
        }

        // MARK: Downloads (exports)

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.canCreateDirectories = true
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            let answer: NSApplication.ModalResponse
            if let window = web?.window {
                answer = await panel.beginSheetModal(for: window)
            } else {
                answer = panel.runModal()
            }
            guard answer == .OK, let url = panel.url else { return nil }
            try? FileManager.default.removeItem(at: url) // the panel already asked about replacing it
            return url
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            let alert = NSAlert()
            alert.messageText = "没能存下文件"
            alert.informativeText = error.localizedDescription
            if let window = web?.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }

        // MARK: Windows, file pickers and dialogs the page asks for

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let url = action.request.url else { return nil }
            if isLocal(url), url.scheme?.hasPrefix("http") == true {
                let p = pathOf(url)
                if page.kind.owns(p), page.kind == .editor { webView.load(URLRequest(url: url)) } else { page.onElsewhere(p) }
            } else {
                NSWorkspace.shared.open(url)
            }
            return nil
        }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canChooseFiles = true
            guard let window = webView.window else { return panel.runModal() == .OK ? panel.urls : nil }
            return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
            let alert = NSAlert()
            alert.messageText = message
            _ = await present(alert, in: webView)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "取消")
            return await present(alert, in: webView) == .alertFirstButtonReturn
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
            let alert = NSAlert()
            alert.messageText = prompt
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.stringValue = defaultText ?? ""
            alert.accessoryView = field
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = field
            return await present(alert, in: webView) == .alertFirstButtonReturn ? field.stringValue : nil
        }

        private func present(_ alert: NSAlert, in webView: WKWebView) async -> NSApplication.ModalResponse {
            guard let window = webView.window else { return alert.runModal() }
            return await alert.beginSheetModal(for: window)
        }
    }
}
