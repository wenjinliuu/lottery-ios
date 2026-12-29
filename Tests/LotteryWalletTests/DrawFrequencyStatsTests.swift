import XCTest
@testable import LotteryWallet

/// 往期开奖客观号码频次、当前间隔、最大间隔与样本概览的单元测试。
final class DrawFrequencyStatsTests: XCTestCase {

    private func makeDraw(game: GameKey, expect: String, date: String, values: [SectionKey: [Int]]) -> Draw {
        var set = NumberSet()
        for (key, list) in values {
            set[key] = list
        }
        return Draw(
            id: "\(game.rawValue)-\(expect)",
            gameKey: game,
            gameName: game.label,
            expect: expect,
            openDate: date,
            drawValues: set
        )
    }

    func testEmptyDrawsReturnsEmptyReport() {
        let report = DrawFrequencyStats.build(game: .ssq, draws: [], limit: 30)
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.sampleCount, 0)
        XCTAssertTrue(report.sections.isEmpty)
        XCTAssertEqual(report.summary.averageSum, 0)
    }

    func testFrequencyCurrentGapAndMaxGapForSSQ() throws {
        // 故意乱序传入，验证统计层自行按最新期在前排序
        let draws: [Draw] = [
            makeDraw(game: .ssq, expect: "2026003", date: "2026-01-06", values: [.red: [1, 2, 3, 4, 5, 6], .blue: [1]]),
            makeDraw(game: .ssq, expect: "2026005", date: "2026-01-11", values: [.red: [1, 10, 20, 25, 30, 33], .blue: [8]]),
            makeDraw(game: .ssq, expect: "2026001", date: "2026-01-01", values: [.red: [1, 7, 14, 21, 28, 33], .blue: [1]]),
            makeDraw(game: .ssq, expect: "2026004", date: "2026-01-08", values: [.red: [2, 8, 15, 22, 29, 32], .blue: [16]]),
            makeDraw(game: .ssq, expect: "2026002", date: "2026-01-04", values: [.red: [3, 9, 16, 23, 30, 31], .blue: [8]]),
            // 混入其他彩种，必须被忽略
            makeDraw(game: .dlt, expect: "26005", date: "2026-01-11", values: [.front: [1, 2, 3, 4, 5], .back: [1, 2]])
        ]

        let report = DrawFrequencyStats.build(game: .ssq, draws: draws, limit: nil)
        XCTAssertEqual(report.sampleCount, 5)
        XCTAssertEqual(report.latestExpect, "2026005")
        XCTAssertEqual(report.earliestExpect, "2026001")
        XCTAssertEqual(report.sections.count, 2)

        let red = try XCTUnwrap(report.sections.first { $0.section.key == .red })
        XCTAssertEqual(red.numbers.count, 33)
        XCTAssertEqual(red.defaultHighlightLimit, 6)

        // 红球 1 出现在 index 0 (005)、index 2 (003)、index 4 (001)：频次 3，当前间隔 0，最大间隔 1
        let red1 = try XCTUnwrap(red.numbers.first { $0.value == 1 })
        XCTAssertEqual(red1.frequency, 3)
        XCTAssertEqual(red1.drawHits, 3)
        XCTAssertEqual(red1.currentGap, 0)
        XCTAssertEqual(red1.maxGap, 1)

        // 红球 33 出现在 index 0 (005) 和 index 4 (001)：频次 2，当前间隔 0，中间缺 3 期 → 最大间隔 3
        let red33 = try XCTUnwrap(red.numbers.first { $0.value == 33 })
        XCTAssertEqual(red33.frequency, 2)
        XCTAssertEqual(red33.currentGap, 0)
        XCTAssertEqual(red33.maxGap, 3)

        // 红球 11 从未出现：频次 0，当前间隔 5，最大间隔 5
        let red11 = try XCTUnwrap(red.numbers.first { $0.value == 11 })
        XCTAssertEqual(red11.frequency, 0)
        XCTAssertEqual(red11.currentGap, 5)
        XCTAssertEqual(red11.maxGap, 5)

        // 红球 1 应排在「出现较多」首位
        XCTAssertEqual(red.mostFrequent().first?.value, 1)

        // 蓝球 8 出现在 index 0 (005) 与 index 3 (002)：当前间隔 0，最大间隔 2
        let blue = try XCTUnwrap(report.sections.first { $0.section.key == .blue })
        let blue8 = try XCTUnwrap(blue.numbers.first { $0.value == 8 })
        XCTAssertEqual(blue8.frequency, 2)
        XCTAssertEqual(blue8.currentGap, 0)
        XCTAssertEqual(blue8.maxGap, 2)

        // 蓝球 1 出现在 index 2 (003) 与 index 4 (001)：当前间隔 2（缺了 005、004），最大间隔 2
        let blue1 = try XCTUnwrap(blue.numbers.first { $0.value == 1 })
        XCTAssertEqual(blue1.currentGap, 2)
        XCTAssertEqual(blue1.maxGap, 2)
    }

    func testPositionalGameCountsDuplicateDigitsSeparatelyFromDrawHits() throws {
        // 排列3 允许单期出现重复数字（如 3, 3, 7）
        let draws: [Draw] = [
            makeDraw(game: .pl3, expect: "26003", date: "2026-01-03", values: [.nums: [3, 3, 7]]),
            makeDraw(game: .pl3, expect: "26002", date: "2026-01-02", values: [.nums: [0, 5, 9]]),
            makeDraw(game: .pl3, expect: "26001", date: "2026-01-01", values: [.nums: [3, 4, 8]])
        ]

        let report = DrawFrequencyStats.build(game: .pl3, draws: draws, limit: nil)
        let section = try XCTUnwrap(report.sections.first)
        XCTAssertEqual(section.numbers.count, 10)
        // 0...9 共 10 个数字，默认重点展示 4 颗避免重叠
        XCTAssertEqual(section.defaultHighlightLimit, 4)

        let digit3 = try XCTUnwrap(section.numbers.first { $0.value == 3 })
        XCTAssertEqual(digit3.frequency, 3)  // 出现 3 次（003 两次 + 001 一次）
        XCTAssertEqual(digit3.drawHits, 2)   // 落在 2 期里
        XCTAssertEqual(digit3.currentGap, 0)
        XCTAssertEqual(digit3.maxGap, 1)
        XCTAssertEqual(digit3.formattedNumber(), "3")

        // 概览：3 期和值分别是 13, 14, 15 → 均值和 14.0
        XCTAssertEqual(report.summary.averageSum, 14.0, accuracy: 0.001)
        // 9 个数字里奇数有 3,3,7,5,9,3 共 6 个 → 66.67%
        XCTAssertEqual(report.summary.oddRatio, 6.0 / 9.0 * 100.0, accuracy: 0.01)
        // 0...9 中线为 5（大号 5...9）：7,5,9,8 共 4 个 → 44.44%
        XCTAssertEqual(report.summary.highRatio, 4.0 / 9.0 * 100.0, accuracy: 0.01)
    }

    func testSampleLimitAndSortingOrders() throws {
        let draws: [Draw] = [
            makeDraw(game: .pl3, expect: "26003", date: "2026-01-03", values: [.nums: [1, 2, 3]]),
            makeDraw(game: .pl3, expect: "26002", date: "2026-01-02", values: [.nums: [1, 4, 5]]),
            makeDraw(game: .pl3, expect: "26001", date: "2026-01-01", values: [.nums: [9, 9, 9]])
        ]

        // 限制只看最新 2 期，26001 的三个 9 不应计入
        let report = DrawFrequencyStats.build(game: .pl3, draws: draws, limit: 2)
        XCTAssertEqual(report.sampleCount, 2)
        let section = try XCTUnwrap(report.sections.first)
        let digit9 = try XCTUnwrap(section.numbers.first { $0.value == 9 })
        XCTAssertEqual(digit9.frequency, 0)
        XCTAssertEqual(digit9.currentGap, 2)

        XCTAssertEqual(section.sorted(by: .number).map(\.value), Array(0...9))
        XCTAssertEqual(section.sorted(by: .frequency).first?.value, 1)
        XCTAssertEqual(section.sorted(by: .gap).first?.currentGap, 2)
    }
}
