import SwiftUI

/// 开奖卡片上的奖级行。
///
/// 首页那张轮播卡和「往期开奖」里的每一行本来各画各的：首页画两档奖级
/// （带奖杯、注数、单注奖金），往期只有干巴巴一行「一等奖 N 注」。
/// 同一份开奖数据在两个页面上长得不一样，用户翻到往期会以为信息丢了。
/// 抽到这里之后两边都走同一套排版和同一套挑选规则（`PrizeRanking.topTwo`）。
struct DrawPrizeLines: View {
    let game: GameKey
    let draw: Draw?

    /// 要列的奖级。
    ///
    /// 快乐8 的奖级表是「选十中十、选十中九…」几十行，「一等奖」这个概念在它
    /// 身上不成立，所以排序第一依据是**单注奖金**而不是表里的行序。
    private var prizes: [PrizeEntry] {
        let drawnDigits: [Int] = {
            guard let values = draw?.drawValues else { return [] }
            if !values[.nums].isEmpty { return values[.nums] }
            return values[.nums3]
        }()
        return PrizeRanking.topTwo(of: draw?.prizeList ?? [],
                                   game: game,
                                   digits: drawnDigits)
    }

    var body: some View {
        if !prizes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(prizes.enumerated()), id: \.offset) { rank, entry in
                    line(entry, rank: rank)
                }
            }
        }
    }

    /// 一个奖级一行。奖金后面不跟「/注」—— 奖级本来就是按注计的，
    /// 那两个字每行都重复一遍，纯占地方。
    private func line(_ entry: PrizeEntry, rank: Int) -> some View {
        HStack(spacing: 6) {
            // 快乐8 没有「一等奖」这个名字，用排名区分：金额最高的那行挂奖杯；
            // 福彩3D / 排列3 以直选（单选）为最高档奖级。
            Image(systemName: isTopPrize(entry, rank: rank) ? "trophy.fill" : "rosette")
                .scaledFont(10)
                .foregroundStyle(game.tint)
            Text(lineCaption(entry))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if entry.amount > 0 {
                Text(MoneyText.compactYuan(entry.amount))
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(game.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func lineCaption(_ entry: PrizeEntry) -> String {
        Self.lineCaption(for: entry, game: game)
    }

    /// 奖级左侧说明：有中奖注数时附注数；3D / 排列3 若数据源未提供注数，
    /// 直接展示奖级名（直选 / 组三 / 组六），不再拼「固定奖」。
    static func lineCaption(for entry: PrizeEntry, game: GameKey) -> String {
        let label = prizeLabel(for: entry, game: game)
        if entry.winningCount > 0 {
            return "\(label) \(entry.winningCount) 注"
        }
        if game == .fc3d || game == .pl3 {
            return label
        }
        return "\(label) 0 注"
    }

    private func isTopPrize(_ entry: PrizeEntry, rank: Int) -> Bool {
        if game == .k8 { return rank == 0 }
        if game == .fc3d || game == .pl3 {
            return entry.prizeName.contains("直选") || entry.prizeName.contains("单选")
        }
        return entry.prizeName.contains("一等奖")
    }

    /// 快乐8 的奖级名照抄票面；福彩3D / 排列3 统一归整为「直选 / 组三 / 组六」；
    /// 其余彩种收成「一等奖 / 二等奖」。
    static func prizeLabel(for entry: PrizeEntry, game: GameKey) -> String {
        if game == .k8 {
            return Self.chineseHits(in: entry.prizeName)
        }
        if game == .fc3d || game == .pl3 {
            let name = entry.prizeName
            if name.contains("直选") || name.contains("单选") { return "直选" }
            if name.contains("组三") || name.contains("组选3") || name.contains("组选三") { return "组三" }
            if name.contains("组六") || name.contains("组选6") || name.contains("组选六") { return "组六" }
            return name
        }
        return entry.prizeName.contains("一等奖") ? "一等奖" : "二等奖"
    }

    /// 把奖级名里「中」后面的阿拉伯数字换成中文。
    ///
    /// 数据源两种写法都出现过（「选十中10」「选10中10」），所以「选」后面的
    /// 数字也一并归一，最终统一成「选十中十」。
    static func chineseHits(in name: String) -> String {
        var result = ""
        var index = name.startIndex
        while index < name.endIndex {
            let character = name[index]
            result.append(character)
            guard character == "中" || character == "选" else {
                index = name.index(after: index)
                continue
            }
            var cursor = name.index(after: index)
            var digits = ""
            while cursor < name.endIndex, name[cursor].isNumber {
                digits.append(name[cursor])
                cursor = name.index(after: cursor)
            }
            if let value = Int(digits), (0...10).contains(value) {
                result.append(ChineseNumber.text(value))
                index = cursor
            } else {
                index = name.index(after: index)
            }
        }
        return result
    }
}
