import XCTest
@testable import LotteryWallet

/// Vision 的读数和模型的读数怎么合成一个结论。
///
/// 这里的规矩只有一条总纲：**不能因为多了一个读数而多出一个错号**。
/// 所以每一种「采纳模型」的情况旁边，都有一个「这时候不能采纳」的测试。
final class ModelFusionTests: XCTestCase {

    /// 一行号码的模型读数。空格是空隙，x 是「不是数字」，小写 l 是「没把握的 1」。
    private func row(_ text: String) -> [GlyphRows.Token] {
        var out: [GlyphRows.Token] = []
        var x = 0
        for character in text {
            defer { x += 30 }
            guard character != " " else { continue }
            let unsure = character == "l"
            let digit = character == "x" ? DigitClassifier.reject : (unsure ? 1 : Int(String(character))!)
            out.append(.init(digit: digit, confidence: unsure ? 0.5 : 0.99,
                             segment: .init(x0: x, x1: x + 24, y0: 0, y1: 40)))
        }
        return out
    }

    private func dlt(_ lines: [([Int], [Int])]) -> ScannedTicket {
        var ticket = ScannedTicket(game: .dlt)
        ticket.lines = lines.map { NumberSet([.front: $0.0, .back: $0.1]) }
        return ticket
    }

    private let rows = ["x 05 12 23 30 35 02 11", "x 01 08 17 26 34 06 09", "x 03 04 16 20 26 04 11"]

    func testAutomaticSevenStarsWithoutTitleRequiresLayoutAndAmount() {
        let text = "单式票 1倍 合计4元"
        let rows = ["204372 7", "705920 7"].map(row)
        XCTAssertTrue(ModelFusion.matchesSevenStars(rows: rows, text: text))
        XCTAssertFalse(ModelFusion.matchesSevenStars(rows: rows, text: "单式票 1倍 合计6元"))
        XCTAssertFalse(ModelFusion.matchesSevenStars(rows: ["58343", "63098"].map(row), text: text))
        XCTAssertFalse(ModelFusion.matchesSevenStars(rows: ["2043727", "7059207"].map(row), text: text))
    }

    func testSelectedSevenStarsCanRebuildBothBetsWithoutVisionRows() {
        XCTAssertEqual(TicketTextParser.detectGame("体彩 ７ 星 彩", guess: false), .qxc)
        var ticket = ScannedTicket(game: .qxc)
        ticket.totalAmount = 4
        ModelFusion.fuse(&ticket, rows: ["2043727", "7059207"].map(row))
        XCTAssertEqual(ticket.lines.map { $0[.nums6] }, [[2, 0, 4, 3, 7, 2], [7, 0, 5, 9, 2, 0]])
        XCTAssertEqual(ticket.lines.map { $0[.tail] }, [[7], [7]])
    }

    func testAgreementLeavesTheTicketAlone() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11]), ([1, 8, 17, 26, 34], [6, 9]), ([3, 4, 16, 20, 26], [4, 11])])
        let before = ticket
        let report = ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertEqual(ticket.lines, before.lines)
        XCTAssertEqual(report.read, 3)
        XCTAssertEqual(report.confirmed, 21)
        XCTAssertEqual(report.filled, 0)
        XCTAssertEqual(report.disputed, 0)
    }

    func testModelFillsWhatVisionMissed() {
        var ticket = dlt([([5, -1, 23, 30, 35], [2, -1]), ([1, 8, 17, 26, 34], [6, 9]), ([-1, 4, 16, 20, 26], [4, 11])])
        let report = ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertEqual(ticket.lines[0][.front], [5, 12, 23, 30, 35])
        XCTAssertEqual(ticket.lines[0][.back], [2, 11])
        XCTAssertEqual(ticket.lines[2][.front], [3, 4, 16, 20, 26])
        XCTAssertEqual(report.filled, 3)
        XCTAssertFalse(ticket.hasUnknown)
    }

    func testDisagreementBecomesAQuestionMarkNotEitherReading() {
        // Vision 把 23 读成了 28
        var ticket = dlt([([5, 12, 28, 30, 35], [2, 11]), ([1, 8, 17, 26, 34], [6, 9]), ([3, 4, 16, 20, 26], [4, 11])])
        let report = ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertEqual(ticket.lines[0][.front], [5, 12, -1, 30, 35])
        XCTAssertEqual(report.disputed, 1)
    }

    func testUnsureModelNeitherFillsNorOverrules() {
        // 模型对「12」里的 1 没把握
        var ticket = dlt([([5, -1, 23, 30, 35], [2, 11]), ([1, 8, 17, 26, 34], [6, 9]), ([3, 4, 16, 20, 26], [4, 11])])
        ModelFusion.fuse(&ticket, rows: ["x 05 l2 23 30 35 02 11", rows[1], rows[2]].map(row))
        XCTAssertEqual(ticket.lines[0][.front], [5, -1, 23, 30, 35])

        var other = dlt([([5, 13, 23, 30, 35], [2, 11]), ([1, 8, 17, 26, 34], [6, 9]), ([3, 4, 16, 20, 26], [4, 11])])
        ModelFusion.fuse(&other, rows: ["x 05 l2 23 30 35 02 11", rows[1], rows[2]].map(row))
        XCTAssertEqual(other.lines[0][.front], [5, 13, 23, 30, 35], "模型没把握的时候不能推翻 Vision")
    }

    /// 号码区里有一行模型没读成：下面的行**不能**往上错一行去配。
    func testUnreadRowDoesNotShiftTheRowsBelow() {
        var ticket = dlt([([-1, -1, -1, -1, -1], [-1, -1]), ([-1, -1, -1, -1, -1], [-1, -1]), ([-1, -1, -1, -1, -1], [-1, -1])])
        // 第一行多读出一位，读不成；后两行读得成
        ModelFusion.fuse(&ticket, rows: ["x 05 12 23 30 35 02 111", rows[1], rows[2]].map(row))
        XCTAssertTrue(ticket.lines.allSatisfy { $0[.front].allSatisfy { $0 == -1 } }, "没有锚、行数又对不上，一个都不能补")
    }

    func testRowWithoutAnyVisionDigitIsFilledWhenItsNeighbourIsAnchored() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11]), ([-1, -1, -1, -1, -1], [-1, -1]), ([3, 4, 16, 20, 26], [4, 11])])
        ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertEqual(ticket.lines[1][.front], [1, 8, 17, 26, 34])
        XCTAssertEqual(ticket.lines[1][.back], [6, 9])
    }

    /// 补完之后整注不合规（前区不是升序）：刚补的全部退回问号。
    func testFillThatBreaksTheOrderIsTakenBack() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11]), ([1, 8, 17, 26, 34], [6, 9]), ([3, -1, 16, 20, 26], [4, 11])])
        ModelFusion.fuse(&ticket, rows: [rows[0], rows[1], "x 03 40 16 20 26 04 11"].map(row))
        XCTAssertEqual(ticket.lines[2][.front], [3, -1, 16, 20, 26])
    }

    // MARK: - 七星彩

    private func qxc(_ lines: [[Int]]) -> ScannedTicket {
        var ticket = ScannedTicket(game: .qxc)
        ticket.lines = lines.map { NumberSet([.nums6: Array($0.prefix(6)), .tail: [$0[6]]]) }
        return ticket
    }

    /// 真机上那张票：五注里 16 个问号，第四注只剩一个特别号。
    func testSevenStarsTicketFromTheDevice() {
        var ticket = qxc([[3, -1, -1, 7, -1, 0, -1], [2, 4, -1, -1, -1, -1, -1], [7, 9, 7, 4, 2, -1, 14],
                          [-1, -1, -1, -1, -1, -1, 8], [2, 9, 7, 4, 6, 2, 13]])
        let model = ["x 3 3 2 7 6 0   11", "x 2 4 7 3 1 1   11", "x 7 9 7 4 2 0   14",
                     "x 0 1 3 3 4 9   8", "x 2 9 7 4 6 2   13"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertEqual(report.filled, 16)
        XCTAssertFalse(ticket.hasUnknown)
        XCTAssertEqual(ticket.lines[0][.nums6], [3, 3, 2, 7, 6, 0])
        XCTAssertEqual(ticket.lines[0][.tail], [11])
        XCTAssertEqual(ticket.lines[3][.nums6], [0, 1, 3, 3, 4, 9])
        XCTAssertEqual(ticket.lines[3][.tail], [8])
    }

    /// 特别号两位的时候十位只能是 1。读出「24」就是切错了，这一行不算。
    func testTwoDigitTailMustStartWithOne() {
        var ticket = qxc([[3, 3, 2, 7, 6, 0, -1]])
        ModelFusion.fuse(&ticket, rows: [row("x 3 3 2 7 6 0   24")])
        XCTAssertEqual(ticket.lines[0][.tail], [-1])
    }

    // MARK: - 套餐票

    func testPackageBlockIsRestoredWhenVisionLostTheFrontRow() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11])])
        ticket.isPackage = true
        ticket.selections[.back] = SectionSelection(selected: [2, 5, 11])
        XCTAssertTrue(ticket.packageBlockMissing)
        ModelFusion.fuse(&ticket, rows: [rows[0], "xx 02 15 30 31 33", "xx 02 05 11"].map(row))
        XCTAssertEqual(ticket.selections[.front]?.selected, [2, 15, 30, 31, 33])
        XCTAssertFalse(ticket.packageBlockMissing)
    }

    func testPackageBlockDisagreementIsReportedNotOverwritten() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11])])
        ticket.isPackage = true
        ticket.selections[.front] = SectionSelection(selected: [2, 15, 30, 31, 34])
        ticket.selections[.back] = SectionSelection(selected: [2, 5, 11])
        ModelFusion.fuse(&ticket, rows: [rows[0], "xx 02 15 30 31 33", "xx 02 05 11"].map(row))
        XCTAssertEqual(ticket.selections[.front]?.selected, [2, 15, 30, 31, 34])
        XCTAssertTrue(ticket.warnings.contains { $0.contains("两种读法不一致") })
    }

    /// 复式票：号码区里没有哪一行对得上它的两个区，就原样不动。胆拖票根本不看。
    func testSystemTicketIsLeftAloneWhenNoRowMatchesAndBankerIsNeverTouched() {
        var ticket = ScannedTicket(game: .dlt)
        ticket.play = .system
        ticket.selections[.front] = SectionSelection(selected: [1, 4, 19, 21, 24, 35])
        ticket.selections[.back] = SectionSelection(selected: [6, 11])
        let before = ticket
        ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertEqual(ticket, before)

        var banker = before
        banker.play = .dantuo
        let report = ModelFusion.fuse(&banker, rows: ["xx 01 04 19 21 24 35", "xx 06 11"].map(row))
        XCTAssertEqual(report.expected, 0)
        XCTAssertEqual(banker.selections, before.selections)
    }

    /// 真机上那张双色球复式：「蓝复」读成了「监复」，蓝球一个都没有。模型那一行读到 02 11，
    /// 前面的冒号被认成一个没把握的 1 —— 它不算号码。
    func testSystemTicketGetsItsMissingZoneFromTheModel() {
        var ticket = ScannedTicket(game: .ssq)
        ticket.play = .system
        ticket.selections[.red] = SectionSelection(selected: [9, 21, 22, 24, 26, 28, 33])
        ModelFusion.fuse(&ticket, rows: ["09 21 22 24 26 28 33", "xl 02 11", "xx l"].map(row))
        XCTAssertEqual(ticket.selections[.blue]?.selected, [2, 11])
        XCTAssertEqual(ticket.selections[.red]?.selected, [9, 21, 22, 24, 26, 28, 33])
    }

    /// 快乐8 选五：Vision 只认出一注，模型两行都读成了，2 注 4 元对得上。
    func testWelfareSingleTicketIsRebuiltToo() {
        var ticket = ScannedTicket(game: .k8)
        ticket.playMode = "5"
        ticket.lines = [NumberSet([.nums: [9, 15, 39, 58, 80]])]
        ticket.totalAmount = 4
        let report = ModelFusion.fuse(&ticket, rows: ["x 04 05 24 35 39      x1x", "x 09 15 39 58 80      x1x", "xxx"].map(row))
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines.map { $0[.nums] }, [[4, 5, 24, 35, 39], [9, 15, 39, 58, 80]])
    }

    // MARK: - 模型读到的行当骨架

    private let packageRows = ["x 11 16 21 32 35 11 12", "x 09 12 13 23 28 03 11", "x 02 18 21 26 28 05 10",
                               "x 03 07 11 26 33 07 08", "x 07 12 18 19 27 02 12", "x 09 14 18 22 28 08 10",
                               "xx 02 15 30 31 33", "xx 02 05 11", "xxx"]

    /// 真机上那张套餐票：Vision 把第二注读成 `Q09 1213 23 28`（错开一位）、把第五注读成
    /// `07 12 118 19 27`（整注被丢）。模型六行都读对了，注数和合计 18 元也对得上 —— 以模型为准。
    func testTicketIsRebuiltFromTheModelWhenTheTotalAgrees() {
        var ticket = dlt([([11, 16, 21, 32, 35], [11, 12]), ([12, 13, 23, 28, -1], [3, 11]),
                          ([2, 18, 21, 26, 28], [5, 10]), ([3, 7, 11, 26, 33], [7, 8]),
                          ([9, 14, 18, 22, 28], [8, 10])])
        ticket.isPackage = true
        ticket.selections[.front] = SectionSelection(selected: [2, 15, 30, 31, 33])
        ticket.selections[.back] = SectionSelection(selected: [2, 5, 11])
        ticket.totalAmount = 18
        let report = ModelFusion.fuse(&ticket, rows: packageRows.map(row))
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 6)
        XCTAssertEqual(ticket.lines[1][.front], [9, 12, 13, 23, 28])
        XCTAssertEqual(ticket.lines[4][.front], [7, 12, 18, 19, 27])
        XCTAssertEqual(ticket.lines[4][.back], [2, 12])
        XCTAssertFalse(ticket.hasUnknown)
        XCTAssertEqual(ticket.totalCost, 18)
    }

    /// 重建之后 Vision 的读数仍然算数：同一注里两边不一样的那个号码标问号。
    func testRebuiltTicketStillMarksDisagreements() {
        var ticket = dlt([([11, 16, 21, 32, 35], [11, 12]), ([9, 12, 13, 23, 28], [3, 11]),
                          ([2, 18, 21, 26, 29], [5, 10]), ([3, 7, 11, 26, 33], [7, 8]),
                          ([7, 12, 18, 19, 27], [2, 12]), ([9, 14, 18, 22, 28], [8, 10])])
        ticket.totalAmount = 12
        let report = ModelFusion.fuse(&ticket, rows: Array(packageRows.prefix(6)).map(row))
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines[2][.front], [2, 18, 21, 26, -1], "Vision 读 29、模型读 28：标问号")
        XCTAssertEqual(report.disputed, 1)
    }

    /// 注数和票面合计对不上：模型这边站不住，不换骨架，照旧只补问号。
    func testNoRebuildWhenTheTotalDisagrees() {
        var ticket = dlt([([11, 16, 21, 32, 35], [11, 12]), ([9, 12, 13, 23, 28], [3, 11])])
        ticket.totalAmount = 4
        let report = ModelFusion.fuse(&ticket, rows: Array(packageRows.prefix(6)).map(row))
        XCTAssertFalse(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 2)
    }

    /// 没读到票面合计：没有第三个读数可对，不换骨架。
    func testNoRebuildWithoutAPrintedTotal() {
        var ticket = dlt([([11, 16, 21, 32, 35], [11, 12])])
        let report = ModelFusion.fuse(&ticket, rows: Array(packageRows.prefix(6)).map(row))
        XCTAssertFalse(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 1)
    }

    /// 追加票 3 元一注：三注 9 元也对得上。
    func testAddOnPriceAlsoCounts() {
        var ticket = dlt([([5, 12, 23, 30, 35], [2, 11])])
        ticket.totalAmount = 9
        let report = ModelFusion.fuse(&ticket, rows: rows.map(row))
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 3)
    }

    /// 七星彩：Vision 丢了两注的特别号，另有一注整行没读出来。
    func testSevenStarsIsRebuiltWithItsTails() {
        var ticket = qxc([[3, 3, 2, 7, 6, 0, 11], [2, 4, 7, 3, 1, 1, -1], [7, 9, 7, 4, 2, 0, 14], [2, 9, 7, 4, 6, 2, -1]])
        ticket.totalAmount = 10
        let model = ["x 3 3 2 7 6 0   11", "x 2 4 7 3 1 1   11", "x 7 9 7 4 2 0   14",
                     "x 0 1 3 3 4 9   8", "x 2 9 7 4 6 2   13"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 5)
        XCTAssertEqual(ticket.lines[1][.tail], [11])
        XCTAssertEqual(ticket.lines[3][.nums6], [0, 1, 3, 3, 4, 9])
        XCTAssertEqual(ticket.lines[4][.tail], [13])
    }

    func testDescribeShowsWhatTheModelRead() {
        XCTAssertEqual(ModelFusion.describe([row("x 05 l2"), row("xx")]), "x051?2\nxx")
    }

    // MARK: - 折行、胆拖、福彩的行尾倍数

    /// 大乐透复式前区 8 个号：一行印 7 个，第 8 个折到下一行。后区那一行的标签没切成段，
    /// 看起来也是一行纯数字，但它接上去不是升序，不能并进前区。
    func testWrappedZoneRowIsJoinedButTheNextZoneIsNot() {
        let joined = ModelFusion.joinWrapped(["xx 03 08 11 18 19 30 33", "35", "01 04"].map(row))
        XCTAssertEqual(joined.count, 2)
        XCTAssertEqual(joined[0].filter { $0.digit != DigitClassifier.reject }.map(\.digit),
                       [0, 3, 0, 8, 1, 1, 1, 8, 1, 9, 3, 0, 3, 3, 3, 5])
        XCTAssertEqual(joined[1].map(\.digit), [0, 1, 0, 4])
    }

    func testSystemTicketWithAWrappedFrontZoneGetsAllEightNumbers() {
        var ticket = ScannedTicket(game: .dlt)
        ticket.play = .system
        ticket.selections[.back] = SectionSelection(selected: [1, 4])
        ModelFusion.fuse(&ticket, rows: ["lxxxxxx", "xx 03 08 11 18 19 30 33", "35", "01 04"].map(row))
        XCTAssertEqual(ticket.selections[.front]?.selected, [3, 8, 11, 18, 19, 30, 33, 35])
        XCTAssertEqual(ticket.totalCost, 112)
    }

    /// 胆拖票四行都读成、C(6,3) × C(2,1) × 2 = 80 元对得上：以模型为准。
    func testBankerTicketIsRebuiltWhenTheTotalAgrees() {
        var ticket = ScannedTicket(game: .dlt)
        ticket.play = .dantuo
        ticket.totalAmount = 80
        // Vision 把前区拖读丢了两个号
        ticket.selections[.front] = SectionSelection(selected: [2, 7, 10, 11, 12, 27], dan: [2, 27])
        ticket.selections[.back] = SectionSelection(selected: [3, 4, 12], dan: [3])
        let model = ["xxx 02 27", "xxx 07 10 11 12 20 21", "xxx 03", "xxx 04 12"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.selections[.front]?.dan, [2, 27])
        XCTAssertEqual(ticket.selections[.front]?.selected, [2, 7, 10, 11, 12, 20, 21, 27])
        XCTAssertEqual(ticket.selections[.back]?.dan, [3])
        XCTAssertEqual(ticket.selections[.back]?.selected, [3, 4, 12])
        XCTAssertEqual(ticket.totalCost, 80)
    }

    func testBankerTicketIsLeftAloneWhenTheTotalDisagrees() {
        var ticket = ScannedTicket(game: .dlt)
        ticket.play = .dantuo
        ticket.totalAmount = 80
        ticket.selections[.front] = SectionSelection(selected: [2, 7, 10, 11, 12, 20, 21, 27], dan: [2, 27])
        ticket.selections[.back] = SectionSelection(selected: [3, 4, 12], dan: [3])
        let before = ticket
        // 模型这边少读了一行
        let report = ModelFusion.fuse(&ticket, rows: ["xxx 02 27", "xxx 07 10 11 12 20 21", "xxx 04 12"].map(row))
        XCTAssertFalse(report.rebuilt)
        XCTAssertEqual(ticket, before)
    }

    /// 双色球单式三注都是 2 倍、合计 12 元。Vision 把行尾的「(2)」读丢了，倍数成了 1。
    /// 模型每一行行尾都读到 2，3 注 × 2 元 × 2 倍对得上：倍数改成 2。
    func testWelfareMultipleComesFromTheBracketsWhenVisionLostThem() {
        var ticket = ScannedTicket(game: .ssq)
        ticket.lines = [NumberSet([.red: [5, 6, 8, 10, 11, 30], .blue: [1]])]
        ticket.totalAmount = 12
        let model = ["x 05 06 08 10 11 30 01     x2x", "x 05 08 12 15 22 31 15     x2x",
                     "x 08 13 25 28 29 32 16     x2x", "xxx", "xxx"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.lines.count, 3)
        XCTAssertEqual(ticket.multiple, 2)
        XCTAssertEqual(ticket.totalCost, 12)
        XCTAssertEqual(ModelFusion.trailingMultiple(row("x 05 06 08 10 11 30 01")), nil)
    }

    // MARK: - 复式重建、双源互补合并、全彩种空壳恢复

    /// 真机 batch05 双色球 7+2 复式：标签前面不是 `x` 而是低把握 `1?` / `6?1?`，合计 28 元对得上。
    /// Vision 漏号甚至一行没读出时，模型都能把整张复式票重建出来。
    func testSystemTicketIsRebuiltFromModelWhenTotalAgrees() {
        var ticket = ScannedTicket(game: .ssq)
        ticket.play = .system
        ticket.totalAmount = 28
        ticket.selections[.red] = SectionSelection(selected: [2, 5, 12, 13, 17, 25]) // Vision 漏掉 30
        let model = ["l 02 05 12 13 17 25 30", "xl 06 12", "x 1"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.selections[.red]?.selected, [2, 5, 12, 13, 17, 25, 30])
        XCTAssertEqual(ticket.selections[.blue]?.selected, [6, 12])
        XCTAssertEqual(ticket.totalCost, 28)
        XCTAssertTrue(ticket.warnings.isEmpty)
    }

    /// 复式票两个读数个数相同但号码有冲突：金额分不出谁对，以模型为准，同时明确提示两种读法不一致。
    func testSystemTicketRebuildMarksDisagreementWhenCountsMatch() {
        var ticket = ScannedTicket(game: .ssq)
        ticket.play = .system
        ticket.totalAmount = 28
        ticket.selections[.red] = SectionSelection(selected: [2, 5, 12, 13, 17, 26, 30]) // Vision 把 25 读成 26
        ticket.selections[.blue] = SectionSelection(selected: [6, 12])
        let model = ["l 02 05 12 13 17 25 30", "xl 06 12", "x 1"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(report.disputed, 1)
        XCTAssertEqual(ticket.selections[.red]?.selected, [2, 5, 12, 13, 17, 25, 30])
        XCTAssertTrue(ticket.warnings.contains { $0.contains("两种读法不一致") && $0.contains("26") })
    }

    /// 复式票模型有没把握的位或合计对不上：绝不重建。
    func testSystemTicketRebuildSkipsLowConfidenceOrWrongTotal() {
        var unsure = ScannedTicket(game: .ssq)
        unsure.play = .system
        unsure.totalAmount = 28
        unsure.selections[.red] = SectionSelection(selected: [2, 5, 12, 13, 17, 25])
        let unsureReport = ModelFusion.fuse(&unsure, rows: ["x 02 05 l2 13 17 25 30", "x 06 12"].map(row))
        XCTAssertFalse(unsureReport.rebuilt)
        XCTAssertEqual(unsure.selections[.red]?.selected, [2, 5, 12, 13, 17, 25])

        var mismatch = ScannedTicket(game: .ssq)
        mismatch.play = .system
        mismatch.totalAmount = 14
        let mismatchReport = ModelFusion.fuse(&mismatch, rows: ["x 02 05 12 13 17 25 30", "x 06 12"].map(row))
        XCTAssertFalse(mismatchReport.rebuilt)
        XCTAssertTrue(mismatch.selections.isEmpty)
    }

    /// 大乐透折行 8+2 复式：Vision 一行没读出（空壳票），模型折行拼接后 112 元对得上，整张重建。
    func testSystemTicketWrappedDltRebuildFromEmptyShell() {
        var ticket = TicketVisionScanner.shellTicket(for: .dlt, text: "体彩 超级大乐透\n第26120期\n复式票 1倍 合计112元")
        XCTAssertEqual(ticket.play, .system)
        XCTAssertEqual(ticket.totalAmount, 112)
        let report = ModelFusion.fuse(&ticket, rows: ["lxxxxxx", "xx 03 08 11 18 19 30 33", "35", "01 04"].map(row))
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(ticket.selections[.front]?.selected, [3, 8, 11, 18, 19, 30, 33, 35])
        XCTAssertEqual(ticket.selections[.back]?.selected, [1, 4])
        XCTAssertEqual(ticket.totalCost, 112)
    }

    /// 双源互补：快乐8 选五 Vision 只读出 B 注，模型只读出 A 注（B 注切字失败），合计 4 元正好 2 注 → 互补合并。
    func testComplementaryMergeCombinesDisjointModelAndVisionRows() {
        var ticket = ScannedTicket(game: .k8)
        ticket.playMode = "5"
        ticket.lines = [NumberSet([.nums: [1, 3, 16, 26, 30]])]
        ticket.totalAmount = 4
        let model = ["x 09 17 24 45 52      x1x", "x 01 16 26 30 x1x", "xxx"].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(report.expected, 2)
        XCTAssertEqual(report.read, 1)
        XCTAssertEqual(ticket.lines.count, 2)
        XCTAssertEqual(Set(ticket.lines.map { $0[.nums] }), [[1, 3, 16, 26, 30], [9, 17, 24, 45, 52]])
        XCTAssertEqual(ticket.totalCost, 4)
        XCTAssertTrue(report.note.contains("互补拼成 2 行"))
    }

    /// 双源互补 + 交叉核对：3 注 6 元，Vision 读出第 1 注（错 1 个号）和第 3 注，模型读出第 1 注和第 2 注。
    /// 合并后 3 注齐全、第 1 注冲突位仍标问号。
    func testComplementaryMergeCrossChecksAnchoredRowAndAddsMissingModelRow() {
        var ticket = ScannedTicket(game: .k8)
        ticket.playMode = "5"
        ticket.lines = [
            NumberSet([.nums: [9, 17, 24, 45, 53]]), // 52 误读成 53
            NumberSet([.nums: [2, 11, 22, 33, 44]])
        ]
        ticket.totalAmount = 6
        let model = [
            "x 09 17 24 45 52      x1x",
            "x 01 03 16 26 30      x1x",
            "x 02 11 22 x 44       x1x"
        ].map(row)
        let report = ModelFusion.fuse(&ticket, rows: model)
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(report.disputed, 1)
        XCTAssertEqual(ticket.lines.count, 3)
        XCTAssertEqual(ticket.lines[0][.nums], [9, 17, 24, 45, -1])
        XCTAssertEqual(Set(ticket.lines.dropFirst().map { $0[.nums] }),
                       Set([[1, 3, 16, 26, 30], [2, 11, 22, 33, 44]]))
    }

    /// 双源互补的负面护栏：模型独有行有没把握的字、或合并注数与合计不符、或未对齐 Vision 行含问号时，一律不合并。
    func testComplementaryMergeRejectsUnsureModelRowOrWrongTotalOrUnknownVisionRow() {
        // 1. 模型独有行含低把握数字 `l7`
        var unsure = ScannedTicket(game: .k8)
        unsure.playMode = "5"
        unsure.lines = [NumberSet([.nums: [1, 3, 16, 26, 30]])]
        unsure.totalAmount = 4
        let unsureReport = ModelFusion.fuse(&unsure, rows: ["x 09 l7 24 45 52 x1x", "x 01 16 26 30 x1x"].map(row))
        XCTAssertFalse(unsureReport.rebuilt)
        XCTAssertEqual(unsure.lines.count, 1)

        // 2. 合并后是 2 注（4 元），但票面合计是 6 元
        var mismatch = ScannedTicket(game: .k8)
        mismatch.playMode = "5"
        mismatch.lines = [NumberSet([.nums: [1, 3, 16, 26, 30]])]
        mismatch.totalAmount = 6
        let mismatchReport = ModelFusion.fuse(&mismatch, rows: ["x 09 17 24 45 52 x1x"].map(row))
        XCTAssertFalse(mismatchReport.rebuilt)
        XCTAssertEqual(mismatch.lines.count, 1)

        // 3. 未对齐的 Vision 行带问号（避免数字型残缺行与模型行重复计数）
        var unknownVision = qxc([[3, -1, -1, -1, -1, -1, -1]])
        unknownVision.totalAmount = 4
        let unknownReport = ModelFusion.fuse(&unknownVision, rows: ["x 2 4 7 3 1 1   11"].map(row))
        XCTAssertFalse(unknownReport.rebuilt)
        XCTAssertEqual(unknownVision.lines.count, 1)
    }

    /// 空壳恢复：Vision 一行号码都没解析出时，各类支持彩种仍可凭票头元数据和模型整票重建。
    func testShellTicketRebuildsK8AndQlcWithoutVisionLines() {
        let k8Text = "中国福利彩票\n玩法:快乐8-选五单式\n开奖期:2026316 26-11-26 合计4元"
        var k8 = TicketVisionScanner.shellTicket(for: .k8, text: k8Text)
        XCTAssertEqual(k8.play, .single)
        XCTAssertEqual(k8.playMode, "5")
        XCTAssertEqual(k8.issue, "2026316")
        XCTAssertEqual(k8.drawDate, "2026-11-26")
        XCTAssertEqual(k8.totalAmount, 4)
        let k8Report = ModelFusion.fuse(&k8, rows: ["x 09 17 24 45 52 x1x", "x 01 03 16 26 30 x1x"].map(row))
        XCTAssertTrue(k8Report.rebuilt)
        XCTAssertEqual(k8.lines.map { $0[.nums] }, [[9, 17, 24, 45, 52], [1, 3, 16, 26, 30]])

        let qlcText = "中国福利彩票\n玩法:七乐彩-单式\n开奖期:2026088 26-08-01 合计2元"
        var qlc = TicketVisionScanner.shellTicket(for: .qlc, text: qlcText)
        let qlcReport = ModelFusion.fuse(&qlc, rows: ["x 02 07 11 15 21 26 29 x1x"].map(row))
        XCTAssertTrue(qlcReport.rebuilt)
        XCTAssertEqual(qlc.lines.map { $0[.nums7] }, [[2, 7, 11, 15, 21, 26, 29]])
        XCTAssertTrue(TicketVisionScanner.modelRecoverableGames.contains(.k8))
        XCTAssertTrue(TicketVisionScanner.modelRecoverableGames.contains(.ssq))
        XCTAssertTrue(TicketVisionScanner.modelRecoverableGames.contains(.dlt))
        XCTAssertTrue(TicketVisionScanner.modelRecoverableGames.contains(.qlc))
        XCTAssertFalse(TicketVisionScanner.modelRecoverableGames.contains(.fc3d))
    }

    func testNewPlayTypesRebuildWithTotalVerification() {
        // 快乐8 选五复式（6 号 = 6 注 12 元）
        var k8Sys = ScannedTicket(game: .k8)
        k8Sys.play = .system
        k8Sys.playMode = "5"
        k8Sys.totalAmount = 12
        let k8SysRep = ModelFusion.fuse(&k8Sys, rows: [row("01 05 12 23 34 45")])
        XCTAssertTrue(k8SysRep.rebuilt)
        XCTAssertEqual(k8Sys.selections[.nums]?.selected, [1, 5, 12, 23, 34, 45])

        // 快乐8 选六胆拖（2 胆 6 拖 = 15 注 30 元）
        var k8Dan = ScannedTicket(game: .k8)
        k8Dan.play = .dantuo
        k8Dan.playMode = "6"
        k8Dan.totalAmount = 30
        let k8DanRep = ModelFusion.fuse(&k8Dan, rows: [row("02 18"), row("05 11 22 33 44 55")])
        XCTAssertTrue(k8DanRep.rebuilt)
        XCTAssertEqual(k8Dan.selections[.nums]?.dan, [2, 18])
        XCTAssertEqual(k8Dan.count, 15)

        // 排列3 组选3 复式（2 号 = 2 注 4 元）
        var pl3G3 = ScannedTicket(game: .pl3)
        pl3G3.play = .system
        pl3G3.playMode = "group3"
        pl3G3.totalAmount = 4
        let pl3G3Rep = ModelFusion.fuse(&pl3G3, rows: [row("2 5")])
        XCTAssertTrue(pl3G3Rep.rebuilt)
        XCTAssertEqual(pl3G3.selections[.nums3]?.selected, [2, 5])

        // 排列3 直选定位复式（[0,1]×[2,3,4]×[5] = 6 注 12 元）
        var pl3Pos = ScannedTicket(game: .pl3)
        pl3Pos.play = .system
        pl3Pos.playMode = "single"
        pl3Pos.totalAmount = 12
        let pl3PosRep = ModelFusion.fuse(&pl3Pos, rows: ["01", "234", "5"].map(row))
        XCTAssertTrue(pl3PosRep.rebuilt)
        XCTAssertEqual(pl3Pos.selections[.nums3]?.positional, [[0, 1], [2, 3, 4], [5]])

        // 大乐透空前区胆（7 前拖 + 1 后胆 + 2 后拖 = C(7,5)*C(2,1) = 42 注 84 元）
        var dltEmptyFrontDan = ScannedTicket(game: .dlt)
        dltEmptyFrontDan.play = .dantuo
        dltEmptyFrontDan.totalAmount = 84
        let dltRep = ModelFusion.fuse(&dltEmptyFrontDan, rows: ["01 03 05 09 10 11 12", "02", "05 08"].map(row))
        XCTAssertTrue(dltRep.rebuilt)
        XCTAssertEqual(dltEmptyFrontDan.selections[.front]?.dan, [])
        XCTAssertEqual(dltEmptyFrontDan.selections[.front]?.selected, [1, 3, 5, 9, 10, 11, 12])
        XCTAssertEqual(dltEmptyFrontDan.selections[.back]?.dan, [2])
    }

    // MARK: - 双引擎协同兜底（LineNet 主读 + DigitNet 兜底重建/逐格补救，全彩种生效）

    func testDualEngineFallbackRescuesDroppedPickThreeTicket() {
        // 真机 1443 场景：空壳排列3，主引擎 LineNet 漏掉首字 0 只读出 `47`，
        // 兜底引擎 DigitNet 完整高把握读出 `0 4 7` 且金额（1注×2倍×2元=4元）吻合 → 兜底救回。
        var ticket = ScannedTicket(game: .pl3)
        ticket.multiple = 2
        ticket.totalAmount = 4
        let outcome = ModelFusion.fuseWithFallback(&ticket, primary: [row("47")]) {
            [self.row("0 4 7")]
        }
        XCTAssertTrue(outcome.usedFallback)
        XCTAssertTrue(outcome.report.rebuilt)
        XCTAssertEqual(ticket.lines.map { $0[.nums3] }, [[0, 4, 7]])
        XCTAssertFalse(ticket.hasUnknown)
    }

    func testDualEngineFallbackClearsLowConfidenceQuestionMarks() {
        // 真机 1432 / 1421 场景：主引擎留 1 位低把握问号（`1 l 5`），兜底引擎三位全高把握 → 0 问号。
        var ticket = ScannedTicket(game: .pl3)
        ticket.multiple = 2
        ticket.totalAmount = 4
        let outcome = ModelFusion.fuseWithFallback(&ticket, primary: [row("1 l 5")]) {
            [self.row("1 1 5")]
        }
        XCTAssertTrue(outcome.usedFallback)
        XCTAssertEqual(ticket.lines.map { $0[.nums3] }, [[1, 1, 5]])
        XCTAssertEqual(ticket.unknownCount, 0)
    }

    func testDualEngineRescuesSingleRemainingUnknownWithoutDiscardingPrimaryRows() {
        // 多注大乐透：主引擎重建 2 注仅第 2 注留 1 位低把握问号；兜底引擎第 1 注切字失败，但第 2 注完整高把握。
        // 应保留主引擎第 1 注、并用兜底引擎仅补齐第 2 注的问号。
        var ticket = ScannedTicket(game: .dlt)
        ticket.totalAmount = 4
        let primary = [row("x 05 12 23 30 35 02 11"), row("x 0l 08 17 26 34 06 09")]
        let fallback = [row("x 05 12 30 35 02 11"), row("x 01 08 17 26 34 06 09")]
        let outcome = ModelFusion.fuseWithFallback(&ticket, primary: primary) { fallback }
        XCTAssertFalse(outcome.usedFallback)
        XCTAssertEqual(outcome.rescuedByFallback, 1)
        XCTAssertEqual(ticket.lines.count, 2)
        XCTAssertEqual(ticket.lines[0][.front], [5, 12, 23, 30, 35])
        XCTAssertEqual(ticket.lines[1][.front], [1, 8, 17, 26, 34])
        XCTAssertFalse(ticket.hasUnknown)
    }

    func testDualEngineNeverErasesVisionDisputeAndSkipsFallbackWhenPrimaryIsClean() {
        // 1. 主引擎已经 0 问号且金额对得上时，不调用兜底闭包（零额外开销）
        var clean = dlt([([5, 12, 23, 30, 35], [2, 11])])
        clean.totalAmount = 2
        var fallbackCalls = 0
        let cleanOutcome = ModelFusion.fuseWithFallback(&clean, primary: [row(rows[0])]) {
            fallbackCalls += 1
            return [self.row(self.rows[0])]
        }
        XCTAssertEqual(fallbackCalls, 0)
        XCTAssertFalse(cleanOutcome.usedFallback)

        // 2. Vision 与主引擎高把握冲突（disputed == 1）时，兜底引擎不得擅自抹掉问号冲突
        var disputed = dlt([([5, 12, 28, 30, 35], [2, 11])])
        disputed.totalAmount = 2
        let disputedOutcome = ModelFusion.fuseWithFallback(&disputed, primary: [row(rows[0])]) {
            [self.row(self.rows[0])]
        }
        XCTAssertFalse(disputedOutcome.usedFallback)
        XCTAssertEqual(disputedOutcome.rescuedByFallback, 0)
        XCTAssertEqual(disputedOutcome.report.disputed, 1)
        XCTAssertEqual(disputed.lines[0][.front], [5, 12, -1, 30, 35])
    }
}
