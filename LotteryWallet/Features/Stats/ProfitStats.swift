import Foundation

/// 收支图的时间范围。
///
/// 近 7 天对彩票这件事来说太短了 —— 一周可能就一两次开奖，图上没东西可看。
enum ProfitRange: String, CaseIterable, Identifiable {
    case month = "month"
    case half = "183"
    case year = "365"
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .month: "本月"
        case .half: "近半年"
        case .year: "本年"
        case .all: "全部"
        }
    }

    func startDay(firstDay: String, lastDay: String, now: Date) -> String {
        switch self {
        case .all:
            return firstDay
        case .month:
            return String(DateText.day(now).prefix(7)) + "-01"
        case .year:
            return String(DateText.day(now).prefix(4)) + "-01-01"
        case .half:
            guard let end = DateText.parse(lastDay),
                  let start = Calendar.chinaCalendar.date(byAdding: .day, value: -182, to: end) else {
                return firstDay
            }
            return DateText.day(start)
        }
    }
}

/// 统计用的轻量快照。
///
/// 统计不直接吃 SwiftData 对象：一是每次属性访问都有托管开销，
/// 二是日期、号码这些字段临时解析太贵。统一先抽成纯值再算。
struct SettledEntry: Hashable, Sendable {
    var day: String
    var game: GameKey
    var cost: Double
    var prize: Double
    var isWon: Bool

    var net: Double { prize - cost }
}

/// 一天的收支汇总。
struct ProfitDay: Identifiable, Hashable, Sendable {
    var date: String
    var day: Date
    /// 当日收盘累计余额，折线画的就是这条。
    var close: Double
    var cost: Double
    var prize: Double
    var count: Int
    var wonCount: Int
    var games: [GameSpend]

    var id: String { date }
    var net: Double { prize - cost }
    var winRate: Double { count > 0 ? Double(wonCount) / Double(count) * 100 : 0 }
}

struct GameSpend: Identifiable, Hashable, Sendable {
    var game: GameKey
    var cost: Double
    var prize: Double
    var count: Int

    var id: GameKey { game }
    var net: Double { prize - cost }
}

/// 首页那张图上的一个点：**到这一天为止**一共投入了多少、回来多少、捐出去多少。
///
/// 三个数都是累计值，而且是在抽稀**之前**加好的 —— 抽稀只是少画几个点，
/// 剩下每个点上的数仍然是对的。
struct FlowPoint: Identifiable, Hashable {
    var day: Date
    var cost: Double
    var prize: Double
    var welfare: Double

    var id: Date { day }
}

/// 日期选择用的当天金额，独立于曲线抽稀。
struct DailyFlow: Equatable {
    var cost: Double = 0
    var prize: Double = 0
    var welfare: Double = 0

    var net: Double { prize - cost }
}

/// 一个月的投入去了哪。
struct FlowMonth: Identifiable, Hashable {
    /// yyyy-MM
    var month: String
    var cost: Double
    var prize: Double
    var welfare: Double

    var id: String { month }

    /// 柱子上公益金那一段。中了大奖的月份奖金可能超过投入，
    /// 这时公益金和「其余」都让位，柱子总高仍然等于投入，不会画出负的一段。
    var welfareShown: Double { min(welfare, max(cost - prize, 0)) }
    var prizeShown: Double { min(prize, cost) }
    /// 别人的奖金和发行费。
    var rest: Double { max(cost - prize - welfare, 0) }
}

/// 折线图的完整数据。
struct ProfitSeries {
    var days: [ProfitDay] = []
    /// 累计投入 / 奖金 / 公益金，首页的渐变线画的是它。
    var flow: [FlowPoint] = []
    var dailyFlow: [String: DailyFlow] = [:]
    /// 按月汇总，最多最近十二个月。
    var months: [FlowMonth] = []
    var costTotal: Double = 0
    var prizeTotal: Double = 0
    /// 公益金合计。**必须逐条按彩种算**，不能拿 `costTotal` 乘一个固定比例 ——
    /// 八个彩种的提取比例有四档，见 `GameKey.welfareRate`。
    var welfareTotal: Double = 0
    var settledCount: Int = 0
    /// 已结算里中了奖的注数。
    ///
    /// **必须在这里累加，不能事后从 `days` 里加回来** —— `days` 会被
    /// `downsample` 抽稀，点数超过 `maxChartPoints` 时会合并掉一部分，
    /// 拿抽稀后的数组求和会少算。
    var wonCount: Int = 0
    var closingBalance: Double = 0
    var rangeLabel: String = ""

    var netTotal: Double { prizeTotal - costTotal }
    var isEmpty: Bool { days.isEmpty }
    /// 中奖率：中奖注数 / 已结算注数。待核对和奖金浮动的不计入分母，
    /// 口径和 `settledCount` 一致。
    var winRate: Double { settledCount > 0 ? Double(wonCount) / Double(settledCount) * 100 : 0 }
}

enum ProfitStats {
    /// 折线最多画这么多个点。点太密看不出趋势，还白白拖慢渲染。
    static let maxChartPoints = 180

    /// 把记录抽成统计快照。只取已经有结论的（中奖 / 未中奖），
    /// 待核对和奖金浮动的不计入，避免曲线来回跳。
    static func snapshot(_ records: [TicketRecord]) -> [SettledEntry] {
        records.compactMap { record in
            guard record.status == .won || record.status == .lost else { return nil }
            return SettledEntry(day: record.profitDay,
                                game: record.game,
                                cost: record.cost,
                                prize: record.prizeAmount,
                                isWon: record.status == .won)
        }
    }

    /// 全部记录的快照，统计页要连待核对的一起算花费。
    static func snapshotAll(_ records: [TicketRecord]) -> [SettledEntry] {
        records.map { record in
            SettledEntry(day: record.profitDay,
                         game: record.game,
                         cost: record.cost,
                         prize: record.prizeAmount,
                         isWon: record.status == .won)
        }
    }

    // MARK: - 累计收支折线

    /// 只在**有记录的日子**上打点，不再逐日填充空白天。
    /// 逐日填充在跨度大时会生成上万个点，既拖慢渲染又没有信息量。
    static func series(entries: [SettledEntry], range: ProfitRange, now: Date = Date(), sampleDays: Bool = true) -> ProfitSeries {
        guard !entries.isEmpty else { return ProfitSeries(rangeLabel: range.label) }

        var byDay: [String: [SettledEntry]] = [:]
        for entry in entries { byDay[entry.day, default: []].append(entry) }
        let allDays = byDay.keys.sorted()
        guard let lastDay = allDays.last else { return ProfitSeries(rangeLabel: range.label) }

        let startDay = range.startDay(firstDay: allDays[0], lastDay: lastDay, now: now)

        // 区间之前的记录压成起始余额，曲线才接得上
        let endDay = DateText.day(now)
        var balance = 0.0
        var visible: [String] = []
        for day in allDays {
            if day < startDay {
                balance += byDay[day]?.reduce(0) { $0 + $1.net } ?? 0
            } else if range == .all || day <= endDay {
                visible.append(day)
            }
        }
        guard !visible.isEmpty else { return ProfitSeries(rangeLabel: range.label) }

        var points: [ProfitDay] = []
        points.reserveCapacity(visible.count + 1)
        var flow: [FlowPoint] = []
        flow.reserveCapacity(visible.count + 1)
        var months: [FlowMonth] = []
        // 三条线都从零起步：区间第一天的前一天补一个零点，任何范围都补。
        if let first = DateText.parse(visible[0]),
           let origin = Calendar.chinaCalendar.date(byAdding: .day, value: -1, to: first) {
            flow.append(FlowPoint(day: origin, cost: 0, prize: 0, welfare: 0))
        }

        // "全部"范围在最前面补一个 0 基线点，曲线从零起步更直观
        if range == .all, let first = DateText.parse(visible[0]),
           let baseline = Calendar.chinaCalendar.date(byAdding: .day, value: -1, to: first) {
            points.append(ProfitDay(date: DateText.day(baseline), day: baseline,
                                    close: 0, cost: 0, prize: 0, count: 0, wonCount: 0, games: []))
        }

        var dailyFlow: [String: DailyFlow] = [:]
        dailyFlow.reserveCapacity(visible.count)
        var costTotal = 0.0
        var prizeTotal = 0.0
        var welfareTotal = 0.0
        var settledCount = 0
        var wonTotal = 0
        for day in visible {
            let items = byDay[day] ?? []
            var cost = 0.0
            var prize = 0.0
            var won = 0
            var byGame: [GameKey: GameSpend] = [:]
            var welfare = 0.0
            for item in items {
                cost += item.cost
                prize += item.prize
                welfare += item.cost * item.game.welfareRate
                if item.isWon { won += 1 }
                var spend = byGame[item.game] ?? GameSpend(game: item.game, cost: 0, prize: 0, count: 0)
                spend.cost += item.cost
                spend.prize += item.prize
                spend.count += 1
                byGame[item.game] = spend
            }
            balance += prize - cost
            costTotal += cost
            prizeTotal += prize
            welfareTotal += welfare
            let parsed = DateText.parse(day) ?? Date()
            flow.append(FlowPoint(day: parsed, cost: costTotal, prize: prizeTotal, welfare: welfareTotal))
            dailyFlow[day] = DailyFlow(cost: cost, prize: prize, welfare: welfare)
            let month = String(day.prefix(7))
            if months.last?.month == month {
                months[months.count - 1].cost += cost
                months[months.count - 1].prize += prize
                months[months.count - 1].welfare += welfare
            } else {
                months.append(FlowMonth(month: month, cost: cost, prize: prize, welfare: welfare))
            }
            settledCount += items.count
            wonTotal += won
            points.append(ProfitDay(date: day,
                                    day: parsed,
                                    close: balance,
                                    cost: cost,
                                    prize: prize,
                                    count: items.count,
                                    wonCount: won,
                                    games: byGame.values.sorted { $0.cost > $1.cost }))
        }

        return ProfitSeries(days: sampleDays ? downsample(points) : points,
                            flow: downsample(flow),
                            dailyFlow: dailyFlow,
                            months: Array(months.suffix(12)),
                            costTotal: costTotal,
                            prizeTotal: prizeTotal,
                            welfareTotal: welfareTotal,
                            settledCount: settledCount,
                            wonCount: wonTotal,
                            closingBalance: balance,
                            rangeLabel: range.label)
    }

    /// 点数超上限时等距抽稀，保留首尾，累计值本身仍然正确。
    private static func downsample<Point>(_ points: [Point]) -> [Point] {
        guard points.count > maxChartPoints else { return points }
        let stride = Double(points.count - 1) / Double(maxChartPoints - 1)
        var result: [Point] = []
        result.reserveCapacity(maxChartPoints)
        for step in 0..<maxChartPoints {
            let index = Int((Double(step) * stride).rounded())
            result.append(points[min(index, points.count - 1)])
        }
        return result
    }

    // MARK: - 统计页

    struct PeriodStats {
        var cost: Double = 0
        var prize: Double = 0
        var ticketCount: Int = 0
        var wonCount: Int = 0
        var byGame: [GameSpend] = []
        var byDay: [ProfitDay] = []
        var byMonth: [Int: [GameSpend]] = [:]

        var net: Double { prize - cost }
        var winRate: Double { ticketCount > 0 ? Double(wonCount) / Double(ticketCount) * 100 : 0 }
    }

    /// 按年或年月汇总。`month` 为 nil 表示全年。
    /// `year` 为 nil 表示全部年份（这时 `month` 不起作用）。
    static func period(entries: [SettledEntry], year: Int?, month: Int?) -> PeriodStats {
        var stats = PeriodStats()
        var byGame: [GameKey: GameSpend] = [:]
        var byMonthGame: [Int: [GameKey: GameSpend]] = [:]
        var byDay: [String: ProfitDay] = [:]
        let yearPrefix = year.map { String(format: "%04d-", $0) }

        for entry in entries {
            guard entry.day.count >= 10 else { continue }
            if let yearPrefix, !entry.day.hasPrefix(yearPrefix) { continue }
            let monthIndex = Int(entry.day.dropFirst(5).prefix(2)) ?? 0
            if yearPrefix != nil, let month, monthIndex != month { continue }

            stats.cost += entry.cost
            stats.prize += entry.prize
            stats.ticketCount += 1
            if entry.isWon { stats.wonCount += 1 }

            var spend = byGame[entry.game] ?? GameSpend(game: entry.game, cost: 0, prize: 0, count: 0)
            spend.cost += entry.cost
            spend.prize += entry.prize
            spend.count += 1
            byGame[entry.game] = spend

            var monthMap = byMonthGame[monthIndex] ?? [:]
            var monthSpend = monthMap[entry.game] ?? GameSpend(game: entry.game, cost: 0, prize: 0, count: 0)
            monthSpend.cost += entry.cost
            monthSpend.prize += entry.prize
            monthSpend.count += 1
            monthMap[entry.game] = monthSpend
            byMonthGame[monthIndex] = monthMap

            var day = byDay[entry.day] ?? ProfitDay(date: entry.day, day: Date(), close: 0,
                                                    cost: 0, prize: 0, count: 0, wonCount: 0, games: [])
            day.cost += entry.cost
            day.prize += entry.prize
            day.count += 1
            if entry.isWon { day.wonCount += 1 }
            byDay[entry.day] = day
        }

        stats.byGame = byGame.values.sorted { $0.cost > $1.cost }
        stats.byDay = byDay.values.sorted { $0.date < $1.date }
        stats.byMonth = byMonthGame.mapValues { $0.values.sorted { $0.cost > $1.cost } }
        return stats
    }

    /// 记录里出现过的年份，倒序。
    static func availableYears(entries: [SettledEntry]) -> [Int] {
        let years = Set(entries.compactMap { Int($0.day.prefix(4)) })
        let current = Calendar.current.component(.year, from: Date())
        return Array(years.union([current])).sorted(by: >)
    }
}

extension Calendar {
    /// 统一按东八区算日期，避免跨时区把开奖日算错一天。
    static let chinaCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = DateText.chinaTimeZone
        return calendar
    }()
}

/// 方格图上一天涂什么颜色、涂多深。
///
/// 规则（2026-11 和用户敲定）：
/// - **颜色只看有没有中**：当天只要有一注中奖就是红的，一注都没中就是绿的。
///   不看当天净值 —— 花 20 元中 5 元，那天也是「中了」。
/// - **深浅不设固定的金额线**：把这段时间里的日子排个队，分成三档。
///   红的按当天奖金排，绿的按当天投入排。这样买得多的人和买得少的人，图上都有深有浅。
enum HeatTone {
    /// 三档：0 最浅，2 最深。
    static func level(_ value: Double, among sorted: [Double]) -> Int {
        guard sorted.count >= 3 else { return 2 }
        let below = sorted.filter { $0 < value }.count
        return min(below * 3 / sorted.count, 2)
    }

    static func isWin(_ day: ProfitDay) -> Bool { day.wonCount > 0 }

    /// 这段时间里中奖那些天的奖金、没中那些天的投入，各自从小到大排好。
    static func scales(_ days: [ProfitDay]) -> (wins: [Double], losses: [Double]) {
        let bought = days.filter { $0.count > 0 }
        return (bought.filter(isWin).map(\.prize).sorted(), bought.filter { !isWin($0) }.map(\.cost).sorted())
    }

    static func level(of day: ProfitDay, wins: [Double], losses: [Double]) -> Int {
        isWin(day) ? level(day.prize, among: wins) : level(day.cost, among: losses)
    }
}
