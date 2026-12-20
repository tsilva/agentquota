import Foundation
import XCTest
@testable import AgentQuota

@MainActor
final class ClaudeQuotaClientTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let file = FileManager.default.temporaryDirectory
        .appending(path: "AgentQuotaTests-\(UUID().uuidString)/claude.json")
    private let sample = Data("""
        {"session_id":"private", "cwd":"/private", "rate_limits":{
            "five_hour":{"used_percentage":58.1,"resets_at":1800006480},
            "seven_day":{"used_percentage":29,"resets_at":1800352800},
            "spend_limit":{"used_usd":900}
        }}
        """.utf8)

    override func setUp() async throws {
        let directory = file.deletingLastPathComponent()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    }

    func testReadsOnlySubscriptionWindowsAndDropsExpiredOnes() async throws {
        let output = try ClaudeReport.capture(sample, to: file, now: date)
        XCTAssertEqual(output, "5-hour 42% left · Weekly 71% left")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        let data = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(data.contains("private"))
        XCTAssertFalse(data.contains("spend_limit"))
        let now = date
        let client = ClaudeQuotaClient(file: file, now: { now })
        let quota = try await client.readQuota()
        XCTAssertEqual(quota.windows.map(\.durationMinutes), [300, 10_080])
        XCTAssertEqual(quota.windows.map(\.remainingPercent), [42, 71])
        XCTAssertEqual(quota.tightestWindow?.resetCountdown(relativeTo: date), "Resets in 1h 48m")
        XCTAssertEqual(quota.tightestWindow?.exhaustionForecast(relativeTo: date), .unusedAtReset(percent: 9))
        let later = try await ClaudeQuotaClient(file: file, now: { now.addingTimeInterval(6480) }).readQuota()
        XCTAssertEqual(later.windows.map(\.id), ["seven_day"])
        XCTAssertEqual(later.updatedAt, date)
    }

    func testEmptyOrInvalidReportsCannotReplaceGoodData() throws {
        try ClaudeReport.capture(sample, to: file, now: date)
        let original = try Data(contentsOf: file)
        for json in [
            "{}",
            #"{"rate_limits":{"seven_day":null}}"#,
            #"{"rate_limits":{"five_hour":{"used_percentage":101,"resets_at":1800000123}}}"#,
            #"{"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":1799999999}}}"#
        ] {
            XCTAssertNil(try ClaudeReport.capture(Data(json.utf8), to: file, now: date))
        }
        XCTAssertThrowsError(try ClaudeReport.capture(Data("broken".utf8), to: file, now: date))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testWaitingRecoveryAndStaleReports() async throws {
        let now = date
        let client = ClaudeQuotaClient(file: file, now: { now })
        let store = QuotaStore(provider: .claude, clientFactory: { client }, now: { now })
        defer { store.shutdown() }
        await store.refresh()
        XCTAssertEqual(store.connectionState, .waitingForClaude)
        try ClaudeReport.capture(sample, to: file, now: date.addingTimeInterval(-180))
        await store.forceRefresh()
        XCTAssertEqual(store.connectionState, .connected)
        XCTAssertEqual(store.menuBarText, "42%")
        XCTAssertEqual(store.lastUpdatedDescription, "Updated 3m ago")
        XCTAssertTrue(store.isSnapshotStale)
        XCTAssertNotNil(store.menuBarForecastWarning)
        try Data("bad".utf8).write(to: file)
        await store.refresh()
        XCTAssertNotNil(store.connectionState.recoveryMessage)
        XCTAssertNil(store.snapshot)
        XCTAssertNil(store.forecastDate)
        try ClaudeReport.capture(sample, to: file, now: date)
        await store.refresh()
        XCTAssertFalse(store.isSnapshotStale)
        XCTAssertEqual(store.connectionState, .connected)
    }

    func testCachedForecastUsesLastReportedPaceUntilEachReset() async throws {
        let reported = date
        var clock = reported
        try ClaudeReport.capture(sample, to: file, now: reported)
        // Keep returning the original snapshot to exercise expiry between file reads.
        let client = ClaudeQuotaClient(file: file, now: { reported })
        let store = QuotaStore(provider: .claude, clientFactory: { client }, now: { clock })
        defer { store.shutdown() }
        await store.refresh()
        let original = try XCTUnwrap(store.snapshot)
        let first = try XCTUnwrap(original.windows.first)
        let weekly = try XCTUnwrap(original.windows.last)
        for seconds in [120, 6_479] {
            clock = reported.addingTimeInterval(TimeInterval(seconds))
            await store.forceRefresh()
            XCTAssertTrue(store.isSnapshotStale)
            let reference = try XCTUnwrap(store.forecastDate)
            XCTAssertEqual(reference, reported)
            XCTAssertEqual(first.exhaustionForecast(relativeTo: reference), .unusedAtReset(percent: 9))
            XCTAssertEqual(store.menuBarForecastWarning?.forecast, .unusedAtReset(percent: 30))
        }
        clock = try XCTUnwrap(first.resetsAt)
        await store.refresh()
        XCTAssertEqual(store.snapshot?.windows, [weekly])
        XCTAssertEqual(store.menuBarForecastWarning?.window.id, weekly.id)
        clock = try XCTUnwrap(weekly.resetsAt)
        await store.refresh()
        XCTAssertNil(store.snapshot)
        XCTAssertNil(store.forecastDate)
        XCTAssertNil(store.menuBarForecastWarning)
    }

    func testCachedZeroUsageStillForecastsFullUnusedQuota() async throws {
        let input = Data(#"{"rate_limits":{"seven_day":{"used_percentage":0,"resets_at":1800352800}}}"#.utf8)
        try ClaudeReport.capture(input, to: file, now: date)
        let now = date.addingTimeInterval(9 * 3600)
        let client = ClaudeQuotaClient(file: file, now: { now })
        let store = QuotaStore(provider: .claude, clientFactory: { client }, now: { now })
        defer { store.shutdown() }
        await store.refresh()
        XCTAssertTrue(store.isSnapshotStale)
        XCTAssertEqual(store.lastUpdatedDescription, "Updated 9h ago")
        XCTAssertEqual(store.menuBarForecastWarning?.forecast, .unusedAtReset(percent: 100))
    }

    func testSettingsEscapeExecutablePath() throws {
        let url = URL(filePath: "/Some User's Apps/AgentQuota")
        let json = try ClaudeReport.settingsJSON(executable: url)
        let object = try JSONDecoder().decode([String: [String: String]].self, from: Data(json.utf8))
        XCTAssertEqual(object["statusLine"]?["command"], #"'/Some User'\''s Apps/AgentQuota' --claude-statusline"#)
    }

    func testAutomaticAndManualChecksRespectBackoffAndPreserveCache() async throws {
        let suite = "ClaudeUsagePollerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let received = date
        let now = received.addingTimeInterval(180)
        let client = ClaudeQuotaClient(file: file, now: { now })
        let store = QuotaStore(provider: .claude, clientFactory: { client }, now: { now })
        let report = ClaudeReport(limits: .init(five_hour: .init(used_percentage: 58,
                                                               resets_at: 1_800_006_480),
                                                seven_day: nil), receivedAt: received)
        let source = TestUsageSource(report: report)
        let poller = ClaudeUsagePoller(store: store, defaults: defaults, cache: file) { _ in
            try await source.check()
        }
        defer { poller.stop(); store.shutdown() }
        XCTAssertEqual(ClaudeUsagePoller.interval, 60)
        XCTAssertNil(poller.directory)
        poller.configure(directory: file.deletingLastPathComponent())
        try await waitFor { store.snapshot != nil && !poller.isChecking }
        XCTAssertEqual(store.menuBarText, "42%")
        let cached = try Data(contentsOf: file)
        poller.refresh()
        try await waitFor { poller.issue != nil && !poller.isChecking }
        XCTAssertEqual(poller.backoff, 300)
        XCTAssertEqual(try Data(contentsOf: file), cached)
        XCTAssertEqual(store.snapshot?.updatedAt, received)
        XCTAssertNotNil(store.menuBarForecastWarning)
        poller.refresh()
        try await Task.sleep(for: .milliseconds(50))
        let checks = await source.count
        XCTAssertEqual(checks, 2)
        poller.configure(directory: nil)
        XCTAssertNil(defaults.string(forKey: ClaudeUsagePoller.directoryKey))
    }

    func testPausingChecksKeepsTrustedFolderAcrossLaunches() async throws {
        let suite = "ClaudeUsagePollerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = file.deletingLastPathComponent()
        defaults.set(directory.path, forKey: ClaudeUsagePoller.directoryKey)
        let now = date
        let client = ClaudeQuotaClient(file: file, now: { now })
        let store = QuotaStore(provider: .claude, clientFactory: { client }, now: { now })
        defer { store.shutdown() }
        let report = ClaudeReport(limits: .init(five_hour: .init(used_percentage: 58,
                                                               resets_at: 1_800_006_480),
                                                seven_day: nil), receivedAt: now)
        let source = TestUsageSource(report: report)
        func launch() -> ClaudeUsagePoller {
            ClaudeUsagePoller(store: store, defaults: defaults, cache: file) { folder in
                XCTAssertEqual(folder.path, directory.path)
                return try await source.check()
            }
        }

        let existing = launch()
        XCTAssertTrue(existing.automaticChecksEnabled)
        existing.configure(directory: existing.directory, enabled: false)
        let paused = launch()
        defer { paused.stop() }
        XCTAssertEqual(paused.directory?.path, directory.path)
        XCTAssertFalse(paused.automaticChecksEnabled)
        paused.refresh()
        try await Task.sleep(for: .milliseconds(50))
        let checks = await source.count
        XCTAssertEqual(checks, 0)
        paused.configure(directory: paused.directory, enabled: true)
        try await waitFor { store.snapshot != nil && !paused.isChecking }
        XCTAssertTrue(launch().automaticChecksEnabled)
        XCTAssertEqual(store.menuBarText, "42%")
    }

    func testUsageLimitRecognitionAndBoundedRetries() {
        XCTAssertTrue(ClaudeUsageCommand.isRateLimited("toomanyrequests"))
        XCTAssertTrue(ClaudeUsageCommand.isRateLimited("ratelimited"))
        XCTAssertFalse(ClaudeUsageCommand.isRateLimited("currentweek100%usedresets"))
        XCTAssertEqual(ClaudeUsagePoller.retryDelay(after: .timeout, previous: 0), 120)
        XCTAssertEqual(ClaudeUsagePoller.retryDelay(after: .rateLimited, previous: 300), 600)
        XCTAssertEqual(ClaudeUsagePoller.retryDelay(after: .rateLimited, previous: 600), 900)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            if ContinuousClock.now > deadline { throw ClaudeUsageError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private actor TestUsageSource {
    let report: ClaudeReport
    private(set) var count = 0

    init(report: ClaudeReport) { self.report = report }

    func check() throws -> ClaudeReport {
        count += 1
        if count > 1 { throw ClaudeUsageError.rateLimited }
        return report
    }
}
