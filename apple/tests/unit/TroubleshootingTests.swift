import Foundation
import GRDB
import XCTest

@testable import RabbitEarsAPI
@testable import RabbitEarsKit

/// Preferences → Troubleshooting: what it shows, sends and clears.
@MainActor
final class TroubleshootingTests: XCTestCase {
    var app: SyncedApp!

    override func setUp() async throws {
        app = try SyncedApp { try $0.library(1, "tv") }
        app.routes.routes["POST /profiles/\(UID.n(1))/unlock"] = (.noContent, "")
        app.routes.routes["POST /client-errors"] = (.noContent, "")
    }

    override func tearDown() { app.remove() }

    /// Signed in and browsing as Avery, with an action and an error report queued.
    private func browsing() async throws -> SyncSession {
        let sync = try await app.synced()
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first { $0.id == UID.n(1) }))
        try await sync.replica.write {
            try $0.execute(sql: ReplicaFixture.enqueue("a"))
            try $0.execute(sql: ReplicaFixture.enqueueReport("r"))
        }
        return sync
    }

    func testPendingChangesCountTheQueueButNotErrorReports() async throws {
        _ = try await browsing()
        let pending = await app.model.pendingChanges()
        XCTAssertEqual(pending, 1)
    }

    func testClearingCachedDataDropsTheReplicaAndQueueUnsentAndKeepsTheSignInAndProfile() async throws {
        let old = try await browsing()
        app.model.profileMemory.remember = true
        let mes = app.routes.paths(.get).filter { $0 == "/me" }.count
        let snapshots = app.routes.paths(.get).filter { $0 == "/sync/snapshot" }.count

        await app.model.clear(.cachedData)

        XCTAssertFalse(app.routes.paths(.post).contains("/sync/actions"), "unsent changes are dropped, never sent")
        XCTAssertEqual(try app.fixture.queuedActions(), [], "the queue goes with the replica")
        XCTAssertEqual(app.routes.paths(.get).filter { $0 == "/sync/snapshot" }.count, snapshots + 1)
        XCTAssertGreaterThan(app.routes.paths(.get).filter { $0 == "/me" }.count, mes, "Me is read again")
        XCTAssertFalse(app.routes.paths(.post).contains("/auth/sign-out"))
        XCTAssertEqual(app.store.token, "tok-1")
        XCTAssertEqual(app.model.phase, .browsing)
        XCTAssertEqual(app.model.activeProfile?.id, UID.n(1), "Home opens on the same profile")
        XCTAssertTrue(app.model.profileMemory.remember, "preferences stay")
        XCTAssertNil(app.model.libraryUpdate)
        let sync = try XCTUnwrap(app.model.sync)
        XCTAssertFalse(sync === old, "a new session over the new snapshot")
        XCTAssertFalse(sync.replica.isEmpty)
    }

    func testResetSignsOutAndForgetsEveryPreferenceWithoutSendingTheQueue() async throws {
        _ = try await browsing()
        app.model.profileMemory.remember = true
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "troubleshooting-\(UUID().uuidString)"))
        defaults.set("year", forKey: "sort.movies")

        await app.model.reset(defaults: defaults)

        XCTAssertEqual(app.model.phase, .signedOut)
        XCTAssertFalse(app.routes.paths(.post).contains("/sync/actions"), "unsent changes are dropped, never sent")
        XCTAssertTrue(app.routes.paths(.post).contains("/auth/sign-out"))
        XCTAssertNil(app.store.token)
        XCTAssertNil(app.store.server, "back to the first run")
        XCTAssertNil(app.store.serverName)
        XCTAssertEqual(app.store.profileMemories, [:])
        XCTAssertNil(defaults.object(forKey: "sort.movies"))
        XCTAssertFalse(app.fixture.exists(app.fixture.directory))
    }

    func testTheDetailsNameTheServerDeviceHouseholdAndProfileAndNoOneElse() async throws {
        _ = try await browsing()
        let details = await app.model.troubleshooting(facts: .decoder)
        let rows = Dictionary(details.rows.map { ($0.label, $0.value) }, uniquingKeysWith: { $1 })
        XCTAssertEqual(rows["Server version"], "1.0.0", "Health’s version is kept")
        XCTAssertEqual(rows["Built for API"], ActionQueue.apiVersion)
        XCTAssertEqual(rows["Household"], "Avery")
        XCTAssertEqual(rows["Profile"], "Avery")
        XCTAssertEqual(rows["Device"], "Mac · \(UID.n(9))")
        XCTAssertEqual(rows["Offline changes"], "1")
        XCTAssertEqual(rows["Sync schema"], "This app 1 · server 1")
        XCTAssertTrue(details.online)
        XCTAssertFalse(details.text.contains("Robin"), "no other person is shown")
        XCTAssertTrue(details.text.contains("Household: Avery"))
    }

    func testTheReportGoesToTheServerLogAsOneEntryWithTheCapabilitiesCut() async throws {
        _ = try await browsing()
        var details = await app.model.troubleshooting(facts: .decoder)
        details.errors = Array(repeating: String(repeating: "x", count: 900), count: 10)
        try await app.model.sendTroubleshooting(details)

        let body = try XCTUnwrap(app.routes.json(.post, "/client-errors"))
        let entries = try XCTUnwrap(body["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        let entry = entries[0]
        XCTAssertEqual(entry["context"] as? String, "troubleshooting")
        XCTAssertEqual(entry["message"] as? String, "Troubleshooting details")
        XCTAssertEqual(entry["level"] as? String, "troubleshooting")
        let detail = try XCTUnwrap(entry["detail"] as? String)
        XCTAssertEqual(detail.count, 4000)
        XCTAssertTrue(detail.contains(details.capabilities), "the capabilities come whole, before the errors")
        XCTAssertTrue(detail.hasPrefix(details.text.components(separatedBy: "\n").first ?? "?"))
    }

    func testTheServersRefusalIsShownInItsWords() async throws {
        _ = try await browsing()
        app.routes.routes["POST /client-errors"] = (.tooManyRequests, Fixtures.error("too_many_requests", "Slow down"))
        let details = await app.model.troubleshooting(facts: .decoder)
        do {
            try await app.model.sendTroubleshooting(details)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Slow down")
        }
    }

    func testOfflineOnlyResetIsOffered() {
        let sizes = LocalSizes(library: 2_000_000, artwork: 3_000_000, downloads: 4_000_000)
        for clear in LocalClear.allCases {
            XCTAssertEqual(
                clear.detail(sizes, online: false) == LocalClear.needsConnection, clear != .reset, "\(clear)")
        }
        XCTAssertTrue(LocalClear.cachedData.detail(sizes, online: true).contains("2 MB"))
        XCTAssertFalse(LocalClear.cachedData.detail(sizes, online: true).contains("4 MB"))
        XCTAssertTrue(LocalClear.allLocalData.detail(sizes, online: true).contains("4 MB"))
    }

    func testOnlyResetIsCalledOut() {
        XCTAssertEqual(LocalClear.allCases.map(\.callout), [nil, nil, "Nuke everything; the factory reset button."])
    }

    func testClearAllLocalDataIsOnlyWhereThereAreDownloads() {
        XCTAssertEqual(LocalClear.shown(downloads: true), [.cachedData, .allLocalData, .reset])
        XCTAssertEqual(LocalClear.shown(downloads: false), [.cachedData, .reset])
    }

    func testTheConfirmationSaysHowManyChangesWillBeLost() {
        let body = LocalClear.reset.body(device: "iPhone", pending: 3)
        XCTAssertEqual(
            body,
            "This removes everything Rabbit Ears keeps on this iPhone, downloads and preferences included, and "
                + "signs out. 3 changes made here haven\u{2019}t reached your server and will be lost.")
        XCTAssertTrue(
            LocalClear.cachedData.body(device: "Mac", pending: 1).hasSuffix(
                "1 change made here hasn\u{2019}t reached your server and will be lost."))
        XCTAssertFalse(LocalClear.allLocalData.body(device: "iPad", pending: 0).contains("lost"))
        XCTAssertEqual(LocalClear.reset.question(device: "Apple TV"), "Reset this Apple TV?")
        XCTAssertEqual(LocalClear.allCases.map(\.button), ["Clear", "Clear all", "Reset"])
    }

    func testRecentErrorsKeepTheLastTenThisDeviceReported() async throws {
        _ = try await browsing()
        for index in 0..<12 { ErrorReporter.report("broke \(index)", context: "test") }
        let errors = await app.model.troubleshooting(facts: .decoder).errors
        XCTAssertEqual(errors.count, 10)
        XCTAssertTrue(errors.first?.hasSuffix("test: broke 11") == true, "newest first")
        XCTAssertTrue(errors.last?.hasSuffix("test: broke 2") == true)
    }
}

@MainActor
final class DownloadClearTests: XCTestCase {
    func testClearingDownloadsKeepsTheirPreferencesAndResettingDoesNot() async throws {
        let harness = DownloadHarness()
        harness.resolves["item/\(UID.n(20))"] = [Fixtures.downloadTitle(20, "movie")]
        try await harness.download(.title(20))
        var settings = harness.store.settings(1)
        settings.keep[2] = false
        harness.store.setSettings(settings, for: 1)
        harness.store.wifiOnly = false

        harness.store.removeDownloads()
        XCTAssertTrue(harness.store.requests.isEmpty)
        XCTAssertTrue(harness.store.titles.isEmpty)
        XCTAssertFalse(harness.exists(20))
        XCTAssertEqual(harness.store.settings(1).keep[2], false, "download preferences stay")
        XCTAssertFalse(harness.store.wifiOnly)

        harness.store.reset()
        XCTAssertNil(harness.store.settings(1).keep[2])
        XCTAssertTrue(harness.store.wifiOnly)
    }
}
