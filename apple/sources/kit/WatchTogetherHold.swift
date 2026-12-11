import Foundation
import RabbitEarsAPI
import SwiftUI

/// Waiting for everyone: a play holds every player paused on one frame
/// until each device reports itself ready, and this device shows whom it
/// waits for.
extension WatchTogetherModel {
    /// A held player this far from the hold's position seeks to it: it waits on the frame itself. Less than
    /// a frame, the allowance absorbs the player's rounding of where it landed.
    static let heldDriftMs: Int64 = 10
    /// A hold shorter than this shows no list of whom it waits for.
    static let waitingShowsAfter: TimeInterval = 1
    /// Once all are ready, every row shows ticked this long as playback starts.
    static let tickedFor: TimeInterval = 0.5

    typealias Readiness = Components.Schemas.WatchTogetherReadinessInput.StatusPayload

    /// Paused until every device is ready: the viewer's play or pause cancels the start, as a pause.
    public var held: Bool { current?.hold != nil }

    /// The player opened and asks for its stream, which a hold hears as starting until it attaches.
    public func playerOpened() { playerOpen = true }

    /// Times the waiting list from a hold's start; all ready ticks every row, and a cancel clears it.
    func heardHold(_ state: WatchTogether) {
        if let hold = state.hold {
            if heldSince == nil { heldSince = now() }
            waitingEnds = nil
            if waiting != nil { waiting = hold.devices }
        } else if heldSince != nil {
            heldSince = nil
            if state.playing, let shown = waiting {
                waiting = shown.map { device in
                    var ready = device
                    ready.status = .ready
                    return ready
                }
                waitingEnds = now().addingTimeInterval(Self.tickedFor)
            } else {
                waiting = nil
            }
        }
    }

    /// Shows and clears the waiting list on time, and reports this device's status in a hold whenever it
    /// changes. Each report is also a check-in.
    func checkHold() async {
        if let waitingEnds, now() >= waitingEnds {
            self.waitingEnds = nil
            withAnimation(.easeOut(duration: 0.4)) { waiting = nil }
        }
        guard let id = current?.id, let hold = current?.hold else { return }
        if waiting == nil, let heldSince, now().timeIntervalSince(heldSince) >= Self.waitingShowsAfter {
            waiting = hold.devices
        }
        let status = readiness(at: hold.positionMs)
        if let reported, reported.hold == hold.id, reported.status == status { return }
        reported = (hold.id, status)
        do {
            receive(
                try await client.reportWatchTogetherReadiness(
                    path: .init(watchTogetherId: id), body: .json(.init(holdId: hold.id, status: status))
                ).ok.body.json)
        } catch {
            // Sent again at the next check.
            reported = nil
        }
    }

    /// From the player: none yet is opening, one waiting on its stream is starting, and a loaded one is
    /// ready only once paused on the hold's frame.
    private func readiness(at positionMs: Int64) -> Readiness {
        guard let output else { return playerOpen ? .starting : .opening }
        switch output.readiness {
        case .starting: return .starting
        case .buffering: return .buffering
        case .ready:
            return output.isPaused && abs(output.positionMs - positionMs) <= Self.heldDriftMs ? .ready : .buffering
        }
    }

    func holding() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            await checkHold()
        }
    }
}
