import SwiftUI

// MARK: - 方格热力图 / 月历热力图数据模型（纯值，可独立单测）

/// 方格图背后的数据结构：按「本月」生成 7 列月历网格，按「本年 / 全部」生成按周排布的横向热力网格。
struct HeatmapGridModel: Sendable {
    struct MonthCell: Identifiable, Sendable {
        let id: String
        let date: Date?
        let dayKey: String?
        let dayNumber: Int?
        let isFuture: Bool
    }

    struct MonthWeekRow: Identifiable, Sendable {
        let id: String
        let cells: [MonthCell]
    }

    struct WeekColumn: Identifiable, Sendable {
        let id: String
        let dates: [Date?]
        let monthLabel: String
    }

    struct PeriodSummary: Equatable, Sendable {
        let activeDays: Int
        let wonDays: Int
        let totalBets: Int
    }

    struct SelectionDetail: Equatable, Sendable {
        let title: String
        let cost: Double
        let prize: Double
        let count: Int
        let wonCount: Int
        let games: [GameSpend]
        let isWeek: Bool

        var net: Double { prize - cost }
    }

    let byDay: [String: ProfitDay]
    let winsScale: [Double]
    let lossesScale: [Double]
    let summary: PeriodSummary
    let monthRows: [MonthWeekRow]
    let weeks: [WeekColumn]

    static let weekdayHeaders = ["一", "二", "三", "四", "五", "六", "日"]

    init(days: [ProfitDay], range: ProfitRange, end periodEnd: Date, referenceToday: Date = AppClock.now) {
        var map: [String: ProfitDay] = [:]
        map.reserveCapacity(days.count)
        var active = 0
        var won = 0
        var bets = 0
        for day in days where day.count > 0 {
            map[day.date] = day
            active += 1
            if HeatTone.isWin(day) { won += 1 }
            bets += day.count
        }
        self.byDay = map
        let scales = HeatTone.scales(days)
        self.winsScale = scales.wins
        self.lossesScale = scales.losses
        self.summary = PeriodSummary(activeDays: active, wonDays: won, totalBets: bets)

        if range == .month {
            self.monthRows = Self.buildMonthRows(end: periodEnd, referenceToday: referenceToday)
            self.weeks = []
        } else {
            self.monthRows = []
            self.weeks = Self.buildWeeks(days: days, range: range, end: periodEnd)
        }
    }

    func level(for day: ProfitDay) -> Int {
        HeatTone.level(of: day, wins: winsScale, losses: lossesScale)
    }

    func dayDetail(for key: String) -> SelectionDetail? {
        guard let day = byDay[key] else { return nil }
        return SelectionDetail(
            title: DateText.monthDay(day.date),
            cost: day.cost,
            prize: day.prize,
            count: day.count,
            wonCount: day.wonCount,
            games: day.games,
            isWeek: false
        )
    }

    func weekDetail(for column: WeekColumn) -> SelectionDetail {
        let dates = column.dates.compactMap { $0 }
        var cost = 0.0
        var prize = 0.0
        var count = 0
        var wonCount = 0
        var gameMap: [GameKey: GameSpend] = [:]
        for date in dates {
            guard let day = byDay[DateText.day(date)] else { continue }
            cost += day.cost
            prize += day.prize
            count += day.count
            wonCount += day.wonCount
            for item in day.games {
                var current = gameMap[item.game] ?? GameSpend(game: item.game, cost: 0, prize: 0, count: 0)
                current.cost += item.cost
                current.prize += item.prize
                current.count += item.count
                gameMap[item.game] = current
            }
        }
        let title: String
        if let first = dates.first, let last = dates.last {
            title = "\(DateText.monthDay(DateText.day(first))) – \(DateText.monthDay(DateText.day(last)))"
        } else {
            title = "这一周"
        }
        return SelectionDetail(
            title: title,
            cost: cost,
            prize: prize,
            count: count,
            wonCount: wonCount,
            games: gameMap.values.sorted { $0.cost > $1.cost },
            isWeek: true
        )
    }

    // MARK: - 月历网格（周一至周日，4–6 行）

    private static func buildMonthRows(end periodEnd: Date, referenceToday: Date) -> [MonthWeekRow] {
        let calendar = Calendar.chinaCalendar
        let todayStart = calendar.startOfDay(for: referenceToday)
        let components = calendar.dateComponents([.year, .month], from: periodEnd)
        guard let firstDay = calendar.date(from: DateComponents(year: components.year, month: components.month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: firstDay) else {
            return []
        }
        // 周一 = 0 ... 周日 = 6
        let leadingPad = (calendar.component(.weekday, from: firstDay) + 5) % 7
        var flat: [MonthCell] = []
        flat.reserveCapacity(42)

        for index in 0..<leadingPad {
            flat.append(MonthCell(id: "lead-\(index)", date: nil, dayKey: nil, dayNumber: nil, isFuture: false))
        }
        for day in dayRange {
            guard let date = calendar.date(from: DateComponents(year: components.year, month: components.month, day: day)) else {
                continue
            }
            let key = DateText.day(date)
            flat.append(MonthCell(id: key, date: date, dayKey: key, dayNumber: day, isFuture: date > todayStart))
        }
        let remainder = flat.count % 7
        if remainder > 0 {
            for index in 0..<(7 - remainder) {
                flat.append(MonthCell(id: "trail-\(index)", date: nil, dayKey: nil, dayNumber: nil, isFuture: false))
            }
        }
        var rows: [MonthWeekRow] = []
        for (rowIndex, start) in stride(from: 0, to: flat.count, by: 7).enumerated() {
            let slice = Array(flat[start..<min(start + 7, flat.count)])
            let anchor = slice.compactMap(\.dayKey).first ?? "empty-\(rowIndex)"
            rows.append(MonthWeekRow(id: "week-\(anchor)", cells: slice))
        }
        return rows
    }

    // MARK: - 年度 / 全部横向周列网格

    private static func buildWeeks(days: [ProfitDay], range: ProfitRange, end periodEnd: Date) -> [WeekColumn] {
        let calendar = Calendar.chinaCalendar
        let today = calendar.startOfDay(for: periodEnd)
        let daysWithRecords = days.filter { $0.count > 0 }
        let firstDay = daysWithRecords.first?.date ?? DateText.day(today)
        let lastDay = daysWithRecords.last?.date ?? firstDay
        let startDay = range.startDay(firstDay: firstDay, lastDay: lastDay, now: today)
        let end = range == .all ? max(today, daysWithRecords.last?.day ?? today) : today
        guard let start = DateText.parse(startDay) else { return [] }

        let weekdayIndex = (calendar.component(.weekday, from: start) + 5) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -weekdayIndex, to: start) else { return [] }

        var rawColumns: [(mondayKey: String, dates: [Date?])] = []
        var cursor = gridStart
        while cursor <= end {
            let mondayKey = DateText.day(cursor)
            var column: [Date?] = []
            for _ in 0..<7 {
                column.append(cursor >= start && cursor <= end ? cursor : nil)
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            rawColumns.append((mondayKey: mondayKey, dates: column))
        }

        var result: [WeekColumn] = []
        result.reserveCapacity(rawColumns.count)
        var previousMonth = 0
        for (index, item) in rawColumns.enumerated() {
            let validDates = item.dates.compactMap { $0 }
            let label: String
            if let first = validDates.first {
                let month = calendar.component(.month, from: first)
                if index == 0 {
                    label = validDates.count >= 4 ? "\(month)月" : ""
                } else {
                    label = month == previousMonth ? "" : "\(month)月"
                }
                previousMonth = month
            } else {
                label = ""
            }
            result.append(WeekColumn(id: item.mondayKey, dates: item.dates, monthLabel: label))
        }
        return result
    }
}

// MARK: - 逐日收支方格图 / 月历热力图

/// 逐日收支方格图：
/// - 选「本月」时自动展开为 7 列带日期数字的月历热力格，更贴合直觉；
/// - 选「本年 / 全部」时采用放大格径的横向周列热力图，并附左侧星期轴与点按明细条。
struct ProfitHeatmap: View {
    let days: [ProfitDay]
    let range: ProfitRange

    private let model: HeatmapGridModel
    private let cell: CGFloat
    private let availableWidth: CGFloat

    private static let gapSize: CGFloat = 4
    private static let weekdayAxisWidth: CGFloat = 16
    private static let axisSpacing: CGFloat = 6
    private static let minCell: CGFloat = 15
    private static let maxCell: CGFloat = 22
    private static let monthGap: CGFloat = 6

    @State private var selectedDayKey: String?
    @State private var selectedWeekID: String?
    @Environment(\.colorScheme) private var colorScheme

    init(days: [ProfitDay], range: ProfitRange, end: Date, width: CGFloat) {
        self.days = days
        self.range = range
        self.availableWidth = max(width, 240)
        let model = HeatmapGridModel(days: days, range: range, end: end)
        self.model = model
        let gridWidth = max(width - Self.weekdayAxisWidth - Self.axisSpacing, 180)
        let columns = CGFloat(Swift.max(model.weeks.count, 1))
        let fitted = (gridWidth - Self.gapSize * (columns - 1)) / columns
        self.cell = Swift.min(Swift.max(fitted.rounded(.down), Self.minCell), Self.maxCell)
    }

    private var activeSelection: HeatmapGridModel.SelectionDetail? {
        if let key = selectedDayKey, let detail = model.dayDetail(for: key) {
            return detail
        }
        if let weekID = selectedWeekID,
           let column = model.weeks.first(where: { $0.id == weekID }) {
            return model.weekDetail(for: column)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            Group {
                if range == .month {
                    monthlyCalendarGrid
                } else {
                    yearlyHeatmapGrid
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("逐日收支方格图，共 \(model.byDay.count) 天有记录")
            .accessibilityIdentifier("home.heatmap")

            if let detail = activeSelection {
                selectionBar(detail)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.08), value: selectedDayKey)
        .animation(.spring(duration: 0.28, bounce: 0.08), value: selectedWeekID)
        .sensoryFeedback(.selection, trigger: selectedDayKey)
        .sensoryFeedback(.selection, trigger: selectedWeekID)
    }

    // MARK: - 顶部摘要 + 三档色阶图例

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            if model.summary.activeDays > 0 {
                Text("记录 \(model.summary.activeDays) 天 · \(model.summary.wonDays) 天有奖")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Text("这一段还没有已结算记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                toneScaleLegend(Palette.profit, "有奖")
                toneScaleLegend(Palette.loss, "未中")
            }
        }
    }

    private func toneScaleLegend(_ tint: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .scaledFont(10)
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(tint.opacity([0.28, 0.58, 0.96][level]))
                        .frame(width: 8, height: 8)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - 本月：7 列月历热力格

    private var monthCellHeight: CGFloat {
        let colWidth = (availableWidth - Self.monthGap * 6) / 7
        return Swift.min(Swift.max(colWidth.rounded(.down), 34), 44)
    }

    private var monthlyCalendarGrid: some View {
        VStack(spacing: Self.monthGap) {
            HStack(spacing: Self.monthGap) {
                ForEach(HeatmapGridModel.weekdayHeaders, id: \.self) { label in
                    Text(label)
                        .scaledFont(11, weight: .medium)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 1)

            ForEach(model.monthRows) { row in
                HStack(spacing: Self.monthGap) {
                    ForEach(row.cells) { item in
                        monthCellView(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func monthCellView(_ item: HeatmapGridModel.MonthCell) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        if let key = item.dayKey, let number = item.dayNumber {
            let day = model.byDay[key]
            let isSelected = selectedDayKey == key
            let level = day.map { model.level(for: $0) }
            let tint: Color? = day.map { HeatTone.isWin($0) ? Palette.profit : Palette.loss }

            Button {
                guard day != nil else {
                    selectedDayKey = nil
                    return
                }
                selectedWeekID = nil
                selectedDayKey = selectedDayKey == key ? nil : key
            } label: {
                ZStack {
                    if let tint, let level {
                        shape.fill(monthFillColor(tint: tint, level: level))
                    } else if item.isFuture {
                        shape.fill(Color.clear)
                    } else {
                        shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045))
                    }

                    VStack(spacing: 2) {
                        Text("\(number)")
                            .font(.system(.footnote, design: .rounded, weight: day != nil ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(monthTextColor(tint: tint, level: level, isFuture: item.isFuture))
                        if let day {
                            Circle()
                                .fill(level == 2 ? Color.white.opacity(0.85) : (HeatTone.isWin(day) ? Palette.profit : Palette.loss).opacity(0.75))
                                .frame(width: 4, height: 4)
                                .opacity(day.count > 1 ? 1 : 0.45)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: monthCellHeight)
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Color.primary.opacity(0.72), lineWidth: 1.8)
                    }
                }
            }
            .buttonStyle(.plain)
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: monthCellHeight)
        }
    }

    private func monthFillColor(tint: Color, level: Int) -> Color {
        switch level {
        case 0: tint.opacity(colorScheme == .dark ? 0.24 : 0.16)
        case 1: tint.opacity(colorScheme == .dark ? 0.48 : 0.36)
        default: tint.opacity(0.92)
        }
    }

    private func monthTextColor(tint: Color?, level: Int?, isFuture: Bool) -> Color {
        guard let tint, let level else {
            return isFuture ? Color.secondary.opacity(0.38) : Color.secondary
        }
        if level == 2 { return .white }
        if level == 1 { return .primary }
        return tint
    }

    // MARK: - 本年 / 全部：加大格径横向周列热力图 + 星期轴

    private var yearlyHeatmapGrid: some View {
        HStack(alignment: .top, spacing: Self.axisSpacing) {
            VStack(spacing: Self.gapSize) {
                ForEach(0..<7, id: \.self) { row in
                    let show = row == 0 || row == 2 || row == 4 || row == 6
                    Text(show ? HeatmapGridModel.weekdayHeaders[row] : "")
                        .scaledFont(10)
                        .foregroundStyle(.secondary)
                        .frame(width: Self.weekdayAxisWidth, height: cell, alignment: .trailing)
                }
                Text(" ")
                    .scaledFont(10)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Self.gapSize) {
                    ForEach(model.weeks) { column in
                        VStack(alignment: .leading, spacing: 5) {
                            VStack(spacing: Self.gapSize) {
                                ForEach(0..<column.dates.count, id: \.self) { row in
                                    yearCellView(date: column.dates[row], column: column)
                                }
                            }
                            .overlay {
                                if selectedWeekID == column.id && selectedDayKey == nil {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.42), lineWidth: 1.5)
                                        .padding(-2)
                                }
                            }

                            Text(column.monthLabel.isEmpty ? " " : column.monthLabel)
                                .scaledFont(10)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .frame(width: cell, alignment: .leading)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 2)
            }
            .defaultScrollAnchor(.trailing)
        }
    }

    @ViewBuilder
    private func yearCellView(date: Date?, column: HeatmapGridModel.WeekColumn) -> some View {
        let shape = RoundedRectangle(cornerRadius: cell >= 18 ? 4.5 : 3.5, style: .continuous)
        if let date {
            let key = DateText.day(date)
            let day = model.byDay[key]
            let isSelected = selectedDayKey == key
            shape
                .fill(day.map { heatFillColor(for: $0) } ?? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                .frame(width: cell, height: cell)
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Color.primary.opacity(0.8), lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle().inset(by: -2))
                .onTapGesture {
                    if day != nil {
                        selectedWeekID = nil
                        selectedDayKey = selectedDayKey == key ? nil : key
                    } else {
                        selectedDayKey = nil
                        selectedWeekID = selectedWeekID == column.id ? nil : column.id
                    }
                }
        } else {
            Color.clear.frame(width: cell, height: cell)
        }
    }

    private func heatFillColor(for day: ProfitDay) -> Color {
        let level = model.level(for: day)
        let tint = HeatTone.isWin(day) ? Palette.profit : Palette.loss
        return tint.opacity([0.36, 0.66, 0.96][level])
    }

    // MARK: - 底部点按明细条

    private func selectionBar(_ detail: HeatmapGridModel.SelectionDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(detail.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                if detail.count > 0 {
                    Text("\(detail.count) 注 · 中奖 \(detail.wonCount) 注")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text("这一周没有已结算记录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    selectedDayKey = nil
                    selectedWeekID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭明细")
            }

            if detail.count > 0 {
                HStack(spacing: 14) {
                    inlineMetric("投入", MoneyText.format(detail.cost), tint: Palette.chartSpending)
                    inlineMetric("奖金", MoneyText.format(detail.prize), tint: Palette.profit)
                    inlineMetric("净收支", MoneyText.format(detail.net), tint: Palette.profitColor(detail.net))
                }

                if !detail.games.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(detail.games.prefix(4)) { item in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(item.game.tint)
                                    .frame(width: 6, height: 6)
                                Text("\(item.game.label) \(MoneyText.format(item.cost))")
                                    .scaledFont(10, weight: .medium)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Palette.card, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceChip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func inlineMetric(_ title: String, _ value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}
