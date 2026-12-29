import SwiftUI

/// 往期开奖页内的客观号码频次与间隔统计视图。
struct DrawStatsView: View {
    let game: GameKey
    let draws: [Draw]
    let loadedYears: [Int]
    let nextYearToLoad: Int?
    let isLoadingOlder: Bool
    let onLoadOlder: () -> Void

    @State private var scope: DrawFrequencyStats.SampleScope = .recent30
    @State private var sortOrder: DrawStatSortOrder = .number
    @State private var expandedSections: Set<SectionKey> = []
    @State private var report: DrawFrequencyReport

    init(game: GameKey,
         draws: [Draw],
         loadedYears: [Int],
         nextYearToLoad: Int?,
         isLoadingOlder: Bool,
         onLoadOlder: @escaping () -> Void) {
        self.game = game
        self.draws = draws
        self.loadedYears = loadedYears
        self.nextYearToLoad = nextYearToLoad
        self.isLoadingOlder = isLoadingOlder
        self.onLoadOlder = onLoadOlder
        _report = State(initialValue: DrawFrequencyStats.build(
            game: game,
            draws: draws,
            limit: DrawFrequencyStats.SampleScope.recent30.limit
        ))
    }

    private var recomputeToken: String {
        "\(game.rawValue)-\(draws.count)-\(draws.first?.id ?? "")-\(scope.rawValue)"
    }

    private var needsMoreDraws: Bool {
        guard let limit = scope.limit else { return false }
        return draws.count < limit && nextYearToLoad != nil
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            scopeCard

            if report.isEmpty {
                Text("暂无足够开奖期次用于统计")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .contentCard(cornerRadius: 20)
            } else {
                overviewCard

                ForEach(report.sections) { sectionReport in
                    sectionCard(sectionReport)
                }

                DisclaimerNote(text: Disclaimer.stats, alignment: .center)
                    .padding(.top, 2)
            }
        }
        .task(id: recomputeToken) {
            report = DrawFrequencyStats.build(game: game, draws: draws, limit: scope.limit)
        }
    }

    // MARK: - 样本期数选择

    private var scopeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("统计样本", selection: $scope) {
                ForEach(DrawFrequencyStats.SampleScope.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Text("实际统计 \(report.sampleCount) 期"
                     + (report.latestExpect.isEmpty ? "" : "（\(report.earliestExpect) – \(report.latestExpect)）"))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                if let nextYear = nextYearToLoad, (needsMoreDraws || scope == .allLoaded) {
                    Button(action: onLoadOlder) {
                        if isLoadingOlder {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("加载 \(nextYear) 年")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .buttonStyle(SecondaryGlassButton(tint: game.tint))
                    .disabled(isLoadingOlder)
                }
            }
        }
        .contentCard(cornerRadius: 20)
    }

    // MARK: - 样本总体特征（奇偶 / 大小 / 主区均值和）

    private var overviewCard: some View {
        let primaryLabel = game.drawSections.first?.label ?? "主区"
        return VStack(alignment: .leading, spacing: 10) {
            Text("历史分布概览")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                metricBox("奇数占比", String(format: "%.0f%%", report.summary.oddRatio))
                metricBox("大号占比", String(format: "%.0f%%", report.summary.highRatio))
                metricBox("\(primaryLabel)均值和", String(format: "%.1f", report.summary.averageSum))
            }
        }
        .contentCard(cornerRadius: 20, game: game)
    }

    private func metricBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(.callout, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: - 单个号码区统计卡

    private func sectionCard(_ sectionReport: DrawSectionFrequency) -> some View {
        let isExpanded = expandedSections.contains(sectionReport.section.key)
            || sectionReport.numbers.count <= 16
        let allItems = sectionReport.sorted(by: sortOrder)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sectionReport.section.color.accentColor)
                        .frame(width: 8, height: 8)
                    Text(sectionReport.section.label)
                        .font(.headline)
                }
                Spacer(minLength: 8)
                Text("共 \(sectionReport.numbers.count) 个号码")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            highlightRow(title: "出现较多",
                         items: sectionReport.mostFrequent(),
                         isHot: true)

            highlightRow(title: "当前间隔较长",
                         items: sectionReport.longestGap(),
                         isHot: false)

            Divider()

            HStack {
                Text("全号码明细")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if isExpanded {
                    Picker("排序", selection: $sortOrder) {
                        ForEach(DrawStatSortOrder.allCases) { order in
                            Text(order.label).tag(order)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 174)
                } else {
                    Button {
                        withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
                            _ = expandedSections.insert(sectionReport.section.key)
                        }
                    } label: {
                        Label("展开全部 \(sectionReport.numbers.count) 个", systemImage: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sectionReport.section.color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isExpanded {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(allItems) { stat in
                        numberCell(stat,
                                   maxFreq: sectionReport.maxFrequency,
                                   color: sectionReport.section.color)
                    }
                }
            }
        }
        .contentCard(cornerRadius: 20)
    }

    private func highlightRow(title: String, items: [DrawNumberStat], isHot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            BallFlow(spacing: 10, lineSpacing: 8) {
                ForEach(items) { stat in
                    VStack(spacing: 4) {
                        BallView(value: stat.value,
                                 color: stat.color,
                                 size: 30,
                                 isHit: isHot,
                                 isDimmed: !isHot,
                                 padded: stat.padded)
                        Text(isHot ? "\(stat.frequency)次" : (stat.currentGap == 0 ? "上期出" : "隔\(stat.currentGap)期"))
                            .scaledFont(10, weight: .medium)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func numberCell(_ stat: DrawNumberStat, maxFreq: Int, color: BallColor) -> some View {
        let ratio = maxFreq > 0 ? Double(stat.frequency) / Double(maxFreq) : 0
        return VStack(spacing: 3) {
            Text(stat.formattedNumber())
                .font(.system(.footnote, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(ratio >= 0.72 ? color.accentColor : .primary)
            Text("\(stat.frequency)次")
                .scaledFont(10, weight: .medium)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(stat.currentGap == 0 ? "本期" : "隔\(stat.currentGap)")
                .scaledFont(9)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color.accentColor.opacity(0.04 + ratio * 0.12))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("号码 \(stat.formattedNumber())，出现 \(stat.frequency) 次，当前间隔 \(stat.currentGap) 期")
    }
}
