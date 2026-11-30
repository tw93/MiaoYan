import Foundation
import MiaoYanCore
import XCTest

final class NoteStatisticsTests: XCTestCase {
    func testStripsFrontmatterAndCountsMixedCJKAndLatinWords() {
        let note = """
            ---
            title: Demo
            date: 2026-11-30
            ---
            # 妙言与 Swift

            Don't count **markers**, count words!

            ```swift
            let x = 42
            ```
            """
        let stats = NoteStatistics.measure(note)
        // "妙"(1) "言"(2) "与"(3) "Swift"(4) + "Don't"(5) "count"(6) "markers"(7) "count"(8) "words"(9) + "swift"(10) "let"(11) "x"(12) "42"(13)
        XCTAssertEqual(stats.words, 13)
        XCTAssertEqual(stats.paragraphs, 3)
        XCTAssertEqual(stats.readingMinutes, 1)
        XCTAssertGreaterThan(stats.characters, stats.words)
    }

    func testEmptyNoteReportsZeroEverything() {
        let stats = NoteStatistics.measure("")
        XCTAssertEqual(stats, NoteStatistics(words: 0, characters: 0, paragraphs: 0, readingMinutes: 0))
        XCTAssertEqual(stats.formattedReadingTime(locale: Locale(identifier: "zh-Hans")), "0分钟")
        XCTAssertEqual(stats.formattedReadingTime(locale: Locale(identifier: "en")), "0 min")
    }

    func testReadingTimeRoundsUpEveryThreeHundredWords() {
        let threeHundred = String(repeating: "妙", count: 300)
        let threeHundredOne = String(repeating: "妙", count: 301)
        XCTAssertEqual(NoteStatistics.measure(threeHundred).readingMinutes, 1)
        XCTAssertEqual(NoteStatistics.measure(threeHundredOne).readingMinutes, 2)
        XCTAssertEqual(
            NoteStatistics.measure(threeHundredOne).formattedReadingTime(locale: Locale(identifier: "zh-Hans")),
            "2分钟"
        )
    }
}
