import Foundation

enum ClaudeReportError: Error {
    case waiting
    case unreadable
}

/// Claude Code sends a status line JSON object after an API response. Decode only
/// the two subscription windows, never the surrounding session or project data.
struct ClaudeReport: Codable {
    struct Window: Codable {
        let used_percentage: Double
        let resets_at: TimeInterval

        func quota(id: String, minutes: Int, now: Date) -> QuotaWindow? {
            let reset = Date(timeIntervalSince1970: resets_at)
            guard (0...100).contains(used_percentage),
                  reset > now, reset.timeIntervalSince(now) <= Double(minutes * 60) + 60 else {
                return nil
            }
            // Reserve zero remaining for an actually exhausted window.
            let used = used_percentage == 100 ? 100 : min(Int(used_percentage.rounded()), 99)
            return QuotaWindow(id: id, usedPercent: used, durationMinutes: minutes, resetsAt: reset)
        }
    }

    struct Limits: Codable {
        let five_hour: Window?
        let seven_day: Window?
    }

    private struct Input: Decodable {
        let rate_limits: Limits?
    }

    let limits: Limits
    let receivedAt: Date

    func snapshot(at now: Date) -> QuotaSnapshot? {
        let windows = [
            limits.five_hour?.quota(id: "five_hour", minutes: 300, now: now),
            limits.seven_day?.quota(id: "seven_day", minutes: 10_080, now: now),
        ].compactMap { $0 }
        guard !windows.isEmpty else { return nil }
        return QuotaSnapshot(planName: "Claude Code", windows: windows, updatedAt: receivedAt)
    }

    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".agentquota/claude.json")
    }

    static func command(executable: URL) -> String {
        let path = executable.path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(path)' --claude-statusline"
    }

    static func settingsJSON(executable: URL, pollID: UUID? = nil) throws -> String {
        let suffix = pollID.map { " \($0.uuidString)" } ?? ""
        let settings = ["statusLine": ["type": "command", "command": command(executable: executable) + suffix]]
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    static func capture(_ data: Data, to url: URL = file, now: Date = Date()) throws -> String? {
        // A newly opened session may have no rate limits yet. Leave the last
        // report intact until another response arrives or its windows expire.
        guard let limits = try JSONDecoder().decode(Input.self, from: data).rate_limits else { return nil }
        let report = ClaudeReport(limits: limits, receivedAt: now)
        guard let snapshot = report.snapshot(at: now) else { return nil }
        try report.save(to: url)
        return snapshot.windows.map { "\($0.durationLabel) \($0.remainingPercent)% left" }.joined(separator: " · ")
    }

    func save(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

final class ClaudeQuotaClient: QuotaClient, Sendable {
    private let file: URL
    private let now: @Sendable () -> Date
    let events = AsyncStream<QuotaEvent> { $0.finish() }

    init(file: URL = ClaudeReport.file, now: @escaping @Sendable () -> Date = Date.init) {
        self.file = file
        self.now = now
    }

    // Reading the report needs no subprocess or persistent connection.
    func connect() async throws {}
    func disconnect() {}

    func readQuota() async throws -> QuotaSnapshot {
        let report: ClaudeReport
        do {
            report = try JSONDecoder().decode(ClaudeReport.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            throw ClaudeReportError.waiting
        } catch {
            throw ClaudeReportError.unreadable
        }
        let date = now()
        guard report.receivedAt <= date.addingTimeInterval(60) else { throw ClaudeReportError.unreadable }
        guard let snapshot = report.snapshot(at: date) else { throw ClaudeReportError.waiting }
        return snapshot
    }
}
