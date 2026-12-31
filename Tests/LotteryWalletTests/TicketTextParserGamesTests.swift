import XCTest
@testable import LotteryWallet

/// 新增彩种的票面解析。
///
/// 每一条用例都逐字抄自真实票面，并且**用票面印的合计金额交叉验证**注数 ——
/// 号码少读或多读一个，注数就对不上，这是最硬的一道校验。
final class TicketTextParserGamesTests: XCTestCase {

    func testUnreadableSportsTitleUsesUniquePrintedIssueAndDrawDate() {
        let date = "2026-11-20"
        func entry(_ issue: String, on day: String) -> GameYearCalendar {
            let item = CalendarIssue(issue: issue, drawDate: day, weekday: 0, drawTime: "", saleCloseTime: "")
            return GameYearCalendar(name: "", drawWeekdays: [], drawTime: "", saleCloseTime: "", issues: [item])
        }
        let calendar = DrawCalendarYear(year: 2026, lotteries: [
            GameKey.qxc.apiKey: entry("26133", on: date),
            GameKey.pl3.apiKey: entry("26310", on: date),
            GameKey.pl5.apiKey: entry("26310", on: date),
            GameKey.dlt.apiKey: entry("26133", on: "2026-11-21")
        ])
        let title = "体彩\n第 26133期 2026年11月20日开奖"
        XCTAssertEqual(TicketTextParser.calendarGame(title, calendars: [2026: calendar]), .qxc)
        XCTAssertNil(TicketTextParser.calendarGame(title.replacingOccurrences(of: "26133", with: "26310"), calendars: [2026: calendar]))
        XCTAssertNil(TicketTextParser.calendarGame(title.replacingOccurrences(of: "开奖", with: "售出"), calendars: [2026: calendar]))
        XCTAssertNil(TicketTextParser.calendarGame(title, calendars: [:]))
    }

    // MARK: - 七乐彩

    /// 福彩七乐彩单式，3 注 × 2 元 = 6 元。
    /// 注意票头写的是「中国福利彩票」—— 彩种识别必须先认「七乐彩」，
    /// 否则会被当成双色球。
    func testQiLeCaiSingle() {
        let text = """
        玩法: 七乐彩-单式   机号:31120285
        4FA7-AF13-37C3-E991-07A1/48022751/C8C14
        A.09 12 16 18 19 23 25(1)
        B.05 16 17 18 19 23 25(1)
        C.09 12 13 14 18 19 25(1)
        D.-- -- -- -- -- -- --(-)
        E.-- -- -- -- -- -- --(-)
        开奖期:2026018 26-02-11    合计6元
        销售期:2026018-2   26-02-11 16:57:04
        感谢您为公益慈善事业贡献2.16元
        """
        guard let ticket = TicketTextParser.parseTickets(text).first else {
            return XCTFail("没解析出票")
        }
        XCTAssertEqual(ticket.game, .qlc)
        XCTAssertEqual(ticket.count, 3)
        XCTAssertEqual(ticket.issue, "2026018")
        XCTAssertEqual(ticket.totalCost, 6, accuracy: 0.001)
        XCTAssertEqual(ticket.lines.first?[.nums7], [9, 12, 16, 18, 19, 23, 25])
    }

    // MARK: - 快乐8

    /// 快乐8 选八单式，2 注 × 2 元 = 4 元。
    /// 玩法「选八」必须读出来 —— 丢了它会按默认的选十去核对。
    func testKuaiLe8SelectEight() {
        let text = """
        玩法: 快乐8-选八单式   机号:31130622
        6BC7-3100-726A-B39D-5D49/50302206/C4F91
        A.05 16 24 33 45 52 66 80    (1)
        B.01 14 27 31 39 58 63 72    (1)
        C.-- -- -- -- -- -- -- --    (-)
        开奖期:2026081 26-04-01   合计4元
        销售期:2026081-4   26-04-01 10:03:29
        感谢您为公益慈善事业贡献1.20元
        """
        guard let ticket = TicketTextParser.parseTickets(text).first else {
            return XCTFail("没解析出票")
        }
        XCTAssertEqual(ticket.game, .k8)
        XCTAssertEqual(ticket.playMode, "8")
        XCTAssertEqual(ticket.count, 2)
        XCTAssertEqual(ticket.totalCost, 4, accuracy: 0.001)
        XCTAssertEqual(ticket.lines.first?[.nums], [5, 16, 24, 33, 45, 52, 66, 80])
    }

    // MARK: - 七星彩

    /// 体彩七星彩，5 注 × 2 元 = 10 元。
    /// 前六位各 0-9、第七位 0-14，**可以重复也没有顺序** ——
    /// 双色球那套「升序不重复」的校验放到这里会把整张票判死。
    func testQiXingCai() {
        let text = """
        体彩 7星彩 Seven Stars
        第 26042期    2026年04月17日开奖
        110310-251461-120958-368897 772489 Tc5xcQ
        单式票   1倍   合计10元
        ① 3 9 5 4 7 7 13
        ② 2 9 7 3 4 0 4
        ③ 7 8 1 7 1 5 9
        ④ 6 8 7 4 6 0 10
        ⑤ 5 4 9 4 4 8 2
        感谢您为公益事业贡献 3.70元
        """
        guard let ticket = TicketTextParser.parseTickets(text).first else {
            return XCTFail("没解析出票")
        }
        XCTAssertEqual(ticket.game, .qxc)
        XCTAssertEqual(ticket.count, 5)
        XCTAssertEqual(ticket.totalCost, 10, accuracy: 0.001)
        XCTAssertEqual(ticket.lines.first?[.nums6], [3, 9, 5, 4, 7, 7])
        XCTAssertEqual(ticket.lines.first?[.tail], [13])
        // 第二注带 0，而且 4 出现了两次
        XCTAssertEqual(ticket.lines.dropFirst().first?[.nums6], [2, 9, 7, 3, 4, 0])
    }

    // MARK: - 排列5

    /// 体彩排列5，2 注 × 2 元 = 4 元。
    func testPaiLie5() {
        let text = """
        体彩 排列5
        第 26088期   2026年04月08日开奖
        110310-276961-120948-260804 322558 v78Bcw
        直选单式票   1倍   合计4元
        ① 8 4 4 1 5
        ② 1 5 5 2 2
        理性购买彩票，享受小小乐趣
        感谢您为公益事业贡献 1.48元
        """
        guard let ticket = TicketTextParser.parseTickets(text).first else {
            return XCTFail("没解析出票")
        }
        XCTAssertEqual(ticket.game, .pl5)
        XCTAssertEqual(ticket.count, 2)
        XCTAssertEqual(ticket.totalCost, 4, accuracy: 0.001)
        XCTAssertEqual(ticket.lines.first?[.nums5], [8, 4, 4, 1, 5])
        XCTAssertEqual(ticket.lines.dropFirst().first?[.nums5], [1, 5, 5, 2, 2])
    }

    // MARK: - 福彩 3D

    /// 一张 3D 票上可以混着好几种玩法，样票就是组六 ×2、组三 ×1、单选 ×2。
    ///
    /// **不拆票** —— 用户手里就是一张彩票，票夹里也该是一张卡片，
    /// 玩法落到每一注上。曾经按玩法拆成三张，金额还要分摊，反而更难核对。
    func testFuCai3DKeepsOneTicketWithPerLineModes() {
        let text = """
        玩法:3D-单式   机号:31130622
        7D92-04AE-1FB5-E411-B960/32798871/C084C
        组六: 1 8 9   (1)
        组六: 0 1 7   (1)
        组三: 0 9 9   (1)
        单选: 5 0 6   (1)
        单选: 8 9 1   (1)
        开奖期:2026091 26-04-11   合计10元
        销售期:2026091-34   26-04-11 18:07:02
        感谢您为公益慈善事业贡献3.40元
        """
        let tickets = TicketTextParser.parseTickets(text)
        XCTAssertEqual(tickets.count, 1, "一张票就该是一张票")
        guard let ticket = tickets.first else { return }
        XCTAssertEqual(ticket.game, .fc3d)
        XCTAssertEqual(ticket.count, 5)
        XCTAssertEqual(ticket.totalCost, 10, accuracy: 0.001)
        XCTAssertEqual(ticket.lineModes,
                       ["group6", "group6", "group3", "single", "single"])
        XCTAssertEqual(ticket.lines.first?[.nums3], [1, 8, 9])
        // 带 0 的那一注不能丢
        XCTAssertEqual(ticket.lines.dropFirst().first?[.nums3], [0, 1, 7])
    }

    // MARK: - 排列3

    /// 体彩排列3 直选单式，2 注 × 2 元 = 4 元。
    func testPaiLie3Direct() {
        let text = """
        体彩 排列3
        第 26088期    2026年04月08日开奖
        110310-276861-120948-245844 158739  UvDpAQ
        直选单式票    1倍    合计4元
        ① 9 5 0
        ② 3 9 2
        理性购买彩票，享受小小乐趣
        感谢您为公益事业贡献 1.36元
        """
        let tickets = TicketTextParser.parseTickets(text)
        XCTAssertEqual(tickets.count, 1)
        guard let ticket = tickets.first else { return }
        XCTAssertEqual(ticket.game, .pl3)
        XCTAssertEqual(ticket.playMode, "single")
        XCTAssertEqual(ticket.count, 2)
        XCTAssertEqual(ticket.totalCost, 4, accuracy: 0.001)
        XCTAssertEqual(ticket.lines.first?[.nums3], [9, 5, 0])
        XCTAssertEqual(ticket.lines.dropFirst().first?[.nums3], [3, 9, 2])
    }

    /// 体彩排列3 组选单式，3 注 × 2 元 = 6 元。
    ///
    /// 票面只印「组选」，不说是组三还是组六 —— 那由号码本身决定：
    /// `0 1 5`、`3 6 7` 三位都不同是组六，`0 4 4` 有一对相同是组三。
    /// 奖级不同，但**仍然是一张票**，所以只标到每一注上，不拆。
    func testPaiLie3GroupPickResolvesPerLine() {
        let text = """
        体彩 排列3
        第 26088期   2026年04月08日开奖
        110310-276961-120948-245833 054049  4VCFpg
        组选单式票   1倍   合计6元
        ① 0 1 5
        ② 3 6 7
        ③ 0 4 4
        理性购买彩票，享受小小乐趣
        感谢您为公益事业贡献 2.04元
        """
        let tickets = TicketTextParser.parseTickets(text)
        XCTAssertEqual(tickets.count, 1)
        guard let ticket = tickets.first else { return }
        XCTAssertEqual(ticket.count, 3)
        XCTAssertEqual(ticket.totalCost, 6, accuracy: 0.001)
        XCTAssertEqual(ticket.lineModes, ["group6", "group6", "group3"])
        XCTAssertEqual(ticket.lines.last?[.nums3], [0, 4, 4])
    }

    // MARK: - 回归：这两个坑是上一版真踩出来的

    /// 「第 26088期 2026年04月08日开奖」按两位一组拆出来正好是 8、4、8，
    /// 三个都落在 0-9 里 —— 数字型彩种如果不要求"整行只有数字"，
    /// 每张排列3 都会平白多出一注。
    func testDateLineIsNotABet() {
        XCTAssertNil(TicketTextParser.singleLineForTesting("第 26088期    2026年04月08日开奖", game: .pl3))
        XCTAssertFalse(TicketTextParser.isBareNumberLine("第 26088期    2026年04月08日开奖"))
        // 票号那一行有字母和连字符，同样不能当号码
        XCTAssertFalse(TicketTextParser.isBareNumberLine("110310-276861-120948-245844 158739  UvDpAQ"))
        // 真正的一注要能过
        XCTAssertTrue(TicketTextParser.isBareNumberLine(" 9 5 0"))
        // 热敏票把 0 认成 O 是常事，这种容忍要留着
        XCTAssertTrue(TicketTextParser.isBareNumberLine("O5 16 24"))
    }

    /// 福彩四个彩种的期号都是 7 位，原来只有双色球走这条路。
    func testWelfareGamesAllUseSevenDigitIssue() {
        for game in [GameKey.ssq, .qlc, .k8, .fc3d] {
            XCTAssertEqual(TicketTextParser.extractIssue("开奖期:2026018 26-02-11", game: game),
                           "2026018", "\(game) 的期号没读出来")
        }
        // 体彩那边仍然是 5 位
        XCTAssertEqual(TicketTextParser.extractIssue("第 26042期  2026年04月17日开奖", game: .qxc), "26042")
    }

    /// OCR 经常只认出倍数括号的半边。真实识别结果里出现过
    /// `... 63 72 1 )`（丢了左括号）和 `... 23 25(1`（丢了右括号），
    /// 那个残缺的 `1` 会被当成一个号码，整注被判掉 —— 用户看到「少了一注」。
    func testBrokenMultipleParenthesisStillStripped() {
        let missingLeft = """
        玩法: 快乐8-选八单式
        A.05 16 24 33 45 52 66 80    (1)
        B.01 14 27 31 39 58 63 72 1 )
        开奖期:2026081 26-04-01   合计4元
        """
        XCTAssertEqual(TicketTextParser.parseTickets(missingLeft).first?.count, 2)

        let missingRight = """
        玩法: 七乐彩-单式
        A.09 12 16 18 19 23 25(1)
        B.05 16 17 18 19 23 25(1
        开奖期:2026018 26-02-11   合计4元
        """
        XCTAssertEqual(TicketTextParser.parseTickets(missingRight).first?.count, 2)
    }

    /// 但括号一个都没有时**不能动** —— 否则双色球每一注都要少一个蓝球。
    func testTrailingNumberWithoutParenthesisIsKept() {
        let text = """
        玩法: 双色球-单式
        A.11 13 14 27 31 33-04
        开奖期:2026106 26-09-13   合计2元
        """
        XCTAssertEqual(TicketTextParser.parseTickets(text).first?.lines.first?[.blue], [4])
    }

    // MARK: - 票面那句话

    /// 卡片头部要写得和实体票面一字不差。
    func testTicketHeadLabelMatchesPrintedWording() {
        // 排列3 票面只分直选/组选，组三组六是组选里按号码再分的
        XCTAssertEqual(GameKey.pl3.ticketLabel(modes: ["single"], shape: .single), "直选单式票")
        XCTAssertEqual(GameKey.pl3.ticketLabel(modes: ["group6", "group3"], shape: .single), "组选单式票")
        // 3D 逐注印玩法，票头只写「单式」
        XCTAssertEqual(GameKey.fc3d.ticketLabel(modes: ["group6", "single"], shape: .single), "单式票")
        XCTAssertEqual(GameKey.k8.ticketLabel(modes: ["8"], shape: .single), "选八单式票")
        XCTAssertEqual(GameKey.dlt.ticketLabel(modes: ["add"], shape: .single), "追加单式票")
        XCTAssertEqual(GameKey.ssq.ticketLabel(modes: [""], shape: .system), "复式票")
    }

    /// 同一个玩法两家印法不同：3D 叫「单选」，排列3 叫「直选」。
    func testSinglePickWordingDiffersByIssuer() {
        XCTAssertEqual(GameKey.fc3d.playLabel(playMode: "single", addOn: false), "单选")
        XCTAssertEqual(GameKey.pl3.playLabel(playMode: "single", addOn: false), "直选")
    }

    /// 号码行的判据是**结构**，不是数字占比。
    ///
    /// 按占比判两头都会错：期号行数字占 61% 会被当成号码行（于是被纵向相邻的
    /// 票号行覆盖掉，排列3 从此读不到期号），而 `组六: U 7` 数字只占 20%
    /// 会被跳过 —— 那恰恰是最需要二次识别的一行。
    func testNumberRowDetectionUsesStructure() {
        XCTAssertFalse(TicketVisionScanner.looksLikeNumberRow("第26088期 2026年04月08日开奖"))
        XCTAssertFalse(TicketVisionScanner.looksLikeNumberRow("开奖期:2026018 26-02-11 合计6元"))
        XCTAssertFalse(TicketVisionScanner.looksLikeNumberRow("单式票 1倍 合计10元"))
        XCTAssertTrue(TicketVisionScanner.looksLikeNumberRow("① 0 1 5"))
        XCTAssertTrue(TicketVisionScanner.looksLikeNumberRow("A.09 12 16 18 19 23 25"))
        XCTAssertTrue(TicketVisionScanner.looksLikeNumberRow("组六: U 7"))
    }

    /// Vision 偶尔把注序号的 A 认成西里尔字母 А，还可能认出两遍。
    /// 两者都会让整行过不了「只有数字」那道闸，一注就丢了。
    func testCyrillicAndDoubledLineLabelStillParse() {
        let cyrillicA = "\u{0410}"
        let text = """
        玩法: 快乐8-选八单式
        A. \(cyrillicA).05 16 24 33 45 52 66 80 ( 1 )
        B.01 14 27 31 39 58 63 72 1 )
        开奖期:2026081 26-04-01   合计4元
        """
        let ticket = TicketTextParser.parseTickets(text).first
        XCTAssertEqual(ticket?.count, 2, "西里尔 А 或重复的注序号不该丢注")
        XCTAssertEqual(ticket?.lines.first?[.nums], [5, 16, 24, 33, 45, 52, 66, 80])
    }

    // MARK: - 不能误伤原有彩种

    func testWelfareHeaderStillResolvesDoubleColourBall() {
        let text = """
        玩法: 双色球-单式   机号:31130622
        A.11 13 14 27 31 33-04 (3)
        开奖期:2026106 26-09-13   合计6元
        """
        XCTAssertEqual(TicketTextParser.detectGame(text), .ssq)
    }

    func testSportsHeaderStillResolvesDaLeTou() {
        XCTAssertEqual(TicketTextParser.detectGame("中国体育彩票 超级大乐透 前区 后区"), .dlt)
    }
}

/// 复式 / 胆拖票在票夹里要按**整票**显示，而不是把展开的每一注铺开。
///
/// 关键在于这些信息不需要给记录加字段 —— 它们本来就藏在注里：
/// 某个区所有注的**并集**就是这个区选的号，**交集**就是胆码
/// （胆码按定义出现在每一注里，拖码只出现在一部分注里）。
final class WholeTicketDerivationTests: XCTestCase {

    private func record(_ red: [Int], _ blue: [Int]) -> TicketRecord {
        TicketRecord(id: UUID().uuidString,
                     batchId: "b",
                     game: .ssq,
                     ticket: Ticket(numbers: NumberSet([.red: red, .blue: blue]),
                                    playMode: "", entryLabel: "复式"),
                     entryKind: .manual,
                     target: DrawTarget(),
                     price: 2,
                     multiple: 1,
                     source: "test")
    }

    /// 双色球 7 红复式：展开 7 注，整票应该还原成那 7 个红球。
    func testSystemTicketUnionsAllNumbers() {
        let reds = [1, 2, 3, 4, 5, 6, 7]
        let records = (0..<7).map { skip -> TicketRecord in
            record(reds.enumerated().filter { $0.offset != skip }.map(\.element), [8])
        }
        let zones = TicketCard.wholeZones(records, game: .ssq)
        let red = zones.first { $0.key == .red }
        XCTAssertEqual(red?.selected, reds)
        // 复式没有胆码：没有哪个红球出现在全部 7 注里
        XCTAssertEqual(red?.dan, [])
    }

    /// 胆拖：出现在每一注里的就是胆码。
    func testDantuoTicketFindsDanNumbers() {
        // 2 胆（1、2）+ 5 拖（3…7）里选 4 个 —— 展开正好 5 注，每注 6 个红球
        let tuo = [3, 4, 5, 6, 7]
        let records = tuo.map { dropped in
            record([1, 2] + tuo.filter { $0 != dropped }, [9])
        }
        XCTAssertEqual(records.count, 5)
        let red = TicketCard.wholeZones(records, game: .ssq).first { $0.key == .red }
        XCTAssertEqual(red?.selected, [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(red?.dan, [1, 2])
    }

    /// 两注互不相干的单式**也会**让并集"多选"，但它不是复式票。
    ///
    /// 这一条是这套推导最关键的边界：光看「有没有某个区多选了」会把
    /// 手选的两注 1-6 和 7-12 画成一张 12 选 6 的复式。真正的判据是
    /// **注数要等于这组选号的展开数** —— 12 选 6 展开是 924 注，不是 2 注。
    func testPlainSingleLinesAreNotTreatedAsWholeTicket() {
        let records = [record([1, 2, 3, 4, 5, 6], [1]),
                       record([7, 8, 9, 10, 11, 12], [2])]
        XCTAssertTrue(TicketCard.wholeZones(records, game: .ssq).isEmpty)
    }

    /// 双色球 7 红 + 2 蓝的复式：展开 C(7,6) × C(2,1) = 14 注。
    /// 两个区一起参与组合数校验，漏掉蓝球那一维就会算错。
    func testSystemTicketAcrossTwoZones() {
        let reds = [1, 2, 3, 4, 5, 6, 7]
        var records: [TicketRecord] = []
        for skip in 0..<7 {
            for blue in [8, 9] {
                records.append(record(reds.enumerated().filter { $0.offset != skip }.map(\.element),
                                      [blue]))
            }
        }
        XCTAssertEqual(records.count, 14)
        let zones = TicketCard.wholeZones(records, game: .ssq)
        XCTAssertEqual(zones.first { $0.key == .red }?.selected, reds)
        XCTAssertEqual(zones.first { $0.key == .blue }?.selected, [8, 9])
    }

    /// 同一个号被 Vision 吐了两遍，这一注不能整个丢掉。
    ///
    /// 真机上那张双色球：票面 `A.06 08 13 21 29 32`，识别原文里 `29` 出现两次，
    /// 红球变成 7 个，整注被判掉 —— 用户看到的是「少了一注」。
    /// 旧的「去头尾」救不了它：去掉头或尾之后还剩 `29 29`，不升序。
    func testDuplicateNumberIsDroppedInsteadOfLosingTheLine() {
        let text = """
        玩法: 双色球-单式   机号:31130622
        A.06 08 13 21 29 29 32-04 (1)
        B.03 07 11 19 26 30-12 (1)
        开奖期:2026106 26-09-13   合计4元
        """
        guard let ticket = TicketTextParser.parseTickets(text).first else {
            return XCTFail("整张票都没解析出来")
        }
        XCTAssertEqual(ticket.count, 2, "重号那一注被整个丢掉了")
        XCTAssertEqual(ticket.lines.first?[.red], [6, 8, 13, 21, 29, 32])
        XCTAssertEqual(ticket.lines.first?[.blue], [4])
    }

    // MARK: - 彩种认错（2026-11 TestFlight 实测）

    private let pl5WithSlogan = """
    Wen
    体彩 排列5
    第26301期 2026年11月11日开奖
    110310-337861-121179-488663 226351 i8nxCA
    直选单式票 1倍 合计4元
    ① 1 4 1 9 6
    ② 3 7 7 1 6
    从3到5到7 让数字诉说你的每一份情感
    体彩7星彩 为生活添彩!
    感谢您为公益事业贡献 1.48元
    20-020689-101 00169 26/11/11 13:57:49
    """

    /// 排列5 的票面下半截印着一句「体彩7星彩，为生活添彩！」。
    /// 上一版见到这句就认成七星彩，号码按七位去读，整张票读不出来。
    func testSloganNamingAnotherGameDoesNotChangeTheGame() throws {
        XCTAssertEqual(TicketTextParser.detectGame(pl5WithSlogan), .pl5)
        let ticket = try XCTUnwrap(TicketTextParser.parse(pl5WithSlogan).tickets.first)
        XCTAssertEqual(ticket.game, .pl5)
        XCTAssertEqual(ticket.lines.map { $0[.nums5] }, [[1, 4, 1, 9, 6], [3, 7, 7, 1, 6]])
    }

    /// 票头的彩种名没读出来：看号码行的版式。
    func testGameFallsBackToTheShapeOfTheNumberRows() {
        let untitled = pl5WithSlogan.replacingOccurrences(of: "体彩 排列5", with: "体彩")
        XCTAssertEqual(TicketTextParser.detectGame(untitled), .pl5)
        let sevenStars = """
        体彩
        第26110期 2026年09月22日开奖
        110310-296561-121124-768065 794382
        单式票 1倍 合计10元
        ① 3 3 2 7 6 0 11
        ② 2 4 7 3 1 1 11
        """
        XCTAssertEqual(TicketTextParser.detectGame(sevenStars), .qxc)
    }

    /// 「大乐透」读成「大乐语」，票底还印着「恭喜您获赠7星彩10元彩票一张」。
    func testHalfReadTitleAndGiftNoteStillMeansDaLeTou() {
        let text = """
        体彩超级大乐语 西餐
        第26109期 2026年09月23日开奖
        182312-609220-001294-585768 645238 EUnuLA
        套餐票 1倍 合计18元
        ① 02 03 22 32 33 +03 12
        前区02 10 13 14 29
        后区 02 07 11
        恭喜您获赠7星彩10元彩票一张
        """
        XCTAssertEqual(TicketTextParser.detectGame(text), .dlt)
    }

    /// 预识别页给框上色时不猜：只知道是体彩，就标「没认出彩种」。
    func testGuessingByIssuerIsOptional() {
        XCTAssertNil(TicketTextParser.detectGame("体彩\n第26110期", guess: false))
        XCTAssertEqual(TicketTextParser.detectGame("体彩\n第26110期"), .dlt)
    }

    /// 「蓝复」被认成繁体的「藍复」：上一版这一行整行丢了，14 注的复式票读不出号码。
    func testTraditionalBlueLabelIsStillTheBlueZone() throws {
        let text = """
        Wen 中国福利彩票
        玩法:双色球-复式 GN WE税号:39136822
        7692-3402-B25E-4034-AF48/11402378/22513
        红复:09 21 22 24 26 28 33
        藍复:02 11
        倍数:1
        开奖期:2026129 26-11-10 合计28元
        """
        let ticket = try XCTUnwrap(TicketTextParser.parse(text).tickets.first)
        XCTAssertEqual(ticket.selections[.red]?.selected, [9, 21, 22, 24, 26, 28, 33])
        XCTAssertEqual(ticket.selections[.blue]?.selected, [2, 11])
        XCTAssertEqual(ticket.totalCost, 28)
    }

    /// 「蓝复」的第一个字认成什么的都有（藍、监……）：只要是「X复:」「X单:」后面跟着号码，
    /// 红球已经有了，它就是蓝球。
    func testGarbledBlueLabelIsTheBlueZoneWhenRedIsAlreadyRead() throws {
        let text = """
        Wen CD 中国福利彩票
        玩法:双色球-复式 詳INA WEA税号:39130622
        7692-3402-B25E-4034-AF48/11402378/22513
        红复:09 21 22 24 26 28 33
        监复:02 11
        倍数:1
        开奖期:2026129 26-11-10 合计28元
        """
        let ticket = try XCTUnwrap(TicketTextParser.parse(text).tickets.first)
        XCTAssertEqual(ticket.selections[.blue]?.selected, [2, 11])
        XCTAssertEqual(ticket.multiple, 1, "「倍数:1」不是号码行")
        XCTAssertEqual(ticket.totalCost, 28)
    }

    /// 快乐8 行尾的「(1)」两个括号都没认出来，只剩一个 1：它不是第六个号。
    func testBareMultipleAtTheEndOfARowIsNotANumber() throws {
        let text = """
        welch 中国福利科票
        玩法:快乐8-选五单式 机号:31130622
        6239-4967-136C-88D3-A01D/11402378/4A71D
        A.04 05 24 35 39 1
        B.09 15 39 58 80
        开奖期:2026300 26-11-10 合计4元
        """
        let ticket = try XCTUnwrap(TicketTextParser.parse(text).tickets.first)
        XCTAssertEqual(ticket.lines.map { $0[.nums] }, [[4, 5, 24, 35, 39], [9, 15, 39, 58, 80]])
        XCTAssertEqual(TicketTextParser.dropTrailingMultiple("6 2 5 7 2"), "6 2 5 7 2", "数字型的号码不能动")
    }

    /// 大乐透复式：「前区」两个字没读出来，号码还读重了一个，第 8 个号折在下一行。
    func testUnlabelledRowsBeforeTheBackLabelAreTheFrontZone() throws {
        let text = """
        体彩 超级大乐语
        第26108期 2026年09月21日开奖
        110320-296261-117718-131535 048614 Erxx7W
        复式票 1倍 合计112元
        03 08 08 11 18 19 30 33
        35
        后区01 04
        看江苏省城市足坪联赛
        """
        let ticket = try XCTUnwrap(TicketTextParser.parse(text).tickets.first)
        XCTAssertEqual(ticket.play, .system)
        XCTAssertEqual(ticket.selections[.front]?.selected, [3, 8, 11, 18, 19, 30, 33, 35])
        XCTAssertEqual(ticket.selections[.back]?.selected, [1, 4])
        XCTAssertEqual(ticket.totalCost, 112)
    }

    // MARK: - 排列3 / 3D 的组选复式

    /// 排列3「组选6复式票」：一行 5 个数字，C(5,3) = 10 注，20 倍，合计 400 元。
    /// 按票面存：玩法是组选6、票型是复式，记下这 5 个数字；算钱和兑奖时才展开成 10 注。
    func testPickThreeGroupSixSystemTicket() throws {
        let text = """
        体彩 排列3
        第26246期 2026年09月13日开奖
        110440-357676-338715-377668 345741 cwj4e3
        组选6复式票 20倍 合计400元
        1 3 5 6 8
        感谢您为公益事业贡献 136.00
        公益体彩 乐善人生
        07-210100-101 000602 26/09/13 12:32:46
        """
        let ticket = try XCTUnwrap(TicketTextParser.parse(text).tickets.first)
        XCTAssertEqual(ticket.game, .pl3)
        XCTAssertEqual(ticket.play, .system)
        XCTAssertEqual(ticket.playMode, "group6")
        XCTAssertEqual(ticket.selections[.nums3]?.selected, [1, 3, 5, 6, 8])
        XCTAssertEqual(ticket.count, 10)
        XCTAssertEqual(ticket.multiple, 20)
        XCTAssertEqual(ticket.totalCost, 400)
        XCTAssertTrue(ticket.expandedLines.contains(NumberSet([.nums3: [1, 3, 5]])))
        XCTAssertTrue(ticket.expandedLines.allSatisfy { Set($0[.nums3]).count == 3 }, "组六每一注三个数字都不同")
    }

    /// 「组选3复式」：n 个数字是 n×(n−1) 注，每一注是一个对子加另一个数字。
    func testPickThreeGroupThreeSystemExpandsToPairs() throws {
        let tickets = try XCTUnwrap(TicketBuilder.expand(
            game: .pl3, selections: [.nums3: SectionSelection(selected: [2, 5, 9])],
            mode: .system, playMode: "group3", addOn: false))
        XCTAssertEqual(tickets.count, 6)
        XCTAssertTrue(tickets.map(\.numbers).contains(NumberSet([.nums3: [2, 2, 5]])))
        XCTAssertTrue(tickets.map(\.numbers).contains(NumberSet([.nums3: [5, 5, 2]])))
        XCTAssertTrue(tickets.allSatisfy { Set($0.numbers[.nums3]).count == 2 })
    }

    /// 组选6复式至少 4 个数字；直选的复式票面是按位排的，还没做，不能当成组选展开。
    func testPickThreeSystemRejectsWhatItCannotExpand() {
        let three = [SectionKey.nums3: SectionSelection(selected: [1, 2, 3])]
        XCTAssertEqual(TicketBuilder.expand(game: .pl3, selections: three, mode: .system, playMode: "group6", addOn: false)?.count, 0)
        let five = [SectionKey.nums3: SectionSelection(selected: [1, 3, 5, 6, 8])]
        XCTAssertEqual(TicketBuilder.expand(game: .pl3, selections: five, mode: .system, playMode: "single", addOn: false)?.count, 0)
        XCTAssertEqual(TicketBuilder.expand(game: .fc3d, selections: five, mode: .system, playMode: "group6", addOn: false)?.count, 10)
        // 票头按票面写全
        XCTAssertEqual(GameKey.pl3.ticketLabel(modes: ["group6"], shape: .system), "组选6复式票")
        XCTAssertEqual(GameKey.pl3.ticketLabel(modes: ["group3"], shape: .system), "组选3复式票")
        XCTAssertEqual(GameKey.pl3.ticketLabel(modes: ["group6"], shape: .single), "组选单式票")
    }

    /// 票头糊得认不出彩种：用户在预识别页上自己指定，识别就按指定的来。
    func testGameChosenByTheUserOverridesWhatTheTextSays() throws {
        let text = """
        第26301期 2026年11月11日开奖
        直选单式票 1倍 合计4元
        ① 1 4 1 9 6
        ② 3 7 7 1 6
        体彩7星彩 为生活添彩!
        """
        // 没有票头、广告语里又写着 7 星彩：指定排列5 之后按排列5 读
        let ticket = try XCTUnwrap(TicketTextParser.parse(text, game: .pl5).tickets.first)
        XCTAssertEqual(ticket.game, .pl5)
        XCTAssertEqual(ticket.lines.map { $0[.nums5] }, [[1, 4, 1, 9, 6], [3, 7, 7, 1, 6]])
    }

    /// 真机实测（2026-11-26 快乐8 选五单式）：Vision 把 A 注行尾 `(1)` 的左括号和 `1` 都漏掉了，
    /// 原文变成 `A.09 17 24 45 52 )`。上一版 `betBody` 把 `52 )` 当成残缺倍数整个削掉，
    /// A 注只剩 4 个号被过滤，复核页少了一注且合计 2 元对不上 4 元。
    func testOrphanClosingParenDoesNotEatLastLotteryNumber() throws {
        let text = """
        wEn CD 四国福利料票
        玩法:快乐8-选五单式湘时a WEE税号:39736822
        4D5D-F4F3-3CA7-E587-C218/99696024/26C0B
        A.09 17 24 45 52 )
        B.01 03 16 26 30
        C.--
        D.
        E. --
        开奖期:2026316 26-11-26 合计4元
        销售期:2026316-1 26-11-26 10:08:19
        """
        let ticket = try XCTUnwrap(TicketTextParser.parseTickets(text).first)
        XCTAssertEqual(ticket.game, .k8)
        XCTAssertEqual(ticket.playMode, "5")
        XCTAssertEqual(ticket.count, 2)
        XCTAssertEqual(ticket.lines.map { $0[.nums] }, [[9, 17, 24, 45, 52], [1, 3, 16, 26, 30]])
        XCTAssertEqual(ticket.totalCost, 4, accuracy: 0.001)
    }

    /// 孤立右括号前确实是残缺倍数（两位倍数如 `10 )` / 升序的 `60 )`，或 3D 的 `1 )`），
    /// 以及双色球 / 3D 同样只剩孤立 `)` 时，两边都要能读全。
    func testOrphanClosingParenHandlesBothMissingMultipleAndBrokenTwoDigitMultiple() throws {
        let k8TwoDigitMult = """
        玩法: 快乐8-选五单式
        A.09 17 24 45 52 10 )
        B.01 03 16 26 30 60 )
        开奖期:2026316 26-11-26 合计40元
        """
        let k8 = try XCTUnwrap(TicketTextParser.parseTickets(k8TwoDigitMult).first)
        XCTAssertEqual(k8.lines.map { $0[.nums] }, [[9, 17, 24, 45, 52], [1, 3, 16, 26, 30]])

        let ssqOrphan = """
        玩法: 双色球-单式
        A.04 08 14 24 26 29-03 )
        开奖期:2026136 26-11-26 合计2元
        """
        let ssq = try XCTUnwrap(TicketTextParser.parseTickets(ssqOrphan).first)
        XCTAssertEqual(ssq.lines.first?[.red], [4, 8, 14, 24, 26, 29])
        XCTAssertEqual(ssq.lines.first?[.blue], [3])

        let fc3dOrphan = """
        玩法:3D-单式
        组六: 1 8 9 )
        组三: 0 9 9 1 )
        开奖期:2026091 26-04-11 合计4元
        """
        let fc3d = try XCTUnwrap(TicketTextParser.parseTickets(fc3dOrphan).first)
        XCTAssertEqual(fc3d.lines.map { $0[.nums3] }, [[1, 8, 9], [0, 9, 9]])
    }

    // MARK: - 全国多省市新玩法票面（batch07_web 实票规格）

    func testNewProvincialPlayTypesParseAccurately() throws {
        // 1. 「数字3」别名（四川/重庆福彩 3D）
        let shuzi3 = """
        中国福利彩票
        玩法:数字3-单式 机号:51010234
        单选: 3 7 9 (1)
        开奖期:2026201 26-08-12 合计2元
        """
        let s3 = try XCTUnwrap(TicketTextParser.parseTickets(shuzi3).first)
        XCTAssertEqual(s3.game, .fc3d)
        XCTAssertEqual(s3.lines.first?[.nums3], [3, 7, 9])

        // 2. 快乐8 选五复式 & 选六胆拖 & 山东紧凑 `[1倍]`
        let k8Sys = """
        中国福利彩票
        玩法:快乐8-选五复式
        复式:01 05 12 23 34 45
        开奖期:2026300 26-11-10 合计12元
        """
        let k8s = try XCTUnwrap(TicketTextParser.parseTickets(k8Sys).first)
        XCTAssertEqual(k8s.game, .k8)
        XCTAssertEqual(k8s.play, .system)
        XCTAssertEqual(k8s.playMode, "5")
        XCTAssertEqual(k8s.selections[.nums]?.selected, [1, 5, 12, 23, 34, 45])
        XCTAssertEqual(k8s.count, 6)

        let k8Dan = """
        中国福利彩票
        玩法:快乐8-选六胆拖
        胆码:02 18
        拖码:05 11 22 33 44 55
        开奖期:2026300 26-11-10 合计30元
        """
        let k8d = try XCTUnwrap(TicketTextParser.parseTickets(k8Dan).first)
        XCTAssertEqual(k8d.play, .dantuo)
        XCTAssertEqual(k8d.playMode, "6")
        XCTAssertEqual(k8d.selections[.nums]?.dan, [2, 18])
        XCTAssertEqual(k8d.count, 15)

        let k8Bracket = """
        中国福利彩票
        玩法:快乐8-选五单式
        01 09 18 27 36 [2倍]
        开奖期:2026300 26-11-10 合计4元
        """
        let k8b = try XCTUnwrap(TicketTextParser.parseTickets(k8Bracket).first)
        XCTAssertEqual(k8b.lines.first?[.nums], [1, 9, 18, 27, 36])
        XCTAssertEqual(k8b.multiple, 2)

        // 3. 七乐彩不补零单式 & 胆拖
        let qlcUnpadded = """
        中国福利彩票
        玩法:七乐彩-单式
        A.2 5 9 12 18 23 29 (1)
        开奖期:2026088 26-08-01 合计2元
        """
        let qu = try XCTUnwrap(TicketTextParser.parseTickets(qlcUnpadded).first)
        XCTAssertEqual(qu.lines.first?[.nums7], [2, 5, 9, 12, 18, 23, 29])

        // 4. 排列3 组选3复式(2号)、组选6复式(粘连 0468)、组选6胆拖、直选定位复式、直组混合单式
        let pl3G3Two = """
        体彩 排列3
        第26250期 2026年09月17日开奖
        组选3复式票 1倍 合计4元
        0 5
        """
        let g3 = try XCTUnwrap(TicketTextParser.parseTickets(pl3G3Two).first)
        XCTAssertEqual(g3.play, .system)
        XCTAssertEqual(g3.playMode, "group3")
        XCTAssertEqual(g3.count, 2)

        let pl3G6Glued = """
        体彩 排列3
        第26250期 2026年09月17日开奖
        组选6复式票 1倍 合计8元
        0468
        """
        let g6 = try XCTUnwrap(TicketTextParser.parseTickets(pl3G6Glued).first)
        XCTAssertEqual(g6.selections[.nums3]?.selected, [0, 4, 6, 8])
        XCTAssertEqual(g6.count, 4)

        let pl3Pos = """
        体彩 排列3
        第26250期 2026年09月17日开奖
        直选定位复式票 1倍 合计12元
        第①位: 0 1
        第②位: 2 3 4
        第③位: 5
        """
        let pos = try XCTUnwrap(TicketTextParser.parseTickets(pl3Pos).first)
        XCTAssertEqual(pos.play, .system)
        XCTAssertEqual(pos.selections[.nums3]?.positional, [[0, 1], [2, 3, 4], [5]])
        XCTAssertEqual(pos.count, 6)

        let pl3Mix = """
        体彩 排列3
        第26250期 2026年09月17日开奖
        直组混合单式票 合计4元
        ① 1 2 3 直选 1倍
        ② 4 5 6 组选 1倍
        """
        let mix = try XCTUnwrap(TicketTextParser.parseTickets(pl3Mix).first)
        XCTAssertEqual(mix.lines.count, 2)
        XCTAssertEqual(mix.lineModes, ["single", "group6"])

        // 5. 大乐透胆拖：前区无胆 + OCR 粘连升序续行（`09101112`）
        let dltGlued = """
        体彩 超级大乐透
        第26120期 2026年10月20日开奖
        胆拖票 1倍 合计84元
        前区胆:
        前区拖: 01 03 05
        09101112
        后区胆: 02
        后区拖: 05 08
        """
        let dg = try XCTUnwrap(TicketTextParser.parseTickets(dltGlued).first)
        XCTAssertEqual(dg.play, .dantuo)
        XCTAssertEqual(dg.selections[.front]?.dan, [])
        XCTAssertEqual(dg.selections[.front]?.selected, [1, 3, 5, 9, 10, 11, 12])
        XCTAssertEqual(dg.selections[.back]?.dan, [2])
        XCTAssertEqual(dg.count, 42)
    }

    // MARK: - 2026-12 真机回归：缺空格数字型单式、大乐透缺 + 误读圈码与票头防覆盖

    /// 2026-12 真机三张排列3 组选单式票：Vision 全部读对了数字但吞掉了部分或全部空格
    /// （`047`、`1 15`、`3 39`）。在正文窗口 + 票面合计强校验下必须完整解析并正确区分组六/组三。
    func testPickThreeSingleMergedDigitsParseWithTotalVerification() throws {
        let samples: [(text: String, expected: [Int], mode: String)] = [
            ("""
             体彩排列3
             第26350期 2026年12月30日开奖
             110310-351761-121236-877660 098813 DrBTEA
             组选单式票 2倍 合计4元
             047
             理性购买影票 享受小小乐趣
             感谢您为公益事业贡献 1.36元
             20-020689-101 00130 26/12/30 13:33:52
             """, [0, 4, 7], "group6"),
            ("""
             体彩排列3
             第26348期 2026年12月28日开奖
             110310-351261-121234-280332 302509 8AxmBg
             组选单式票 2倍 合计4元
             1 15
             理性购买彩票 享受小小乐趣
             感谢您为公益事业贡献 1.30元
             20-020689-101 00008 26/12/28 09:54:43
             """, [1, 1, 5], "group3"),
            ("""
             体彩 排列3
             第26346期 2026年12月26日开奖
             110310-350761-121231-832674 058582 m+xF7Q
             组选单式票 2倍 合计4元
             3 39
             一切美好 如"7"而至
             体影7星影 为生活添影1
             感谢您为公益事业贡献 1.36元
             20-020689-101 00002 26/12/26 09:49:43
             """, [3, 3, 9], "group3"),
        ]
        for sample in samples {
            let ticket = try XCTUnwrap(TicketTextParser.parseTickets(sample.text).first, "没解析出排列3 票")
            XCTAssertEqual(ticket.game, .pl3)
            XCTAssertEqual(ticket.play, .single)
            XCTAssertEqual(ticket.multiple, 2)
            XCTAssertEqual(ticket.count, 1)
            XCTAssertEqual(ticket.lines.first?[.nums3], sample.expected)
            XCTAssertEqual(ticket.lineModes, [sample.mode])
            XCTAssertEqual(ticket.playMode, sample.mode)
            XCTAssertEqual(ticket.totalCost, 4, accuracy: 0.001)
            XCTAssertTrue(TicketTextParser.hasExplicitSinglePlay(sample.text))
        }
    }

    /// 跨彩种缺空格数字型单式（排列5 / 3D / 七星彩）在合计对得上时正常救回；
    /// 票底站号或无前缀无空格 5 位流水号（如 `00084`）依然被三道护栏彻底拦死。
    func testCrossGameMergedPositionalBetsAndSerialGuard() throws {
        // 排列5：第一注缺空格 `① 84 4 1 5`，第二注正常，合计 4 元对得上
        let pl5 = """
        体彩 排列5
        第26350期 2026年12月30日开奖
        110310-276961-120948-260804 322558 v78Bcw
        直选单式票 1倍 合计4元
        ① 84 4 1 5
        ② 1 5 5 2 2
        感谢您为公益事业贡献 1.48元
        20-020689-101 00084 26/12/30 13:33:52
        """
        let p5 = try XCTUnwrap(TicketTextParser.parseTickets(pl5).first)
        XCTAssertEqual(p5.lines.map { $0[.nums5] }, [[8, 4, 4, 1, 5], [1, 5, 5, 2, 2]])
        XCTAssertEqual(p5.totalCost, 4, accuracy: 0.001)

        // 负面护栏：排列5 正文无有效注、票底或正文孤立出现 `00084`，绝不能被当成投注
        let pl5SerialOnly = """
        体彩 排列5
        第26350期 2026年12月30日开奖
        110310-276961-120948-260804 322558 v78Bcw
        直选单式票 1倍 合计2元
        感谢您为公益事业贡献 0.74元
        00084
        """
        XCTAssertTrue(TicketTextParser.parseTickets(pl5SerialOnly).isEmpty, "票底流水号 00084 绝不能被解析成投注")

        let pl5UnspacedInBody = """
        体彩 排列5
        第26350期 2026年12月30日开奖
        直选单式票 1倍 合计2元
        00084
        """
        XCTAssertTrue(TicketTextParser.parseTickets(pl5UnspacedInBody).isEmpty, "无前缀无空格 5 位数不能当排列5 投注")

        // 福彩 3D：缺空格 `组六: 01 5 (1)` + 正常 `单选: 5 0 6 (1)`
        let fc3d = """
        玩法:3D-单式 机号:31130622
        7D92-04AE-1FB5-E411-B960/32798871/C084C
        组六: 01 5 (1)
        单选: 5 0 6 (1)
        开奖期:2026091 26-04-11 合计4元
        """
        let d3 = try XCTUnwrap(TicketTextParser.parseTickets(fc3d).first)
        XCTAssertEqual(d3.lines.map { $0[.nums3] }, [[0, 1, 5], [5, 0, 6]])
        XCTAssertEqual(d3.lineModes, ["group6", "single"])

        // 七星彩：缺空格 `① 39 5 4 7 7 13`
        let qxc = """
        体彩 7星彩
        第26042期 2026年04月17日开奖
        110310-251461-120958-368897 772489 Tc5xcQ
        单式票 1倍 合计2元
        ① 39 5 4 7 7 13
        感谢您为公益事业贡献 0.74元
        """
        let q7 = try XCTUnwrap(TicketTextParser.parseTickets(qxc).first)
        XCTAssertEqual(q7.lines.first?[.nums6], [3, 9, 5, 4, 7, 7])
        XCTAssertEqual(q7.lines.first?[.tail], [13])
    }

    /// 2026-12 真机大乐透：第一注圈码 ① 被 Vision 认成 `i` 且漏掉 `+`（`i 02 03 07 12 27 07 10`），
    /// 去掉前导多余数字后前后区同时满足值域与严格升序，不再整注丢失。
    func testDLTMissingPlusWithMisreadCircledPrefixStillParsesBothLines() throws {
        let text = """
        体彩超级大乐香 3C
        第26150期 2026年12月30日开奖
        110310-324261-112194-364967 608395 MtkSDW
        单式票 追加投注1倍 合计6元
        i 02 03 07 12 27 07 10
        09 13 15 19 32 05 10
        购彩买套餐 幸运又简单
        感谢您为公益事业贡献 2.16元
        """
        let ticket = try XCTUnwrap(TicketTextParser.parseTickets(text).first)
        XCTAssertEqual(ticket.game, .dlt)
        XCTAssertEqual(ticket.count, 2)
        XCTAssertTrue(ticket.addOn)
        XCTAssertEqual(ticket.lines[0][.front], [2, 3, 7, 12, 27])
        XCTAssertEqual(ticket.lines[0][.back], [7, 10])
        XCTAssertEqual(ticket.lines[1][.front], [9, 13, 15, 19, 32])
        XCTAssertEqual(ticket.lines[1][.back], [5, 10])
        XCTAssertEqual(ticket.totalCost, 6, accuracy: 0.001)
    }

    func testHasExplicitSinglePlayIgnoresSlogansAndMissingPlayText() {
        XCTAssertTrue(TicketTextParser.hasExplicitSinglePlay("体彩 排列3\n组选单式票 2倍 合计4元"))
        XCTAssertFalse(TicketTextParser.hasExplicitSinglePlay("体彩 超级大乐透\n第26150期\n1倍 合计12元"))
        XCTAssertFalse(TicketTextParser.hasExplicitSinglePlay("体彩 排列3\n感谢您购买单式票为公益事业贡献"))
    }
}
