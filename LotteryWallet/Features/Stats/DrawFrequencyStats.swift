import Foundation

/// 历史公开开奖数据的纯客观频次与间隔统计（端侧实时计算，不涉及任何预测或选号建议）。
struct DrawNumberStat: Identifiable, Equatable, Sendable {
    let value: Int
    /// 样本期内该号码累计出现次数（数字型同一期出现重复数字时按实际出现次数累计）。
    let frequency: Int
    /// 样本期内包含该号码的期数。
    let drawHits: Int
    /// 距离最新一期已连续多少期未出现；0 表示最新一期刚刚开出；等于 sampleCount 表示整个样本期未出现。
    let currentGap: Int
    /// 样本期内最大连续未出现期数。
    let maxGap: Int
    let color: BallColor
    let padded: Bool

    var id: Int { value }

    func formattedNumber() -> String {
        padded && value < 10 ? String(format: "%02d", value) : String(value)
    }
}

struct DrawSectionFrequency: Identifiable, Equatable, Sendable {
    let section: GameSection
    let numbers: [DrawNumberStat]
    let maxFrequency: Int
    let maxCurrentGap: Int

    var id: SectionKey { section.key }

    /// 较小的号码域（如 0–9、1–12）最多展示 4 颗，避免「出现较多」与「间隔较长」重叠铺满全集。
    var defaultHighlightLimit: Int {
        section.range.count <= 12 ? 4 : 6
    }

    func mostFrequent(limit: Int? = nil) -> [DrawNumberStat] {
        let count = limit ?? defaultHighlightLimit
        return Array(numbers.sorted {
            if $0.frequency != $1.frequency { return $0.frequency > $1.frequency }
            if $0.currentGap != $1.currentGap { return $0.currentGap < $1.currentGap }
            return $0.value < $1.value
        }.prefix(count))
    }

    func longestGap(limit: Int? = nil) -> [DrawNumberStat] {
        let count = limit ?? defaultHighlightLimit
        return Array(numbers.sorted {
            if $0.currentGap != $1.currentGap { return $0.currentGap > $1.currentGap }
            if $0.frequency != $1.frequency { return $0.frequency < $1.frequency }
            return $0.value < $1.value
        }.prefix(count))
    }

    func sorted(by order: DrawStatSortOrder) -> [DrawNumberStat] {
        switch order {
        case .number:
            return numbers
        case .frequency:
            return numbers.sorted {
                if $0.frequency != $1.frequency { return $0.frequency > $1.frequency }
                return $0.value < $1.value
            }
        case .gap:
            return numbers.sorted {
                if $0.currentGap != $1.currentGap { return $0.currentGap > $1.currentGap }
                return $0.value < $1.value
            }
        }
    }
}

enum DrawStatSortOrder: String, CaseIterable, Identifiable, Sendable {
    case number
    case frequency
    case gap

    var id: String { rawValue }

    var label: String {
        switch self {
        case .number: "按号序"
        case .frequency: "按频次"
        case .gap: "按间隔"
        }
    }
}

struct DrawSampleSummary: Equatable, Sendable {
    let averageSum: Double
    /// 奇数占比（0...100）
    let oddRatio: Double
    /// 大号占比（0...100，按号码域中线平分）
    let highRatio: Double
}

struct DrawFrequencyReport: Equatable, Sendable {
    let game: GameKey
    let sampleCount: Int
    let latestExpect: String
    let earliestExpect: String
    let sections: [DrawSectionFrequency]
    let summary: DrawSampleSummary

    var isEmpty: Bool { sampleCount == 0 }
}

enum DrawFrequencyStats {

    enum SampleScope: Int, CaseIterable, Identifiable, Sendable {
        case recent30 = 30
        case recent50 = 50
        case recent100 = 100
        case allLoaded = 0

        var id: Int { rawValue }

        var limit: Int? { rawValue == 0 ? nil : rawValue }

        var label: String {
            switch self {
            case .recent30: "近 30 期"
            case .recent50: "近 50 期"
            case .recent100: "近 100 期"
            case .allLoaded: "已加载全部"
            }
        }
    }

    static func build(game: GameKey, draws: [Draw], limit: Int? = nil) -> DrawFrequencyReport {
        let sorted = draws
            .filter { $0.gameKey == game }
            .sorted { lhs, rhs in
                if lhs.openDate != rhs.openDate { return lhs.openDate > rhs.openDate }
                return lhs.expect > rhs.expect
            }
        let sample = limit.map { Array(sorted.prefix(max($0, 0))) } ?? sorted
        guard !sample.isEmpty else {
            return DrawFrequencyReport(
                game: game,
                sampleCount: 0,
                latestExpect: "",
                earliestExpect: "",
                sections: [],
                summary: DrawSampleSummary(averageSum: 0, oddRatio: 0, highRatio: 0)
            )
        }

        let sections = game.drawSections.map { buildSection($0, sample: sample) }
        let summary = buildSummary(game: game, sample: sample)

        return DrawFrequencyReport(
            game: game,
            sampleCount: sample.count,
            latestExpect: sample.first?.expect ?? "",
            earliestExpect: sample.last?.expect ?? "",
            sections: sections,
            summary: summary
        )
    }

    private static func buildSection(_ section: GameSection, sample: [Draw]) -> DrawSectionFrequency {
        var frequency: [Int: Int] = [:]
        var drawHits: [Int: Int] = [:]
        var hitIndices: [Int: [Int]] = [:]

        for (index, draw) in sample.enumerated() {
            let valid = draw.drawValues[section.key].filter { section.range.contains($0) }
            for value in valid {
                frequency[value, default: 0] += 1
            }
            for unique in Set(valid) {
                drawHits[unique, default: 0] += 1
                hitIndices[unique, default: []].append(index)
            }
        }

        var items: [DrawNumberStat] = []
        items.reserveCapacity(section.range.count)
        var maxFreq = 0
        var maxCurrentGap = 0

        for value in section.range {
            let freq = frequency[value, default: 0]
            let hits = drawHits[value, default: 0]
            let indices = hitIndices[value] ?? []
            let currentGap: Int
            let maxGap: Int
            if indices.isEmpty {
                currentGap = sample.count
                maxGap = sample.count
            } else {
                currentGap = indices[0]
                var longest = indices[0]
                for step in 1..<indices.count {
                    longest = max(longest, indices[step] - indices[step - 1] - 1)
                }
                if let last = indices.last {
                    longest = max(longest, sample.count - 1 - last)
                }
                maxGap = longest
            }
            maxFreq = max(maxFreq, freq)
            maxCurrentGap = max(maxCurrentGap, currentGap)
            items.append(DrawNumberStat(
                value: value,
                frequency: freq,
                drawHits: hits,
                currentGap: currentGap,
                maxGap: maxGap,
                color: section.color,
                padded: section.padsNumbers
            ))
        }

        return DrawSectionFrequency(
            section: section,
            numbers: items,
            maxFrequency: maxFreq,
            maxCurrentGap: maxCurrentGap
        )
    }

    private static func buildSummary(game: GameKey, sample: [Draw]) -> DrawSampleSummary {
        guard let primary = game.drawSections.first else {
            return DrawSampleSummary(averageSum: 0, oddRatio: 0, highRatio: 0)
        }
        let midpoint = primary.range.lowerBound + primary.range.count / 2
        var sumTotal = 0.0
        var countedDraws = 0
        var totalNumbers = 0
        var oddCount = 0
        var highCount = 0

        for draw in sample {
            let valid = draw.drawValues[primary.key].filter { primary.range.contains($0) }
            guard !valid.isEmpty else { continue }
            countedDraws += 1
            for number in valid {
                sumTotal += Double(number)
                totalNumbers += 1
                if number % 2 != 0 { oddCount += 1 }
                if number >= midpoint { highCount += 1 }
            }
        }

        return DrawSampleSummary(
            averageSum: countedDraws > 0 ? sumTotal / Double(countedDraws) : 0,
            oddRatio: totalNumbers > 0 ? Double(oddCount) / Double(totalNumbers) * 100 : 0,
            highRatio: totalNumbers > 0 ? Double(highCount) / Double(totalNumbers) * 100 : 0
        )
    }
}
