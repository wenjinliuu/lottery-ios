import XCTest
@testable import LotteryWallet

/// 方格月历热力图、彩种投入环形图选中映射与彩种统计详情的单元测试。
final class HeatmapAndGameStatsTests: XCTestCase {

    private func makeDay(_ date: String,
                         cost: Double,
                         prize: Double,
                         count: Int = 1,
                         won: Int = 0,
                         game: GameKey = .ssq) -> ProfitDay {
        let parsed = DateText.parse(date)!
        return ProfitDay(
            date: date,
            day: parsed,
            close: prize - cost,
            cost: cost,
            prize: prize,
            count: count,
            wonCount: won,
            games: [GameSpend(game: game, cost: cost, prize: prize, count: count)]
        )
    }

    // MARK: - HeatmapGridModel（月历模式与周列模式）

    func testMonthlyCalendarGridAlignsToMondayAndMarksFutureDays() throws {
        // 2026-09-01 是星期二，因此周一列应有 1 个前导空格；9 月共 30 天。
        let end = try XCTUnwrap(DateText.parse("2026-09-28"))
        let days = [
            makeDay("2026-09-01", cost: 10, prize: 0, count: 2, won: 0, game: .ssq),
            makeDay("2026-09-12", cost: 18, prize: 35, count: 3, won: 1, game: .dlt)
        ]

        let model = HeatmapGridModel(days: days, range: .month, end: end, referenceToday: end)
        XCTAssertTrue(model.weeks.isEmpty)
        XCTAssertEqual(model.monthRows.count, 5)
        for row in model.monthRows {
            XCTAssertEqual(row.cells.count, 7)
        }
        // 第一行第 0 格为空（周一），第 1 格为 1 号（周二）
        XCTAssertNil(model.monthRows[0].cells[0].dayNumber)
        XCTAssertEqual(model.monthRows[0].cells[1].dayNumber, 1)
        XCTAssertEqual(model.monthRows[0].cells[1].dayKey, "2026-09-01")

        let allRealCells = model.monthRows.flatMap(\.cells).filter { $0.dayNumber != nil }
        XCTAssertEqual(allRealCells.count, 30)
        // 29 号和 30 号晚于 28 号，应标为未来日期
        let futureDays = allRealCells.filter(\.isFuture).compactMap(\.dayNumber)
        XCTAssertEqual(futureDays, [29, 30])

        XCTAssertEqual(model.summary.activeDays, 2)
        XCTAssertEqual(model.summary.wonDays, 1)
        XCTAssertEqual(model.summary.totalBets, 5)

        let detail = try XCTUnwrap(model.dayDetail(for: "2026-09-12"))
        XCTAssertEqual(detail.cost, 18)
        XCTAssertEqual(detail.prize, 35)
        XCTAssertEqual(detail.net, 17)
        XCTAssertEqual(detail.count, 3)
        XCTAssertEqual(detail.wonCount, 1)
        XCTAssertFalse(detail.isWeek)
        XCTAssertNil(model.dayDetail(for: "2026-09-02"))
    }

    func testYearlyHeatmapAggregatesWeekDetail() throws {
        let end = try XCTUnwrap(DateText.parse("2026-09-20"))
        // 2026-09-14（周一）与 2026-09-16（周三）在同一周内
        let days = [
            makeDay("2026-09-14", cost: 10, prize: 0, count: 2, won: 0, game: .ssq),
            makeDay("2026-09-16", cost: 12, prize: 20, count: 2, won: 1, game: .dlt)
        ]

        let model = HeatmapGridModel(days: days, range: .all, end: end, referenceToday: end)
        XCTAssertTrue(model.monthRows.isEmpty)
        XCTAssertEqual(model.weeks.count, 1)
        let week = try XCTUnwrap(model.weeks.first)
        let detail = model.weekDetail(for: week)
        XCTAssertTrue(detail.isWeek)
        XCTAssertEqual(detail.cost, 22)
        XCTAssertEqual(detail.prize, 20)
        XCTAssertEqual(detail.net, -2)
        XCTAssertEqual(detail.count, 4)
        XCTAssertEqual(detail.wonCount, 1)
        XCTAssertEqual(detail.games.map(\.game), [.dlt, .ssq])
    }

    // MARK: - SpendDonutSelection

    func testDonutAngleSelectionMapsAcrossBoundaries() {
        let items = [
            GameSpend(game: .ssq, cost: 60, prize: 10, count: 3),
            GameSpend(game: .dlt, cost: 30, prize: 0, count: 2),
            GameSpend(game: .k8, cost: 10, prize: 5, count: 1)
        ]

        XCTAssertNil(SpendDonutSelection.game(at: -1, in: items))
        XCTAssertNil(SpendDonutSelection.game(at: 10, in: []))
        XCTAssertEqual(SpendDonutSelection.game(at: 0, in: items), .ssq)
        XCTAssertEqual(SpendDonutSelection.game(at: 60, in: items), .ssq)
        XCTAssertEqual(SpendDonutSelection.game(at: 60.1, in: items), .dlt)
        XCTAssertEqual(SpendDonutSelection.game(at: 90, in: items), .dlt)
        XCTAssertEqual(SpendDonutSelection.game(at: 95, in: items), .k8)
        XCTAssertEqual(SpendDonutSelection.game(at: 120, in: items), .k8)
    }

    // MARK: - GameStatsBuilder

    func testGameStatsBuilderComputesPerGameWelfareShapesAndPersonalNumbers() throws {
        var ssqNumbers1 = NumberSet()
        ssqNumbers1[.red] = [1, 7, 12, 18, 25, 33]
        ssqNumbers1[.blue] = [8]

        var ssqNumbers2 = NumberSet()
        ssqNumbers2[.red] = [1, 7, 9, 14, 21, 30]
        ssqNumbers2[.blue] = [8]

        var dltNumbers = NumberSet()
        dltNumbers[.front] = [2, 10, 15, 22, 35]
        dltNumbers[.back] = [3, 9]

        let snapshots: [GameRecordSnapshot] = [
            GameRecordSnapshot(
                day: "2026-08-10",
                game: .ssq,
                shape: .single,
                cost: 10,
                prize: 5,
                isSettled: true,
                isWon: true,
                numbers: ssqNumbers1,
                matched: [.red: [true, true, false, false, false, false], .blue: [true]]
            ),
            GameRecordSnapshot(
                day: "2026-09-05",
                game: .ssq,
                shape: .system,
                cost: 28,
                prize: 0,
                isSettled: true,
                isWon: false,
                numbers: ssqNumbers2,
                matched: [.red: [true, false, false, false, false, false], .blue: [false]]
            ),
            GameRecordSnapshot(
                day: "2026-09-12",
                game: .k8,
                shape: .dantuo,
                cost: 20,
                prize: 0,
                isSettled: false,
                isWon: false,
                numbers: NumberSet(),
                matched: [:]
            ),
            GameRecordSnapshot(
                day: "2025-12-20",
                game: .dlt,
                shape: .single,
                cost: 6,
                prize: 15,
                isSettled: true,
                isWon: true,
                numbers: dltNumbers,
                matched: [.front: [true, false, false, false, false], .back: [true, false]]
            )
        ]

        let now = try XCTUnwrap(DateText.parse("2026-09-28"))

        // 出现过的彩种按全应用固定顺序排列
        XCTAssertEqual(GameStatsBuilder.recordedGames(in: snapshots), [.ssq, .dlt, .k8])

        // 全部区间：全部彩种
        let allReport = GameStatsBuilder.build(snapshots: snapshots, game: nil, range: .all, now: now)
        XCTAssertEqual(allReport.ticketCount, 4)
        XCTAssertEqual(allReport.settledCount, 3)
        XCTAssertEqual(allReport.wonCount, 2)
        XCTAssertEqual(allReport.cost, 64, accuracy: 0.001)
        XCTAssertEqual(allReport.prize, 20, accuracy: 0.001)
        // 公益金逐彩种计算：(10+28)*0.36 + 20*0.30 + 6*0.36 = 13.68 + 6 + 2.16 = 21.84
        XCTAssertEqual(allReport.welfare, 21.84, accuracy: 0.001)
        XCTAssertEqual(allReport.shapes.map(\.shape), [.system, .dantuo, .single])
        XCTAssertEqual(allReport.shapes.reduce(0) { $0 + $1.share }, 1.0, accuracy: 0.001)
        XCTAssertTrue(allReport.numberSections.isEmpty)

        // 本年区间 + 双色球单彩种：含个人号码统计与月度序列
        let ssqYear = GameStatsBuilder.build(snapshots: snapshots, game: .ssq, range: .year, now: now)
        XCTAssertEqual(ssqYear.ticketCount, 2)
        XCTAssertEqual(ssqYear.cost, 38, accuracy: 0.001)
        XCTAssertEqual(ssqYear.prize, 5, accuracy: 0.001)
        XCTAssertEqual(ssqYear.winRate, 50, accuracy: 0.001)
        XCTAssertEqual(ssqYear.series.months.count, 2)

        let redStats = try XCTUnwrap(ssqYear.numberSections.first { $0.section.key == .red })
        XCTAssertEqual(redStats.totalPicked, 12)
        XCTAssertEqual(redStats.totalHits, 3)
        // 红球 1 选中 2 次且命中 2 次，应排在命中最多首位
        XCTAssertEqual(redStats.topHit.first?.value, 1)
        XCTAssertEqual(redStats.topHit.first?.hitCount, 2)
        // 红球 1 和 7 各选中 2 次，按号序 tie-break 1 在 7 前
        XCTAssertEqual(redStats.topPicked.prefix(2).map(\.value), [1, 7])

        let blueStats = try XCTUnwrap(ssqYear.numberSections.first { $0.section.key == .blue })
        XCTAssertEqual(blueStats.topPicked.first?.value, 8)
        XCTAssertEqual(blueStats.topPicked.first?.pickedCount, 2)
        XCTAssertEqual(blueStats.topHit.first?.hitCount, 1)

        // 本月区间：只保留 2026-09 的记录
        let septReport = GameStatsBuilder.build(snapshots: snapshots, game: nil, range: .month, now: now)
        XCTAssertEqual(septReport.ticketCount, 2)
        XCTAssertEqual(septReport.cost, 48, accuracy: 0.001)
    }
}
