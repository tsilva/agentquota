import Combine
import Darwin
import Foundation

enum ClaudeUsageError: LocalizedError {
    case missingCLI, needsTrust, rateLimited, noReport, timeout

    var errorDescription: String? {
        switch self {
        case .missingCLI: "Claude Code was not found. Install the Claude CLI to refresh automatically."
        case .needsTrust: "Choose a folder you already trust in Claude Code in Settings."
        case .rateLimited: "Claude limited usage checks. AgentQuota will retry automatically."
        case .noReport: "Claude returned no new quota. Check your Claude Code sign-in and version."
        case .timeout: "Claude’s usage check timed out. AgentQuota will retry automatically."
        }
    }
}

/// A poll receives its own status-line output, separate from normal Claude
/// sessions. Only a successful /usage check can promote it to the shared cache.
struct ClaudeUsageCommand: Sendable {
    let directory: URL
    let executable: URL
    let helper: URL

    static func locate() throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = [home.appending(path: ".local/bin/claude").path,
                     "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw ClaudeUsageError.missingCLI
        }
        return URL(filePath: path)
    }

    static func reportFile(_ id: UUID) -> URL {
        ClaudeReport.file.deletingLastPathComponent().appending(path: "usage-\(id.uuidString).json")
    }

    func run() async throws -> ClaudeReport {
        let id = UUID()
        let result = Self.reportFile(id)
        defer { try? FileManager.default.removeItem(at: result) }
        let settings = try ClaudeReport.settingsJSON(executable: helper, pollID: id)
        let terminal = try ClaudeTerminal(executable: executable, directory: directory, settings: settings)
        defer { terminal.close() }

        // Never answer a trust, login or permission dialog. Only type the
        // built-in slash command at an idle Claude prompt.
        try await terminal.wait(seconds: 10) { screen in
            if screen.contains("trustthisfolder") || screen.contains("quicksafetycheck") {
                throw ClaudeUsageError.needsTrust
            }
            return screen.contains("❯") && screen.contains("claudecode")
        }
        try terminal.send("/usage")
        try await Task.sleep(for: .milliseconds(350))
        try terminal.send("\r")
        try await terminal.wait(seconds: 12) { screen in
            if Self.isRateLimited(screen) { throw ClaudeUsageError.rateLimited }
            return screen.contains("%used") && screen.contains("resets")
                && (screen.contains("currentsession") || screen.contains("currentweek"))
        }
        // The dialog can first paint locally cached limits while the network
        // check is running. Wait for it to settle before requesting a report.
        try await terminal.settle()
        try? FileManager.default.removeItem(at: result)
        let requested = Date()
        try terminal.send("\u{1b}")
        try await terminal.wait(seconds: 5) { screen in
            if Self.isRateLimited(screen) { throw ClaudeUsageError.rateLimited }
            return FileManager.default.fileExists(atPath: result.path)
        }
        let report = try JSONDecoder().decode(ClaudeReport.self, from: Data(contentsOf: result))
        guard report.receivedAt >= requested, report.snapshot(at: Date()) != nil else {
            throw ClaudeUsageError.noReport
        }
        return report
    }

    static func isRateLimited(_ compact: String) -> Bool {
        ["ratelimited", "toomanyrequests", "ratelimitonusage", "429error", "usagedataratelimit",
         "failedtofetchusage", "tryagainin"].contains(where: compact.contains)
    }
}

/// A private pseudo-terminal for one interactive command. Its contents are
/// bounded, never logged and discarded when the subprocess exits.
private final class ClaudeTerminal {
    private let process = Process()
    private let master: FileHandle
    private var buffer = Data()

    init(executable: URL, directory: URL, settings: String) throws {
        var primary: Int32 = -1
        var secondary: Int32 = -1
        var size = winsize(ws_row: 46, ws_col: 122, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&primary, &secondary, nil, nil, &size) == 0 else { throw ClaudeUsageError.noReport }
        master = FileHandle(fileDescriptor: primary, closeOnDealloc: true)
        let slave = FileHandle(fileDescriptor: secondary, closeOnDealloc: true)
        defer { try? slave.close() }
        guard fcntl(primary, F_SETFL, O_NONBLOCK) != -1 else { throw ClaudeUsageError.noReport }
        process.executableURL = executable
        process.currentDirectoryURL = directory
        process.arguments = ["--no-chrome", "--strict-mcp-config", "--restricted", "--tools", "",
                             "--permission-mode", "dontAsk", "--settings", settings]
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["DISABLE_AUTOUPDATER"] = "1"
        process.environment = environment
        process.standardInput = slave
        process.standardOutput = slave
        process.standardError = slave
        try process.run()
    }

    func send(_ text: String) throws {
        try master.write(contentsOf: Data(text.utf8))
    }

    private func read() throws -> String {
        try Task.checkCancellation()
        guard process.isRunning else { throw ClaudeUsageError.noReport }
        var chunk = [UInt8](repeating: 0, count: 16_384)
        for _ in 0..<16 {
            let count = Darwin.read(master.fileDescriptor, &chunk, chunk.count)
            guard count > 0 else { break }
            let data = Data(chunk.prefix(count))
            if data.range(of: Data("\u{1b}[6n".utf8)) != nil { try send("\u{1b}[1;1R") }
            buffer.append(data)
        }
        if buffer.count > 131_072 { buffer.removeFirst(buffer.count - 131_072) }
        return String(decoding: buffer, as: UTF8.self)
            .replacingOccurrences(of: #"\x1b\[[0-?]*[ -/]*[@-~]|\s+"#, with: "", options: .regularExpression)
            .lowercased()
    }

    func wait(seconds: Int, until ready: (String) throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        buffer.removeAll()
        while ContinuousClock.now < deadline {
            if try ready(read()) { return }
            try await Task.sleep(for: .milliseconds(125))
        }
        throw ClaudeUsageError.timeout
    }

    func settle() async throws {
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(250))
            if ClaudeUsageCommand.isRateLimited(try read()) { throw ClaudeUsageError.rateLimited }
        }
    }

    func close() {
        if process.isRunning { process.terminate() }
        try? master.close()
    }
}

@MainActor
final class ClaudeUsagePoller: ObservableObject {
    static let directoryKey = "claudeUsageDirectory"
    private static let pausedKey = "claudeUsagePaused"
    static let interval: TimeInterval = 60

    @Published private(set) var directory: URL?
    @Published private(set) var automaticChecksEnabled = false
    @Published private(set) var isChecking = false
    @Published private(set) var issue: String?
    private let defaults: UserDefaults
    private let store: QuotaStore
    private let query: @Sendable (URL) async throws -> ClaudeReport
    private let cache: URL
    private var task: Task<Void, Never>?
    private(set) var backoff: TimeInterval = 0

    init(store: QuotaStore, defaults: UserDefaults, cache: URL = ClaudeReport.file,
         query: @escaping @Sendable (URL) async throws -> ClaudeReport = { directory in
             guard let helper = Bundle.main.executableURL else { throw ClaudeUsageError.noReport }
             return try await ClaudeUsageCommand(directory: directory, executable: ClaudeUsageCommand.locate(),
                                                 helper: helper).run()
         }) {
        self.store = store
        self.defaults = defaults
        self.query = query
        self.cache = cache
        if let path = defaults.string(forKey: Self.directoryKey), path.hasPrefix("/") {
            directory = URL(filePath: path, directoryHint: .isDirectory)
            // Existing installations with a trusted folder already opted into polling.
            automaticChecksEnabled = !defaults.bool(forKey: Self.pausedKey)
        }
    }

    deinit { task?.cancel() }

    func configure(directory: URL?, enabled: Bool = true) {
        stop()
        self.directory = directory
        automaticChecksEnabled = directory != nil && enabled
        defaults.set(directory != nil && !enabled, forKey: Self.pausedKey)
        defaults.set(directory?.path, forKey: Self.directoryKey)
        issue = nil
        backoff = 0
        refresh()
    }

    func stop() {
        task?.cancel()
        task = nil
        isChecking = false
    }

    func refresh() {
        // Manual checks can advance a normal deadline, never a retry cooldown.
        guard automaticChecksEnabled, !isChecking, backoff == 0 else { return }
        schedule(at: .now)
    }

    private func schedule(at deadline: ContinuousClock.Instant) {
        task?.cancel()
        task = Task { [weak self] in
            do {
                try await ContinuousClock().sleep(until: deadline, tolerance: .milliseconds(100))
            } catch { return }
            guard !Task.isCancelled, let self, let directory else { return }
            let started = ContinuousClock.now
            isChecking = true
            do {
                let report = try await query(directory)
                try Task.checkCancellation()
                try saveUnlessSuperseded(report)
                backoff = 0
                issue = nil
            } catch {
                guard !Task.isCancelled else { return }
                let problem = error as? ClaudeUsageError ?? .noReport
                backoff = Self.retryDelay(after: problem, previous: backoff)
                issue = problem.localizedDescription
            }
            await store.refresh()
            guard !Task.isCancelled else { return }
            isChecking = false
            let next = backoff > 0 ? ContinuousClock.now.advanced(by: .seconds(backoff))
                                   : started.advanced(by: .seconds(Self.interval))
            task = nil
            schedule(at: next)
        }
    }

    private func saveUnlessSuperseded(_ report: ClaudeReport) throws {
        // An interactive session may have supplied a newer report mid-check.
        if let data = try? Data(contentsOf: cache),
           let other = try? JSONDecoder().decode(ClaudeReport.self, from: data),
           other.receivedAt > report.receivedAt, other.receivedAt <= Date(),
           other.snapshot(at: Date()) != nil { return }
        try report.save(to: cache)
    }

    static func retryDelay(after error: ClaudeUsageError, previous: TimeInterval) -> TimeInterval {
        let minimum: TimeInterval = switch error {
        case .rateLimited, .needsTrust, .missingCLI: 300
        case .timeout, .noReport: 120
        }
        return min(900, max(minimum, previous * 2))
    }
}
