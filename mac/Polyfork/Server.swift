import Foundation
import Observation

/// Where the app's files are. The command, its helpers and the skill are copied
/// into Contents/Resources at build time (see project.yml); the data folder is
/// the one the Electron app and the `polyfork` command already use.
enum Paths {
    static var resources: URL { Bundle.main.resourceURL ?? Bundle.main.bundleURL }
    static var polyfork: URL { resources.appendingPathComponent("bin/polyfork") }
    static var skill: URL { resources.appendingPathComponent("skills/polyfork") }
    static var bundledNode: URL { resources.appendingPathComponent("bin/node") }
    static var data: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("polyfork")
    }
    static var serverFile: URL { data.appendingPathComponent("server.json") }
    static var log: URL { data.appendingPathComponent("serve.log") }

    /// Moves the data folder of Polyfork's earlier name, davinci, to `data` the
    /// first time, so works made before the rename are still there. The server
    /// does the same (and renames davinci.db); this runs first because the app
    /// reads `server.json` before any server starts. Not while a davinci server
    /// still runs on the old folder: that would pull the data out from under it.
    static func adoptLegacyData() {
        guard let legacy = legacyDataToAdopt(), !legacyServerRunning(in: legacy) else { return }
        try? FileManager.default.moveItem(at: legacy, to: data)
    }

    /// The davinci data folder, when there is one and no Polyfork folder yet.
    static func legacyDataToAdopt() -> URL? {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: data.path) else { return nil }
        let legacy = data.deletingLastPathComponent().appendingPathComponent("davinci")
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return legacy
    }

    /// Whether the server.json in `dir` names a process that is still alive.
    static func legacyServerRunning(in dir: URL) -> Bool {
        guard let json = try? Data(contentsOf: dir.appendingPathComponent("server.json")),
              let info = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let pid = info["pid"] as? Int, pid > 0 else { return false }
        return kill(pid_t(pid), 0) == 0 || errno == EPERM
    }
}

/// The local Polyfork server the pages come from. If one already runs on the data
/// folder (started by an Agent through the command, or by the Electron app) the
/// app uses it; otherwise it starts one and stops it again on quit.
@MainActor @Observable
final class Server {
    enum State: Equatable {
        case starting
        case ready(URL)
        case failed(String)
    }

    static let shared = Server()

    private(set) var state: State = .starting
    private var process: Process?

    var baseURL: URL? {
        if case .ready(let url) = state { return url }
        return nil
    }

    func start() {
        state = .starting
        Task {
            do { state = .ready(try await ensure()) } catch { state = .failed(error.localizedDescription) }
        }
    }

    /// Stops the server only if this app started it.
    func stop() {
        guard let p = process, p.isRunning else { return }
        p.terminate()
        process = nil
    }

    private struct ServerFile: Decodable {
        let url: String
        let boot: String
    }

    private struct Health: Decodable {
        let boot: String?
    }

    private struct StartError: LocalizedError {
        let errorDescription: String?
    }

    /// The server named in server.json, if it still answers with the same boot id.
    private func live() async -> URL? {
        guard let data = try? Data(contentsOf: Paths.serverFile),
              let file = try? JSONDecoder().decode(ServerFile.self, from: data),
              let url = URL(string: file.url) else { return nil }
        var req = URLRequest(url: url.appendingPathComponent("api/health"))
        req.timeoutInterval = 0.8
        guard let (body, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let health = try? JSONDecoder().decode(Health.self, from: body) else { return nil }
        return health.boot == file.boot ? url : nil
    }

    private func ensure() async throws -> URL {
        #if DEBUG
        // -DVServer <url>: use that server instead (screenshots against test data).
        if let other = UserDefaults.standard.string(forKey: "DVServer").flatMap(URL.init(string:)) { return other }
        #endif
        if let url = await live() { return url }
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: Paths.polyfork.path) else {
            throw StartError(errorDescription: "App 里缺少 polyfork 程序（\(Paths.polyfork.path)）。")
        }
        try fm.createDirectory(at: Paths.data, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: Paths.log.path) { fm.createFile(atPath: Paths.log.path, contents: nil) }
        let log = try FileHandle(forWritingTo: Paths.log)
        log.seekToEndOfFile()

        let p = Process()
        p.executableURL = Paths.polyfork
        p.arguments = ["serve", "--data", Paths.data.path]
        p.standardOutput = log
        p.standardError = log
        var env = ProcessInfo.processInfo.environment
        // The server renders exports and measures text with CanvasKit in Node.
        if env["POLYFORK_NODE"] == nil, let node = await Self.node() { env["POLYFORK_NODE"] = node }
        p.environment = env
        try p.run()
        process = p

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let url = await live() { return url }
            if !p.isRunning, !fm.fileExists(atPath: Paths.serverFile.path) { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw StartError(errorDescription: "Polyfork 服务没能启动，日志在 \(Paths.log.path)")
    }

    /// Node for the renderer: the app's own copy if it ships one, else the one
    /// the user's login shell finds (an app opened from Finder has a bare PATH).
    private static func node() async -> String? {
        if FileManager.default.isExecutableFile(atPath: Paths.bundledNode.path) { return Paths.bundledNode.path }
        if case .success(let path) = await Setup.run("/bin/zsh", ["-lc", "command -v node"]), path.hasPrefix("/") { return path }
        for p in ["/opt/homebrew/bin/node", "/usr/local/bin/node"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        return nil
    }
}
