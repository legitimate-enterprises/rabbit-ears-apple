import XCTest

@testable import RabbitEarsKit

final class LaunchStepsTests: XCTestCase {
    private func stages(_ steps: LaunchSteps) -> [LaunchStage] { steps.rows.map(\.stage) }

    func testARowTicksOnlyOnceItsWorkIsDone() {
        var steps = LaunchSteps([.opening, .loading, .home])
        steps.begin(.opening)
        XCTAssertFalse(steps.canTick)
        steps.tick()
        XCTAssertEqual(steps.ticked, 0)

        steps.begin(.loading)
        XCTAssertTrue(steps.canTick, "beginning a stage finishes the one before it")
        steps.tick()
        XCTAssertEqual(steps.ticked, 1)
        XCTAssertFalse(steps.canTick)
        XCTAssertFalse(steps.caughtUp)
    }

    func testAStageNotExpectedGoesInAheadOfTheRowsNotBegun() {
        var steps = LaunchSteps([.opening, .loading, .home])
        steps.begin(.opening)
        steps.begin(.updating)
        steps.begin(.account)
        XCTAssertEqual(stages(steps), [.opening, .updating, .account, .loading, .home])
        steps.begin(.account)
        XCTAssertEqual(stages(steps), [.opening, .updating, .account, .loading, .home], "begun twice is begun once")
    }

    func testAStageBegunFirstInAnEmptyListLeadsIt() {
        var steps = LaunchSteps([.loading, .home])
        steps.begin(.downloading)
        XCTAssertEqual(stages(steps), [.downloading, .loading, .home])
        XCTAssertFalse(steps.canTick)
    }

    func testEndingDropsTheRowsThatNeverRanAndFinishesTheRest() {
        var steps = LaunchSteps([.opening, .loading, .home])
        steps.begin(.opening)
        steps.end()
        XCTAssertEqual(stages(steps), [.opening])
        XCTAssertFalse(steps.caughtUp)
        steps.tick()
        XCTAssertTrue(steps.caughtUp)
    }

    func testExpectingAddsOnlyWhatIsNotListed() {
        var steps = LaunchSteps([.opening, .loading])
        steps.expect([.loading, .home])
        XCTAssertEqual(stages(steps), [.opening, .loading, .home])
    }
}

@MainActor
final class LaunchProgressTests: XCTestCase {
    private let row = Duration.milliseconds(60)

    private func progress(patience: Duration = .seconds(30)) -> LaunchProgress {
        LaunchProgress(row: row, settle: .milliseconds(20), bare: .milliseconds(80), patience: patience)
    }

    private func soon(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
    }

    func testWorkFasterThanTheMinimumStillHoldsEachRowForIt() async throws {
        let progress = progress()
        let began = ContinuousClock.now
        progress.start([.opening, .loading, .home])
        progress.begin(.opening)
        progress.begin(.loading)
        progress.begin(.home)
        progress.handOff()
        XCTAssertEqual(progress.steps.ticked, 0, "the work is done, and the splash has yet to show any of it")
        XCTAssertTrue(progress.covering)

        try await soon { !progress.covering }
        XCTAssertFalse(progress.covering)
        XCTAssertEqual(progress.steps.ticked, 3)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, row * 3)
    }

    func testARowWaitsOnWorkSlowerThanTheMinimum() async throws {
        let progress = progress()
        progress.start([.opening, .loading])
        progress.begin(.opening)
        try await Task.sleep(for: row * 3)
        XCTAssertEqual(progress.steps.ticked, 0)

        progress.begin(.loading)
        try await soon { progress.steps.ticked == 1 }
        XCTAssertEqual(progress.steps.ticked, 1)
        XCTAssertTrue(progress.covering, "the launch has not handed off")
    }

    func testAHandOffBeforeBrowsingLiftsOnceTheWorkBegunShowsDone() async throws {
        let progress = progress()
        progress.start([.opening, .loading, .home])
        progress.begin(.opening)
        progress.handOff()
        try await soon { !progress.covering }
        XCTAssertFalse(progress.covering)
        XCTAssertEqual(progress.steps.rows.map(\.stage), [.opening])
    }

    func testASplashWithNoRowsShowsForItsMinimum() async throws {
        let progress = progress()
        let began = ContinuousClock.now
        progress.start([])
        progress.handOff()
        XCTAssertTrue(progress.covering)
        try await soon { !progress.covering }
        XCTAssertFalse(progress.covering)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, .milliseconds(80))
    }

    func testBrowsingGoesOnWithTheSplashStillUpAndBringsBackOneThatLifted() async throws {
        let progress = progress()
        progress.start([.opening, .loading, .home])
        progress.begin(.opening)
        progress.browse()
        XCTAssertEqual(progress.steps.rows.map(\.stage), [.opening, .loading, .home])

        progress.handOff()
        try await soon { !progress.covering }
        progress.begin(.loading)
        XCTAssertFalse(progress.covering, "a stage said outside a splash raises none")

        progress.browse()
        XCTAssertTrue(progress.covering)
        XCTAssertEqual(progress.steps.rows.map(\.stage), [.loading, .home])
        XCTAssertEqual(progress.steps.ticked, 0)
    }

    func testOnlyANewSplashHasToFadeInAgain() async throws {
        let progress = progress()
        progress.start([.opening])
        progress.introduce()
        progress.start([])
        XCTAssertTrue(progress.introduced, "the splash never came down")

        progress.handOff()
        try await soon { !progress.covering }
        progress.browse()
        XCTAssertFalse(progress.introduced)
    }

    func testPatienceLiftsASplashWhoseWorkNeverEnds() async throws {
        let progress = progress(patience: .milliseconds(50))
        progress.browse()
        progress.begin(.downloading)
        try await soon { !progress.covering }
        XCTAssertFalse(progress.covering)
    }
}
