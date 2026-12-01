import AVKit
import XCTest

@testable import RabbitEarsKit

/// Picture in picture of the players one request plays in turn. Started
/// from the player's button, it sets the player aside and closing the window
/// ends playback, once; started by the app leaving the foreground, closing
/// the window pauses and leaves the player up.
@MainActor
final class PictureInPictureTests: XCTestCase {
    private var aside: [Bool] = []
    private var closes = 0
    /// The callback for a change of aside still on its way to the screen.
    private var onScreen: (() -> Void)?
    private var holdScreen = false

    private func link() -> PictureInPicture {
        let pip = PictureInPicture(pictureInPicture: false)
        pip.aside = { value, done in
            self.aside.append(value)
            if self.holdScreen { self.onScreen = done } else { done() }
        }
        pip.close = { self.closes += 1 }
        return pip
    }

    func testTheButtonSetsThePlayerAsideWithoutEndingIt() {
        let pip = link()
        pip.start()
        pip.started()
        XCTAssertEqual(aside, [true])
        XCTAssertEqual(closes, 0)
    }

    func testLeavingTheForegroundLeavesThePlayerUp() {
        let pip = link()
        pip.started()
        XCTAssertEqual(aside, [])
    }

    func testClosingAWindowTheButtonStartedEndsPlaybackOnce() {
        let pip = link()
        pip.start()
        pip.started()
        pip.stopped()
        pip.stopped()
        XCTAssertEqual(aside, [true], "it closes from aside, never showing again")
        XCTAssertEqual(closes, 1)
    }

    func testClosingAWindowTheForegroundStartedPausesAndLeavesThePlayerUp() {
        let pip = link()
        pip.started()
        pip.player.play()
        pip.stopped()
        XCTAssertEqual(pip.player.rate, 0)
        XCTAssertEqual(aside, [])
        XCTAssertEqual(closes, 0)
    }

    func testAWindowStartedByTheForegroundAfterAReturnIsNotTheButtons() {
        let pip = link()
        pip.start()
        pip.started()
        pip.restore { _ in }
        pip.stopped()
        pip.started()
        pip.stopped()
        XCTAssertEqual(closes, 0)
    }

    func testReturningToTheAppAnswersOnlyOnceThePlayerIsBackOnScreen() {
        holdScreen = true
        let pip = link()
        pip.start()
        pip.started()
        onScreen?()
        var restored: [Bool] = []
        pip.restore { restored.append($0) }
        XCTAssertEqual(aside, [true, false])
        XCTAssertEqual(restored, [], "AVKit waits until the player shows")
        onScreen?()
        XCTAssertEqual(restored, [true])
        pip.stopped()
        XCTAssertEqual(closes, 0)
    }

    func testAPlayerThatIsGoneCannotBeReturnedTo() {
        let pip = link()
        pip.start()
        pip.started()
        pip.end()
        var restored: [Bool] = []
        pip.restore { restored.append($0) }
        XCTAssertEqual(restored, [false])
    }

    func testAFailedStartLeavesThePlayerUpAndForgetsTheButton() {
        let pip = link()
        pip.start()
        pip.started()
        pip.failed()
        pip.started()
        pip.stopped()
        XCTAssertEqual(aside, [true, false])
        XCTAssertEqual(closes, 0)
    }

    /// Replaced by another title, or closed by Back, the player takes its
    /// window down with it and is not closed a second time.
    func testAPlayerGoneForAnotherReasonIsNotClosedByItsWindow() {
        let pip = link()
        pip.start()
        pip.started()
        pip.end()
        pip.stopped()
        XCTAssertEqual(aside.last, false)
        XCTAssertEqual(closes, 0)
    }

    /// Music starting closes the window as its close button does: the
    /// button's player ends once, and is not brought back on the way.
    func testMusicEndsAPlayerSetAsideOnce() {
        let pip = link()
        pip.start()
        pip.started()
        pip.stop()
        var restored: [Bool] = []
        pip.restore { restored.append($0) }
        pip.stopped()
        XCTAssertEqual(restored, [false])
        XCTAssertEqual(aside, [true])
        XCTAssertEqual(closes, 1)
    }

    func testMusicPausesAPlayerTheForegroundStartedAndLeavesItUp() {
        let pip = link()
        pip.started()
        pip.stop()
        pip.player.play()
        pip.stopped()
        XCTAssertEqual(pip.player.rate, 0)
        XCTAssertEqual(closes, 0)
    }

    func testMusicLeavesAPlayerWithNoWindowAlone() {
        let pip = link()
        pip.stop()
        pip.start()
        pip.started()
        pip.restore { _ in }
        pip.stopped()
        XCTAssertEqual(closes, 0)
    }

    /// The next title of Autoplay plays in this player's place with the same
    /// window: nothing about the swap brings the player back.
    func testThePlayerThatTakesOverInheritsTheWindowSetAside() {
        let pip = link()
        pip.start()
        pip.started()
        var nextCloses = 0
        pip.close = { nextCloses += 1 }
        pip.stopped()
        XCTAssertEqual(aside, [true])
        XCTAssertEqual(closes, 0)
        XCTAssertEqual(nextCloses, 1, "closing the window ends the player now up")
    }

    /// AVKit calls only the optional methods whose selectors match.
    func testAVKitReachesEveryCallback() {
        let pip = link()
        typealias Delegate = AVPictureInPictureControllerDelegate
        let selectors = [
            #selector(Delegate.pictureInPictureControllerWillStartPictureInPicture(_:)),
            #selector(Delegate.pictureInPictureController(_:failedToStartPictureInPictureWithError:)),
            #selector(Delegate.pictureInPictureControllerDidStopPictureInPicture(_:)),
            #selector(
                Delegate.pictureInPictureController(
                    _:restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:)),
        ]
        for selector in selectors { XCTAssertTrue(pip.responds(to: selector), "\(selector)") }
    }
}
