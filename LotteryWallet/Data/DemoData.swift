import Foundation
import SwiftData
import UIKit
import CoreImage

#if DEBUG
/// `--demo-data` 启动时用的示例票据：截图、UI 测试和 Live Preview 都靠它。
///
/// 数据在 `DemoDataset`（由 `Scripts/make-demo-data.py` 生成）：2026-06-01 至 09-27
/// 每一期双色球、大乐透各一张票，开奖号码和奖金是 lottery-data-repo 里的真实数据。
///
/// **示例模式下库只在内存里**：不碰用户的本机库，不做自动备份，关掉 App 就没了。
/// 这样测试可以随便点、随便改，也不会把示例票写进谁的票夹。
@MainActor
enum DemoData {

    static let launchArgument = "--demo-data"
    static let storeWalletArgument = "--store-wallet"

    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    static var isStoreWalletEnabled: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains(storeWalletArgument)
    }

    /// 最近几张票保持「还没看过结果」，票夹角标和「新结果」分区才有东西可看。
    static let unseenBatchCount = 2

    /// 装着示例票据的内存库。
    static func makeContainer() -> ModelContainer {
        let configuration = ModelConfiguration(schema: ModelStore.schema, isStoredInMemoryOnly: true)
        // 内存库建不起来说明 schema 本身坏了，崩掉比显示一个空票夹更容易发现。
        let container = try! ModelContainer(for: ModelStore.schema, configurations: [configuration])
        let items = isStoreWalletEnabled ? storeWalletRecords() : records()
        for record in items {
            container.mainContext.insert(record)
        }
        try? container.mainContext.save()
        return container
    }

    /// 示例模式下的偏好默认值。写进注册域：只对这次启动生效、不落盘，用户改过的值仍然优先。
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            // 示例票里「已读」状态是播种时定好的，不要被首次启动的回填全标成已读。
            "lottery.resultSeenBackfilled.v1": true,
            // 截图里不要出现「该备份了」的提醒。
            "lottery.lastBackupAt": Date().timeIntervalSince1970 - 3600,
        ])
    }

    // MARK: - 扫描演示

    /// UI 测试把一张票据照片的路径放在这个环境变量里，扫描页打开后直接拿它进裁切。
    /// 只在示例模式下生效，正常启动时这条路径不存在。
    static let scanImageEnvironment = "DEMO_SCAN_IMAGE"

    static var scanImage: UIImage? {
        guard isEnabled,
              let path = ProcessInfo.processInfo.environment[scanImageEnvironment] else { return nil }
        return UIImage(contentsOfFile: path)
    }

    /// 截图里要露出票面照片的地方，示例模式下一律整张打马赛克：
    /// 票面上有序列号、销售网点这些不该公开的东西，号码也只该在识别结果里看。
    /// 识别本身用的还是原图。
    static func masked(_ image: UIImage) -> UIImage {
        guard isEnabled else { return image }
        let key = ObjectIdentifier(image)
        if let cached = maskedCache[key] { return cached }
        guard let input = CIImage(image: image),
              let filter = CIFilter(name: "CIPixellate") else { return image }
        let extent = input.extent
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(extent.width, extent.height) / 46, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let cgImage = CIContext().createCGImage(output, from: extent) else { return image }
        let result = UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
        maskedCache[key] = result
        return result
    }

    private static var maskedCache: [ObjectIdentifier: UIImage] = [:]

    // MARK: - 数据

    struct Dataset: Decodable {
        struct DrawItem: Decodable {
            struct Prize: Decodable {
                let name: String
                let amount: String
            }
            let game: String
            let issue: String
            let date: String
            let numbers: [String: [Int]]
            let prizes: [Prize]
        }
        struct TicketItem: Decodable {
            let game: String
            let issue: String
            let lines: [[String: [Int]]]
        }
        let draws: [DrawItem]
        let tickets: [TicketItem]
    }

    static func dataset() -> Dataset {
        // 生成的 JSON 是随 App 编译进来的，解不开只可能是生成脚本坏了。
        try! JSONDecoder().decode(Dataset.self, from: Data(DemoDataset.json.utf8))
    }

    /// 示例票对应的开奖。
    static func draws() -> [Draw] { draws(dataset()) }

    static func draws(_ dataset: Dataset) -> [Draw] {
        dataset.draws.compactMap { item in
            guard let game = GameKey(rawValue: item.game) else { return nil }
            var draw = Draw()
            draw.gameKey = game
            draw.gameName = game.label
            draw.expect = item.issue
            draw.openDate = item.date
            draw.id = [game.rawValue, item.issue, item.date].joined(separator: "_")
            draw.drawValues = numberSet(item.numbers)
            draw.prizeList = item.prizes.map { PrizeEntry(prizeName: $0.name, singleBonus: $0.amount) }
            return draw
        }
    }

    /// 播种用的记录，已经按真实开奖核对过：奖级、奖金、逐球命中都由 `PrizeRules` 判定。
    static func records() -> [TicketRecord] {
        let data = dataset()
        var drawIndex: [String: Draw] = [:]
        for draw in draws(data) { drawIndex["\(draw.gameKey.rawValue)_\(draw.expect)"] = draw }

        let tickets = data.tickets.sorted { lhs, rhs in
            (drawIndex["\(lhs.game)_\(lhs.issue)"]?.openDate ?? "", lhs.game)
                < (drawIndex["\(rhs.game)_\(rhs.issue)"]?.openDate ?? "", rhs.game)
        }
        var records: [TicketRecord] = []
        for (position, item) in tickets.enumerated() {
            guard let game = GameKey(rawValue: item.game),
                  let draw = drawIndex["\(item.game)_\(item.issue)"],
                  let openDay = DateText.parse(draw.openDate) else { continue }
            // 开奖当天中午录的票，同一天的两张票错开几分钟，票夹排序才稳定。
            let createdAt = openDay.addingTimeInterval(12 * 3600 + Double(position % 2) * 600)
            let isUnseen = position >= tickets.count - unseenBatchCount
            let batchId = "demo_\(game.rawValue)_\(item.issue)"
            let target = DrawTarget(expect: draw.expect,
                                    openDate: draw.openDate,
                                    openTime: "\(draw.openDate) 21:15:00",
                                    buyEndTime: "\(draw.openDate) 20:00:00",
                                    sourceDrawId: draw.id,
                                    status: .confirmed,
                                    source: "demo")
            for (index, line) in item.lines.enumerated() {
                let ticket = Ticket(numbers: numberSet(line),
                                    playMode: game.defaultPlayMode,
                                    entryLabel: EntryKind.manual.label)
                let record = TicketRecord(id: "\(batchId)_\(String(format: "%03d", index + 1))",
                                          batchId: batchId,
                                          game: game,
                                          ticket: ticket,
                                          entryKind: .manual,
                                          target: target,
                                          price: game.unitPrice,
                                          multiple: 1,
                                          source: "demo",
                                          createdAt: createdAt)
                let result = PrizeRules.evaluate(gameKey: game, ticket: ticket, draw: draw, multiple: 1)
                RecordService.write(result, from: draw, into: record,
                                    at: createdAt.addingTimeInterval(10 * 3600))
                record.resultSeenAt = isUnseen ? nil : createdAt.addingTimeInterval(20 * 3600)
                records.append(record)
            }
        }
        return records
    }

    private static func numberSet(_ raw: [String: [Int]]) -> NumberSet {
        var values: [SectionKey: [Int]] = [:]
        for (key, numbers) in raw {
            guard let section = SectionKey(rawValue: key) else { continue }
            values[section] = numbers
        }
        return NumberSet(values)
    }

    // MARK: - 商店票夹截图（`--store-wallet`）

    /// 商店票夹截图展示的三期真实公开开奖（2026-11-30 至 12-02），注入 `DrawStore` 以渲染票尾「开奖号码」。
    static func storeWalletDraws() -> [Draw] {
        var dlt = Draw()
        dlt.gameKey = .dlt
        dlt.gameName = GameKey.dlt.label
        dlt.expect = "26138"
        dlt.openDate = "2026-12-02"
        dlt.id = "dlt_26138_2026-12-02"
        dlt.drawValues = NumberSet([.front: [5, 6, 8, 17, 19], .back: [6, 8]])
        dlt.prizeList = [
            PrizeEntry(prizeName: "一等奖", singleBonus: "2808988"),
            PrizeEntry(prizeName: "二等奖", singleBonus: "46274"),
            PrizeEntry(prizeName: "三等奖", singleBonus: "6666"),
            PrizeEntry(prizeName: "四等奖", singleBonus: "380"),
            PrizeEntry(prizeName: "五等奖", singleBonus: "200"),
            PrizeEntry(prizeName: "六等奖", singleBonus: "18"),
            PrizeEntry(prizeName: "七等奖", singleBonus: "7")
        ]

        var ssq = Draw()
        ssq.gameKey = .ssq
        ssq.gameName = GameKey.ssq.label
        ssq.expect = "2026138"
        ssq.openDate = "2026-12-01"
        ssq.id = "ssq_2026138_2026-12-01"
        ssq.drawValues = NumberSet([.red: [2, 14, 19, 21, 24, 27], .blue: [10]])
        ssq.prizeList = [
            PrizeEntry(prizeName: "一等奖", singleBonus: "10000000"),
            PrizeEntry(prizeName: "二等奖", singleBonus: "324314"),
            PrizeEntry(prizeName: "三等奖", singleBonus: "3000"),
            PrizeEntry(prizeName: "四等奖", singleBonus: "200"),
            PrizeEntry(prizeName: "五等奖", singleBonus: "10"),
            PrizeEntry(prizeName: "六等奖", singleBonus: "5")
        ]

        var pl3 = Draw()
        pl3.gameKey = .pl3
        pl3.gameName = GameKey.pl3.label
        pl3.expect = "26320"
        pl3.openDate = "2026-11-30"
        pl3.id = "pl3_26320_2026-11-30"
        pl3.drawValues = NumberSet([.nums: [9, 5, 7]])
        pl3.prizeList = [
            PrizeEntry(prizeName: "直选奖", singleBonus: "1040"),
            PrizeEntry(prizeName: "组选3奖", singleBonus: "346"),
            PrizeEntry(prizeName: "组选6奖", singleBonus: "173")
        ]

        return [dlt, ssq, pl3]
    }

    /// 商店票夹截图专用数据集：
    /// 1. 「新结果」置顶：12-02 大乐透 26138 期 6+3 复式（18 注、中 8 注、奖金 56 元、净收支 20 元）
    /// 2. 「已看过」首张：12-01 双色球 2026138 期 2 注单式（分别中 2+1、1+1 六等奖各 5 元、净收支 6 元）
    /// 3. 「已看过」次张：11-30 排列3 26320 期 2 注直选单式（底部露出一截）
    /// 其余 6–9 月示例票全部标为「已看过」，保留完整的票夹历史计数。
    static func storeWalletRecords() -> [TicketRecord] {
        let history = records()
        for record in history where record.resultSeenAt == nil {
            record.resultSeenAt = record.createdAt.addingTimeInterval(20 * 3600)
        }

        let showcaseDraws = storeWalletDraws()
        var byGame: [GameKey: Draw] = [:]
        for draw in showcaseDraws { byGame[draw.gameKey] = draw }

        var showcase: [TicketRecord] = []

        if let dltDraw = byGame[.dlt] {
            let expanded = TicketBuilder.expand(
                game: .dlt,
                selections: [
                    .front: SectionSelection(selected: [1, 2, 5, 8, 23, 26]),
                    .back: SectionSelection(selected: [6, 10, 12])
                ],
                mode: .system,
                playMode: GameKey.dlt.defaultPlayMode,
                addOn: false
            ) ?? []
            showcase += buildStoreBatch(
                batchId: "store_wallet_dlt_26138",
                game: .dlt,
                tickets: expanded,
                entryKind: .system,
                draw: dltDraw,
                seen: false
            )
        }

        if let ssqDraw = byGame[.ssq] {
            let lines = [
                Ticket(numbers: NumberSet([.red: [2, 7, 11, 19, 25, 31], .blue: [10]]),
                       playMode: GameKey.ssq.defaultPlayMode,
                       entryLabel: EntryKind.manual.label),
                Ticket(numbers: NumberSet([.red: [4, 9, 16, 21, 28, 33], .blue: [10]]),
                       playMode: GameKey.ssq.defaultPlayMode,
                       entryLabel: EntryKind.manual.label)
            ]
            showcase += buildStoreBatch(
                batchId: "store_wallet_ssq_2026138",
                game: .ssq,
                tickets: lines,
                entryKind: .manual,
                draw: ssqDraw,
                seen: true
            )
        }

        if let pl3Draw = byGame[.pl3] {
            let lines = [
                Ticket(numbers: NumberSet([.nums3: [9, 2, 7]]),
                       playMode: GameKey.pl3.defaultPlayMode,
                       entryLabel: EntryKind.manual.label),
                Ticket(numbers: NumberSet([.nums3: [3, 5, 1]]),
                       playMode: GameKey.pl3.defaultPlayMode,
                       entryLabel: EntryKind.manual.label)
            ]
            showcase += buildStoreBatch(
                batchId: "store_wallet_pl3_26320",
                game: .pl3,
                tickets: lines,
                entryKind: .manual,
                draw: pl3Draw,
                seen: true
            )
        }

        return history + showcase
    }

    private static func buildStoreBatch(batchId: String,
                                        game: GameKey,
                                        tickets: [Ticket],
                                        entryKind: EntryKind,
                                        draw: Draw,
                                        seen: Bool) -> [TicketRecord] {
        guard let openDay = DateText.parse(draw.openDate) else { return [] }
        let createdAt = openDay.addingTimeInterval(12 * 3600)
        let target = DrawTarget(expect: draw.expect,
                                openDate: draw.openDate,
                                openTime: "\(draw.openDate) 21:15:00",
                                buyEndTime: "\(draw.openDate) 20:00:00",
                                sourceDrawId: draw.id,
                                status: .confirmed,
                                source: "demo")
        return tickets.enumerated().map { index, ticket in
            let record = TicketRecord(id: "\(batchId)_\(String(format: "%03d", index + 1))",
                                      batchId: batchId,
                                      game: game,
                                      ticket: ticket,
                                      entryKind: entryKind,
                                      target: target,
                                      price: game.unitPrice,
                                      multiple: 1,
                                      source: "demo",
                                      createdAt: createdAt)
            let result = PrizeRules.evaluate(gameKey: game, ticket: ticket, draw: draw, multiple: 1)
            RecordService.write(result, from: draw, into: record,
                                at: createdAt.addingTimeInterval(10 * 3600))
            record.resultSeenAt = seen ? createdAt.addingTimeInterval(20 * 3600) : nil
            return record
        }
    }
}
#else
/// Release 构建不包含任何示例模式、假数据或启动参数开关。
@MainActor
enum DemoData {
    @inline(__always) static let isEnabled = false
    @inline(__always) static func masked(_ image: UIImage) -> UIImage { image }
}
#endif
