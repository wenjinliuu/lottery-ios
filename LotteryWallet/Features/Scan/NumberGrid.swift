import Foundation
import CoreGraphics

/// 配准后的号码区里的**网格**。
///
/// 这是阶段 2 的核心，也是整条流水线一直缺的那一环。
///
/// 以前的做法是「从识别结果里估几何」：先让 Vision 认出一堆字符，再按字符
/// 坐标去估列距行距。这就是所有错位的根 —— 认得越差，估得越偏；估得越偏，
/// 认得越差。七星彩的特别号丢十位、排列5 把票底流水号读成一注，都是这么来的。
///
/// 现在反过来：**先有格子，再去认**。格子是在配准后的标准矩形里划的，
/// 位置来自票面自己印的墨迹（行投影 × 列投影），和识别结果无关。
/// 划好之后每一格单独裁出来认，认不出就是问号 —— 这一格在票面上的位置
/// 始终说得清楚，硬约束一就是这么落地的。
///
/// 坐标一律是**标准矩形里的 0–1**（配准之后，左上原点）。
struct NumberGrid: Equatable {
    /// 每一注占的纵向区间。
    let rows: [ClosedRange<CGFloat>]
    /// 每一位占的横向区间。
    let columns: [ClosedRange<CGFloat>]

    /// 第 `row` 注第 `column` 位那一格。
    func cell(row: Int, column: Int) -> CGRect? {
        guard rows.indices.contains(row), columns.indices.contains(column) else { return nil }
        let x = columns[column]
        let y = rows[row]
        return CGRect(x: x.lowerBound, y: y.lowerBound,
                      width: x.upperBound - x.lowerBound,
                      height: y.upperBound - y.lowerBound)
    }

    // MARK: - 划格子

    /// 一条候选行：它的纵向区间，和它横向被切成的那几段墨。
    struct Candidate: Equatable {
        var band: ClosedRange<Int>
        var segments: [ClosedRange<Int>]

        var centers: [Double] {
            segments.map { Double($0.lowerBound + $0.upperBound) / 2 }
        }
    }

    /// 挨得很近的两段合成一段 —— 那是**同一个号码的两位数字**。
    ///
    /// 判据是「间隙不到 0.75 个字宽就是同一个号码」。这个界不是拍的，
    /// 是把实测间隙都按 ÷ 字宽 折算之后，卡在**该合**和**不该合**中间：
    ///
    /// | 该合（号码里的两位之间） | | 不该合 | |
    /// |---|---|---|---|
    /// | 七星彩 `13` | 14 ÷ 21 = **0.67** | 大乐透 `①` → 第一个号码 | 11 ÷ 13 = **0.85** |
    /// | 大乐透 `12` | 3 ÷ 13 = 0.23 | 双色球 号码之间（列距 51、两位数宽 36） | 15 ÷ 18 = **0.83** |
    /// | 双色球 | ≈ 0.15 | 大乐透 号码之间 | 17 ÷ 13 = 1.36 |
    /// | | | 七星彩 号码之间 | 55 ÷ 21 = 2.62 |
    ///
    /// 两侧最紧的是 0.67 和 0.83，取几何中点 0.75，两头各留 12% 的余量。
    ///
    /// 上一版的界是 1.0 个字宽 —— 七星彩和大乐透够用，但**双色球会整行合成一段**
    /// （号码之间只空 0.83 个字宽），大乐透的注序号也会粘到第一个号码上。
    ///
    /// 不合的话，两位数会占掉两段，整行段数多出来、和别的行对不齐，
    /// 那一注就被判掉了。
    static func merging(_ segments: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
        guard segments.count > 1 else { return segments }
        let widths = segments.map { Double($0.upperBound - $0.lowerBound + 1) }
        let glyph = Swift.max(median(widths), 2) * 0.75
        var out: [ClosedRange<Int>] = [segments[0]]
        for segment in segments.dropFirst() {
            let previous = out[out.count - 1]
            if Double(segment.lowerBound - previous.upperBound) <= glyph {
                out[out.count - 1] = previous.lowerBound...segment.upperBound
            } else {
                out.append(segment)
            }
        }
        return out
    }

    /// 把配准后的号码区切成一条条候选行。
    ///
    /// 行的墨量下限取号码区宽度的 5% —— 和 `measure.py` 量行距时用的是同一个数。
    ///
    /// 段数允许**比号码位数多两列**：票面上号码左边常常还杵着注序号
    /// （`①②③` / `组六:`），右边还杵着倍数 `(N)`。它们该不该算，
    /// 由 `window` 按实测的列距和字宽规律去判，不在这里瞎猜。
    static func candidates(in mask: InkMask,
                           within span: ClosedRange<Int>,
                           columns: Int) -> [Candidate] {
        guard mask.height > 0, span.lowerBound <= span.upperBound else { return [] }
        let width = Double(span.upperBound - span.lowerBound + 1)
        let profile = mask.rowProfile(rows: 0...(mask.height - 1), columns: span)
        func extract(above threshold: Double) -> [Candidate] {
            var found: [Candidate] = []
            for band in InkMask.runs(profile, above: threshold) {
                // 一两个像素高的是噪点，不是一行字
                guard band.upperBound - band.lowerBound + 1 >= 3 else { continue }
                let runs = InkMask.runs(mask.columnProfile(rows: band, columns: span), above: 0)
                let segments = merging(runs.map {
                    (span.lowerBound + $0.lowerBound)...(span.lowerBound + $0.upperBound)
                })
                // 上限给得宽：票面上号码左右还杵着注序号、玩法标签、倍数，
                // 而中文标签常常被切成好几段（`组` 是 纟+且 两段，`六` 还能再拆）。
                // 卡得紧的话整行被判掉 —— 实测福彩 3D 每行切出 11 段，
                // 卡在 5 段就是「候选行 0 条」，一注都读不出来。
                // 该留哪几列交给 `window` 按列距规律去挑，不在这里瞎砍。
                guard segments.count <= columns + 8,
                      segments.count >= Swift.max(1, columns - 2) else { continue }
                found.append(Candidate(band: band, segments: segments))
            }
            return found
        }
        let primary = extract(above: width * 0.05)
        if !primary.isEmpty || columns > 3 { return primary }
        // 排列3/3D 单注只有 3 个细笔画数字（如 `1 1 5`），横向总墨量常仅占 2%–4%，
        // 5% 下限会把整行漏掉；仅在主阈值完全找不到候选行时放宽到 1.5%。
        return extract(above: width * 0.015)
    }

    /// 每一条墨迹带切出了几段 —— **不过任何筛子**，只给调试图看。
    ///
    /// `candidates` 会按段数上下限把行筛掉，筛完是 0 条时调试图只能说
    /// 「候选行 0 条」，看不出是压根没切出带来、还是段数卡在了上限外面。
    /// 福彩 3D 那一轮就卡在这儿：真机报 0 条，而实际上每行切了 11 段，
    /// 只是撞上了当时 `columns + 2` 的上限。把原始段数摊开就不用再猜。
    static func bandShapes(in mask: InkMask, within span: ClosedRange<Int>) -> [Int] {
        guard mask.height > 0, span.lowerBound <= span.upperBound else { return [] }
        let width = Double(span.upperBound - span.lowerBound + 1)
        let profile = mask.rowProfile(rows: 0...(mask.height - 1), columns: span)
        return InkMask.runs(profile, above: width * 0.05).compactMap { band in
            guard band.upperBound - band.lowerBound + 1 >= 3 else { return nil }
            let runs = InkMask.runs(mask.columnProfile(rows: band, columns: span), above: 0)
            return merging(runs.map {
                (span.lowerBound + $0.lowerBound)...(span.lowerBound + $0.upperBound)
            }).count
        }
    }

    /// 从候选行里挑出**真正的投注行**。
    ///
    /// 判据是「互相对得齐」：一张票上的几注是印成矩阵的，每一位都在同一列上。
    /// 而「单式票 / 1倍 / 合计10元」那一行、「感谢您为公益事业贡献」那一行，
    /// 段数可能凑巧落在范围里，但它们的段**落不到同一列上**。
    ///
    /// 取对得齐的最大的那一组。只有一行时要求段数正好齐 ——
    /// 一张票只有一注是常见的（排列3/5 经常打一注），不能因此判掉。
    static func betRows(_ candidates: [Candidate], columns: Int) -> [Candidate] {
        guard !candidates.isEmpty else { return [] }
        var best: [Candidate] = []
        for seed in candidates {
            let group = candidates.filter { aligned($0, seed) }
            if group.count > best.count { best = group }
        }
        if best.count >= 2 { return best.sorted { $0.band.lowerBound < $1.band.lowerBound } }
        // 只剩一行的话，它必须是完整的一注
        return candidates.filter { $0.segments.count == columns }
    }

    /// 两行的段**是不是落在同一批列上**。
    ///
    /// 容差取这一行自己的中位段宽 —— 票面上的字有多宽，容差就有多宽。
    /// 用固定比例的话，字小的票太松、字大的票太紧。
    static func aligned(_ a: Candidate, _ b: Candidate) -> Bool {
        guard a.segments.count == b.segments.count, !a.segments.isEmpty else { return false }
        let widths = (a.segments + b.segments).map { Double($0.upperBound - $0.lowerBound + 1) }
        let tolerance = Swift.max(median(widths), 2)
        return zip(a.centers, b.centers).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// 把对齐的那几行合成列位：每一列取各行的中位数。
    ///
    /// 取中位数而不是并集：某一行的某一位印得糊、粘上了旁边的笔画时，
    /// 并集会被它拽宽，中位数不会。
    static func columnRanges(_ rows: [Candidate]) -> [ClosedRange<Int>]? {
        guard let count = rows.first?.segments.count, count > 0,
              rows.allSatisfy({ $0.segments.count == count }) else { return nil }
        var ranges: [ClosedRange<Int>] = []
        for index in 0..<count {
            let lows = rows.map { Double($0.segments[index].lowerBound) }
            let highs = rows.map { Double($0.segments[index].upperBound) }
            let low = Int(median(lows).rounded())
            let high = Int(median(highs).rounded())
            guard high >= low else { return nil }
            ranges.append(low...high)
        }
        return ranges
    }

    /// 从多切出来的那些列里，挑出真正的号码矩阵：**每一组挑一段连续的**。
    ///
    /// 票面上的号码不是一路等距印到底的。七星彩的特别号离前六位 1.58 个列距；
    /// 大乐透的后区离前区 2.34 个列距，中间还印着一个 `+`；双色球的蓝球
    /// 同样和红球隔开。`DigitTicketLayout.groups` 把这件事写成了规则，
    /// 这里按规则去挑：**组内等距，组与组之间隔一个已知的倍数，
    /// 中间允许夹着几段不是号码的墨**（分隔符就是这么跳过去的）。
    ///
    /// 号码还都是**等宽**印的 —— 一位就是一个字宽，两位就是两个。
    /// 注序号列（`①` 带个圈）、玩法标签列（`组六:` 实测比数字宽三倍）、
    /// 倍数列（`(1)`）、分隔符（`+` 实测 10px 对号码的 27px）都破坏这两条规律。
    ///
    /// 上一版是靠「这一列里有没有数字字符」来认注序号列的，**那条路是死的**：
    /// 文档第七节写着 `.fast` 会把圈码 `①` 读成 `0` —— 注序号列里于是"有数字"，
    /// 判据失效，整个矩阵被毙掉。真机上七星彩 5 行各切出 8 段、格子划得好好的，
    /// 就卡死在这一步。几何规律不依赖 OCR，稳得多。
    ///
    /// 打分的两项（都是无量纲的，跟裁切和拍摄距离无关）：
    /// - **列距**：每一段列距先除掉它该有的倍数（组内 1，组间 `Group.gap`）
    ///   折算成标准列距，再看最离谱的那一段偏中位数多少。取 max ——
    ///   有一段列距不对，这一组挑法就是错的。
    /// - **字宽**：各列宽偏离中位宽多少，取**平均**而不是 max ——
    ///   某一列碰巧全是 `1`（笔画细）不该一票否决掉正确的挑法。
    ///
    /// 权重 0.7 是拿几种版式的实测列位扫出来的：光看列距，排列3 只有
    /// 62.5 对 65 这么点差别（注序号列距和号码列距几何上分不开，文档 3.2 节
    /// 就是这么记的），±3px 抖动下只有七成能挑对；加上字宽这一项之后全中。
    ///
    /// 数字字符只当一道**加分项**，不再是否决。
    ///
    /// 上一版是「挑中的列里不到一半有数字就整个作废」。真机上大乐透栽在这儿：
    /// 几何分算得清清楚楚（对的那种挑法 0.082，第二名 0.318，差四倍），
    /// 却因为这道否决整个矩阵作废、退回老路。
    /// 拿实测列位复跑过：**把 `digitCenters` 清空，七星彩、福彩 3D、大乐透
    /// 三种版式照样挑对** —— 组结构 + 列距 + 字宽三项已经足够，
    /// OCR 这个弱信号不该有一票否决权（何况 `.fast` 还会把 `①` 读成 `0`）。
    ///
    /// 返回挑中的那些列在 `ranges` 里的下标，按票面从左到右。
    static func select(_ ranges: [ClosedRange<Int>],
                       layout: DigitTicketLayout,
                       digitCenters: [Double]) -> [Int]? {
        let columns = layout.columns
        guard ranges.count >= columns, columns >= 2,
              layout.groups.allSatisfy({ $0.count >= 1 }) else { return nil }

        var best: [Int]?
        var bestScore = Double.greatestFiniteMagnitude
        for picked in arrangements(count: ranges.count, groups: layout.groups.map(\.count)) {
            guard let score = matrixScore(picked, ranges: ranges, layout: layout,
                                          digitCenters: digitCenters) else { continue }
            if score < bestScore {
                bestScore = score
                best = picked
            }
        }
        return best
    }

    /// 所有可能的挑法：每一组挑一段连续的下标，组与组之间**可以跳过几段**。
    ///
    /// 跳过的那几段就是分隔符和它旁边的杂墨。组内不许跳 ——
    /// 组内是等距印的，中间不会插东西。
    static func arrangements(count: Int, groups: [Int]) -> [[Int]] {
        guard count > 0, !groups.isEmpty, groups.allSatisfy({ $0 >= 1 }) else { return [] }
        var out: [[Int]] = []
        func walk(_ index: Int, _ start: Int, _ picked: [Int]) {
            guard index < groups.count else {
                out.append(picked)
                return
            }
            let size = groups[index]
            // 后面几组至少还要占这么多段，不能把它们挤没了
            let reserved = groups[(index + 1)...].reduce(0, +)
            var first = start
            while first + size + reserved <= count {
                // 下一组从这一组结束的地方开始找 —— 它自己的循环会往右挪，
                // 挪过去的那几段就是跳过的分隔符
                walk(index + 1, first + size, picked + Array(first..<(first + size)))
                first += 1
            }
        }
        walk(0, 0, [])
        return out
    }

    /// 一种挑法的得分。越小越像号码矩阵；挑法明显不对时返回 nil。
    static func matrixScore(_ picked: [Int],
                            ranges: [ClosedRange<Int>],
                            layout: DigitTicketLayout,
                            digitCenters: [Double]) -> Double? {
        guard picked.count == layout.columns,
              picked.allSatisfy({ ranges.indices.contains($0) }) else { return nil }
        let chosen = picked.map { ranges[$0] }
        let centers = chosen.map { Double($0.lowerBound + $0.upperBound) / 2 }
        let widths = chosen.map { Double($0.upperBound - $0.lowerBound + 1) }
        let gaps = zip(centers, centers.dropFirst()).map { $1 - $0 }
        guard !gaps.isEmpty, gaps.allSatisfy({ $0 > 0 }) else { return nil }

        // 每一段列距折算成标准列距，之后每一段都该相等
        let expected = layout.pitches
        guard expected.count == gaps.count else { return nil }
        let units = zip(gaps, expected).map { $0 / Double(Swift.max($1, 0.01)) }
        let pitch = median(units)
        guard pitch > 0 else { return nil }
        let pitchDeviation = (units.map { abs($0 - pitch) }.max() ?? 0) / pitch

        let glyph = median(widths)
        guard glyph > 0 else { return nil }
        let widthDeviation = widths.map { abs($0 - glyph) }.reduce(0, +)
            / Double(widths.count) / glyph

        // 认出数字的列不到一半时扣分（可能整段压在中文标签上），但不作废
        let withDigits = chosen.filter { range in
            digitCenters.contains {
                Double(range.lowerBound) <= $0 && $0 <= Double(range.upperBound)
            }
        }.count
        let missing = Swift.max(0, layout.columns - withDigits * 2)
        let digitPenalty = Double(missing) / Double(layout.columns)

        return pitchDeviation + 0.7 * widthDeviation + digitPenalty
    }

    /// 缺的那一列按版式**算**出来，不去找。
    ///
    /// 某一位整列一个墨点都没切出来时（印得淡、或者被裁掉一点），
    /// 已知前面几列的位置和列距，这一列的位置是**算**得出来的。
    /// 矩阵里的列是等距的，所以就是往后再推一个列距。
    static func appendingTrailing(_ ranges: [ClosedRange<Int>],
                                  layout: DigitTicketLayout,
                                  limit: Int) -> [ClosedRange<Int>]? {
        guard ranges.count == layout.columns - 1, let last = ranges.last else { return nil }
        let centers = ranges.map { Double($0.lowerBound + $0.upperBound) / 2 }
        guard centers.count >= 2 else { return nil }
        let pitch = median(zip(centers, centers.dropFirst()).map { $1 - $0 })
        guard pitch > 0 else { return nil }
        let width = Double(last.upperBound - last.lowerBound + 1)
        let center = Double(last.lowerBound + last.upperBound) / 2 + pitch
        let low = Int((center - width / 2).rounded())
        let high = Int((center + width / 2).rounded())
        // 算到号码区外面去了就是算错了
        guard low >= 0, high <= limit, high > low else { return nil }
        return ranges + [low...high]
    }

    /// 号码区里**允许有东西、但那东西不是号码**的几段。
    ///
    /// 大乐透前后区之间印着 `+`，双色球红蓝之间印着 `-`。它们正正好落在
    /// 号码区中间，既不在任何一列上、又不在号码区外面 —— `fits` 原来的判据
    /// 会因此把每一条投注行都判掉，一注都读不出来。
    ///
    /// 所以按版式把「组与组之间」那一段空当圈出来：落在这里面的墨不算数，
    /// 落在别处却不在列上的，依然说明这行不是投注行。
    static func separatorZones(_ ranges: [ClosedRange<Int>],
                               layout: DigitTicketLayout) -> [ClosedRange<Double>] {
        guard layout.separated, ranges.count == layout.columns else { return [] }
        var zones: [ClosedRange<Double>] = []
        var index = 0
        for group in layout.groups.dropLast() {
            index += group.count
            guard index - 1 >= 0, index < ranges.count else { break }
            let low = Double(ranges[index - 1].upperBound)
            let high = Double(ranges[index].lowerBound)
            if high > low { zones.append(low...high) }
        }
        return zones
    }

    /// 这一行的每一段是不是都**落在某一列里**，而且没有两段挤进同一列。
    ///
    /// 列位定下来之后拿它去收行：缺了一位的那一注段数少一段，但剩下的段
    /// 依然一段一列对得上 —— 这样的行要留下来，那一格标问号。
    /// 整行丢掉的话，用户手里五注的票在票夹里变成四注，而且**看不出少在哪儿**。
    static func fits(_ candidate: Candidate,
                     _ ranges: [ClosedRange<Int>],
                     separators: [ClosedRange<Double>] = []) -> Bool {
        guard !candidate.segments.isEmpty,
              let leftmost = ranges.first, let rightmost = ranges.last else { return false }
        let widths = ranges.map { Double($0.upperBound - $0.lowerBound + 1) }
        let tolerance = Swift.max(median(widths) * 0.6, 2)
        var used = Set<Int>()
        var landed = 0
        for center in candidate.centers {
            if let index = ranges.firstIndex(where: {
                Double($0.lowerBound) - tolerance <= center
                    && center <= Double($0.upperBound) + tolerance
            }) {
                // 两段挤进同一列 = 这一行的排版和号码矩阵对不上
                guard used.insert(index).inserted else { return false }
                landed += 1
                continue
            }
            // 落在**组与组之间**那段空当里的是分隔符（大乐透的 `+`），不算数
            if separators.contains(where: { $0.contains(center) }) { continue }
            // 落在号码区**外面**的那些段是注序号和倍数 `(N)` —— 它们本来就不算号码。
            // 但落在号码区**里面**却不在任何一列上的，说明这行根本不是投注行。
            let outside = center < Double(leftmost.lowerBound) - tolerance
                || center > Double(rightmost.upperBound) + tolerance
            guard outside else { return false }
        }
        // 落进来的位数太少就不是一注 —— 允许缺一两位（那几格标问号），
        // 但不能只落一两位就当成一注
        return landed >= Swift.max(1, ranges.count - 2)
    }

    /// 划格子。`span` 是号码区在配准图里的横向范围（左边界到右边界）。
    static func build(mask: InkMask,
                      within span: ClosedRange<Int>,
                      layout: DigitTicketLayout,
                      digitCenters: [Double] = []) -> NumberGrid? {
        guard mask.width > 0, mask.height > 0 else { return nil }
        let all = candidates(in: mask, within: span, columns: layout.columns)
        // 先用"互相对得齐"的那几行把列位定下来
        let consensus = betRows(all, columns: layout.columns)
        guard !consensus.isEmpty else { return nil }
        guard var ranges = columnRanges(consensus) else { return nil }

        // 号码左右和中间多出来的列（注序号、玩法标签、倍数、分隔符）
        // 按「组内等距、组间隔一个已知倍数」挑掉
        if ranges.count > layout.columns {
            guard let kept = select(ranges, layout: layout, digitCenters: digitCenters)
            else { return nil }
            ranges = kept.map { ranges[$0] }
        }

        if ranges.count == layout.columns - 1 {
            guard let filled = appendingTrailing(ranges, layout: layout,
                                                 limit: mask.width - 1) else { return nil }
            ranges = filled
        }
        // 列数凑不齐就**整个作废**。少认一注用户看得见，摆错位用户看不见。
        guard ranges.count == layout.columns else { return nil }

        // 再拿定好的列位去收行 —— 缺一位的那一注也收进来，那一格标问号。
        // 大乐透的 `+` 落在前后区之间那段空当里，不算数（见 `separatorZones`）。
        let separators = separatorZones(ranges, layout: layout)
        let rows = all.filter { fits($0, ranges, separators: separators) }
            .sorted { $0.band.lowerBound < $1.band.lowerBound }
        guard !rows.isEmpty else { return nil }

        let width = CGFloat(mask.width)
        let height = CGFloat(mask.height)
        return NumberGrid(
            rows: rows.map {
                CGFloat($0.band.lowerBound) / height...CGFloat($0.band.upperBound + 1) / height
            },
            columns: ranges.map {
                CGFloat($0.lowerBound) / width...CGFloat($0.upperBound + 1) / width
            })
    }

    // MARK: - 特别号那一块

    /// 特别号那一块切出来的**两列**。
    struct TrailingColumns: Equatable {
        /// 十位那一列。整张票都没有两位数时是 nil。
        let tens: ClosedRange<CGFloat>?
        /// 个位那一列 —— 每一注都在这儿。
        let units: ClosedRange<CGFloat>
        /// 每一注的十位上有没有墨。
        let hasTens: [Bool]
        /// 每一注的个位上有没有墨。
        let hasUnits: [Bool]
        /// 调试图上那句几何说明。切错了要一眼看得出错在哪一步。
        let note: String

        /// 每一注是一位还是两位，写给调试图。
        var shape: String {
            var parts: [String] = []
            for index in hasUnits.indices {
                if !hasUnits[index] {
                    parts.append("0")
                } else if hasTens.indices.contains(index), hasTens[index] {
                    parts.append("2")
                } else {
                    parts.append("1")
                }
            }
            return parts.joined(separator: "/")
        }
    }

    /// 把号码区右边单独分出去的那一块，定成**个位列 + 十位列**两列。
    ///
    /// **为什么十位不用交给 Vision。**
    ///
    /// 七星彩的特别号取值 0–14：两位数只有 10…14，十位**必然是 1**，
    /// 而 0 不打头（票面上 04 就印成 4）。所以十位上**有没有墨**就等于
    /// 这一注是不是 1X —— 从取值范围推出来的，不是认出来的。
    /// 热敏票的 `1` 是一根没有衬线的竖道、只有别的数字一半宽，
    /// Vision 对它连着三轮要么只返回个位、要么整条返回零个字符；
    /// 而它本来就不必被认。
    ///
    /// **怎么定这两列（build 50 栽在这一步，记下来）。**
    ///
    /// 上一版是「把这一块里的墨段合并，取最左那一坨」。合并用的是
    /// `merging`，而 `merging` 的界是**它拿到的那几段自己的中位字宽** ——
    /// 主号码那边一行有九段真数字，中位数稳；这一块只有两三段，
    /// 混进一点噪点中位数就塌了，十位和个位当场合不到一起，
    /// 「最左那一坨」于是只剩十位列。真机上两张票都成了
    /// 「有 1 的那两注读出 1，其余全是问号」。
    ///
    /// 现在不靠合并，靠**每一注都得有个位**这条结构：
    ///
    /// 1. 个位列 = 这一块里**落墨的注数最多**的那一段（并列取最左，
    ///    26051 那张票号码区右沿还印着别的东西，它在更右边）。
    ///    宽度还得像个数字（0.35–1.6 个字宽），免得挑中一道噪点。
    /// 2. 十位列 = 紧挨在它左边、间隙不到 **0.75 个字宽**的那一段。
    ///    这条界和主号码"两位是一个号"用的是同一条，而字宽取的是
    ///    **主号码那几列**的中位数 —— 不再拿这一小块自己的中位数说话。
    func trailingColumns(mask: InkMask,
                         within span: ClosedRange<Int>,
                         divider: CGFloat) -> TrailingColumns? {
        guard columns.count >= 2, let last = columns.last,
              let first = rows.first, let bottom = rows.last else { return nil }
        let width = CGFloat(mask.width)
        let height = CGFloat(mask.height)
        guard width > 0, height > 0 else { return nil }

        let centers = columns.map { ($0.lowerBound + $0.upperBound) / 2 }
        var gaps: [CGFloat] = []
        for (a, b) in zip(centers, centers.dropFirst()) { gaps.append(b - a) }
        guard !gaps.isEmpty else { return nil }
        let pitch = gaps.sorted()[gaps.count / 2]
        guard pitch > 0 else { return nil }

        // 字宽取主号码那几列的中位数 —— 那是一批真数字，量得准。
        var glyphWidths: [CGFloat] = []
        for column in columns { glyphWidths.append((column.upperBound - column.lowerBound) * width) }
        glyphWidths.sort()
        let glyph = glyphWidths[glyphWidths.count / 2]
        guard glyph > 1 else { return nil }

        let line = ((last.lowerBound + last.upperBound) / 2 + divider * pitch) * width
        let left = Swift.max(0, Int(line.rounded()))
        let right = Swift.min(span.upperBound, mask.width - 1)
        guard left < right else { return nil }

        var bands: [ClosedRange<Int>] = []
        for band in rows {
            let low = Swift.max(0, Int((band.lowerBound * height).rounded()))
            let high = Swift.min(mask.height - 1, Int((band.upperBound * height).rounded()))
            guard low <= high else { return nil }
            bands.append(low...high)
        }
        let blockTop = Swift.max(0, Int((first.lowerBound * height).rounded()))
        let blockBottom = Swift.min(mask.height - 1, Int((bottom.upperBound * height).rounded()))
        guard blockTop <= blockBottom else { return nil }

        let profile = mask.columnProfile(rows: blockTop...blockBottom, columns: left...right)
        var segments: [ClosedRange<Int>] = []
        for run in InkMask.runs(profile, above: 0.5) {
            segments.append((run.lowerBound + left)...(run.upperBound + left))
        }
        guard !segments.isEmpty else { return nil }

        // 个位列：落墨的注数最多、宽度又像个数字的那一段。并列取最左。
        var pick: Int?
        var best = 0
        for (index, segment) in segments.enumerated() {
            let segmentWidth = CGFloat(segment.count)
            guard segmentWidth >= glyph * 0.35, segmentWidth <= glyph * 1.6 else { continue }
            var landed = 0
            for band in bands where mask.columnProfile(rows: band, columns: segment).reduce(0, +) > 0 {
                landed += 1
            }
            if pick == nil || landed > best {
                pick = index
                best = landed
            }
        }
        // **个位那一列必须过半数的注都有墨。** 这是"每一注都有一个特别号"这条
        // 结构的直接写法，也挡住了最要命的那种错法：个位那一段因为糊在一起
        // 被宽度筛掉之后，十位列（只有两注有墨）顶上来冒充个位 ——
        // build 50 的结果就长这样，五注里两注读出 `1`、三注问号。
        // 定不出来就整块作废、全标问号，不拿十位凑一个数出来。
        guard let unitsIndex = pick, best * 2 >= bands.count else { return nil }
        let unitsSegment = segments[unitsIndex]

        var tensSegment: ClosedRange<Int>?
        if unitsIndex > 0 {
            let previous = segments[unitsIndex - 1]
            if CGFloat(unitsSegment.lowerBound - previous.upperBound) <= glyph * 0.75 {
                tensSegment = previous
            }
        }

        var hasTens: [Bool] = []
        var hasUnits: [Bool] = []
        for band in bands {
            let unitsInk = mask.columnProfile(rows: band, columns: unitsSegment).reduce(0, +)
            hasUnits.append(unitsInk > 0)
            guard let tensSegment, unitsInk > 0 else { hasTens.append(false); continue }
            let tensInk = mask.columnProfile(rows: band, columns: tensSegment).reduce(0, +)
            // 相对判据，不用绝对阈值：十位那一竖的墨量本来就比个位少，
            // 但也绝不会少到只剩个零头。没有两位数的那几注是实打实的 0。
            hasTens.append(tensInk > 0 && Double(tensInk) >= Double(unitsInk) * 0.2)
        }

        var note = "字宽 \(Int(glyph))，切出 \(segments.count) 段，"
        note += "个位 \(unitsSegment.lowerBound)–\(unitsSegment.upperBound)"
        if let tensSegment {
            note += "，十位 \(tensSegment.lowerBound)–\(tensSegment.upperBound)"
            note += "（间隙 \(unitsSegment.lowerBound - tensSegment.upperBound)）"
        } else if unitsIndex > 0 {
            let previous = segments[unitsIndex - 1]
            note += "，左边那段 \(previous.lowerBound)–\(previous.upperBound) 离得太远"
        } else {
            note += "，左边没有别的段"
        }

        return TrailingColumns(tens: tensSegment.map {
            CGFloat($0.lowerBound) / width...CGFloat($0.upperBound + 1) / width
        }, units: CGFloat(unitsSegment.lowerBound) / width...CGFloat(unitsSegment.upperBound + 1) / width,
           hasTens: hasTens, hasUnits: hasUnits, note: note)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }
}
