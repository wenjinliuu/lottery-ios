import SwiftUI
import XCTest
@testable import LotteryWallet

/// 票夹号码球命中实时同步与下拉刷新控制器的回归测试。
///
/// 锁定核心线上缺陷：开奖前票夹读取过待开奖票的 `record.matched`（缓存为 `[:]`），
/// 开奖后其他上下文（如 `DrawPushCenter`）直接写回 `matchedData` 并合并到主上下文时，
/// 旧的 `@Transient matchedCache` 必须立刻按源字节失效，不能继续把号码球渲染成未开奖满色。
final class WalletMatchSyncTests: XCTestCase {

    private func makeRecord(id: String,
                            batchId: String,
                            numbers: [Int],
                            blue: [Int],
                            updatedAt: Date = Date()) -> TicketRecord {
        var set = NumberSet()
        set[.red] = numbers
        set[.blue] = blue
        let ticket = Ticket(numbers: set, entryLabel: TicketShape.single.label)
        let target = DrawTarget(expect: "2026140", openDate: "2026-12-29")
        let record = TicketRecord(
            id: id,
            batchId: batchId,
            game: .ssq,
            ticket: ticket,
            entryKind: .manual,
            target: target,
            price: 2,
            multiple: 1,
            source: "manual",
            createdAt: updatedAt
        )
        record.updatedAt = updatedAt
        return record
    }

    func testMatchedCacheInvalidatesWhenMatchedDataChangesExternally() throws {
        let record = makeRecord(id: "b1_001", batchId: "b1", numbers: [1, 2, 3, 4, 5, 6], blue: [7])

        // 1. 开奖前票夹构建快照，读取一次空命中（命中缓存为 `[:]`）
        XCTAssertTrue(record.matched.isEmpty)
        XCTAssertFalse(record.hasMatches)
        let beforeCard = try XCTUnwrap(TicketCard.snapshot([record]).first)
        XCTAssertFalse(beforeCard.lines[0].hasResult)

        // 2. 模拟 SwiftData 跨上下文合并：持久化字段 `statusRaw` 与 `matchedData` 被直接更新，
        //    不经过 `record.matched` 的 setter（`@Transient` 缓存未被主动清空）。
        let freshMatches: [SectionKey: [Bool]] = [
            .red: [true, false, true, false, false, false],
            .blue: [true]
        ]
        record.statusRaw = RecordStatus.won.rawValue
        record.prizeAmount = 5
        record.matchedData = try JSONEncoder().encode(freshMatches)

        // 3. 读取必须立刻识别 `matchedData` 变化并重解，票卡同步切换为有命中/未命中置灰
        XCTAssertEqual(record.matched, freshMatches)
        XCTAssertTrue(record.hasMatches)

        let afterCard = try XCTUnwrap(TicketCard.snapshot([record]).first)
        XCTAssertTrue(afterCard.lines[0].hasResult)
        XCTAssertEqual(afterCard.lines[0].matched[.red], [true, false, true, false, false, false])
        XCTAssertEqual(afterCard.lines[0].matched[.blue], [true])
    }

    func testTicketCacheInvalidatesWhenNumbersDataChangesExternally() throws {
        let record = makeRecord(id: "b2_001", batchId: "b2", numbers: [1, 2, 3, 4, 5, 6], blue: [7])
        XCTAssertEqual(record.ticket[.red], [1, 2, 3, 4, 5, 6])

        var updatedSet = NumberSet()
        updatedSet[.red] = [10, 11, 12, 13, 14, 15]
        updatedSet[.blue] = [16]
        let updatedTicket = Ticket(numbers: updatedSet, entryLabel: TicketShape.single.label)
        record.numbersData = try JSONEncoder().encode(updatedTicket)

        XCTAssertEqual(record.ticket[.red], [10, 11, 12, 13, 14, 15])
        XCTAssertEqual(record.ticket[.blue], [16])
    }

    func testRecordsTokenDetectsSettlementMatchesAndSeenChangesWithoutNewerMaxTimestamp() throws {
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        let later = earlier.addingTimeInterval(3600)
        let pending = makeRecord(id: "a_001", batchId: "a", numbers: [1, 2, 3, 4, 5, 6], blue: [7], updatedAt: earlier)
        let newer = makeRecord(id: "b_001", batchId: "b", numbers: [2, 3, 4, 5, 6, 7], blue: [8], updatedAt: later)

        let baseline = RecordsToken([pending, newer])

        // 即使 `pending.updatedAt` 仍早于 `newer.updatedAt`（max updatedAt 未变），
        // 只要状态/命中字节/奖金/已读任一项变化，RecordsToken 就必须变化。
        pending.statusRaw = RecordStatus.lost.rawValue
        let afterStatus = RecordsToken([pending, newer])
        XCTAssertNotEqual(baseline, afterStatus)

        pending.matchedData = try JSONEncoder().encode([SectionKey.red: [false, false, false, false, false, false],
                                                        SectionKey.blue: [false]])
        let afterMatches = RecordsToken([pending, newer])
        XCTAssertNotEqual(afterStatus, afterMatches)

        pending.prizeAmount = 10
        let afterPrize = RecordsToken([pending, newer])
        XCTAssertNotEqual(afterMatches, afterPrize)

        pending.resultSeenAt = later
        let afterSeen = RecordsToken([pending, newer])
        XCTAssertNotEqual(afterPrize, afterSeen)
    }

    @MainActor
    func testBallRefreshControllerArmDisarmAndTrigger() async {
        let controller = BallRefreshController()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertFalse(controller.isArmed)

        controller.updatePull(32)
        XCTAssertEqual(controller.phase, .pulling)
        XCTAssertFalse(controller.isArmed)
        XCTAssertEqual(controller.armHapticTick, 0)

        controller.updatePull(BallRefreshController.threshold)
        XCTAssertTrue(controller.isArmed)
        XCTAssertEqual(controller.armHapticTick, 1)

        // 拉过阈值后往回推，取消触发态
        controller.updatePull(20)
        XCTAssertFalse(controller.isArmed)

        // 再次越过阈值并松手，进入刷新
        controller.updatePull(BallRefreshController.threshold + 10)
        XCTAssertTrue(controller.isArmed)
        var didRun = false
        controller.updateScrollPhase(old: .interacting, new: .decelerating) {
            didRun = true
        }
        XCTAssertEqual(controller.phase, .refreshing)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(didRun)
    }
}
