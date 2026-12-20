import Foundation
import XCTest
@testable import AgentQuota

@MainActor
final class QuotaStoreTests: XCTestCase {
    func testOverviewPrefersFreshQuotaAndRemembersProviderSelection() async throws {
        let suite = "AgentQuotaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 10_000)
        let codexClient = FakeQuotaClient(readResults: [.success(snapshot(remaining: 66, updatedAt: now))])
        let claudeClient = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 42, updatedAt: now.addingTimeInterval(-180))),
            .success(snapshot(remaining: 42, updatedAt: now)),
            .failure(ClaudeReportError.waiting)
        ])
        let codex = QuotaStore(clientFactory: { codexClient }, now: { now })
        let claude = QuotaStore(provider: .claude, clientFactory: { claudeClient }, now: { now })
        defer {
            codex.shutdown()
            claude.shutdown()
        }
        func runtime() -> AgentQuotaRuntime {
            AgentQuotaRuntime(settings: CodexExecutableSettings(), codex: codex, claude: claude, defaults: defaults)
        }
        let app = runtime()
        XCTAssertNil(app.selectedStore)
        XCTAssertEqual(app.stores.map(\.provider), [.claude, .codex])
        await codex.refresh()
        await claude.refresh()
        XCTAssertEqual(app.meterStore.provider, .codex)
        await claude.refresh()
        XCTAssertEqual(app.meterStore.provider, .claude)
        app.selection = .codex
        XCTAssertEqual(runtime().selection, .codex)
        XCTAssertEqual(app.meterStore.menuBarText, "66%")
        app.selection = .claude
        XCTAssertEqual(runtime().selection, .claude)
        await claude.refresh()
        XCTAssertNil(app.meterStore.snapshot)
        app.selection = nil
        XCTAssertNil(runtime().selection)
        XCTAssertEqual(app.meterStore.menuBarText, "66%")
        XCTAssertEqual(codexClient.readCount, 1)
    }

    func testForecastWarningIsHiddenForDisconnectedOrStaleData() async {
        let base = Date(timeIntervalSince1970: 10_000)
        var now = base
        let quota = QuotaSnapshot(
            planName: "Pro",
            windows: [QuotaWindow(id: "weekly", usedPercent: 24, durationMinutes: 10_080,
                                 resetsAt: base.addingTimeInterval(3.5 * 86_400))],
            updatedAt: base
        )
        let client = FakeQuotaClient(readResults: [.success(quota), .success(quota),
                                                 .failure(CodexQuotaClientError.networkUnavailable("offline"))])
        let store = QuotaStore(clientFactory: { client }, now: { now })
        XCTAssertNil(store.menuBarForecastWarning)
        await store.refresh()
        XCTAssertEqual(store.menuBarForecastWarning?.forecast, .unusedAtReset(percent: 52))

        now = base.addingTimeInterval(120)
        await store.refresh()
        XCTAssertTrue(store.connectionState.isConnected)
        XCTAssertTrue(store.isSnapshotStale)
        XCTAssertNil(store.forecastDate)
        XCTAssertNil(store.menuBarForecastWarning)

        now = base.addingTimeInterval(60)
        await store.refresh()
        XCTAssertFalse(store.isSnapshotStale)
        XCTAssertFalse(store.connectionState.isConnected)
        XCTAssertNil(store.forecastDate)
        XCTAssertNil(store.menuBarForecastWarning)
        store.shutdown()
    }

    func testSuccessfulManualRefreshUpdatesState() async {
        let client = FakeQuotaClient(readResults: [.success(snapshot(remaining: 59))])
        let store = QuotaStore(clientFactory: { client })

        await store.refresh()

        XCTAssertEqual(store.connectionState, .connected)
        XCTAssertEqual(store.menuBarText, "59%")
        XCTAssertEqual(client.connectCount, 1)
        XCTAssertEqual(client.readCount, 1)
    }

    func testLastUpdatedTracksQuotaChangesInsteadOfIdenticalReads() async {
        let base = Date(timeIntervalSince1970: 10_000)
        var now = base
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 59, updatedAt: base)),
            .success(snapshot(remaining: 59, updatedAt: base.addingTimeInterval(75)))
        ])
        let store = QuotaStore(clientFactory: { client }, now: { now })

        await store.refresh()
        now = base.addingTimeInterval(75)
        await store.refresh()

        XCTAssertEqual(store.lastUpdatedDescription, "Updated 1m ago")
    }

    func testLastUpdatedResetsWhenQuotaValuesChange() async {
        let base = Date(timeIntervalSince1970: 10_000)
        var now = base
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 59, updatedAt: base)),
            .success(snapshot(remaining: 58, updatedAt: base.addingTimeInterval(75)))
        ])
        let store = QuotaStore(clientFactory: { client }, now: { now })

        await store.refresh()
        now = base.addingTimeInterval(75)
        await store.refresh()

        XCTAssertEqual(store.lastUpdatedDescription, "Updated now")
    }

    func testForcedRefreshResetsLastUpdatedAfterIdenticalRead() async {
        let base = Date(timeIntervalSince1970: 10_000)
        var now = base
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 59, updatedAt: base)),
            .success(snapshot(remaining: 59, updatedAt: base))
        ])
        let store = QuotaStore(clientFactory: { client }, now: { now })

        await store.refresh()
        now = base.addingTimeInterval(37 * 60)
        await store.forceRefresh()

        XCTAssertEqual(store.lastUpdatedDescription, "Updated now")
    }

    func testLastUpdatedUsesNowOnlyForTheFirstMinute() async {
        let base = Date(timeIntervalSince1970: 10_000)
        let clientAt59Seconds = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 59, updatedAt: base))
        ])
        let storeAt59Seconds = QuotaStore(
            clientFactory: { clientAt59Seconds },
            now: { base.addingTimeInterval(59) }
        )
        await storeAt59Seconds.refresh()
        XCTAssertEqual(storeAt59Seconds.lastUpdatedDescription, "Updated now")

        let clientAt60Seconds = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 59, updatedAt: base))
        ])
        let storeAt60Seconds = QuotaStore(
            clientFactory: { clientAt60Seconds },
            now: { base.addingTimeInterval(60) }
        )
        await storeAt60Seconds.refresh()
        XCTAssertEqual(storeAt60Seconds.lastUpdatedDescription, "Updated 1m ago")
    }

    func testForcedRefreshQueuesAfterAnInFlightRefresh() async throws {
        let client = FakeQuotaClient(
            readResults: [
                .success(snapshot(remaining: 59)),
                .success(snapshot(remaining: 58))
            ],
            readDelay: .milliseconds(100)
        )
        let store = QuotaStore(clientFactory: { client })

        let automaticRefresh = Task { await store.refresh() }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(store.isRefreshing)

        let forcedRefresh = Task { await store.forceRefresh() }
        await automaticRefresh.value
        await forcedRefresh.value

        XCTAssertEqual(client.readCount, 2)
        XCTAssertEqual(store.menuBarText, "58%")
        XCTAssertFalse(store.isRefreshing)
    }

    func testRollingUpdateDebouncesIntoFreshRead() async throws {
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 75)),
            .success(snapshot(remaining: 62))
        ])
        let store = QuotaStore(clientFactory: { client })
        await store.refresh()

        client.emit(.rateLimitsUpdated)
        client.emit(.rateLimitsUpdated)
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertEqual(client.readCount, 2)
        XCTAssertEqual(store.menuBarText, "62%")
    }

    func testRetainsSnapshotAndMarksItStaleAfterFailure() async {
        let base = Date(timeIntervalSince1970: 10_000)
        var now = base
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 40, updatedAt: base)),
            .failure(CodexQuotaClientError.networkUnavailable("offline"))
        ])
        let store = QuotaStore(clientFactory: { client }, now: { now })
        await store.refresh()

        now = base.addingTimeInterval(121)
        await store.refresh()

        XCTAssertEqual(store.menuBarText, "40%")
        XCTAssertTrue(store.isSnapshotStale)
        switch store.connectionState {
        case .failed, .retrying:
            break
        default:
            XCTFail("Expected retained snapshot while recovering from failure")
        }
    }

    func testAuthenticationFailureIsActionableAndDoesNotDiscardData() async {
        let client = FakeQuotaClient(
            connectResults: [.failure(CodexQuotaClientError.authenticationRequired)]
        )
        let store = QuotaStore(clientFactory: { client })

        await store.refresh()

        guard case let .authenticationRequired(message) = store.connectionState else {
            return XCTFail("Expected authentication state")
        }
        XCTAssertTrue(message.contains("codex login"))
        XCTAssertNil(store.snapshot)
    }

    func testUnexpectedProcessExitReconnectsAndRefreshes() async throws {
        let client = FakeQuotaClient(readResults: [
            .success(snapshot(remaining: 80)),
            .success(snapshot(remaining: 70))
        ])
        let store = QuotaStore(clientFactory: { client })
        await store.refresh()

        client.emit(.processExited(9))
        try await Task.sleep(for: .milliseconds(1_300))

        XCTAssertEqual(store.connectionState, .connected)
        XCTAssertGreaterThanOrEqual(client.connectCount, 2)
        XCTAssertEqual(store.menuBarText, "70%")
    }

    func testMissingCodexShowsRetryState() async {
        let store = QuotaStore {
            throw CodexLocatorError.notFound(searchedPaths: ["/missing/codex"])
        }

        await store.refresh()

        guard case let .codexMissing(message) = store.connectionState else {
            return XCTFail("Expected missing Codex state")
        }
        XCTAssertTrue(message.contains("not found"))
    }

    private func snapshot(
        remaining: Int,
        updatedAt: Date = Date(timeIntervalSince1970: 10_000)
    ) -> QuotaSnapshot {
        QuotaSnapshot(
            planName: "Pro",
            windows: [
                QuotaWindow(
                    id: "primary",
                    usedPercent: 100 - remaining,
                    durationMinutes: 300,
                    resetsAt: Date(timeIntervalSince1970: 20_000)
                )
            ],
            updatedAt: updatedAt
        )
    }
}

private final class FakeQuotaClient: QuotaClient, @unchecked Sendable {
    let events: AsyncStream<QuotaEvent>

    private let continuation: AsyncStream<QuotaEvent>.Continuation
    private let lock = NSLock()
    private var connectResults: [Result<Void, Error>]
    private var readResults: [Result<QuotaSnapshot, Error>]
    private let readDelay: Duration?
    private var _connectCount = 0
    private var _readCount = 0

    init(
        connectResults: [Result<Void, Error>] = [.success(())],
        readResults: [Result<QuotaSnapshot, Error>] = [],
        readDelay: Duration? = nil
    ) {
        self.connectResults = connectResults
        self.readResults = readResults
        self.readDelay = readDelay
        let pair = AsyncStream<QuotaEvent>.makeStream(bufferingPolicy: .unbounded)
        events = pair.stream
        continuation = pair.continuation
    }

    var connectCount: Int { lock.withLock { _connectCount } }
    var readCount: Int { lock.withLock { _readCount } }

    func connect() async throws {
        let result: Result<Void, Error> = lock.withLock {
            _connectCount += 1
            return connectResults.isEmpty ? .success(()) : connectResults.removeFirst()
        }
        try result.get()
    }

    func readQuota() async throws -> QuotaSnapshot {
        if let readDelay {
            try await Task.sleep(for: readDelay)
        }
        let result: Result<QuotaSnapshot, Error> = lock.withLock {
            _readCount += 1
            return readResults.isEmpty
                ? .failure(CodexQuotaClientError.transport("No fake snapshot"))
                : readResults.removeFirst()
        }
        return try result.get()
    }

    func disconnect() {}

    func emit(_ event: QuotaEvent) {
        continuation.yield(event)
    }
}
