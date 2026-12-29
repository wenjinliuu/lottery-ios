import SwiftUI

/// 首页「彩种投入分布」点进后的详情页路由。
enum StatsDetailRoute: Hashable, Identifiable {
    case all
    case game(GameKey)

    var id: String {
        switch self {
        case .all: "all"
        case .game(let key): key.rawValue
        }
    }

    var game: GameKey? {
        switch self {
        case .all: nil
        case .game(let key): key
        }
    }
}

/// 彩种统计详情页：按「全部 / 单彩种」与时间区间查看核心收支、月度构成、票型分布与个人号码记录。
struct GameStatsDetailView: View {
    let snapshots: [GameRecordSnapshot]
    let periodEnd: Date
    let initialPeriodLabel: String
    let initialRange: ProfitRange

    @State private var selectedGame: GameKey?
    @State private var range: ProfitRange
    @State private var hasChangedRange = false
    @State private var numberMode: PersonalNumberMode = .hit
    @State private var report: GameDetailReport

    private let availableGames: [GameKey]

    enum PersonalNumberMode: String, CaseIterable, Identifiable {
        case hit = "hit"
        case picked = "picked"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .hit: "命中最多"
            case .picked: "最常记录"
            }
        }
    }

    init(snapshots: [GameRecordSnapshot],
         initialGame: GameKey?,
         initialRange: ProfitRange,
         periodEnd: Date,
         periodLabel: String) {
        self.snapshots = snapshots
        self.initialRange = initialRange
        self.periodEnd = periodEnd
        self.initialPeriodLabel = periodLabel
        let normalizedRange = HomeRangePreference.normalize(initialRange)
        let games = GameStatsBuilder.recordedGames(in: snapshots)
        self.availableGames = games
        _selectedGame = State(initialValue: initialGame)
        _range = State(initialValue: normalizedRange)
        _report = State(initialValue: GameStatsBuilder.build(
            snapshots: snapshots,
            game: initialGame,
            range: normalizedRange,
            now: periodEnd
        ))
    }

    private var activePeriodLabel: String {
        if !hasChangedRange && range == HomeRangePreference.normalize(initialRange) {
            return initialPeriodLabel
        }
        return range.label
    }

    private var effectiveNow: Date {
        hasChangedRange ? AppClock.now : periodEnd
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filterHeader

                if report.isEmpty {
                    emptyCard
                } else {
                    summaryCard

                    if !report.series.isEmpty {
                        trendCard
                    }

                    if selectedGame == nil, report.byGame.count > 1 {
                        gamesComparisonCard
                    }

                    if !report.shapes.isEmpty {
                        shapeBreakdownCard
                    }

                    if selectedGame != nil, !report.numberSections.isEmpty {
                        personalNumbersCard
                    }

                    DisclaimerNote(text: Disclaimer.stats, alignment: .center)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(Palette.canvas)
        .navigationTitle(selectedGame.map { "\($0.label)统计" } ?? "彩种统计")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedGame) { _, _ in recompute() }
        .onChange(of: range) { _, _ in recompute() }
        .sensoryFeedback(.selection, trigger: selectedGame)
        .sensoryFeedback(.selection, trigger: range)
    }

    private func recompute() {
        withAnimation(.easeOut(duration: 0.2)) {
            report = GameStatsBuilder.build(
                snapshots: snapshots,
                game: selectedGame,
                range: range,
                now: effectiveNow
            )
        }
    }

    // MARK: - 筛选条（时间区间 + 彩种芯片）

    private var filterHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("统计范围 · \(activePeriodLabel)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Picker("统计区间", selection: Binding(
                    get: { range },
                    set: { next in
                        hasChangedRange = true
                        range = next
                    }
                )) {
                    Text("本月").tag(ProfitRange.month)
                    Text("本年").tag(ProfitRange.year)
                    Text("全部").tag(ProfitRange.all)
                }
                .pickerStyle(.segmented)
                .frame(width: 176)
            }

            if !availableGames.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            gameChip(title: "全部彩种", tint: nil, onTint: .primary, stroke: .clear, isSelected: selectedGame == nil) {
                                selectedGame = nil
                            }
                            ForEach(availableGames) { game in
                                gameChip(title: game.label,
                                         tint: game.tint,
                                         onTint: game.onTint,
                                         stroke: game.accent.solidStroke,
                                         isSelected: selectedGame == game) {
                                    selectedGame = game
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func gameChip(title: String,
                          tint: Color?,
                          onTint: Color,
                          stroke: Color,
                          isSelected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? (tint != nil ? onTint : Palette.canvas) : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(
                    isSelected
                        ? GlassStyle.prominent(tint: tint ?? Color.primary, interactive: true)
                        : GlassStyle.pill(tint: nil, interactive: true),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(isSelected ? stroke : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - 核心收支总览卡

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("累计净收支")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(MoneyText.grouped(report.net))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("元")
                            .font(.system(.headline, design: .rounded, weight: .semibold))
                    }
                    .foregroundStyle(Palette.profitColor(report.net))
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("记录注数")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(report.ticketCount) 注")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    kpiCell("累计投入", MoneyText.format(report.cost), tint: Palette.chartSpending)
                    kpiCell("累计奖金", MoneyText.format(report.prize), tint: Palette.profit)
                    kpiCell("返奖率", report.cost > 0 ? String(format: "%.0f%%", report.returnRate) : "—",
                            tint: report.prize > 0 ? Palette.profit : .secondary)
                }
                GridRow {
                    kpiCell("中奖率", report.settledCount > 0 ? String(format: "%.0f%%", report.winRate) : "—",
                            tint: report.winRate > 0 ? Palette.profit : .secondary)
                    kpiCell("公益金", MoneyText.format(report.welfare), tint: Palette.warning)
                    kpiCell("已结算", "\(report.settledCount) 注", tint: .primary)
                }
            }
        }
        .modifier(OptionalGameCardStyle(game: selectedGame))
    }

    private func kpiCell(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 月度收支构成 / 累计趋势

    private var trendCard: some View {
        let usesMonthly = report.series.months.count >= 2
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(usesMonthly ? "月度收支构成" : "累计收支趋势")
                        .font(.headline)
                    Text(usesMonthly ? "柱高为当月投入，含奖金、公益金与其余" : "按住图表左右滑动查看当日金额")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }

            ProfitFlowChart(series: report.series, mode: usesMonthly ? .monthly : .cumulative)

            if usesMonthly {
                HStack(spacing: 14) {
                    legendDot(Palette.profit, "奖金")
                    legendDot(Palette.warning, "公益金")
                    legendDot(Palette.missDeep, "其余")
                }
                .padding(.top, 2)
            }
        }
        .contentCard(cornerRadius: 22)
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 全部彩种横向对比

    private var gamesComparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("各彩种表现对比")
                .font(.headline)

            VStack(spacing: 10) {
                ForEach(report.byGame) { item in
                    let rate = report.gameWinRates[item.game] ?? 0
                    Button {
                        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                            selectedGame = item.game
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(item.game.tint)
                                    .frame(width: 9, height: 9)
                                Text(item.game.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(item.count) 注")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text(MoneyText.format(item.net))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.profitColor(item.net))
                                Image(systemName: "chevron.right")
                                    .scaledFont(10, weight: .semibold)
                                    .foregroundStyle(.tertiary)
                            }

                            HStack(spacing: 12) {
                                Text("投入 \(MoneyText.format(item.cost))")
                                Text("奖金 \(MoneyText.format(item.prize))")
                                Spacer(minLength: 4)
                                Text(String(format: "中奖率 %.0f%%", rate))
                            }
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Palette.surfaceChip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .contentCard(cornerRadius: 22)
    }

    // MARK: - 票型分布（单式 / 复式 / 胆拖）

    private var shapeBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("票型构成")
                .font(.headline)

            VStack(spacing: 10) {
                ForEach(report.shapes) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(item.shape.label)
                                .font(.subheadline.weight(.semibold))
                            Text("\(item.count) 注 · 占 \(Int((item.share * 100).rounded()))%")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            Text(MoneyText.format(item.cost))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }

                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.06))
                                Capsule()
                                    .fill((selectedGame?.tint ?? Palette.chartSpending).opacity(0.82))
                                    .frame(width: max(proxy.size.width * item.share, 6))
                            }
                        }
                        .frame(height: 6)

                        HStack(spacing: 12) {
                            Text("奖金 \(MoneyText.format(item.prize))")
                            Text("净收支 \(MoneyText.format(item.net))")
                                .foregroundStyle(Palette.profitColor(item.net))
                            Spacer(minLength: 4)
                            if item.settledCount > 0 {
                                Text(String(format: "中奖率 %.0f%%", item.winRate))
                            }
                        }
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .contentCard(cornerRadius: 22)
    }

    // MARK: - 个人高频与命中号码

    private var personalNumbersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("我的号码记录")
                        .font(.headline)
                    Text("基于本机已保存的个人记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Picker("排序方式", selection: $numberMode) {
                    ForEach(PersonalNumberMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 146)
            }

            VStack(alignment: .leading, spacing: 14) {
                ForEach(report.numberSections) { group in
                    let items = numberMode == .hit ? group.topHit : group.topPicked
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(group.section.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(group.section.color.accentColor)
                            Spacer(minLength: 6)
                            Text(numberMode == .hit
                                 ? "累计命中 \(group.totalHits) 次"
                                 : "累计记录 \(group.totalPicked) 次")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        if items.isEmpty {
                            Text("当前区间内还没有已命中的\(group.section.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            BallFlow(spacing: 10, lineSpacing: 10) {
                                ForEach(items) { stat in
                                    VStack(spacing: 4) {
                                        BallView(value: stat.value,
                                                 color: stat.color,
                                                 size: 32,
                                                 isHit: numberMode == .hit,
                                                 padded: stat.padded)
                                        Text("×\(numberMode == .hit ? stat.hitCount : stat.pickedCount)")
                                            .scaledFont(10, weight: .semibold)
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                }
            }
        }
        .contentCard(cornerRadius: 22)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.pie")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("这一段还没有对应记录")
                .font(.subheadline.weight(.medium))
            Text("换一个时间范围或彩种试试")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .contentCard(cornerRadius: 22)
    }
}

private struct OptionalGameCardStyle: ViewModifier {
    let game: GameKey?

    func body(content: Content) -> some View {
        if let game {
            content.contentCard(cornerRadius: 22, game: game)
        } else {
            content.contentCard(cornerRadius: 22)
        }
    }
}
