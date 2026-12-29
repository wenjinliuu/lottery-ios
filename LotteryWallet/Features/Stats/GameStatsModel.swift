import Foundation

/// 彩种统计详情使用的轻量纯值快照，与 SwiftData 彻底解耦。
struct GameRecordSnapshot: Hashable, Sendable {
    var day: String
    var game: GameKey
    var shape: TicketShape
    var cost: Double
    var prize: Double
    var isSettled: Bool
    var isWon: Bool
    var numbers: NumberSet
    var matched: [SectionKey: [Bool]]

    var net: Double { prize - cost }
}

/// 单个票型（单式 / 复式 / 胆拖）的统计汇总。
struct GameShapeBreakdown: Identifiable, Equatable, Sendable {
    let shape: TicketShape
    let count: Int
    let settledCount: Int
    let wonCount: Int
    let cost: Double
    let prize: Double
    let share: Double

    var id: TicketShape { shape }
    var net: Double { prize - cost }
    var winRate: Double { settledCount > 0 ? Double(wonCount) / Double(settledCount) * 100 : 0 }
    var returnRate: Double { cost > 0 ? prize / cost * 100 : 0 }
}

/// 个人记录里单个号码的出现与命中频次。
struct PersonalNumberStat: Identifiable, Equatable, Sendable {
    let value: Int
    let pickedCount: Int
    let hitCount: Int
    let color: BallColor
    let padded: Bool

    var id: Int { value }
}

/// 个人记录里单个号码区（如红球 / 蓝球）的高频与高命中汇总。
struct PersonalSectionNumbers: Identifiable, Equatable, Sendable {
    let section: GameSection
    let totalPicked: Int
    let totalHits: Int
    let topPicked: [PersonalNumberStat]
    let topHit: [PersonalNumberStat]

    var id: SectionKey { section.key }
}

/// 彩种统计详情的完整纯值报告。
struct GameDetailReport {
    let selectedGame: GameKey?
    let cost: Double
    let prize: Double
    let welfare: Double
    let ticketCount: Int
    let settledCount: Int
    let wonCount: Int
    let series: ProfitSeries
    let byGame: [GameSpend]
    let gameWinRates: [GameKey: Double]
    let shapes: [GameShapeBreakdown]
    let numberSections: [PersonalSectionNumbers]

    var net: Double { prize - cost }
    var winRate: Double { settledCount > 0 ? Double(wonCount) / Double(settledCount) * 100 : 0 }
    var returnRate: Double { cost > 0 ? prize / cost * 100 : 0 }
    var isEmpty: Bool { ticketCount == 0 }
}

/// 环形图角度选中映射到具体彩种。
enum SpendDonutSelection {
    static func game(at angleValue: Double, in items: [GameSpend]) -> GameKey? {
        guard angleValue >= 0, !items.isEmpty else { return nil }
        var running = 0.0
        for item in items where item.cost > 0 {
            running += item.cost
            if angleValue <= running {
                return item.game
            }
        }
        return items.last(where: { $0.cost > 0 })?.game
    }
}

enum GameStatsBuilder {

    static func snapshot(_ records: [TicketRecord]) -> [GameRecordSnapshot] {
        records.map { record in
            GameRecordSnapshot(
                day: record.profitDay,
                game: record.game,
                shape: TicketShape.from(entryLabel: record.entryLabel),
                cost: record.cost,
                prize: record.prizeAmount,
                isSettled: record.status == .won || record.status == .lost,
                isWon: record.status == .won,
                numbers: record.ticket.numbers,
                matched: record.matched
            )
        }
    }

    /// 统计记录中实际出现过的彩种（按全应用统一顺序排列）。
    static func recordedGames(in snapshots: [GameRecordSnapshot]) -> [GameKey] {
        let present = Set(snapshots.map(\.game))
        return GameKey.ordered.filter { present.contains($0) }
    }

    static func build(snapshots: [GameRecordSnapshot],
                      game selectedGame: GameKey?,
                      range: ProfitRange,
                      now: Date = AppClock.now) -> GameDetailReport {
        let inPeriod = filterPeriod(snapshots, range: range, now: now)
        let scoped = selectedGame.map { target in inPeriod.filter { $0.game == target } } ?? inPeriod

        var cost = 0.0
        var prize = 0.0
        var welfare = 0.0
        var settledCount = 0
        var wonCount = 0
        var settledEntries: [SettledEntry] = []
        settledEntries.reserveCapacity(scoped.count)

        var byGameMap: [GameKey: GameSpend] = [:]
        var gameSettled: [GameKey: (settled: Int, won: Int)] = [:]
        var shapeMap: [TicketShape: (count: Int, settled: Int, won: Int, cost: Double, prize: Double)] = [:]

        for item in scoped {
            cost += item.cost
            prize += item.prize
            welfare += item.cost * item.game.welfareRate
            if item.isSettled {
                settledCount += 1
                if item.isWon { wonCount += 1 }
                settledEntries.append(SettledEntry(
                    day: item.day,
                    game: item.game,
                    cost: item.cost,
                    prize: item.prize,
                    isWon: item.isWon
                ))
            }

            var spend = byGameMap[item.game] ?? GameSpend(game: item.game, cost: 0, prize: 0, count: 0)
            spend.cost += item.cost
            spend.prize += item.prize
            spend.count += 1
            byGameMap[item.game] = spend

            if item.isSettled {
                var rate = gameSettled[item.game] ?? (0, 0)
                rate.settled += 1
                if item.isWon { rate.won += 1 }
                gameSettled[item.game] = rate
            }

            var shape = shapeMap[item.shape] ?? (0, 0, 0, 0, 0)
            shape.count += 1
            if item.isSettled {
                shape.settled += 1
                if item.isWon { shape.won += 1 }
            }
            shape.cost += item.cost
            shape.prize += item.prize
            shapeMap[item.shape] = shape
        }

        let byGame = byGameMap.values.sorted {
            if $0.cost == $1.cost { return $0.game.rawValue < $1.game.rawValue }
            return $0.cost > $1.cost
        }

        var gameWinRates: [GameKey: Double] = [:]
        for (game, stat) in gameSettled {
            gameWinRates[game] = stat.settled > 0 ? Double(stat.won) / Double(stat.settled) * 100 : 0
        }

        let shapes: [GameShapeBreakdown] = TicketShape.allCases.compactMap { shape in
            guard let stat = shapeMap[shape], stat.count > 0 else { return nil }
            return GameShapeBreakdown(
                shape: shape,
                count: stat.count,
                settledCount: stat.settled,
                wonCount: stat.won,
                cost: stat.cost,
                prize: stat.prize,
                share: cost > 0 ? stat.cost / cost : 0
            )
        }.sorted { lhs, rhs in
            if lhs.cost == rhs.cost { return lhs.count > rhs.count }
            return lhs.cost > rhs.cost
        }

        let series = ProfitStats.series(entries: settledEntries, range: range, now: now)
        let numberSections = selectedGame.map { buildPersonalNumbers(for: $0, items: scoped) } ?? []

        return GameDetailReport(
            selectedGame: selectedGame,
            cost: cost,
            prize: prize,
            welfare: welfare,
            ticketCount: scoped.count,
            settledCount: settledCount,
            wonCount: wonCount,
            series: series,
            byGame: byGame,
            gameWinRates: gameWinRates,
            shapes: shapes,
            numberSections: numberSections
        )
    }

    private static func filterPeriod(_ snapshots: [GameRecordSnapshot],
                                     range: ProfitRange,
                                     now: Date) -> [GameRecordSnapshot] {
        let calendar = Calendar.chinaCalendar
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        switch range {
        case .all:
            return snapshots
        case .year, .half:
            let prefix = String(format: "%04d-", year)
            return snapshots.filter { $0.day.hasPrefix(prefix) }
        case .month:
            let prefix = String(format: "%04d-%02d-", year, month)
            return snapshots.filter { $0.day.hasPrefix(prefix) }
        }
    }

    private static func buildPersonalNumbers(for game: GameKey,
                                             items: [GameRecordSnapshot],
                                             limit: Int = 8) -> [PersonalSectionNumbers] {
        guard !items.isEmpty else { return [] }
        return game.sections.compactMap { section in
            var picked: [Int: Int] = [:]
            var hits: [Int: Int] = [:]
            var totalPicked = 0
            var totalHits = 0
            for item in items {
                let values = item.numbers[section.key]
                let flags = item.matched[section.key] ?? []
                for (index, number) in values.enumerated() where section.range.contains(number) {
                    picked[number, default: 0] += 1
                    totalPicked += 1
                    if index < flags.count && flags[index] {
                        hits[number, default: 0] += 1
                        totalHits += 1
                    }
                }
            }
            guard totalPicked > 0 else { return nil }

            let allStats: [PersonalNumberStat] = picked.map { value, count in
                PersonalNumberStat(
                    value: value,
                    pickedCount: count,
                    hitCount: hits[value, default: 0],
                    color: section.color,
                    padded: section.padsNumbers
                )
            }
            let topPicked = Array(allStats.sorted {
                if $0.pickedCount == $1.pickedCount { return $0.value < $1.value }
                return $0.pickedCount > $1.pickedCount
            }.prefix(limit))

            let topHit = Array(allStats.filter { $0.hitCount > 0 }.sorted {
                if $0.hitCount == $1.hitCount {
                    if $0.pickedCount == $1.pickedCount { return $0.value < $1.value }
                    return $0.pickedCount > $1.pickedCount
                }
                return $0.hitCount > $1.hitCount
            }.prefix(limit))

            return PersonalSectionNumbers(
                section: section,
                totalPicked: totalPicked,
                totalHits: totalHits,
                topPicked: topPicked,
                topHit: topHit
            )
        }
    }
}
