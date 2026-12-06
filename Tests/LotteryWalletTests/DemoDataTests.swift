import XCTest
import SwiftData
@testable import LotteryWallet

/// `--demo-data` 的示例票据。截图、UI 测试都靠它，所以把它答应过的几件事锁住：
/// 双色球、大乐透、七乐彩、七星彩四个彩种，覆盖 6 月 1 日到 9 月 27 日，六成的票中奖；
/// 双色球和大乐透投入五六百，七乐彩和七星彩两百来块；整体赚钱；
/// 而且奖级是 App 自己的 `PrizeRules` 按真实开奖号码判出来的。
@MainActor
final class DemoDataTests: XCTestCase {

    private lazy var records = DemoData.records()
    private lazy var draws = DemoData.draws()

    func testFourGames() {
        XCTAssertFalse(records.isEmpty)
        XCTAssertEqual(Set(records.map(\.game)), [.ssq, .dlt, .qlc, .qxc])
    }

    /// 每一期都有一张票，一期不落，也不越出 6-01 到 9-27。
    func testEveryDrawFromJuneToSeptember27HasOneTicket() {
        let days = records.map(\.targetOpenDate)
        XCTAssertEqual(days.min(), "2026-06-01")
        XCTAssertEqual(days.max(), "2026-09-27")
        let ticketed = Set(records.map { "\($0.game.rawValue)_\($0.targetExpect)" })
        let drawn = Set(draws.map { "\($0.gameKey.rawValue)_\($0.expect)" })
        XCTAssertEqual(ticketed, drawn)
        XCTAssertEqual(Set(records.map(\.batchId)).count, draws.count)
    }

    /// 按张算六成中奖：一张票里有一注中了就算这张中了。
    func testSixtyPercentOfTicketsWin() {
        let batches = Dictionary(grouping: records, by: \.batchId)
        let won = batches.values.filter { $0.contains { $0.status == .won } }.count
        XCTAssertEqual(Double(won) / Double(batches.count), 0.6, accuracy: 0.02)
    }

    /// 双色球和大乐透投入五六百，七乐彩和七星彩两百来块，整体是赚的。
    func testSpendingByGameGroupAndEndsInProfit() {
        func cost(_ games: Set<GameKey>) -> Double {
            records.filter { games.contains($0.game) }.reduce(0) { $0 + $1.cost }
        }
        XCTAssertEqual(cost([.ssq, .dlt]), 550, accuracy: 50)
        XCTAssertEqual(cost([.qlc, .qxc]), 200, accuracy: 30)
        let prize = records.reduce(0) { $0 + $1.prizeAmount }
        XCTAssertGreaterThan(prize - cost([.ssq, .dlt, .qlc, .qxc]), 0)
    }

    /// 全部已结算、带逐球命中标记，奖金都是确定值，不会停在「奖金待公布」。
    func testEveryRecordIsSettledWithMatches() {
        for record in records {
            XCTAssertTrue(record.status == .won || record.status == .lost, record.id)
            XCTAssertTrue(record.hasMatches, record.id)
            XCTAssertEqual(record.status == .won, record.prizeAmount > 0, record.id)
            XCTAssertEqual(record.profitDay, record.targetOpenDate, record.id)
        }
    }

    /// 落库的结论和拿同一期开奖重新核对的结论一致。
    func testStoredResultsMatchPrizeRules() {
        var index: [String: Draw] = [:]
        for draw in draws { index["\(draw.gameKey.rawValue)_\(draw.expect)"] = draw }
        for record in records {
            guard let draw = index["\(record.game.rawValue)_\(record.targetExpect)"] else {
                return XCTFail("\(record.id) 找不到开奖")
            }
            let result = PrizeRules.evaluate(gameKey: record.game, ticket: record.ticket, draw: draw)
            XCTAssertEqual(record.prizeName, result.prizeName, record.id)
            XCTAssertEqual(record.prizeAmount, result.amount, record.id)
        }
    }

    /// 只有最近几张票留着「没看过」，票夹角标才有数字可看。
    func testOnlyLatestBatchesAreUnseen() {
        let unseen = Set(records.filter { $0.resultSeenAt == nil }.map(\.batchId))
        XCTAssertEqual(unseen.count, DemoData.unseenBatchCount)
        let latest = records.map(\.targetOpenDate).max()
        XCTAssertTrue(records.filter { unseen.contains($0.batchId) }.contains { $0.targetOpenDate == latest })
    }

    /// 示例库只在内存里，播种后能按正常路径读出来。
    func testContainerIsInMemoryAndSeeded() throws {
        let container = DemoData.makeContainer()
        XCTAssertTrue(container.configurations.allSatisfy(\.isStoredInMemoryOnly))
        let count = try container.mainContext.fetchCount(FetchDescriptor<TicketRecord>())
        XCTAssertEqual(count, records.count)
    }

    /// 商店票夹截图模式：12-02 大乐透 26138 复式为唯一「新结果」，12-01 双色球两注各中 5 元居「已看过」首位，11-30 排列3 紧随其后。
    func testStoreWalletShowcaseOrderAndPrizes() {
        let draws = DemoData.storeWalletDraws()
        XCTAssertEqual(Set(draws.map(\.gameKey)), [.dlt, .ssq, .pl3])

        let cards = TicketCard.orderForWallet(TicketCard.snapshot(DemoData.storeWalletRecords()))
        XCTAssertGreaterThanOrEqual(cards.count, 3)
        XCTAssertEqual(cards.filter { $0.zone == .fresh }.count, 1)

        let top = cards[0]
        XCTAssertEqual(top.game, .dlt)
        XCTAssertEqual(top.expect, "26138")
        XCTAssertEqual(top.openDate, "2026-12-02")
        XCTAssertEqual(top.zone, .fresh)
        XCTAssertEqual(top.playLabel, "复式票")
        XCTAssertEqual(top.count, 18)
        XCTAssertEqual(top.cost, 36)
        XCTAssertEqual(top.wonCount, 8)
        XCTAssertEqual(top.prize, 56)
        XCTAssertEqual(top.netProfit, 20)
        XCTAssertEqual(top.whole.count, 2)

        let second = cards[1]
        XCTAssertEqual(second.game, .ssq)
        XCTAssertEqual(second.expect, "2026138")
        XCTAssertEqual(second.openDate, "2026-12-01")
        XCTAssertEqual(second.zone, .history)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(second.cost, 4)
        XCTAssertEqual(second.wonCount, 2)
        XCTAssertEqual(second.prize, 10)
        XCTAssertEqual(second.netProfit, 6)
        XCTAssertEqual(second.lines.map(\.prizeAmount), [5, 5])
        XCTAssertNotEqual(second.lines[0].matched[.red], second.lines[1].matched[.red])

        let third = cards[2]
        XCTAssertEqual(third.game, .pl3)
        XCTAssertEqual(third.expect, "26320")
        XCTAssertEqual(third.openDate, "2026-11-30")
        XCTAssertEqual(third.zone, .history)
        XCTAssertEqual(third.status, .lost)
    }
}
