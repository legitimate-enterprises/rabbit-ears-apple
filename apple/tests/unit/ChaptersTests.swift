import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class ChaptersTests: XCTestCase {
    private func chapter(_ position: Int, _ start: Double, _ title: String? = nil) -> Chapter {
        Chapter(
            id: UID.n(position + 100), position: position, startMs: Int64(start * 1000),
            endMs: Int64(start * 1000) + 1000, title: title)
    }

    /// Given out of order: 0:00, 12:40 untitled, 27:15 and 41:02.
    private var film: Chapters {
        Chapters([
            chapter(2, 1635, "Lighthouse Keeper"), chapter(0, 0, "Low Tide"), chapter(3, 2462, ""),
            chapter(1, 760),
        ])
    }

    func testAStepGoesByChapterOrWithoutChaptersByThirtySeconds() {
        let chapters = Chapters([chapter(0, 0), chapter(1, 30), chapter(2, 60)])
        XCTAssertEqual(Chapters([]).step(from: 100, forward: true), 130)
        XCTAssertEqual(Chapters([]).step(from: 100, forward: false), 70)
        XCTAssertEqual(Chapters([]).step(from: 10, forward: false), 0)
        XCTAssertEqual(chapters.step(from: 40, forward: true), 60)
        XCTAssertEqual(chapters.step(from: 40, forward: false), 30, "back to this chapter’s start")
        XCTAssertEqual(chapters.step(from: 32, forward: false), 0, "early in a chapter, the one before")
        XCTAssertNil(chapters.step(from: 70, forward: true), "nothing after the last chapter")
        XCTAssertNil(chapters.step(from: 2, forward: false), "nothing before the first chapter’s first 3 s")
    }

    func testATitleWithFewerThanTwoChaptersHasNone() {
        XCTAssertTrue(Chapters([]).isEmpty)
        XCTAssertTrue(Chapters([chapter(0, 0, "Only")]).isEmpty)
        XCTAssertEqual(Chapters([chapter(0, 0), chapter(1, 60)]).count, 2)
    }

    func testChaptersRunInStartOrder() {
        XCTAssertEqual((0..<film.count).map(film.start), [0, 760, 1635, 2462])
    }

    func testTheChapterAtAPositionIsTheLastToStartAtOrBeforeIt() {
        XCTAssertEqual(film.index(at: 0), 0)
        XCTAssertEqual(film.index(at: 759.9), 0)
        XCTAssertEqual(film.index(at: 760), 1)
        XCTAssertEqual(film.index(at: 2000), 2)
        XCTAssertEqual(film.index(at: 9999), 3)
        let late = Chapters([chapter(0, 30), chapter(1, 60)])
        XCTAssertNil(late.index(at: 10), "before the first chapter starts there is none")
    }

    func testNextIsTheFirstChapterToStartAfterThePosition() {
        XCTAssertEqual(film.next(after: 0), 760)
        XCTAssertEqual(film.next(after: 760), 1635, "a chapter starting at the position is not after it")
        XCTAssertEqual(film.next(after: 2000), 2462)
        XCTAssertNil(film.next(after: 2462), "the last chapter has no next")
        XCTAssertNil(film.next(after: 3000))
    }

    func testPreviousRestartsAChapterMoreThanThreeSecondsIn() {
        XCTAssertEqual(film.previous(before: 1640), 1635)
        XCTAssertEqual(film.previous(before: 1638.01), 1635)
    }

    func testPreviousWithinThreeSecondsGoesToTheChapterBefore() {
        XCTAssertEqual(film.previous(before: 1638), 760, "exactly 3 s in is not more than 3 s")
        XCTAssertEqual(film.previous(before: 1635), 760)
        XCTAssertEqual(film.previous(before: 2463), 1635)
    }

    func testPreviousMoreThanThreeSecondsIntoTheFirstChapterGoesToItsStart() {
        XCTAssertEqual(film.previous(before: 3.01), 0)
        XCTAssertEqual(film.previous(before: 100), 0)
    }

    func testThereIsNoPreviousInTheFirstThreeSecondsOfTheFirstChapter() {
        XCTAssertNil(film.previous(before: 0))
        XCTAssertNil(film.previous(before: 3))
    }

    func testBeforeTheFirstChapterOnlyNextIsOffered() {
        let late = Chapters([chapter(0, 30, "Cold Open"), chapter(1, 60)])
        XCTAssertNil(late.previous(before: 10))
        XCTAssertEqual(late.next(after: 10), 30)
        XCTAssertEqual(late.line(at: 10), "Chapters")
        XCTAssertEqual(late.line(at: 30), "1 · Cold Open")
        XCTAssertEqual(late.line(at: 61), "Chapter 2")
    }

    func testAChapterReadsItsNumberAndTitleOrChapterN() {
        XCTAssertEqual(film.label(0), "1 · Low Tide")
        XCTAssertEqual(film.label(1), "Chapter 2", "no title")
        XCTAssertEqual(film.label(2), "3 · Lighthouse Keeper")
        XCTAssertEqual(film.label(3), "Chapter 4", "an empty title is none")
    }
}

extension PlayerModelTests {
    func testThePlayerKnowsTheChaptersOfTheFileInPlay() async throws {
        try serveFile { db in
            for (position, start, title) in [(1, 760_000, "The Ferry"), (0, 0, "Low Tide")] {
                try db.execute(
                    sql: """
                        INSERT INTO chapter(id, media_file_id, position, start_ms, end_ms, title)
                        VALUES (?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [UID.n(position + 100), UID.n(1), position, start, start + 1000, title])
            }
        }
        XCTAssertTrue(model.chapters.isEmpty, "nothing is known before the file is read")
        await model.start()
        XCTAssertEqual(model.chapters.label(1), "2 · The Ferry")
        XCTAssertEqual(model.chapters.start(1), 760)
    }
}
