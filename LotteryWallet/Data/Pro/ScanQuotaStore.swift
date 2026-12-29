import Foundation
import Observation

/// 免费版每月赠送的离线 AI 高精度识票额度追踪器。
///
/// 按北京时间自然月（`yyyy-MM`）自动清零，每月赠送 6 次（对应双色球 3 期 + 大乐透 3 期的一周 6 期节奏）；
/// 仅在一次 AI 识别成功产出可用票据时扣减，识别失败或取消不扣次。
@MainActor
@Observable
final class ScanQuotaStore {
    static let monthlyFreeLimit = 6

    private(set) var currentMonthKey: String
    private(set) var usedThisMonth: Int

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let nowProvider: () -> Date

    private enum Keys {
        static let month = "quota.aiScan.month.v1"
        static let used = "quota.aiScan.used.v1"
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { AppClock.now }) {
        self.defaults = defaults
        self.nowProvider = now
        let month = Self.monthKey(for: now())
        let savedMonth = defaults.string(forKey: Keys.month)
        if savedMonth == month {
            self.currentMonthKey = month
            self.usedThisMonth = max(0, defaults.integer(forKey: Keys.used))
        } else {
            self.currentMonthKey = month
            self.usedThisMonth = 0
            defaults.set(month, forKey: Keys.month)
            defaults.set(0, forKey: Keys.used)
        }
    }

    static func monthKey(for date: Date) -> String {
        String(DateText.day(date).prefix(7))
    }

    /// 跨月自动重置为满额。
    func syncMonth(at date: Date? = nil) {
        let month = Self.monthKey(for: date ?? nowProvider())
        guard month != currentMonthKey else { return }
        currentMonthKey = month
        usedThisMonth = 0
        defaults.set(month, forKey: Keys.month)
        defaults.set(0, forKey: Keys.used)
    }

    func remaining(at date: Date? = nil) -> Int {
        syncMonth(at: date)
        return max(0, Self.monthlyFreeLimit - usedThisMonth)
    }

    func canUseAIEngine(isPro: Bool, at date: Date? = nil) -> Bool {
        if isPro { return true }
        return remaining(at: date) > 0
    }

    /// 成功产出票据时扣减 1 次月度 AI 体验额度。
    func consumeOne(at date: Date? = nil) {
        syncMonth(at: date)
        usedThisMonth = min(Self.monthlyFreeLimit, usedThisMonth + 1)
        defaults.set(currentMonthKey, forKey: Keys.month)
        defaults.set(usedThisMonth, forKey: Keys.used)
    }
}
