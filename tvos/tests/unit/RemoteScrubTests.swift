import XCTest

@testable import RabbitEarsKit

final class RemoteScrubTests: XCTestCase {
    func testAClickMovesOneStepEachWay() {
        var remote = RemoteScrub()
        XCTAssertEqual(remote.move(.forward, at: 0), RemoteScrub.forwardStep)
        var other = RemoteScrub()
        XCTAssertEqual(other.move(.back, at: 0), -RemoteScrub.backStep)
    }

    func testQuickClicksGrowAStepEachUpToSix() {
        var remote = RemoteScrub()
        let moves = (0..<8).map { remote.move(.forward, at: Double($0) * 0.3) }
        XCTAssertEqual(moves, [10, 20, 30, 40, 50, 60, 60, 60])
    }

    func testAClickExactlyAtTheGapStillGrows() {
        var remote = RemoteScrub()
        XCTAssertEqual([0, 0.6].map { remote.move(.back, at: $0) }, [-10, -20])
    }

    func testALongerGapStartsAgainAtOneStep() {
        var remote = RemoteScrub()
        XCTAssertEqual([0, 0.5, 1.2, 1.5].map { remote.move(.forward, at: $0) }, [10, 20, 10, 20])
    }

    func testAChangeOfDirectionStartsAgainAtOneStep() {
        var remote = RemoteScrub()
        XCTAssertEqual(remote.move(.forward, at: 0), 10)
        XCTAssertEqual(remote.move(.forward, at: 0.3), 20)
        XCTAssertEqual(remote.move(.back, at: 0.5), -10)
        XCTAssertEqual(remote.move(.forward, at: 0.7), 10)
    }

    /// A press and the move it brings are one click, whichever is heard
    /// first; moves repeated while it is held are not clicks.
    func testAPressAndItsMovesAreOneClick() {
        var remote = RemoteScrub()
        remote.pressBegan(.forward, at: 0)
        XCTAssertEqual(remote.move(.forward, at: 0.01), 10)
        XCTAssertNil(remote.move(.forward, at: 0.2))
        XCTAssertNil(remote.move(.forward, at: 0.4))
        remote.pressEnded(at: 0.45)
        XCTAssertNil(remote.move(.forward, at: 0.5), "the press's last move, heard after release")
        remote.pressBegan(.forward, at: 0.55)
        XCTAssertEqual(remote.move(.forward, at: 0.56), 20)
    }

    func testAMoveHeardOnReleaseIsThePressesClick() {
        var remote = RemoteScrub()
        remote.pressBegan(.forward, at: 0)
        remote.pressEnded(at: 0.1)
        XCTAssertEqual(remote.move(.forward, at: 0.12), 10)
        XCTAssertNil(remote.move(.forward, at: 0.14))
    }

    func testAMoveHeardBeforeItsPressIsThatPressesClick() {
        var remote = RemoteScrub()
        XCTAssertEqual(remote.move(.back, at: 0), -10)
        remote.pressBegan(.back, at: 0.02)
        XCTAssertNil(remote.move(.back, at: 0.05))
        remote.pressEnded(at: 0.1)
        XCTAssertEqual(remote.move(.back, at: 0.4), -20, "a swipe soon after is a quick click")
    }

    func testAHoldScansInFourStagesByTimeHeld() {
        XCTAssertNil(RemoteScrub.stage(heldFor: 0.49))
        XCTAssertEqual(RemoteScrub.stage(heldFor: 0.5)?.number, 1)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 1.99)?.move, 10)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 2)?.move, 30)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 3.99)?.number, 2)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 4)?.move, 60)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 8)?.move, 150)
        XCTAssertEqual(RemoteScrub.stage(heldFor: 600)?.number, 4)
        XCTAssertEqual(
            [1.0, 3, 5, 9].compactMap { RemoteScrub.stage(heldFor: $0)?.speed },
            ["40 s a second", "2 min a second", "4 min a second", "10 min a second"])
    }

    func testTheScanMovesOnlyWhileHeldPastHalfASecond() {
        var remote = RemoteScrub()
        remote.pressBegan(.back, at: 10)
        XCTAssertNil(remote.scan(at: 10.3))
        XCTAssertEqual(remote.scan(at: 10.5), -10)
        XCTAssertEqual(remote.scanning(at: 10.5)?.number, 1)
        XCTAssertEqual(remote.scan(at: 12.25), -30)
        remote.pressEnded(at: 12.4)
        XCTAssertNil(remote.scan(at: 12.5))
        XCTAssertNil(remote.scanning(at: 12.5))
    }

    func testTheScanDoesNotScaleWithTheStep() {
        var remote = RemoteScrub(back: 30, forward: 60)
        XCTAssertEqual(remote.move(.forward, at: 0), 60)
        remote.pressBegan(.forward, at: 0)
        XCTAssertEqual(remote.scan(at: 0.5), 10)
    }

    func testAMoveHeardAfterAScanIsNotAClick() {
        var remote = RemoteScrub()
        remote.pressBegan(.forward, at: 0)
        XCTAssertEqual(remote.scan(at: 0.5), 10)
        remote.pressEnded(at: 1)
        XCTAssertNil(remote.move(.forward, at: 1.05))
        XCTAssertEqual(remote.move(.forward, at: 2), 10, "a click after a hold is one step")
    }

    func testAScanHaltedAtAnEndStaysStopped() {
        var remote = RemoteScrub()
        remote.pressBegan(.forward, at: 0)
        XCTAssertEqual(remote.scan(at: 0.5), 10)
        remote.halt()
        XCTAssertNil(remote.scan(at: 0.75))
        XCTAssertNil(remote.scanning(at: 0.75))
    }

    func testTheNextQuickClickIsOfferedOnceClicksGrow() {
        var remote = RemoteScrub()
        _ = remote.move(.forward, at: 0)
        XCTAssertNil(remote.nextStep(at: 0.1), "one click is not growing yet")
        _ = remote.move(.forward, at: 0.3)
        _ = remote.move(.forward, at: 0.6)
        XCTAssertEqual(remote.nextStep(at: 0.7), 40)
        XCTAssertNil(remote.nextStep(at: 1.3), "too late to be quick")
        for time in [1.4, 1.7, 2.0, 2.3, 2.6, 2.9] { _ = remote.move(.back, at: time) }
        XCTAssertEqual(remote.nextStep(at: 3), -60, "six steps is the most")
        remote.pressBegan(.back, at: 3)
        _ = remote.scan(at: 3.5)
        XCTAssertNil(remote.nextStep(at: 3.5), "not while scanning")
    }

    func testAmountsReadInSecondsAndMinutes() {
        XCTAssertEqual(RemoteScrub.amount(40), "40 s")
        XCTAssertEqual(RemoteScrub.amount(-60), "1 min")
        XCTAssertEqual(RemoteScrub.amount(150), "2 min 30 s")
        XCTAssertEqual(RemoteScrub.total(60), "+1:00")
        XCTAssertEqual(RemoteScrub.total(-30), "-0:30")
        XCTAssertEqual(RemoteScrub.total(790), "+13:10")
    }
}
