import AppKit
import Foundation

/// Puts the `polyfork` command and the Agent skill on this Mac, as the Electron
/// app did (app/main.js): /usr/local/bin/polyfork → the app's command, and
/// ~/.claude/skills/polyfork → the app's skill (plus Codex and Hermes if present).
enum Setup {
    /// An install's outcome. A cancelled one is ok == false with no message.
    struct Result: Sendable {
        var ok: Bool
        var message: String?
        var detail: String?
        static let cancelled = Result(ok: false)
    }

    struct Status: Sendable, Equatable {
        var cli: Bool
        var skill: Bool
    }

    static let cliLink = "/usr/local/bin/polyfork"
    static var skillLink: String { (NSHomeDirectory() as NSString).appendingPathComponent(".claude/skills/polyfork") }

    static func status() -> Status {
        Status(cli: linkTarget(cliLink) == Paths.polyfork.path,
               skill: linkTarget(skillLink) == Paths.skill.path)
    }

    /// Like VS Code's "Install 'code' command in PATH".
    @MainActor
    static func installCLI() async -> Result {
        let target = Paths.polyfork.path
        let current = linkTarget(cliLink)
        if current == target { return Result(ok: true, message: "polyfork 命令已经装好了", detail: "\(cliLink) → \(target)") }
        if exists(cliLink), !okToReplace(cliLink, current: current) { return .cancelled }
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: (cliLink as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? fm.removeItem(atPath: cliLink)
            try fm.createSymbolicLink(atPath: cliLink, withDestinationPath: target)
        } catch {
            // /usr/local/bin needs an administrator: let the system ask for the password.
            let sh = "mkdir -p \(quote((cliLink as NSString).deletingLastPathComponent)) && ln -sfn \(quote(target)) \(quote(cliLink))"
            let script = "do shell script \(appleScriptString(sh)) with administrator privileges"
            switch await run("/usr/bin/osascript", ["-e", script]) {
            case .success: break
            case .failure(let message):
                // Cancel in the password window is not an error.
                if message.contains("User canceled") || message.contains("-128") { return .cancelled }
                return Result(ok: false, message: "没装上 polyfork 命令", detail: message)
            }
        }
        // The terminal's PATH may find another polyfork first (a development build, say).
        var found = ""
        if case .success(let out) = await run("/bin/zsh", ["-lc", "command -v polyfork"]) { found = out }
        let detail = !found.isEmpty && found != cliLink
            ? "\(cliLink) → App 里的命令。注意：你的终端会先找到 \(found)，Agent 用的会是那一个。"
            : "\(cliLink) → App 里的命令。"
        return Result(ok: true, message: "装好了 polyfork 命令", detail: detail)
    }

    /// Same as the repository's skills/install.sh.
    @MainActor
    static func installSkill() async -> Result {
        let fm = FileManager.default
        let target = Paths.skill.path
        let current = linkTarget(skillLink)
        if current != target {
            if exists(skillLink), current == nil {
                // A skill folder the user put there themselves: leave it.
                return Result(ok: false, message: "没有覆盖已有的 skill", detail: "\(skillLink) 是一个文件夹，不是链接。")
            }
            if exists(skillLink), !okToReplace(skillLink, current: current) { return .cancelled }
            do {
                try fm.createDirectory(atPath: (skillLink as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? fm.removeItem(atPath: skillLink)
                try fm.createSymbolicLink(atPath: skillLink, withDestinationPath: target)
            } catch {
                return Result(ok: false, message: "没装上 polyfork skill", detail: error.localizedDescription)
            }
        }
        var done = ["Claude Code"]
        let home = NSHomeDirectory() as NSString
        for (agent, dir) in [("Codex", ".codex"), ("Hermes", ".hermes")] {
            guard exists(home.appendingPathComponent(dir)) else { continue }
            let link = home.appendingPathComponent("\(dir)/skills/polyfork")
            if exists(link), linkTarget(link) == nil { continue } // the user's own: leave it
            do {
                try fm.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? fm.removeItem(atPath: link)
                try fm.createSymbolicLink(atPath: link, withDestinationPath: "../../.claude/skills/polyfork")
                done.append(agent)
            } catch {}
        }
        let names = done.joined(separator: "、")
        return Result(ok: true, message: "装好了 polyfork skill：\(names)", detail: "已装给\(names)。")
    }

    /// Shows an install's outcome in an alert (for the menu items).
    @MainActor
    static func report(_ result: Result) {
        guard result.ok || result.message != nil else { return }
        let alert = NSAlert()
        alert.alertStyle = result.ok ? .informational : .warning
        alert.messageText = result.message ?? ""
        alert.informativeText = result.detail ?? ""
        alert.runModal()
    }

    // MARK: - Helpers

    /// Where a symlink points, or nil when the path is not a symlink.
    static func linkTarget(_ path: String) -> String? {
        guard let t = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
        return t.hasSuffix("/") ? String(t.dropLast()) : t
    }

    private static func exists(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    @MainActor
    private static func okToReplace(_ path: String, current: String?) -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(path) 已经存在"
        alert.informativeText = current.map { "现在指向：\($0)" } ?? "它不是一个链接。"
        alert.addButton(withTitle: "换成 App 里的")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    enum RunResult { case success(String), failure(String) }

    static func run(_ tool: String, _ args: [String]) async -> RunResult {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.terminationHandler = { p in
                let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(returning: p.terminationStatus == 0 ? .success(o) : .failure(e.isEmpty ? "退出码 \(p.terminationStatus)" : e))
            }
            do { try p.run() } catch { cont.resume(returning: .failure(error.localizedDescription)) }
        }
    }
}
