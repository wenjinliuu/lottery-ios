import Foundation

/// 识别出来的票面类型。
enum ScanPlay: String, Hashable, Sendable {
    case single     // 单式：一行一注
    case system     // 复式
    case dantuo     // 胆拖

    /// 和录入页共用同一套票面类型，扫描导入的票在票夹里和手动录入的完全一致。
    var shape: TicketShape {
        switch self {
        case .single: .single
        case .system: .system
        case .dantuo: .dantuo
        }
    }

    /// 「单式票 / 复式票 / 胆拖票」。显示名只有 `TicketShape` 一处。
    var label: String { shape.label }

    var entryMode: EntryMode {
        switch self {
        case .single: .manual
        case .system: .system
        case .dantuo: .dantuo
        }
    }
}

/// 一张识别出来的纸质彩票。
///
/// 注意这是**一整张票**，不是一注 —— 早期版本把每一注当成一个
/// `ScannedTicket`，复式和胆拖就没法表达了：一张 7+2 的复式票上只印两行号码，
/// 展开才是 14 注，硬要拆成 14 个「识别结果」既不像票面也没法让用户改。
struct ScannedTicket: Identifiable, Hashable {
    var id = UUID()
    var game: GameKey
    var play: ScanPlay = .single
    /// 复式 / 胆拖的选号，键名和录入页完全一致，可以直接喂给 `TicketBuilder.expand`。
    var selections: [SectionKey: SectionSelection] = [:]
    /// 单式票的每一注。
    var lines: [NumberSet] = []
    /// 每一注自己的玩法，和 `lines` 一一对应。空数组表示整票共用 `playMode`。
    ///
    /// 3D 和排列3 需要它：**一张票上每一注可以是不同玩法**。
    /// 3D 的样票是「组六 / 组六 / 组三 / 单选 / 单选」打在一张纸上；
    /// 排列3 的组选票只印「组选」两个字，具体是组三还是组六由号码自己决定
    /// （有重复就是组三）。这两种情况都**不能拆票** —— 用户手里就是一张票，
    /// 票夹里也该是一张卡片，只是卡片里每一注各自标着自己的玩法。
    var lineModes: [String] = []
    /// 大乐透套餐票：`lines` 是上面那几注单式，`selections` 是下面那一块复式。
    /// 两样都有，整张票还是一张票（见 `TicketShape.packageLabel`）。
    var isPackage = false
    var multiple: Int = 1
    /// 票面印的玩法键。
    ///
    /// 快乐8 是「选几」（`"8"`），3D / 排列3 是直选 / 组三 / 组六。
    /// 这两类彩种同一个彩种下不同玩法的号码个数和奖级完全不同，
    /// 不带上它，一张「快乐8-选八」会被当成默认的选十去核对。
    /// 空字符串表示用彩种默认值。
    var playMode: String = ""
    var addOn: Bool = false
    /// 追加多期：同一组号码往后打 N 期。票面写「3期」，合计是 N 期的总额。
    var periods: Int = 1
    var issue: String = ""
    var drawDate: String = ""
    /// 票面印的合计金额，用来和展开注数交叉验证。
    var totalAmount: Double?
    var warnings: [String] = []

    /// 单注价格。大乐透追加 3 元，其余 2 元。
    var unitPrice: Double { game.unitPrice(addOn: addOn) }

    /// 这张票（或其中某一注）实际生效的玩法键。
    ///
    /// 三层回退：**这一注自己印的 → 整票印的 → 彩种默认**。
    /// 3D 和排列3 一张票上每一注可以是不同玩法，所以 `lineModes` 优先；
    /// 快乐8 的「选几」是整票一个值，走第二层。
    ///
    /// 大乐透是例外：它的 `playMode` 存的是追加与否，而追加不影响选几个号，
    /// 所以这里按 `addOn` 还原成 `normal` / `add`，和 `expandedLines` 同一套。
    func effectivePlayMode(lineIndex: Int? = nil) -> String {
        if game == .dlt { return addOn ? "add" : "normal" }
        if let lineIndex, lineModes.indices.contains(lineIndex) {
            let mode = lineModes[lineIndex]
            if !mode.isEmpty { return mode }
        }
        return playMode.isEmpty ? game.defaultPlayMode : playMode
    }

    /// 这一注的某个号码区要选几个号。**改号界面必须问它，不能用 `section.count`。**
    func pickCount(for section: GameSection, lineIndex: Int? = nil) -> Int {
        game.pickCount(for: section, playMode: effectivePlayMode(lineIndex: lineIndex))
    }

    /// 展开成一注一注。
    ///
    /// 单式票会过滤掉空号码：「补一注」是先塞一注空的再打开编辑器，
    /// 用户下滑关掉抽屉而不是点取消时，那一注空的会留在票上。
    /// 它既不该算钱，也不该被存成一条没有号码的记录。
    var expandedLines: [NumberSet] {
        switch play {
        case .single:
            let singles = lines.filter { !$0.isEmpty }
            guard isPackage else { return singles }
            // 套餐票：单式那几注在前，复式那一块展开的在后。导入时按这个顺序分标签。
            let block = TicketBuilder.expand(game: game, selections: selections, mode: .system,
                                             playMode: game == .dlt ? (addOn ? "add" : "normal") : playMode,
                                             addOn: addOn)
            return singles + (block ?? []).map(\.numbers)
        case .system, .dantuo:
            let playMode = game == .dlt ? (addOn ? "add" : "normal")
                                        : (self.playMode.isEmpty ? game.defaultPlayMode : self.playMode)
            let tickets = TicketBuilder.expand(game: game, selections: selections,
                                              mode: play.entryMode, playMode: playMode, addOn: addOn)
            return (tickets ?? []).map(\.numbers)
        }
    }

    var count: Int { expandedLines.count }

    /// 票面类型的显示名。套餐票不是 `ScanPlay` 的一种，单独给名字。
    var shapeLabel: String { isPackage ? TicketShape.packageLabel : play.label }

    /// 没读到复式区时，用户可以直接保留已识别的单式号码。
    mutating func correctPackageToSingle() -> Bool {
        guard isPackage, selections.values.allSatisfy({ $0.selected.isEmpty && $0.dan.isEmpty }) else { return false }
        isPackage = false
        play = .single
        ModelFusion.refreshWarnings(&self)
        return true
    }

    /// 套餐票里单式那几注的个数。`expandedLines` 的前这么多条是单式，后面是复式展开的。
    var packageSingleCount: Int { isPackage ? lines.filter { !$0.isEmpty }.count : 0 }

    /// 还有几位是问号 —— 票面上那一位没认出来，等着用户点一下补。
    ///
    /// 见 `DigitRowReader`：位置是按等距栅格算出来的，所以能确定
    /// 「是第几位没认出来」，而不是把整注丢掉说"没有识别到彩票"。
    var unknownCount: Int {
        lines.reduce(0) { total, line in
            total + line.values.values.reduce(0) { $0 + $1.filter { $0 < 0 }.count }
        }
    }

    var hasUnknown: Bool { unknownCount > 0 || packageBlockMissing }

    /// 套餐票下面那块复式没读全（少了前区或后区，或者个数不够成一注）。
    var packageBlockMissing: Bool {
        guard isPackage else { return false }
        return game.sections.contains { section in
            (selections[section.key]?.selected.count ?? 0) < section.count
        }
    }

    /// 单期金额。票面合计是 `periods` 期的总和。
    var costPerPeriod: Double { Double(count) * unitPrice * Double(multiple) }
    var totalCost: Double { costPerPeriod * Double(periods) }

    var isUsable: Bool { count > 0 }
}

struct ScanResult {
    var tickets: [ScannedTicket] = []
    /// 原始识别文本，复核页可以展开查看。
    var rawText: String = ""
    var warnings: [String] = []

    var isImportable: Bool { tickets.contains { $0.isUsable } }
}

/// 票面文本解析。
///
/// 这一版从「按位置猜」改成「按标签读」。真实票面上每一行号码前面都印着
/// 红单 / 红复 / 红胆 / 红拖 / 蓝单 / 蓝复 / 前区 / 前区胆 / 前区拖 /
/// 后区胆 / 后区拖 —— 这些标签就是最可靠的信号，比数一行有几个两位数稳得多，
/// 而且是识别复式和胆拖的**唯一**办法。
enum TicketTextParser {

    // MARK: - 文本归一

    static func normalize(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r", with: "\n")
        let replacements: [(String, String)] = [
            ("[：﹕]", ":"), ("[＋﹢]", "+"), ("[—–−﹣]", "-"),
            ("[（]", "("), ("[）]", ")"), ("[，,]", " "),
            ("[\t\u{000B}\u{000C}]+", " "), ("\n{2,}", "\n"),
            // Vision 偶尔会把注序号的 A/B/C 认成**西里尔字母**（А В С Е，
            // 长得一模一样但码位完全不同）。真实结果里出现过 `A. А.05 16 …`，
            // 那个西里尔 А 会让整行过不了"只有数字"这道闸，一注就这么丢了。
            ("[\u{0410}]", "A"), ("[\u{0412}]", "B"), ("[\u{0421}]", "C"),
            ("[\u{0415}]", "E"), ("[\u{041E}\u{043E}]", "O"),
            // 全角字母同理
            ("[ＡＢＣＤＥ]", "A"),
            // 标签被认成繁体或形近字：真机上「蓝复」读成过「藍复」，整行蓝球就丢了
            ("[藍籃篮]", "蓝"), ("[紅]", "红")
        ]
        for (pattern, replacement) in replacements {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 热敏票常见的字母/数字混淆。
    private static let confusion: [Character: Int] = [
        "O": 0, "o": 0, "Q": 0, "q": 0, "D": 0, "d": 0,
        "I": 1, "i": 1, "l": 1, "|": 1, "!": 1,
        "Z": 2, "z": 2, "S": 5, "s": 5, "G": 6, "g": 6, "B": 8, "b": 8
    ]

    static func digitValue(_ character: Character) -> Int? {
        character.wholeNumberValue.flatMap { (0...9).contains($0) ? $0 : nil } ?? confusion[character]
    }

    /// 只认**半角阿拉伯数字**和几个热敏票上常见的误读字母。
    ///
    /// 和 `digitValue` 的区别，以及为什么必须有这一个：
    /// `digitValue` 走的是 `wholeNumberValue`，而圈码 `①` 在 Unicode 里
    /// **是个有数值的数字字符**（numericValue 就是 1）。按坐标重建矩阵时，
    /// 票面左边那一竖排注序号于是被当成了一列号码 ——
    /// 整个矩阵右移一格，真正的最后一列反而被挤掉。
    /// 实测到的就是这个：七星彩每一注前面多出一个数字、特别号整列丢失。
    ///
    /// 按文本解析那条路仍然用 `digitValue`：那里圈码早就被
    /// `lineIndexPrefix` 摘掉了，而对 O/I/l 的宽容是有用的。
    static func plainDigitValue(_ character: Character) -> Int? {
        if let ascii = character.asciiValue, ascii >= 48, ascii <= 57 {
            return Int(ascii - 48)
        }
        return confusion[character]
    }

    // MARK: - 号码抽取

    /// 从一段文本里读出一串号码。
    ///
    /// **不能**无脑按两位一组切。样票里的蓝球复式印的是
    /// `蓝复: 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16` —— 前九个是**一位数**。
    /// 旧的实现要求每段至少两位数字才成一个号，这十六个蓝球一个都读不出来。
    ///
    /// 现在按空白切成 token：1–2 位直接当一个号；3 位以上说明热敏票把号码粘在
    /// 一起了（`101112`），再按两位一组拆开。最后统一用取值范围过滤。
    static func numbers(in text: String, range: ClosedRange<Int>) -> [Int] {
        var results: [Int] = []
        for token in digitRuns(text) {
            if token.count <= 2 {
                let value = token.reduce(0) { $0 * 10 + $1 }
                if range.contains(value) { results.append(value) }
            } else {
                var index = 0
                while index + 1 < token.count {
                    let value = token[index] * 10 + token[index + 1]
                    if range.contains(value) { results.append(value) }
                    index += 2
                }
            }
        }
        return results
    }

    /// 把文本切成一段段连续的「数字」（含易混字母）。
    private static func digitRuns(_ text: String) -> [[Int]] {
        var runs: [[Int]] = []
        var buffer: [Int] = []
        for character in text {
            if let value = digitValue(character) {
                buffer.append(value)
            } else {
                if !buffer.isEmpty { runs.append(buffer); buffer = [] }
            }
        }
        if !buffer.isEmpty { runs.append(buffer) }
        return runs
    }

    /// 一串数字最长能有几位还算「一排号码」。
    ///
    /// 真实的号码行是空格分开的一位或两位数，即使热敏票把相邻两个号糊在一起
    /// 也就四位。再长就不是号码了 —— 机号 `32030192`、条码、销售期流水号
    /// 都是这种一长串。这个上限是把它们挡在外面的关键：`32030192` 按两位一组
    /// 拆出来是 32、03、01，全都落在红球的 1–33 里，光靠取值范围根本拦不住。
    private static let maximumDigitRun = 4

    /// 这一行是不是「只有号码」——用来判断它是上一行标签的续行。
    ///
    /// 样票里 `蓝复` 和 `前区拖` 的号码经常排不下，第二行**没有标签**，
    /// 只有一排号码。但票尾的 `028期开奖号码:02 06 09 17 25 28+15` 同样是
    /// 一行号码，绝不能当成续行 —— 所以要求整行除了数字和空格之外什么都没有，
    /// 并且没有任何一串数字长得不像号码（见 `maximumDigitRun`）。
    static func isNumberOnlyLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        var sawDigit = false
        for character in trimmed {
            if character.isWhitespace { continue }
            if character.isNumber { sawDigit = true; continue }
            return false
        }
        guard sawDigit else { return false }
        return digitRuns(trimmed).allSatisfy { $0.count <= maximumDigitRun }
    }

    /// 这一行除了数字（含 OCR 易混字母）和空白之外什么都没有。
    ///
    /// 数字型彩种必须有这道闸。它的一注就是几个 0-9，判据本身太松 ——
    /// 「第 26088期 2026年04月08日开奖」按两位一组拆出来正好是 8、4、8，
    /// 三个都在 0-9 里，于是每张排列3 都会平白多出一注，
    /// 注数和票面合计当然就对不上了。
    ///
    /// 和 `isNumberOnlyLine` 的区别：这里用 `digitValue` 而不是 `isNumber`，
    /// 保留对 O/I/l 这类 OCR 误读的容忍 —— 热敏票上 `05` 被认成 `O5` 很常见。
    static func isBareNumberLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        var sawDigit = false
        for character in trimmed {
            if character.isWhitespace { continue }
            guard digitValue(character) != nil else { return false }
            sawDigit = true
        }
        return sawDigit
    }

    /// 数字型号码行：一位一个号，`?` 表示**那一位没认出来**。
    ///
    /// 这个 `?` 是 `RegisteredDigitReader` 划格子的产物：那一格在票面上的位置
    /// 说得出来，值没认出来。以前这种行只能整条丢掉 ——
    /// 一张排列5 少认一位，用户看到的就是"没有识别到彩票"，
    /// 明明另外四位都是对的。现在把它照实带下去，复核页标成问号让人点一下补。
    ///
    /// 顺序**不能排序也不能去重**：`0 4 4` 和 `4 0 4` 是两注不同的号。
    static func positionalValues(in text: String, count: Int) -> [Int]? {
        // **必须按空白切开数。** 这一条是防止把票底的流水号当成一注号码
        // 的唯一办法：排列5 的值域是 0-9，`00084` 五个数字每一个都合法，
        // 光数个数根本拦不住 —— 真机上就是这么把 `00084` 读成了一注，
        // 而真正的两注反而因为少认一位被丢掉了。
        //
        // 票面上这些号码是**一个个隔开印**的（实测左右空白有两个半字宽），
        // 而流水号是连着印的。所以「有没有隔开」就是最可靠的判据。
        let groups = text.split(whereSeparator: \.isWhitespace)
        guard groups.count == count else { return nil }

        var values: [Int] = []
        for group in groups {
            if group == "?" || group == "？" {
                values.append(NumberSet.unknown)
                continue
            }
            // 一个号码最多两位（七星彩的特别号 0-14）
            guard group.count <= 2 else { return nil }
            var value = 0
            for character in group {
                guard let digit = digitValue(character) else { return nil }
                value = value * 10 + digit
            }
            values.append(value)
        }
        return values
    }

    static func isAscendingUnique(_ values: [Int]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $0 < $1 }
    }

    // MARK: - 标签

    /// 票面号码行的标签。
    private struct ZoneLabel {
        let key: SectionKey
        /// 胆码行。
        let isDan: Bool
        /// 拖码行 / 复式行 / 单式行 —— 都并进 `selected`。
        let isMultipleMark: Bool
    }

    /// 提取单数字序列（用于 0–9 组选复式、组选胆拖、直选定位复式，兼容 OCR 粘连如 `0468` / `34567`）。
    static func singleDigits(in text: String) -> [Int] {
        var result: [Int] = []
        for ch in text {
            if let v = plainDigitValue(ch) { result.append(v) }
        }
        return result
    }

    /// 定位复式行标签：`第①位: 0 1 4 5 7 9` / `第1位: 3 6`。
    private static func positionLabel(_ line: String, count: Int) -> (index: Int, rest: String)? {
        guard let match = firstMatch(in: line, pattern: "^\\s*第\\s*([①②③④⑤⑥1-6一二三四五六])\\s*位\\s*[:：]?\\s*(.*)$"),
              match.groups.count >= 2 else { return nil }
        let token = match.groups[0]
        let map: [String: Int] = [
            "①": 0, "1": 0, "一": 0,
            "②": 1, "2": 1, "二": 1,
            "③": 2, "3": 2, "三": 2,
            "④": 3, "4": 3, "四": 3,
            "⑤": 4, "5": 4, "五": 4,
            "⑥": 5, "6": 5, "六": 5,
        ]
        guard let idx = map[token], idx < count else { return nil }
        return (idx, match.groups[1])
    }

    /// `红单 / 红复 / 红胆 / 红拖 / 蓝单 / 蓝复 / 前区 / 前区胆 / 前区拖 / 后区 / 后区胆 / 后区拖 / 胆码 / 拖码 / 复式`
    private static func zoneLabel(_ line: String, game: GameKey,
                                  unlabelled: SectionKey? = nil) -> (label: ZoneLabel, rest: String)? {
        let patterns: [(String, SectionKey)]
        switch game {
        case .ssq:
            patterns = [("^\\s*红\\s*([单复胆拖])?\\s*[:：]?", .red), ("^\\s*蓝\\s*([单复胆拖])?\\s*[:：]?", .blue)]
        case .dlt:
            patterns = [("^\\s*前\\s*区\\s*([胆拖])?\\s*[:：]?", .front), ("^\\s*后\\s*区\\s*([胆拖])?\\s*[:：]?", .back)]
        case .k8:
            patterns = [
                ("^\\s*(胆)\\s*码?\\s*[:：]?", .nums),
                ("^\\s*(拖)\\s*码?\\s*[:：]?", .nums),
                ("^\\s*(复)\\s*式\\s*[:：]", .nums),
            ]
        case .qlc:
            patterns = [
                ("^\\s*(胆)\\s*码?\\s*[:：]?", .nums7),
                ("^\\s*(拖)\\s*码?\\s*[:：]?", .nums7),
                ("^\\s*(复)\\s*式\\s*[:：]", .nums7),
            ]
        case .pl3, .fc3d:
            patterns = [
                ("^\\s*(胆)\\s*码\\s*[:：]?", .nums3),
                ("^\\s*(拖)\\s*码\\s*[:：]?", .nums3),
                ("^\\s*(复)\\s*式\\s*[:：]", .nums3),
            ]
        case .qxc:
            patterns = [
                ("^\\s*(特)\\s*别\\s*号\\s*[:：]?", .tail),
                ("^\\s*(后)\\s*区\\s*[:：]?", .tail),
            ]
        case .pl5:
            patterns = []
        }
        for (pattern, key) in patterns {
            guard let match = firstMatch(in: line, pattern: pattern), match.length > 0 else { continue }
            let mark = match.groups.first ?? ""
            let rest = String((line as NSString).substring(from: match.range.location + match.range.length))
            // 避免把单式票头「复式票」「胆拖票」误当成号码区标签
            if rest.trimmingCharacters(in: .whitespaces).hasPrefix("票") { continue }
            return (ZoneLabel(key: key, isDan: mark == "胆", isMultipleMark: mark == "复"), rest)
        }
        // 「X区」+ 号码：X 不是数字也不是「前 / 后」。只有大乐透这么印。
        if game == .dlt, let unlabelled,
           let match = firstMatch(in: line, pattern: "^\\s*[^\\d\\s前后]\\s*区\\s*([胆拖])?\\s*[:：]?(?=\\s*\\d)"),
           match.length > 0 {
            let mark = match.groups.first ?? ""
            let rest = String((line as NSString).substring(from: match.range.location + match.range.length))
            return (ZoneLabel(key: unlabelled, isDan: mark == "胆", isMultipleMark: false), rest)
        }
        // 双色球同理：「X复:」「X单:」，X 不是「红 / 蓝」（真机上「蓝复」读成过「藍复」「监复」）。
        if game == .ssq, let unlabelled,
           let match = firstMatch(in: line, pattern: "^\\s*[^\\d\\s红蓝]\\s*([单复胆拖])\\s*[:：](?=\\s*\\d)"),
           match.length > 0 {
            let mark = match.groups.first ?? ""
            let rest = String((line as NSString).substring(from: match.range.location + match.range.length))
            return (ZoneLabel(key: unlabelled, isDan: mark == "胆", isMultipleMark: mark == "复"), rest)
        }
        return nil
    }

    // MARK: - 单式行

    /// 行首的注序号。
    ///
    /// 两家的打法不一样：福彩印 `A.` `B.` `C.`，体彩印 **`①` `②` `③`**。
    /// 圈码在 Unicode 里是**带数值的数字字符**（`①` 的 numericValue 就是 1，
    /// 类别是 Other_Number），所以 Swift 的 `wholeNumberValue` 会把它读成 1 ——
    /// `① 12 15 17 24 33` 会变成六个前区号，整行当场被判无效丢掉。
    /// 四张大乐透单式样票就是全军覆没在这一步。
    ///
    /// 这里只摘**明确带分隔符或本身就是圈码**的形式，绝不摘裸的数字：
    /// `11 15 23…` 开头那个 1 一摘，红球就全错了。
    /// 行首的注序号。
    ///
    /// 末尾那个 `{1,2}` 是必须的：Vision 偶尔把同一个序号认出两遍
    /// （真实结果里有 `A. A.05 16 24 …`），只摘一层的话剩下的 `A.`
    /// 会让这一行过不了「只有数字」那道闸，整注被丢掉。
    private static let lineIndexPrefix =
        "^\\s*(?:(?:[A-Ea-e]\\s*[.。·:、)]|[①-⑮⒈-⒛]|[(（]\\s*\\d{1,2}\\s*[)）]|\\d{1,2}\\s*[.。、)])\\s*){1,2}"

    /// `A.04 08 14 24 26 29-03 (3)` / `① 12 15 17 24 33 + 04 12` 这种一行一注的单式行。
    /// 摘掉行首的注序号/玩法标签和行尾的倍数括号，剩下的才是号码本身。
    ///
    /// 抽出来是为了让「这一行读成了一注」和「这一行看着像一注但没读成」
    /// 用的是**同一套**摘除规则 —— 两边不一致的话，警告就会报在不该报的行上。
    ///
    /// - Parameter stripOrphanToken: 为 `true` 时，行尾只有孤立右括号 `)`（没有左括号）也会连同
    ///   前面那一个空白分隔的 token 一起摘掉（应对 `... 45 52 10 )` 这种丢了左括号的两位倍数，
    ///   或 3D `1 8 9 1 )`）。默认 `false` 只摘孤立右括号本身，避免把 `A.09 17 24 45 52 )`
    ///   这种左括号和倍数一起丢掉的行误删成 4 个号。
    static func betBody(_ line: String, stripOrphanToken: Bool = false) -> String? {
        // 1. 有左括号的倍数括号（完整 `(1)`、丢右括号 `(1`、山东方括号 `[1倍]`）与体彩直组混合行尾「直选 1倍 / 组选 1倍」
        var body = line.replacingOccurrences(
            of: "[(（\\[]\\s*[-—0-9OQDIloq|!]{1,3}\\s*倍?\\s*[)）\\]]?\\s*$",
            with: "", options: .regularExpression)
        body = body.replacingOccurrences(
            of: "\\s*(?:直选|组选|组三|组六|单选)\\s*[0-9OQDIloq|!]{1,2}\\s*倍\\s*$",
            with: "", options: .regularExpression)
        if stripOrphanToken {
            // 2a. 兜底分支：丢了左括号但留着倍数字（`... 63 72 1 )`、`... 45 52 10 )`）。
            body = body.replacingOccurrences(
                of: "(?:^|\\s)[-—0-9OQDIloq|!]{1,3}\\s*[)）]\\s*$",
                with: "", options: .regularExpression)
        } else {
            // 2b. 默认只摘孤立右括号（以及空注残余 `- )`），绝不吃掉括号前面真正的两位数号码。
            //     如果左括号丢了但倍数是一位数字（`... 63 72 1 )`），摘完 `)` 后的单个 `1` 会由
            //     `dropTrailingMultiple` 安全剥离；两位倍数或数字型则走 `singleLine` 的兜底重试。
            body = body.replacingOccurrences(
                of: "(?:[-—]{1,3}\\s*)?[)）]\\s*$",
                with: "", options: .regularExpression)
        }
        body = body.replacingOccurrences(of: lineIndexPrefix, with: "", options: .regularExpression)
        // 3D 每一注行首印着自己的玩法：`组六: 1 8 9`。摘掉它，
        // 剩下的才是号码 —— 玩法由 `perLineModes` 单独去读。
        body = body.replacingOccurrences(of: "^\\s*(组六|组三|组选|单选|直选|组6|组3)\\s*[:：]?\\s*",
                                         with: "", options: .regularExpression)
        // 空注：`D.-- -- -- -- -- ----  (-)`
        guard body.contains(where: { $0.isNumber }) else { return nil }
        return body
    }

    private static func hasOrphanClosingParen(_ line: String) -> Bool {
        guard line.range(of: "[(（]\\s*[-—0-9OQDIloq|!]{1,3}\\s*[)）]?\\s*$", options: .regularExpression) == nil else {
            return false
        }
        return line.range(of: "(?:^|\\s)[-—0-9OQDIloq|!]{1,3}\\s*[)）]\\s*$", options: .regularExpression) != nil
    }

    private static func singleLine(_ line: String,
                                   game: GameKey,
                                   expectedK8Count: Int? = nil) -> (numbers: NumberSet, multiple: Int?)? {
        // 行尾括号里的倍数和行首的注序号都不是号码，先摘掉
        let multiple = lineMultiple(line)
        if let body = betBody(line),
           let parsed = parseSingleBody(body, game: game, multiple: multiple, expectedK8Count: expectedK8Count) {
            return parsed
        }
        // 行尾只有孤立右括号且上面没读成：再试把右括号前的残缺倍数字一起摘掉
        // （例如 `A.09 17 24 45 52 10 )` 或 3D `组六: 1 8 9 1 )`）。
        if hasOrphanClosingParen(line),
           let body = betBody(line, stripOrphanToken: true) {
            return parseSingleBody(body, game: game, multiple: multiple, expectedK8Count: expectedK8Count)
        }
        return nil
    }

    private static func parseSingleBody(_ rawBody: String,
                                        game: GameKey,
                                        multiple: Int?,
                                        expectedK8Count: Int?) -> (numbers: NumberSet, multiple: Int?)? {
        var body = rawBody
        let sections = game.sections
        // 行尾的倍数「(1)」两个括号都没认出来，只剩一个孤零零的 1：号码都是两位数，
        // 所以最后那个单个的数字不是号码（真机上快乐8 的一注因此多出一个号被丢）。
        if let first = sections.first, first.range.upperBound > 9 { body = dropTrailingMultiple(body) }
        if sections.count == 1 {
            return singleZoneLine(body, game: game, section: sections[0],
                                  multiple: multiple, expectedK8Count: expectedK8Count)
        }
        guard sections.count == 2 else { return nil }
        if sections[0].range.lowerBound > 0 { return twoZoneLine(dropStrayIndex(body), game: game, multiple: multiple) }
        return twoZoneLine(body, game: game, multiple: multiple)
    }

    /// `04 05 24 35 39 1` → `04 05 24 35 39`。前面至少要有两个两位数，才认最后那一位是倍数。
    static func dropTrailingMultiple(_ body: String) -> String {
        guard let match = firstMatch(in: body, pattern: "^(.*\\d\\d\\D+\\d\\d)\\s+\\d\\s*$"),
              let kept = match.groups.first else { return body }
        return kept
    }

    /// 圈码被认成普通数字、还和第一个号码粘在一起：`501 0218 20 26+03 07`（票面是 `⑤ 01 02 18 20 26 + 03 07`）。
    ///
    /// 号码全是两位数，所以开头那一串数字的位数是**单数**（至少三位）时，多出来的只能是最前面那一位。
    static func dropStrayIndex(_ body: String) -> String {
        let trimmed = body.drop { $0 == " " }
        let run = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard run.count >= 3, run.count % 2 == 1 else { return body }
        return String(trimmed.dropFirst())
    }

    private static func twoZoneLine(_ body: String, game: GameKey,
                                    multiple: Int?) -> (numbers: NumberSet, multiple: Int?)? {
        let sections = game.sections
        let (firstSection, secondSection) = (sections[0], sections[1])

        // 数字型的两区票（七星彩：前六位 0-9 + 特别号 0-14）不能按
        // 「分隔符 / 升序 / 不重复」那一套读 —— 它的号码就是可以重复、
        // 也没有顺序，`3 9 5 4 7 7 13` 是完全合法的一注。
        if firstSection.range.lowerBound == 0 {
            return digitLine(body, game: game,
                             first: firstSection, second: secondSection, multiple: multiple)
        }

        // 格子路铺出来的一注是「一格一个 token、认不出的那格写 `?`」。
        // 这种行先按**位置**读：`?` 原样带到复核页让人补一下，
        // 整行丢掉的话用户手里三注的票变成两注，而且看不出少在哪儿（硬约束一）。
        //
        // 判据很紧 —— `positionalValues` 要求正好切出这么多段、每段最多两位。
        // 票面原文里前后区之间还印着 `+`（多切出一段）、OCR 把两个号码并成
        // `0512`（段太长）都过不去，会照旧走下面按分隔符/按个数拆的老逻辑。
        if let values = positionalValues(in: body,
                                         count: firstSection.count + secondSection.count) {
            let head = Array(values.prefix(firstSection.count))
            let tail = Array(values.suffix(secondSection.count))
            let knownHead = head.filter { $0 != NumberSet.unknown }
            let knownTail = tail.filter { $0 != NumberSet.unknown }
            if knownHead.allSatisfy(firstSection.range.contains),
               knownTail.allSatisfy(secondSection.range.contains),
               isAscendingUnique(knownHead), isAscendingUnique(knownTail) {
                return (NumberSet([firstSection.key: head, secondSection.key: tail]), multiple)
            }
        }

        // 双色球用 `-` 分红蓝，大乐透用 `+` 分前后区；分隔符被吃掉时按个数拆
        let separators: Set<Character> = game == .ssq ? ["-"] : ["+", "*"]
        var head = body
        var tail = ""
        if let index = body.firstIndex(where: { separators.contains($0) }), index != body.startIndex {
            head = String(body[body.startIndex..<index])
            tail = String(body[body.index(after: index)...])
        }

        var first = numbers(in: head, range: firstSection.range)
        var second = numbers(in: tail, range: secondSection.range)
        if tail.isEmpty {
            let all = numbers(in: body, range: 1...Swift.max(firstSection.range.upperBound, secondSection.range.upperBound))
            let totalCount = firstSection.count + secondSection.count
            if all.count == totalCount {
                first = Array(all.prefix(firstSection.count))
                second = Array(all.suffix(secondSection.count))
            } else if all.count == totalCount + 1 {
                // 圈码 ① 被 Vision 误读成 `i`/`l`/`1` 且中间 `+` 也被漏读（如 `i 02 03 07 12 27 07 10`）：
                // 去掉最前面那一个多余数字后，前后两区同时满足值域与严格升序才采纳。
                let dropped = Array(all.dropFirst())
                let candFirst = Array(dropped.prefix(firstSection.count))
                let candSecond = Array(dropped.suffix(secondSection.count))
                guard candFirst.allSatisfy(firstSection.range.contains), isAscendingUnique(candFirst),
                      candSecond.allSatisfy(secondSection.range.contains), isAscendingUnique(candSecond) else {
                    return nil
                }
                first = candFirst
                second = candSecond
            } else {
                return nil
            }
        }

        // 兜底：正则没摘掉的注序号（OCR 把 ① 认成别的写法）会让号码多出一个。
        // 多出来的那个必然在最前面，去掉之后剩下的能成一组合法号就采纳。
        first = trimStray(first, to: firstSection)
        second = trimStray(second, to: secondSection)

        guard let filledFirst = fill(first, to: firstSection),
              let filledSecond = fill(second, to: secondSection) else { return nil }

        return (NumberSet([firstSection.key: filledFirst, secondSection.key: filledSecond]), multiple)
    }

    /// 这一行看着像一注号码，却没能读成一注。
    ///
    /// 只在 `singleLine` 已经返回 nil 之后问。用来把**静默丢弃**变成
    /// 看得见的一句话 —— 上一版这种行一声不吭地消失，用户手里三注的票
    /// 变成两注，而且看不出少在哪儿。
    ///
    /// 判据必须紧：得是**纯号码行**（除了数字什么都没有），而且读出来的号码
    /// 已经够一注还有多。少认的那一类不走这儿 —— 它在 `fill` 里补成问号了。
    static func looksLikeOverfullBet(_ line: String, game: GameKey) -> Bool {
        guard let body = betBody(line) else { return false }
        let sections = game.sections
        // 数字型彩种（排列3/5、七星彩、3D）不走这儿：它们任何数字都合法，
        // 「多出来」这个概念对它们不成立，位置由格子路负责。
        guard sections.count >= 1, !sections.contains(where: { $0.range.lowerBound == 0 })
        else { return false }

        // 分隔符最多一个 —— 双色球的 `-`、大乐透的 `+` 各只有一个。
        // 这一条是用来把**机号行**挡在外面的：`110310-251461-120958-368897`
        // 去掉分隔符之后同样是"一排数字"，按两位拆开还有好几个落在红球值域里，
        // 不挡的话每张票都会冒出一条假警告。
        let parts = body.split(whereSeparator: { "-+*".contains($0) })
        guard parts.count <= 2 else { return false }
        let cleaned = parts.joined(separator: " ")
        guard isBareNumberLine(cleaned) else { return false }

        var want = 0
        var upper = 1
        for section in sections {
            want += section.count
            upper = Swift.max(upper, section.range.upperBound)
        }
        let count = numbers(in: cleaned, range: 1...upper).count
        // 多得太离谱就不是"多认了一个号"，是这一行根本不是号码行
        return count > want && count <= want + 4
    }

    /// 给测试用的入口。`singleLine` 本身是私有的，但"哪些行会被当成一注"
    /// 正是最容易出错、也最该被钉住的一件事。
    static func singleLineForTesting(_ line: String, game: GameKey) -> NumberSet? {
        singleLine(line, game: game)?.numbers
    }

    /// 只有一个号码区的彩种：七乐彩 7 个、快乐8 选几就几个、排列3/5 的每一位。
    ///
    /// 和双色球那种两区票的区别在于**没有分隔符可依**，只能靠「读出几个号」
    /// 和玩法声明的个数对上。
    private static func singleZoneLine(_ body: String,
                                       game: GameKey,
                                       section: GameSection,
                                       multiple: Int?,
                                       expectedK8Count: Int? = nil) -> (numbers: NumberSet, multiple: Int?)? {
        // 排列3 / 排列5 / 3D：一位一个号，可以重复，顺序就是票面顺序，
        // 而且可能带着 `?`（那一位没认出来）——所以要走位置那条路，
        // 不能走"按 token 读出一堆号码再数个数"。
        if section.isPositional {
            guard let values = positionalValues(in: body, count: section.count) else { return nil }
            // 每一位都是 0-9。按空白切出来的一组可能有两位（七星彩的特别号），
            // 落在这里就说明认错了。
            guard values.allSatisfy({ $0 == NumberSet.unknown || section.range.contains($0) })
            else { return nil }
            return (NumberSet([section.key: values]), multiple)
        }

        guard isBareNumberLine(body) else { return nil }
        let values = numbers(in: body, range: section.range)
        guard !values.isEmpty else { return nil }

        // 七乐彩固定 7 个；快乐8 的个数由玩法决定，已知玩法时当场校验个数
        // （这样行尾丢左括号的两位倍数如 `... 45 52 60 )` 能触发兜底剥离）。
        let trimmed = trimStray(values, to: section)
        if game == .k8 {
            let validCount = expectedK8Count.map { trimmed.count == $0 } ?? (1...10).contains(trimmed.count)
            guard isAscendingUnique(trimmed), trimmed.allSatisfy(section.range.contains),
                  validCount else { return nil }
            return (NumberSet([section.key: trimmed]), multiple)
        }
        guard let filled = fill(trimmed, to: section) else { return nil }
        return (NumberSet([section.key: filled]), multiple)
    }

    /// 七星彩：前六位各 0-9，第七位 0-14，整行一次读完再按位置分。
    private static func digitLine(_ body: String,
                                  game: GameKey,
                                  first: GameSection,
                                  second: GameSection,
                                  multiple: Int?) -> (numbers: NumberSet, multiple: Int?)? {
        // 先按「一位一个字符」读 —— 特别号是 0-9 的那七成票走这条路，
        // `?` 也只有在这条路上才有地方落。
        if let values = positionalValues(in: body, count: first.count + second.count) {
            let head = Array(values.prefix(first.count))
            let tail = Array(values.suffix(second.count))
            if head.allSatisfy({ $0 == NumberSet.unknown || first.range.contains($0) }),
               tail.allSatisfy({ $0 == NumberSet.unknown || second.range.contains($0) }) {
                return (NumberSet([first.key: head, second.key: tail]), multiple)
            }
        }
        // 特别号印成两位（10-14）时上面读不成，退回按 token 读。
        guard isBareNumberLine(body) else { return nil }
        let all = numbers(in: body, range: 0...second.range.upperBound)
        guard all.count == first.count + second.count else { return nil }
        let head = Array(all.prefix(first.count))
        let tail = Array(all.suffix(second.count))
        guard head.allSatisfy(first.range.contains), tail.allSatisfy(second.range.contains) else { return nil }
        return (NumberSet([first.key: head, second.key: tail]), multiple)
    }

    /// 一个号码区读出来的这些号，能不能成一注。
    ///
    /// - 个数**刚好** → 照常校验（升序、不重复、在值域里）。
    /// - 个数**少了** → 差几个补几个问号，而不是把整注丢掉。
    /// - 个数**多了** → 返回 nil。`trimStray` 已经试过去重、掉头、掉尾，
    ///   到这儿还多就**说不出是哪一个多余的**，补问号等于在编号码。
    ///
    /// 为什么"少了"可以补：红球、前区这些是**无序集合**，位置本身没有意义，
    /// 所以"差一个"这件事说得完整 —— 用户看到 5 颗球 + 1 颗问号球，
    /// 点一下就补上。这和格子路那边「第几位是问号」是同一件事的两种形态，
    /// 而且两边共用同一套问号设施（`BallView` / `NumberPadSection` /
    /// `hasUnknown` 导入闸门）。
    ///
    /// 上一版这里是「个数对不上就 `return nil`」，那一注**一声不吭地消失**：
    /// 用户手里三注的票变成两注，而且看不出少在哪儿。
    private static func fill(_ values: [Int], to section: GameSection) -> [Int]? {
        guard values.allSatisfy(section.range.contains), isAscendingUnique(values) else { return nil }
        if values.count == section.count { return values }
        guard values.count < section.count else { return nil }
        // 一个都没读出来、或者读出来还不到一半，那多半根本不是号码行，
        // 补一排问号只会凭空多出一注（硬约束二：宁可少认，不可错认）。
        guard !values.isEmpty, values.count * 2 >= section.count else { return nil }
        var out = values
        out.append(contentsOf: [Int](repeating: NumberSet.unknown,
                                     count: section.count - values.count))
        return out
    }

    /// 号码多出来时试着救一把：**先去重，再去头尾**。
    ///
    /// 两种多法，来源不同：
    ///
    /// 1. **同一个号被读了两遍** —— 真机上双色球那张：票面是
    ///    `A.06 08 13 21 29 32`，识别原文是 `06 08 13 21 29 29 32`，
    ///    红球变成 7 个。热敏票上相邻两位挨得近，Vision 偶尔把同一个号
    ///    吐两次。去掉重复的那个，剩下的正好是一注合法号码。
    ///    （旧的"去头尾"救不了它：去掉头或尾之后还剩 `29 29`，不升序。）
    /// 2. **注序号被当成号码** —— 正则没摘干净时多出来的那个必然在最前面。
    ///
    /// 先去重再去头尾：去重是无损的（号码本来就不许重复），去头尾是有损的。
    private static func trimStray(_ values: [Int], to section: GameSection) -> [Int] {
        guard values.count > section.count else { return values }
        var candidates: [[Int]] = []
        // 去重：保留第一次出现的顺序
        var seen = Set<Int>()
        let deduped = values.filter { seen.insert($0).inserted }
        if deduped.count != values.count { candidates.append(deduped) }
        if values.count == section.count + 1 {
            candidates.append(Array(values.dropFirst()))
            candidates.append(Array(values.dropLast()))
        }
        for candidate in candidates where candidate.count == section.count {
            if isAscendingUnique(candidate), candidate.allSatisfy(section.range.contains) {
                return candidate
            }
        }
        return values
    }

    /// 行尾括号里的倍数，比如 `(3)`。
    ///
    /// **必须锚在行尾。** 体彩的注序号有时会被打成 `(1)` 放在**行首**，
    /// 不锚定的话第一注的倍数就被读成 1 了。
    private static func lineMultiple(_ line: String) -> Int? {
        if let match = firstMatch(in: line, pattern: "[(（\\[]\\s*([0-9OQDIloq|!]{1,2})\\s*倍?\\s*[)）\\]]\\s*$"),
           let text = match.groups.first {
            return intValue(text)
        }
        if let match = firstMatch(in: line, pattern: "(?:直选|组选|组三|组六|单选)\\s*([0-9OQDIloq|!]{1,2})\\s*倍\\s*$"),
           let text = match.groups.first {
            return intValue(text)
        }
        return nil
    }

    private static func intValue(_ text: String?) -> Int? {
        guard let text else { return nil }
        let digits = text.compactMap(digitValue)
        guard !digits.isEmpty else { return nil }
        let value = digits.reduce(0) { $0 * 10 + $1 }
        return value > 0 ? value : nil
    }

    // MARK: - 单张票

    /// 一块文本解析出的全部票。
    ///
    /// 就是一张。曾经为了 3D 的混合玩法在这里按玩法拆过票 —— 那是错的：
    /// 用户手里明明是一张彩票，票夹里冒出两三张卡片，和票面对不上，
    /// 金额也要跟着分摊，反而更难核对。现在玩法落到每一注上（`lineModes`），
    /// 一张票还是一张票。
    /// - Parameter game: 用户在预识别页上自己指定的彩种。给了就不再从票面文字里猜。
    static func parseTickets(_ block: String, game: GameKey? = nil) -> [ScannedTicket] {
        guard var ticket = parseTicket(block, game: game) else { return [] }
        guard ticket.game == .fc3d || ticket.game == .pl3, ticket.play == .single else {
            return [ticket]
        }
        let modes = perLineModes(block, game: ticket.game, resolvedLines: ticket.lines)
        guard modes.count == ticket.lines.count else { return [ticket] }
        ticket.lineModes = modes
        // 整票只有一种玩法时顺手也写到票级别上，复核页顶上那一行要用
        if let only = Set(modes).first, Set(modes).count == 1, !only.isEmpty {
            ticket.playMode = only
        }
        return [ticket]
    }

    /// 每一注的玩法。
    ///
    /// 三种来源，优先级从高到低：
    /// 1. **行首自己印着**。福彩 3D 是这样打的：`组六: 1 8 9`。
    /// 2. **票头写着「组选」**。体彩排列3 只印「组选单式票」，不说是组三还是
    ///    组六 —— 因为那是由号码本身决定的，见 `groupKind`。
    /// 3. 退回票头声明的玩法（直选单式票之类）。
    private static func perLineModes(_ block: String, game: GameKey,
                                     resolvedLines: [NumberSet] = []) -> [String] {
        let headerMode = detectPlayMode(game: game, text: block)
        let isGroupPick = block.contains("组选")
        let normalized = normalize(block).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var modes: [String] = []
        var sawHeader = false
        var sawFooter = false
        var matchedLines: [NumberSet] = []
        for line in normalized {
            guard !line.isEmpty else { continue }
            if isFooterBoundary(line) { sawFooter = true }
            if isHeaderBoundary(line) { sawHeader = true }
            let parsed = singleLine(line, game: game)
                ?? (!sawFooter ? mergedPositionalLine(line, game: game, sawHeader: sawHeader) : nil)
            guard let parsed else { continue }
            // 与 `parseTicket` 的去重顺序对齐，避免粘连合并行触发重复计数
            if !resolvedLines.isEmpty, !resolvedLines.contains(parsed.numbers) { continue }
            if matchedLines.contains(parsed.numbers) { continue }
            matchedLines.append(parsed.numbers)
            let own = detectPlayMode(game: game, text: line)
            if !own.isEmpty {
                modes.append(own)
            } else if isGroupPick {
                modes.append(groupKind(of: parsed.numbers[.nums3]))
            } else {
                modes.append(headerMode)
            }
        }
        if modes.count == resolvedLines.count { return modes }
        if isGroupPick, !resolvedLines.isEmpty {
            return resolvedLines.map { groupKind(of: $0[.nums3]) }
        }
        return modes
    }

    /// 票面正文开始锚点（流水号/玩法/合计行之后进入投注区）。
    private static func isHeaderBoundary(_ line: String) -> Bool {
        if isSerialLine(line) { return true }
        return line.range(of: "单式|复式|胆拖|套餐|合计|倍数|玩法", options: .regularExpression) != nil
    }

    /// 票底边界（标语、公益金、站号、期号结算区）：一旦进入票底就不再把纯数字粘连行当投注。
    private static func isFooterBoundary(_ line: String) -> Bool {
        if isSerialLine(line) { return false }
        if isSlogan(line) { return true }
        return line.range(of: #"开奖期|销售期|开奖号码|奖池|承销|发行中心|理性购买|扫码|地址|出票时间|(?<![0-9])\d{2}-\d{6}-\d{3}(?![0-9])"#,
                          options: .regularExpression) != nil
    }

    /// 仅在 `parseTicket` 正文窗口内使用、且必须过票面合计金额强校验的「缺空格数字型投注行」兜底。
    ///
    /// Apple Vision 对宽间距单数字常吞空格（真机实测排列3 `0 4 7` → `047`、`1 1 5` → `1 15`、
    /// `3 3 9` → `3 39`，以及排列5 `84 4 1 5` / 3D `组六: 01 5` / 七星彩 `39 5 4 7 7 13`）。
    /// 不放宽 `positionalValues` / `singleLineForTesting` 的独立单行门闸，而是严格限死在：
    /// 1. 必须位于正文窗口内（票底/站号行以下永不进入）；
    /// 2. 排列5/七星彩没有行首注序号时禁止整串无空格数字（彻底挡死 `00084` / `26088` 这类 5 位流水号）；
    /// 3. 最终合并注数必须与票面印的 `合计N元` 严格对平才采纳。
    private static func mergedPositionalLine(_ line: String,
                                             game: GameKey,
                                             sawHeader: Bool) -> (numbers: NumberSet, multiple: Int?)? {
        guard [.pl3, .pl5, .fc3d, .qxc].contains(game) else { return nil }
        guard !isSerialLine(line),
              line.range(of: #"合计|第\s*\d|开奖|20\d{2}|[元￥¥]"#, options: .regularExpression) == nil else {
            return nil
        }
        let multiple = lineMultiple(line)
        let candidateBodies: [String] = {
            var list: [String] = []
            if let b = betBody(line) { list.append(b) }
            if hasOrphanClosingParen(line), let b = betBody(line, stripOrphanToken: true) { list.append(b) }
            return list
        }()
        let trimmedRaw = line.trimmingCharacters(in: .whitespaces)
        for rawBody in candidateBodies {
            let body = rawBody.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            // 仅允许纯半角阿拉伯数字与空白，彻底杜绝英文字母串（如 `DrBTEA` / `WER`）混入
            guard body.allSatisfy({ $0.isWhitespace || ($0.isASCII && $0.isNumber) }) else { continue }
            let hadPrefix = body != trimmedRaw
            let groups = body.split(whereSeparator: \.isWhitespace)
            let digits = body.compactMap { ch -> Int? in
                guard let ascii = ch.asciiValue, ascii >= 48, ascii <= 57 else { return nil }
                return Int(ascii - 48)
            }
            switch game {
            case .pl3, .fc3d:
                guard digits.count == 3, (hadPrefix || sawHeader) else { continue }
                return (NumberSet([.nums3: digits]), multiple)
            case .pl5:
                // 无行首前缀时要求至少有空格分成两段以上，避免 5 位站号/期号（如 `00084`/`26088`）误入
                guard digits.count == 5, (hadPrefix || (sawHeader && groups.count >= 2)) else { continue }
                return (NumberSet([.nums5: digits]), multiple)
            case .qxc:
                guard hadPrefix || (sawHeader && groups.count >= 2) else { continue }
                if digits.count == 7 {
                    return (NumberSet([.nums6: Array(digits.prefix(6)), .tail: [digits[6]]]), multiple)
                }
                if digits.count == 8, digits[6] == 1, digits[7] <= 4 {
                    return (NumberSet([.nums6: Array(digits.prefix(6)), .tail: [10 + digits[7]]]), multiple)
                }
            default:
                continue
            }
        }
        return nil
    }

    /// 组选票是组三还是组六，看号码有没有重复：
    /// 三位里有一对相同就是组三（`0 4 4`），三位都不同就是组六（`0 1 5`）。
    ///
    /// 这一步不能省 —— 两者奖级完全不同，都按「组选」存进去就没法核对。
    private static func groupKind(of digits: [Int]) -> String {
        Set(digits).count == 3 ? "group6" : "group3"
    }

    /// 仅用于 `openLabel` 续行判断：允许热敏票 OCR 粘连的长升序续行（如 `09101112` / `20212223242526`），
    /// 同时用「严格升序且大于已有最大号」把机号 `32030192` 等随机长串 100% 挡在外面。
    private static func isContinuationLine(_ line: String,
                                           section: GameSection,
                                           previous: [Int]) -> [Int]? {
        if isNumberOnlyLine(line) {
            let values = section.isPositional
                ? singleDigits(in: line).filter { section.range.contains($0) }
                : numbers(in: line, range: section.range)
            return values.isEmpty ? nil : values
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isWhitespace || ($0.isASCII && $0.isNumber) }) else { return nil }
        let values = section.isPositional
            ? singleDigits(in: trimmed)
            : numbers(in: trimmed, range: section.range)
        guard values.count >= 2, values.allSatisfy(section.range.contains), isAscendingUnique(values) else { return nil }
        let expectedDigits = section.isPositional ? values.count : values.count * 2
        let actualDigits = trimmed.filter { $0.isASCII && $0.isNumber }.count
        guard actualDigits == expectedDigits else { return nil }
        if let prevMax = previous.max(), let first = values.first, first <= prevMax { return nil }
        return values
    }

    static func parseTicket(_ block: String, game forced: GameKey? = nil) -> ScannedTicket? {
        let lines = normalize(block)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let game = forced ?? detectGame(block) else { return nil }

        let playText = lines.filter { !isSlogan($0) }.joined(separator: "\n")
        var ticket = ScannedTicket(game: game)
        ticket.play = detectPlay(playText)
        ticket.playMode = detectPlayMode(game: game, text: block)
        let expectedK8Count = game == .k8 ? Int(ticket.playMode) : nil

        var selections: [SectionKey: SectionSelection] = [:]
        var singleLines: [NumberSet] = []
        var orderedSingleEntries: [(order: Int, numbers: NumberSet)] = []
        var mergedPositionalCandidates: [(order: Int, numbers: NumberSet, multiple: Int?)] = []
        var lineMultiples: [Int] = []
        /// 复式、胆拖票上还没有归属的无标签号码。
        var orphans: [Int] = []
        /// 看着像一注、但号码个数多到救不回来的行数。
        var overfull = 0
        var packageHeader = false
        var sawHeader = false
        var sawFooter = false
        /// 上一行的标签，用来接住没有标签的续行。
        var openLabel: (key: SectionKey, isDan: Bool)?

        for (lineIndex, line) in lines.enumerated() {
            guard !line.isEmpty else { openLabel = nil; continue }
            if isFooterBoundary(line) { sawFooter = true }
            if isHeaderBoundary(line) { sawHeader = true }

            if game == .dlt, singleLines.isEmpty, selections.isEmpty,
               line.filter({ !$0.isWhitespace }).range(of: #"^(?:(?:体彩)?(?:超级)?大乐透)?套餐票?(?=$|追加|[0-9]|合计|倍数)"#,
                          options: .regularExpression) != nil {
                packageHeader = true
            }

            // 直选定位复式行：「第①位: 0 1 4 5 7 9」（排列3 / 3D / 排列5 / 七星彩）
            if let posSection = game.sections.first(where: \.isPositional),
               let (posIdx, rest) = positionLabel(line, count: posSection.count) {
                let digits = Array(Set(singleDigits(in: rest).filter { posSection.range.contains($0) })).sorted()
                if !digits.isEmpty {
                    var sel = selections[posSection.key] ?? SectionSelection()
                    while sel.positional.count < posSection.count { sel.positional.append([]) }
                    sel.positional[posIdx] = Array(Set(sel.positional[posIdx] + digits)).sorted()
                    selections[posSection.key] = sel
                    ticket.play = .system
                    openLabel = nil
                    continue
                }
            }

            // 标签的第一个字认坏了的时候，这一行算哪个区：第一个区还空着就是它，否则第二个
            let vacant: SectionKey? = game.sections.count == 2
                ? ((selections[game.sections[0].key]?.selected.isEmpty ?? true) ? game.sections[0].key : game.sections[1].key)
                : nil
            if let (label, rest) = zoneLabel(line, game: game, unlabelled: vacant) {
                // 第二个区的标签到了，第一个区还空着，前面又攒着几行没标签的号码：那几行就是第一个区。
                // 真机上一张大乐透复式票「前区」两个字没读出来，8 个前区号全丢了。
                if game.sections.count == 2, label.key == game.sections[1].key, !orphans.isEmpty,
                   selections[game.sections[0].key]?.selected.isEmpty ?? true {
                    append(Array(Set(orphans)).sorted(), to: &selections, key: game.sections[0].key, isDan: false)
                }
                orphans = []
                let section = game.sections.first { $0.key == label.key }
                let range = section?.range ?? 1...99
                let values = (section?.isPositional == true)
                    ? singleDigits(in: rest).filter { range.contains($0) }
                    : numbers(in: rest, range: range)
                append(values, to: &selections, key: label.key, isDan: label.isDan)
                // 「后区胆」那一行在票面上可能是空的（样票里就有），
                // 但它仍然占着标签位，下一行的号码属于「后区拖」而不是它。
                openLabel = values.isEmpty ? nil : (label.key, label.isDan)
                continue
            }

            if let openLabel, let section = game.sections.first(where: { $0.key == openLabel.key }) {
                let existing = openLabel.isDan
                    ? (selections[openLabel.key]?.dan ?? [])
                    : (selections[openLabel.key]?.tuo ?? [])
                if let values = isContinuationLine(line, section: section, previous: existing) {
                    append(values, to: &selections, key: openLabel.key, isDan: openLabel.isDan)
                    continue
                }
            }
            openLabel = nil

            // 排列3 / 3D 的组选复式：票面只有一行数字（`1 3 5 6 8` 或 OCR 粘连 `0468`），没有标签。
            if ticket.play == .system, game == .pl3 || game == .fc3d,
               let section = game.sections.first, selections[section.key]?.positional.isEmpty ?? true {
                let tokens = line.split(whereSeparator: \.isWhitespace)
                if tokens.count >= 2, tokens.allSatisfy({ $0.count == 1 && $0.first?.isASCII == true && $0.first?.isNumber == true }) {
                    append(tokens.compactMap { Int($0) }, to: &selections, key: section.key, isDan: false)
                    continue
                }
                if !isSerialLine(line), isBareNumberLine(line) {
                    let digs = singleDigits(in: line)
                    let uniq = Array(Set(digs)).sorted()
                    if digs.count == uniq.count, (2...10).contains(uniq.count) {
                        append(uniq, to: &selections, key: section.key, isDan: false)
                        continue
                    }
                }
            }

            // 复式、胆拖票上没有标签的纯号码行先攒着（见上面第二个区标签那里）
            if ticket.play != .single, game.sections.count == 2, isNumberOnlyLine(line) {
                orphans += numbers(in: line, range: game.sections[0].range)
                continue
            }

            // 没有标签的票是单式票，按一行一注读
            if ticket.play == .single {
                if let parsed = singleLine(line, game: game, expectedK8Count: expectedK8Count) {
                    singleLines.append(parsed.numbers)
                    orderedSingleEntries.append((lineIndex, parsed.numbers))
                    if let multiple = parsed.multiple { lineMultiples.append(multiple) }
                } else if !sawFooter, let merged = mergedPositionalLine(line, game: game, sawHeader: sawHeader) {
                    mergedPositionalCandidates.append((lineIndex, merged.numbers, merged.multiple))
                } else if looksLikeOverfullBet(line, game: game) {
                    // 读出来的号码比一注还多，而且 `trimStray` 没救回来。
                    // 说不出哪个是多余的，只能整注丢 —— 但要让用户看见。
                    overfull += 1
                }
            }
        }

        ticket.selections = selections
        ticket.lines = dedupe(singleLines)

        // 套餐票：票头印着「套餐票」，上面几注单式、下面一块「前区 / 后区」的复式。
        // 两样都读到了才算；它是一张票，不拆成两张，也不把单式那几注丢掉。
        //
        // 复式那一块缺了半边（真机上「前区」那一行没读出来过）也还是套餐票：
        // 缺的那半边在复核页上是「没认出来，点这里补上」，补齐之前不让导入
        // （见 `packageBlockMissing`）。当成普通单式票的话合计对不上，
        // 上一版还因此把它错判成了追加票。
        if packageHeader, !singleLines.isEmpty, game == .dlt {
            ticket.isPackage = true
            ticket.play = .single
        } else
        // 标签行读到号码，但玩法没写「复式/胆拖」——按选号个数反推
        if !selections.isEmpty {
            let inferred = ticket.play == .single
                ? inferPlay(game: game, playMode: ticket.effectivePlayMode(), selections: selections)
                : ticket.play
            ticket.play = inferred
            if inferred == .single {
                // 每个区都刚好选满，这就是一注单式，只是印成了带标签的样子
                // （`红单:… / 蓝单:…`）。
                //
                // **不能把 lines 清空。** 单式票的号码是从 `lines` 读的，
                // 清掉之后 `expandedLines` 返回空数组，注数变 0，
                // 刚刚读出来的号码全部丢掉。
                var numbers = NumberSet()
                for section in game.sections {
                    numbers[section.key] = (selections[section.key]?.selected ?? []).sorted()
                }
                ticket.lines = numbers.isEmpty ? singleLines : [numbers]
                ticket.selections = [:]
            } else {
                ticket.lines = []
            }
        } else if ticket.play != .single, singleLines.isEmpty {
            return nil
        } else {
            ticket.play = .single
        }

        ticket.issue = extractIssue(block, game: game)
        ticket.drawDate = extractDrawDate(block)
        // 体彩的交易字段在机号和第一注之间；福彩的倍数和金额常跟在“玩法”同行。
        let transactionLines: [String]
        if sevenDigitIssueGames.contains(game) {
            transactionLines = lines.filter { $0.contains("玩法") && !isSlogan($0) }
        } else if let serial = lines.firstIndex(where: isSerialLine) {
            transactionLines = Array(lines.dropFirst(serial + 1).prefix {
                !isSlogan($0) && betBody($0) == nil
            }.prefix(4))
        } else {
            transactionLines = []
        }
        let transaction = transactionLines.joined(separator: "\n")
        ticket.totalAmount = extractTotal(transaction) ?? extractTotal(playText)
        ticket.multiple = extractMultiple(transaction) ?? extractMultiple(playText) ?? lineMultiples.first ?? 1
        ticket.addOn = detectAddOn(playText)
        ticket.periods = extractPeriods(block)
        // 缺空格数字型投注行（排列3/5、3D、七星彩）：仅在现有注数和票面合计对不上、
        // 且合并正文内的粘连数字行之后注数×倍数×期数×单价**严格等于票面合计**时才采纳。
        if ticket.play == .single, selections.isEmpty, !mergedPositionalCandidates.isEmpty,
           let total = ticket.totalAmount, total > 0 {
            let currentMatches = ticket.count > 0 && abs(ticket.totalCost - total) < 0.01
            if !currentMatches {
                let mergedOrdered = (orderedSingleEntries + mergedPositionalCandidates.map { ($0.order, $0.numbers) })
                    .sorted { $0.order < $1.order }
                    .map(\.numbers)
                let combined = dedupe(mergedOrdered)
                let candMult = extractMultiple(transaction) ?? extractMultiple(playText)
                    ?? lineMultiples.first ?? mergedPositionalCandidates.compactMap(\.multiple).first ?? 1
                let candCost = Double(combined.count * candMult * max(ticket.periods, 1)) * ticket.unitPrice
                if !combined.isEmpty, abs(candCost - total) < 0.01 {
                    ticket.lines = combined
                    ticket.multiple = candMult
                }
            }
        }
        // 快乐8：玩法说选几，每一注就必须正好几个号。读出来对不上的那几注
        // 多半是把机号或金额当成号码了，宁可丢掉也不要留一注错的。
        if game == .k8, let want = Int(ticket.playMode) {
            ticket.lines = ticket.lines.filter { $0[.nums].count == want }
        }
        if ticket.unknownCount > 0 {
            ticket.warnings.append("有 \(ticket.unknownCount) 位号码没认出来，点那颗问号球补一下")
        }
        if ticket.packageBlockMissing {
            ticket.warnings.append("套餐票下面「前区 / 后区」那一块没读全，补上之后才能导入")
        }
        if overfull > 0 {
            ticket.warnings.append("有 \(overfull) 行号码读出来的个数比一注还多，"
                                  + "没法确定哪个是多余的，已经丢掉 —— 请对照票面用「补一注」补回来")
        }
        return ticket.count > 0 || !selections.isEmpty ? ticket : nil
    }

    private static func append(_ values: [Int],
                               to selections: inout [SectionKey: SectionSelection],
                               key: SectionKey,
                               isDan: Bool) {
        guard !values.isEmpty else { return }
        var selection = selections[key] ?? SectionSelection()
        for value in values where !selection.selected.contains(value) {
            selection.selected.append(value)
        }
        if isDan {
            for value in values where !selection.dan.contains(value) {
                selection.dan.append(value)
            }
        }
        selection.selected.sort()
        selection.dan.sort()
        selections[key] = selection
    }

    /// 玩法没印清楚时按选号个数反推：有胆码就是胆拖，某个区多选了就是复式。
    ///
    /// **「多选了」按玩法算，不用 `section.count`。**
    ///
    /// 说清楚现状：这个改动**今天是个 no-op**。区标签（`zoneLabel`）只认
    /// 双色球的红/蓝和大乐透的前区/后区，快乐8 没有区标签，`selections`
    /// 恒为空，这个函数根本到不了；而双色球和大乐透的 `pickCount` 和
    /// `section.count` 本来就相等。快乐8 的复式是靠玩法行里的「复式」
    /// 两个字直接判出来的（见 `detectPlay`），不走这里。
    ///
    /// 那为什么还要改：哪天给快乐8 加上区标签、或者再来一个按玩法改
    /// 选号个数的彩种，这里就是下一个踩坑的地方 —— 而且和扫描页改号那个
    /// bug 是同一个形状，同样会在七个彩种上一路正常。
    private static func inferPlay(game: GameKey,
                                  playMode: String,
                                  selections: [SectionKey: SectionSelection]) -> ScanPlay {
        if selections.values.contains(where: { !$0.dan.isEmpty }) { return .dantuo }
        if selections.values.contains(where: { !$0.positional.isEmpty }) { return .system }
        for section in game.sections {
            let count = selections[section.key]?.selected.count ?? 0
            if (game == .pl3 || game == .fc3d), playMode == "group3", count >= 2 { return .system }
            let need = game.pickCount(for: section, playMode: playMode)
            if count > need { return .system }
        }
        return .single
    }

    private static func dedupe(_ lines: [NumberSet]) -> [NumberSet] {
        var seen = Set<NumberSet>()
        return lines.filter { seen.insert($0).inserted }
    }

    // MARK: - 票面信息

    /// 这张票是哪个彩种。
    ///
    static func hasWelfareIssuer(_ text: String) -> Bool {
        text.components(separatedBy: .newlines).contains { line in
            guard !isSlogan(line) else { return false }
            let compact = line.filter { !$0.isWhitespace }
            return compact == "福彩" || compact.contains("福利彩票") || compact.hasPrefix("福彩3")
                || compact.localizedCaseInsensitiveContains("WELFARE")
                || compact.range(of: #"(?i)(?<![A-Z0-9])[A-Z0-9]{3,5}(?:-[A-Z0-9]{3,5}){2,4}/[A-Z0-9]+"#, options: .regularExpression) != nil
        }
    }

    /// 福彩共用标识。彩种来自交易区的印字，可以单列、换行或跟在「玩法」后。
    static func printedWelfareGame(_ text: String) -> GameKey? {
        var games = Set<GameKey>()
        let names = #"^(?:中国福利彩票|福利彩票|福彩)?(?:玩法|彩种|游戏名称|游戏)?[:：]?(双色球|七乐[彩釆]|快乐[八8８]|3[DdＤ]|数字[3三])"#
        for line in text.components(separatedBy: .newlines) where !isSlogan(line) && !isSerialLine(line) {
            let compact = line.filter { !$0.isWhitespace }
            guard let match = firstMatch(in: compact, pattern: names),
                  let name = match.groups.first else { continue }
            let rest = compact.dropFirst(match.length)
            guard rest.isEmpty || rest.range(of: #"^[-—:：()（）]|^(?:单式|复式|胆拖|选|机号|第|玩法|倍数|合计)"#, options: .regularExpression) != nil else { continue }
            if let game = namedGame(name.replacingOccurrences(of: "８", with: "8")) {
                games.insert(game)
            }
        }
        return games.count == 1 ? games.first : nil
    }

    /// **先看票头，再看全文，最后看版式。** 第一版是整段文字里见到哪个名字算哪个，
    /// 真机上排列5 的票被认成七星彩 —— 票面下半截印着一句广告「体彩7星彩，为生活添彩！」，
    /// 而七星彩排在排列5 前面查。认错彩种之后号码按七位去读，整张票就读不出来了。
    ///
    /// - Parameter guess: 名字和版式都对不上时，要不要按发行方猜一个（体彩旧版式的兜底）。
    ///   预识别页给框上色时不猜，宁可标「没认出彩种」。
    static func detectGame(_ text: String, guess: Bool = true) -> GameKey? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        if hasWelfareIssuer(text) { return printedWelfareGame(text) }
        // 体彩优先读流水号上方的票名。
        if let anchor = lines.firstIndex(where: isSerialLine) {
            if let game = namedGame(lines[...anchor].joined(separator: "\n")) { return game }
        }
        // 2. 全文，去掉广告语和赠票提示。
        let body = lines.filter { !isSlogan($0) }.joined(separator: "\n")
        if let game = namedGame(body) { return game }

        // 3. 标签和版式
        if body.range(of: "前区|后区|追加", options: .regularExpression) != nil { return .dlt }
        if body.range(of: "红[单复胆拖]|蓝[单复胆拖]", options: .regularExpression) != nil { return .ssq }
        if let game = gameByLayout(lines) { return game }

        guard guess else { return nil }
        if text.range(of: "体育彩票|体彩|LOTTO|SPORT", options: [.regularExpression, .caseInsensitive]) != nil { return .dlt }
        return nil
    }

    /// 票名不清时，只用明印的开奖日和体彩期号查完整日历。排列3与排列5常常同日同号。
    static func calendarGame(_ text: String, calendars: [Int: DrawCalendarYear]) -> GameKey? {
        guard !calendars.isEmpty else { return nil }
        let lines = normalize(text).components(separatedBy: .newlines)
        let header = lines.prefix { !isSerialLine($0) }.filter { !isSlogan($0) }.joined(separator: "\n")
        guard namedGame(header) == nil else { return nil }
        let issue = extractIssue(header, game: .qxc)
        guard !issue.isEmpty, let printed = firstMatch(in: header,
            pattern: #"(20\d{2}\s*年\s*\d{1,2}\s*月\s*\d{1,2}\s*日\s*开奖)"#)?.groups.first else { return nil }
        let date = extractDrawDate(printed)
        guard let year = Int(date.prefix(4)), let calendar = calendars[year] else { return nil }
        let games: [GameKey] = [.qxc, .pl3, .pl5, .dlt]
        guard games.allSatisfy({ calendar.entry(for: $0)?.issues.isEmpty == false }) else { return nil }
        let matches = games.filter { game in
            calendar.entry(for: game)?.issues.contains { $0.issue == issue && $0.drawDate == date } == true
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// 体彩的流水号行、福彩的哈希行。它上面是票头，下面是号码和票底。
    static func isSerialLine(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "").uppercased()
        if compact.range(of: "[0-9]{5,7}-[0-9]{5,7}-[0-9]{5,7}", options: .regularExpression) != nil { return true }
        return compact.contains("/")
            && compact.range(of: "[0-9A-Z]{3,5}-[0-9A-Z]{3,5}-[0-9A-Z]{3,5}", options: .regularExpression) != nil
    }

    /// 票面下半截的广告语、赠票提示：里面会出现**别的彩种**的名字。
    static func isSlogan(_ line: String) -> Bool {
        line.range(of: "添彩|诉说|获赠|赠票|好礼|乐趣|公益|感谢|购彩买套餐|套餐刚刚好", options: .regularExpression) != nil
    }

    static func namedGame(_ text: String) -> GameKey? {
        // **具体彩种名必须排在发行方前面。**
        //
        // 七乐彩、快乐8、3D 的票头上印的同样是「中国福利彩票」，
        // 先匹配发行方的话，这三种票会全部被认成双色球。
        // 体彩那边同理：排列3/5、七星彩的票头都写着「体彩」。
        if text.range(of: "七乐彩|七乐釆", options: .regularExpression) != nil { return .qlc }
        if text.range(of: "快乐8|快乐八|快乐\\s*8", options: .regularExpression) != nil { return .k8 }
        if text.range(of: "排列\\s*5|排列五|排5", options: .regularExpression) != nil { return .pl5 }
        if text.range(of: "排列\\s*3|排列三|排3", options: .regularExpression) != nil { return .pl3 }
        if text.range(of: "[七7７]\\s*星\\s*彩|Seven\\s*Stars", options: [.regularExpression, .caseInsensitive]) != nil { return .qxc }
        if text.contains("双色球") { return .ssq }
        // 「乐透」两个字常被认坏（真机上读成过「大乐语」），认出一半也算。
        if text.range(of: "大乐|乐透", options: .regularExpression) != nil { return .dlt }
        // 3D 放在双色球之后：「玩法:3D-单式」这种行里没有别的彩种名，
        // 但 `3D` 两个字符太短，摆在最前面容易被别处的噪声命中。
        if text.range(of: "(^|[^0-9A-Za-z])3\\s*[DdＤ]([^0-9A-Za-z]|$)|数字\\s*[3三]", options: .regularExpression) != nil { return .fc3d }
        return nil
    }

    /// 票头没读出名字时，看号码行长什么样。只管体彩的三种数字型：
    /// 一行 3 个 / 5 个单个数字是排列3 / 排列5，6 个单个数字后面再跟一个 0–14 是七星彩。
    private static func gameByLayout(_ lines: [String]) -> GameKey? {
        var votes: [GameKey: Int] = [:]
        for line in lines where !isSerialLine(line) {
            guard let body = betBody(line) else { continue }
            let tokens = body.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { continue }
            let singles = tokens.prefix { $0.count == 1 }.count
            if tokens.count == 7, singles >= 6, let tail = Int(tokens[6]), tail <= 14 { votes[.qxc, default: 0] += 1 }
            else if tokens.count == 5, singles == 5 { votes[.pl5, default: 0] += 1 }
            else if tokens.count == 3, singles == 3 { votes[.pl3, default: 0] += 1 }
        }
        guard let best = votes.max(by: { $0.value < $1.value }),
              votes.values.filter({ $0 == best.value }).count == 1 else { return nil }
        return best.key
    }

    /// 票面印的玩法键。
    ///
    /// 快乐8 的「选八」和 3D 的「组三 / 组六 / 单选」决定了一注有几个号、
    /// 按哪一档奖级算。不读出来的话，一张选八票会被当成默认的选十。
    static func detectPlayMode(game: GameKey, text: String) -> String {
        switch game {
        case .k8:
            // 「快乐8-选八单式」。中文数字和阿拉伯数字都可能印。
            if let match = firstMatch(in: text, pattern: "选\\s*([一二三四五六七八九十1-9]0?)") {
                return k8PlayCount(match.groups.first ?? "").map(String.init) ?? ""
            }
            return ""
        case .fc3d, .pl3:
            // 体彩印的是「组选6复式票」「组选3复式票」，福彩印「组六」「组三」
            if text.range(of: "组六|组6|组选6|组选六", options: .regularExpression) != nil { return "group6" }
            if text.range(of: "组三|组3|组选3|组选三", options: .regularExpression) != nil { return "group3" }
            // 「组选」要留空：体彩排列3 只印这两个字，具体是组三还是组六
            // 得看号码有没有重复，交给 `perLineModes` 逐注判断。
            // 这一句必须排在「直选」前面 —— 否则「组选单式票」里的"选"字
            // 匹配不到，但将来若有票同时印着两种字样会判错。
            if text.contains("组选") { return "" }
            if text.contains("单选") || text.contains("直选") { return "single" }
            return ""
        default:
            return ""
        }
    }

    private static func k8PlayCount(_ raw: String) -> Int? {
        let table = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
                     "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        if let value = table[raw] { return value }
        if let value = Int(raw), (1...10).contains(value) { return value }
        return nil
    }

    static func detectPlay(_ text: String) -> ScanPlay {
        if text.contains("胆拖") || text.range(of: "红胆|前区胆|后区胆|胆码|拖码", options: .regularExpression) != nil { return .dantuo }
        if text.contains("复式") || text.range(of: "红复|蓝复|第\\s*[①②③④⑤⑥1-6]\\s*位", options: .regularExpression) != nil { return .system }
        return .single
    }

    /// 票面正文（排除广告标语）是否明印「单式」。
    /// 明印单式票时绝不允许视觉票头分类模型反向覆盖成复式/胆拖/套餐。
    static func hasExplicitSinglePlay(_ text: String) -> Bool {
        normalize(text)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !isSlogan($0) }
            .contains { $0.contains("单式") }
    }

    /// 追加。
    ///
    /// 票面上的「追加」两个字未必印得清楚，但**单价一定是 3 元**（基本 2 元 +
    /// 追加 1 元），所以 `TicketScanReview` 还会拿合计金额再校一次。
    static func detectAddOn(_ text: String) -> Bool {
        text.range(of: "追加", options: .literal) != nil
    }

    /// 倍数。`倍数:3` 和 `3倍` 两种写法都有。
    static func extractMultiple(_ text: String) -> Int? {
        if let match = firstMatch(in: text, pattern: "倍\\s*数\\s*[:：]?\\s*([0-9OQDIloq|!]{1,2})") {
            return intValue(match.groups.first)
        }
        if let match = firstMatch(in: text, pattern: "([0-9OQDIloq|!]{1,2})\\s*倍") {
            return intValue(match.groups.first)
        }
        return nil
    }

    /// 追加多期：同一组号码连打 N 期，合计是 N 期总额。
    ///
    /// 只在写着玩法/倍数的那一行找 `N期`，否则「开奖期」「第26005期」
    /// 「028期开奖号码」里的「期」全都会被误当成期数。
    static func extractPeriods(_ text: String) -> Int {
        for line in normalize(text).split(separator: "\n").map(String.init) {
            guard line.range(of: "倍|复式票|胆拖票|单式票|追加", options: .regularExpression) != nil else { continue }
            guard let match = firstMatch(in: line, pattern: "(?<![第0-9])([0-9]{1,2})\\s*期"),
                  let value = intValue(match.groups.first), (2...20).contains(value) else { continue }
            return value
        }
        return 1
    }

    /// 期号：福彩 7 位（2026029），体彩 5 位（26005）。
    /// 期号印成 7 位 `YYYYNNN` 的彩种 —— 也就是福彩这一家。
    private static let sevenDigitIssueGames: Set<GameKey> = [.ssq, .qlc, .k8, .fc3d]

    static func extractIssue(_ text: String, game: GameKey) -> String {
        let lines = normalize(text).split(separator: "\n").map(String.init)
        // 福彩四个彩种的期号都是 7 位的 `YYYYNNN`（2026018），
        // 体彩四个是 5 位的 `YYNNN`（26042）。原来只给双色球开了 7 位这条路，
        // 七乐彩、快乐8、3D 全都读不到期号。
        if Self.sevenDigitIssueGames.contains(game) {
            for line in lines {
                // 「销售期:2026029-2470」也会命中，但它和开奖期是同一个号，没有影响
                if let match = firstMatch(in: line, pattern: "开奖期\\D{0,4}(20\\d{5})"),
                   let value = match.groups.first { return value }
            }
            for line in lines where !line.contains("开奖号码") {
                if let match = firstMatch(in: line, pattern: "(20\\d{5})"),
                   let value = match.groups.first { return value }
            }
            return ""
        }
        for line in lines {
            if let match = firstMatch(in: line, pattern: "第\\s*(2\\d{4})\\s*期"),
               let value = match.groups.first { return value }
        }
        for line in lines {
            if let match = firstMatch(in: line, pattern: "(?:^|\\D)(2\\d{4})\\s*期"),
               let value = match.groups.first { return value }
        }
        return ""
    }

    /// 票面日期。带时分秒的是出票时间，不带的才是开奖日。
    static func extractDrawDate(_ text: String) -> String {
        let source = normalize(text)
        var plain: [String] = []
        var timed: [String] = []
        for match in matches(in: source, pattern: "(20\\d{2})\\D{1,4}(\\d{1,2})\\D{1,4}(\\d{1,2})\\s*日?") {
            if let iso = isoDate(match.groups) { plain.append(iso) }
        }
        for match in matches(in: source, pattern: "(?:^|\\D)(2\\d)[-/]([01]?\\d)[-/]([0-3]?\\d)(?:\\s+([0-2]?\\d:[0-5]\\d:[0-5]\\d))?") {
            var groups = match.groups
            guard groups.count >= 3 else { continue }
            groups[0] = "20" + groups[0]
            guard let iso = isoDate(Array(groups.prefix(3))) else { continue }
            if groups.count >= 4 && !groups[3].isEmpty { timed.append(iso) } else { plain.append(iso) }
        }
        let limit = Calendar.current.component(.year, from: Date()) + 2
        if let candidate = plain.first(where: { Int($0.prefix(4)).map { $0 <= limit } ?? false }) {
            return candidate
        }
        return plain.first ?? timed.first ?? ""
    }

    private static func isoDate(_ groups: [String]) -> String? {
        guard groups.count >= 3,
              let year = Int(groups[0]), let month = Int(groups[1]), let day = Int(groups[2]),
              (2020...2099).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// 「合计」这两个字在热敏票上的替身。
    ///
    /// 真机实测：排列3 那张的识别原文是 `组选单式票 1倍 台计6元` ——
    /// `合` 被认成 `台`（就差顶上那一横），整张票的金额校验就此没了。
    /// 数字那边早有 `confusion` 表兜着（`O→0`、`I→1`…），汉字这边一个都没有。
    ///
    /// **范围严格限死在金额这一条正则里。** 前缀照旧是必须的 ——
    /// 票底那行「感谢您为公益事业贡献 2.04元」没有这个前缀，
    /// 不会被误当成票面合计。
    private static let totalPrefix = "[合台亼仓共坏总怠]\\s*[计汁讣针]"
    /// 「元」的替身。`兀` 少一横，`无` 多一横，都是实际见过的误读。
    private static let yuanChar = "[元兀无π]"

    static func extractTotal(_ text: String) -> Double? {
        let total = "(?:\(totalPrefix))\\D{0,4}(\\d{1,6})(?:\\.\\d{1,2})?\\s*\(yuanChar)"
        for line in normalize(text).split(separator: "\n").map(String.init) {
            if let match = firstMatch(in: line, pattern: total),
               let value = match.groups.first.flatMap(Double.init) { return value }
            // `￥:32.00元`
            if let match = firstMatch(in: line, pattern: "[￥¥]\\s*[:：]?\\s*(\\d{1,6})(?:\\.\\d{1,2})?\\s*\(yuanChar)?"),
               let value = match.groups.first.flatMap(Double.init) { return value }
        }
        return nil
    }

    // MARK: - 多张票

    /// 一张照片里可能有好几张票。文本已经按版面切好块时直接逐块解析；
    /// 没切好时按票头（玩法 / 中国福利彩票 / 超级大乐透）再切一次。
    static func splitBlocks(_ text: String) -> [String] {
        let lines = normalize(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [[String]] = []
        for line in lines {
            let isHeader = !isSlogan(line) && line.range(of: "玩法\\s*[:：]|中国福利彩票|超级大乐透|CHINA WELFARE|体彩",
                                      options: [.regularExpression, .caseInsensitive]) != nil
            // 票头只有在当前这块**已经有号码内容**时才另起一块。
            //
            // 一张票的抬头往往连着好几行都算票头：「中国福利彩票」一行、
            // 「玩法:双色球-单式」又一行。无条件切的话它们会被拆成两块，
            // 而带彩种名的那块因为没有数字被过滤掉，剩下的一块认不出彩种，
            // 整张票就白扫了。
            let currentHasNumbers = blocks.last?.contains { $0.contains(where: \.isNumber) } ?? false
            let firstPlayField = line.contains("玩法") && blocks.last.map { previous in
                hasWelfareIssuer(previous.joined(separator: "\n"))
                    && !previous.contains { $0.contains("玩法") }
                    && !previous.contains { $0.range(of: lineIndexPrefix, options: .regularExpression) != nil }
            } == true
            if blocks.isEmpty || (isHeader && currentHasNumbers && !firstPlayField) {
                blocks.append([line])
            } else {
                blocks[blocks.count - 1].append(line)
            }
        }
        return blocks.map { $0.joined(separator: "\n") }.filter { $0.contains(where: \.isNumber) }
    }

    // MARK: - 总入口

    /// 版面已经切好的多块文本。扫描器用几何方式分出每张票之后走这条路。
    static func parse(blocks: [String], game: GameKey? = nil) -> ScanResult {
        var result = ScanResult()
        result.rawText = blocks.joined(separator: "\n\n———\n\n")
        for block in blocks {
            // 每一块自己可能还印着不止一张票（同一张纸上连着打的）
            let pieces = splitBlocks(block)
            let candidates = pieces.count > 1 ? pieces : [block]
            for piece in candidates {
                for var ticket in parseTickets(piece, game: game) {
                    ticket.warnings = validate(ticket)
                    result.tickets.append(ticket)
                }
            }
        }
        result.warnings = summary(for: result.tickets)
        return result
    }

    static func parse(_ rawText: String, game: GameKey? = nil) -> ScanResult {
        parse(blocks: splitBlocks(rawText), game: game)
    }

    /// 用票面合计金额反查注数。这是最有价值的一道校验 ——
    /// 复式和胆拖的注数是算出来的，只要少读或多读一个号，注数就会差很多，
    /// 而合计金额是票面上白纸黑字印着的。
    static func validate(_ ticket: ScannedTicket) -> [String] {
        var warnings: [String] = []
        if ticket.count == 0 {
            warnings.append("这张票没读出有效号码，请手动补。")
        }
        if ticket.issue.isEmpty {
            warnings.append("没识别到期号，请点期号那一行从开奖日历里选。")
        }
        guard let total = ticket.totalAmount, ticket.count > 0 else { return warnings }

        if abs(ticket.totalCost - total) < 0.5 { return warnings }

        // 追加与否已经在 `reconcileAddOn` 里按单价校正过、也告诉用户了，
        // 走到这里还对不上，就是号码真的读错了。
        warnings.append("票面合计 \(MoneyText.format(total))，按识别结果算是 \(MoneyText.format(ticket.totalCost))（\(ticket.count) 注 × \(ticket.multiple) 倍\(ticket.periods > 1 ? " × \(ticket.periods) 期" : "")），请核对号码。")
        return warnings
    }

    /// 用票面合计反推单价，把追加标志纠正过来。返回一句给用户看的说明。
    ///
    /// 大乐透追加是 3 元一注（2 元基本 + 1 元追加）。票面上「追加」两个字
    /// 经常被折痕或兑奖章盖掉，但合计金额是白纸黑字印着的：
    /// 合计 ÷（注数 × 倍数 × 期数）等于 3 就一定是追加票。
    ///
    /// **必须把说明显示出来** —— 这一步会把单注价格从 2 元改成 3 元，
    /// 是记账口径的变化，悄悄改掉的话用户对不上账也不知道是哪一步动的。
    @discardableResult
    static func reconcileAddOn(_ ticket: inout ScannedTicket) -> String? {
        guard ticket.game == .dlt, let total = ticket.totalAmount, ticket.count > 0 else { return nil }
        // 套餐票没读全的时候注数是少的，拿合计去除只会除出一个假的「3 元一注」。
        guard !ticket.packageBlockMissing else { return nil }
        let units = Double(ticket.count * ticket.multiple * ticket.periods)
        guard units > 0 else { return nil }
        let unit = total / units
        if abs(unit - 3) < 0.01, !ticket.addOn {
            ticket.addOn = true
            return "票面合计 \(MoneyText.format(total)) 折下来是 3 元一注，按追加票记（已自动勾上「票面追加」）。"
        }
        if abs(unit - 2) < 0.01, ticket.addOn {
            ticket.addOn = false
            return "票面合计 \(MoneyText.format(total)) 折下来是 2 元一注，不是追加票（已自动取消「票面追加」）。"
        }
        return nil
    }

    static func summary(for tickets: [ScannedTicket]) -> [String] {
        var warnings: [String] = []
        if tickets.isEmpty {
            warnings.append("没认出票面号码。支持双色球、大乐透、七乐彩、快乐8、3D、排列3、排列5、七星彩的单式、复式及对应胆拖票。")
        } else if tickets.count > 1 {
            warnings.append("这张照片里认出了 \(tickets.count) 张票，请逐张核对。")
        }
        return warnings
    }

    // MARK: - 正则辅助

    struct RegexMatch {
        var range: NSRange
        var groups: [String]
        var length: Int
    }

    static func firstMatch(in text: String, pattern: String) -> RegexMatch? {
        matches(in: text, pattern: pattern).first
    }

    static func matches(in text: String, pattern: String) -> [RegexMatch] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).map { match in
            var groups: [String] = []
            for index in 1..<match.numberOfRanges {
                let range = match.range(at: index)
                groups.append(range.location == NSNotFound ? "" : nsText.substring(with: range))
            }
            return RegexMatch(range: match.range, groups: groups, length: match.range.length)
        }
    }
}
