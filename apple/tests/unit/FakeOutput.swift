import Foundation
import RabbitEarsAPI

@testable import RabbitEarsKit

@MainActor
final class FakeOutput: VideoOutput {
    var loaded: [(URL, Double)] = []
    var positionMs: Int64 = 0
    var isPaused = false
    var isBuffering = false
    var isExternal = false
    var readiness = VideoReadiness.ready
    var hasStarted = true
    var rung: (height: Int, bitrate: Int64)?
    func telemetry() async -> Components.Schemas.ThroughputTelemetry {
        .init(
            measuredBitrate: 9_000_000, bufferMs: 12_000, stallCount: 1, rungHeight: rung?.height,
            rungBitrate: rung?.bitrate)
    }
    var onFailure: ((String) -> Void)?
    var onStall: (() -> Void)?
    var onExternalChange: (() -> Void)?
    var renditions: [SubtitleRendition?] = []
    func selectSubtitleRendition(_ rendition: SubtitleRendition?) { renditions.append(rendition) }

    func load(_ url: URL, startingAt seconds: Double, bufferGoal: TimeInterval) { loaded.append((url, seconds)) }
    func play() { isPaused = false }
    func pause() { isPaused = true }
    func stop() {}
    var seeks: [Int64] = []
    func seek(toMs ms: Int64) {
        seeks.append(ms)
        positionMs = ms
    }
    var scheduled: [(ms: Int64, after: TimeInterval)] = []
    func play(atMs ms: Int64, after delay: TimeInterval) { scheduled.append((ms, delay)) }
    var audioPicks: [[Int]] = []
    func selectAudio(at index: Int, of count: Int) { audioPicks.append([index, count]) }
}
