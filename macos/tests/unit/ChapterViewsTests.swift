import AppKit
import RabbitEarsAPI
import SwiftUI
import Vision
import XCTest

@testable import RabbitEarsKit

/// The player's chapter parts, drawn offscreen and read back.
@MainActor
final class ChapterViewsTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws { window?.close() }

    /// 0:00, 0:30 untitled and 1:00 "The Way Home", of 1:30.
    private let chapters = Chapters(
        [(0, "Northern Lights"), (30, nil), (60, "The Way Home")].enumerated().map { position, chapter in
            Chapter(
                id: UID.n(position + 100), position: position, startMs: Int64(chapter.0 * 1000),
                endMs: Int64(chapter.0 * 1000) + 30000, title: chapter.1)
        })

    func testTheSeekBarHasAGapWhereEachChapterAfterTheFirstStarts() async throws {
        let bar = { (chapters: Chapters) in
            ScrubBar(
                position: 0, duration: 90, previewURL: { _ in nil }, onScrub: { _ in }, onCommit: { _ in },
                chapters: chapters)
        }
        var bitmap = try await draw(bar(chapters), width: 600, height: 24)
        for gap in [200.0, 400] {
            XCTAssertLessThan(
                brightness(bitmap, left: gap, top: 12) + 0.1, brightness(bitmap, left: gap + 6, top: 12),
                "a gap at \(gap)")
        }

        bitmap = try await draw(bar(Chapters([])), width: 600, height: 24)
        XCTAssertEqual(
            brightness(bitmap, left: 200, top: 12), brightness(bitmap, left: 206, top: 12), "no chapters, no gaps")
    }

    func testAStepGoesByChapterOrWithoutChaptersByThirtySeconds() {
        XCTAssertEqual(Chapters([]).step(from: 100, forward: true), 130)
        XCTAssertEqual(Chapters([]).step(from: 100, forward: false), 70)
        XCTAssertEqual(Chapters([]).step(from: 10, forward: false), 0)
        XCTAssertEqual(chapters.step(from: 40, forward: true), 60)
        XCTAssertEqual(chapters.step(from: 40, forward: false), 30, "back to this chapter's start")
        XCTAssertEqual(chapters.step(from: 32, forward: false), 0, "early in a chapter, the one before")
        XCTAssertNil(chapters.step(from: 70, forward: true), "nothing after the last chapter")
        XCTAssertNil(chapters.step(from: 2, forward: false), "nothing before the first chapter's first 3 s")
    }

    func testTheChapterLineNamesTheChapterInPlay() async throws {
        try await TextRecognition.require()
        for (seconds, name) in [(1.0, "Northern Lights"), (45, "Chapter 2"), (75, "The Way Home")] {
            let line = ChapterLine(chapters: chapters, seconds: seconds, move: { _ in }, choose: { _ in })
            let text = try await read(try await draw(line, width: 400, height: 40))
            XCTAssertTrue(text.contains(name), "at \(seconds) s: \(text)")
        }
    }

    private func read(_ bitmap: NSBitmapImageRep) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let observations = try await request.perform(on: try XCTUnwrap(bitmap.cgImage))
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    // MARK: Drawing

    private func draw(_ view: some View, width: CGFloat, height: CGFloat) async throws -> NSBitmapImageRep {
        window?.close()
        let controller = NSHostingController(
            rootView: AnyView(view.frame(width: width, height: height).background(.black)))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: width, height: height), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: width, height: height))
        self.window = window
        try await Task.sleep(for: .milliseconds(300))
        let content = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        return bitmap
    }

    /// At a point in the view's own top-left coordinates, from 0 to 1.
    private func brightness(_ bitmap: NSBitmapImageRep, left: Double, top: Double) -> Double {
        let scale = Double(bitmap.pixelsWide) / Double(bitmap.size.width)
        guard let color = bitmap.colorAt(x: Int(left * scale), y: Int(top * scale))?.usingColorSpace(.sRGB) else {
            return -1
        }
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }
}
