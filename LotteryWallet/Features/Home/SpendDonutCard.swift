import SwiftUI
import Charts

/// 首页「彩种投入分布」：圆角分离式环形图 + 可点选彩种明细，点入可看彩种统计详情。
struct SpendDonutCard: View {
    let items: [GameSpend]
    let total: Double
    let ticketCount: Int
    let winRate: Double
    let periodLabel: String
    let onOpenDetail: (GameKey?) -> Void

    @State private var selectedAngle: Double?
    @State private var highlightedGame: GameKey?
    @Environment(\.screenWidth) private var screenWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let rowLimit = 5

    private var visibleRows: [GameSpend] {
        items.count <= Self.rowLimit ? items : Array(items.prefix(Self.rowLimit - 1))
    }

    private var otherItems: [GameSpend] {
        items.count <= Self.rowLimit ? [] : Array(items.dropFirst(Self.rowLimit - 1))
    }

    private var otherCost: Double {
        otherItems.reduce(0) { $0 + $1.cost }
    }

    private var highlightedItem: GameSpend? {
        guard let highlightedGame else { return nil }
        return items.first { $0.game == highlightedGame }
    }

    private var stacksVertically: Bool {
        dynamicTypeSize.isAccessibilitySize || screenWidth < 340
    }

    private func share(_ cost: Double) -> Double {
        total > 0 ? cost / total : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if items.isEmpty {
                Text("这一段还没有记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else if stacksVertically {
                VStack(spacing: 14) {
                    donutView
                        .frame(width: 152, height: 152)
                    legendRows
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    donutView
                        .frame(width: 136, height: 136)
                    legendRows
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .contentCard(cornerRadius: 22)
        .onChange(of: selectedAngle) { _, angle in
            guard let angle,
                  let picked = SpendDonutSelection.game(at: angle, in: items) else { return }
            withAnimation(.spring(duration: 0.28, bounce: 0.14)) {
                highlightedGame = picked
            }
        }
        .onChange(of: items) { _, next in
            if let highlightedGame, !next.contains(where: { $0.game == highlightedGame }) {
                self.highlightedGame = nil
            }
        }
        .sensoryFeedback(.selection, trigger: highlightedGame)
    }

    // MARK: - 卡片头部

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("彩种投入分布")
                    .font(.headline)
                Text("\(periodLabel) · 本机记录 \(ticketCount) 注")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if ticketCount > 0 {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("中奖率")
                            .scaledFont(10, weight: .medium)
                            .foregroundStyle(.secondary)
                        Text(String(format: "%.0f%%", winRate))
                            .font(.system(.callout, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(winRate > 0 ? Palette.profit : .primary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("中奖率 \(String(format: "%.0f%%", winRate))")

                    Button {
                        onOpenDetail(highlightedGame)
                    } label: {
                        HStack(spacing: 3) {
                            Text("详情")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .glassPill(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle().inset(by: -4))
                    .accessibilityLabel("查看彩种详细统计")
                    .accessibilityIdentifier("home.spend.detail")
                }
            }
        }
    }

    // MARK: - 原生圆角环形图

    private var donutView: some View {
        ZStack {
            Chart(items) { item in
                let isSelected = highlightedGame == item.game
                SectorMark(
                    angle: .value("投入", item.cost),
                    innerRadius: .ratio(0.62),
                    outerRadius: isSelected ? .ratio(1.0) : .ratio(0.91),
                    angularInset: items.count > 1 ? 2.2 : 0
                )
                .cornerRadius(6)
                .foregroundStyle(by: .value("彩种", item.game.label))
                .opacity(highlightedGame == nil || isSelected ? 1.0 : 0.34)
            }
            .chartForegroundStyleScale(domain: items.map(\.game.label)) { label in
                items.first(where: { $0.game.label == label })?.game.tint ?? Color.accentColor
            }
            .chartLegend(.hidden)
            .chartAngleSelection(value: $selectedAngle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("彩种投入环形图")
            .accessibilityValue(donutAccessibilityValue)

            donutCenter
                .frame(width: 76, height: 76)
                .clipShape(Circle())
                .contentShape(Circle())
        }
    }

    private var donutCenter: some View {
        Button {
            onOpenDetail(highlightedItem?.game)
        } label: {
            VStack(spacing: 2) {
                if let item = highlightedItem {
                    Text(item.game.label)
                        .scaledFont(11, weight: .semibold)
                        .foregroundStyle(item.game.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(String(format: "%.0f%%", share(item.cost) * 100))
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text(MoneyText.compactYuan(item.cost))
                        .scaledFont(10, weight: .medium)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("总投入")
                        .scaledFont(10, weight: .medium)
                        .foregroundStyle(.secondary)
                    Text(MoneyText.compactYuan(total))
                        .font(.system(.callout, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                    Text("\(items.count) 个彩种")
                        .scaledFont(10)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(highlightedItem.map { "查看\($0.game.label)详细统计" } ?? "查看全部彩种统计")
    }

    private var donutAccessibilityValue: String {
        items.prefix(4).map { item in
            let pct = Int((share(item.cost) * 100).rounded())
            return "\(item.game.label) 占 \(pct)%（\(MoneyText.format(item.cost))）"
        }.joined(separator: "，")
    }

    // MARK: - 右侧可点选彩种明细

    private var legendRows: some View {
        VStack(spacing: 4) {
            ForEach(visibleRows) { item in
                let isSelected = highlightedGame == item.game
                Button {
                    onOpenDetail(item.game)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(item.game.tint)
                            .frame(width: 8, height: 8)
                        Text(item.game.label)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Spacer(minLength: 4)
                        Text(String(format: "%.0f%%", share(item.cost) * 100))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(MoneyText.compactYuan(item.cost))
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(minWidth: 46, alignment: .trailing)
                        Image(systemName: "chevron.right")
                            .scaledFont(9, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? item.game.tint.opacity(0.10) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.game.label)，\(item.count) 注，占 \(Int((share(item.cost) * 100).rounded()))%，投入 \(MoneyText.format(item.cost))")
                .accessibilityHint("点按查看该彩种详细统计")
            }

            if !otherItems.isEmpty {
                Button {
                    onOpenDetail(nil)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Color.secondary.opacity(0.5))
                            .frame(width: 8, height: 8)
                        Text("其他 \(otherItems.count) 个")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(String(format: "%.0f%%", share(otherCost) * 100))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(MoneyText.compactYuan(otherCost))
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(minWidth: 46, alignment: .trailing)
                        Image(systemName: "chevron.right")
                            .scaledFont(9, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
