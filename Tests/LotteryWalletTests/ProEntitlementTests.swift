import XCTest
@testable import LotteryWallet

/// 2.0 两档制商业化（免费版 + 单一永久买断 Pro）、老付费用户继承与月度 6 次 AI OCR 额度的单元测试。
final class ProEntitlementTests: XCTestCase {

    // MARK: - ScanQuotaStore（每月 6 次免费离线 AI 识票）

    @MainActor
    func testScanQuotaStartsAtSixConsumesAndResetsNextBeijingMonth() throws {
        let suite = "test.scan.quota.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var currentDate = try XCTUnwrap(DateText.parse("2026-12-29 20:00:00"))
        let store = ScanQuotaStore(defaults: defaults, now: { currentDate })

        XCTAssertEqual(ScanQuotaStore.monthlyFreeLimit, 6)
        XCTAssertEqual(store.remaining(), 6)
        XCTAssertTrue(store.canUseAIEngine(isPro: false))

        for step in 1...6 {
            store.consumeOne()
            XCTAssertEqual(store.remaining(), 6 - step)
        }
        // 扣完 6 次后免费用户不可继续走 AI 引擎，再调也不会变成负数
        XCTAssertEqual(store.remaining(), 0)
        XCTAssertFalse(store.canUseAIEngine(isPro: false))
        XCTAssertTrue(store.canUseAIEngine(isPro: true))
        store.consumeOne()
        XCTAssertEqual(store.remaining(), 0)

        // 跨过北京时间自然月（2027-01-01），额度自动重置为 6 次
        currentDate = try XCTUnwrap(DateText.parse("2027-01-01 00:05:00"))
        XCTAssertEqual(store.remaining(), 6)
        XCTAssertTrue(store.canUseAIEngine(isPro: false))

        // 重建实例应从 UserDefaults 持久化恢复同月已用次数
        store.consumeOne()
        store.consumeOne()
        let reloaded = ScanQuotaStore(defaults: defaults, now: { currentDate })
        XCTAssertEqual(reloaded.remaining(), 4)
    }

    // MARK: - LegacyVersionGate（1.x 老付费用户自动永久继承）

    func testLegacyVersionGateHandlesProductionBuildNumbersSemverAndSandbox() {
        // 正式版 iOS 返回构建号整数（低于 cutoff 的 1.x 构建全部自动继承）
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("73", cutoffBuild: 385))
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("129", cutoffBuild: 385))
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("384", cutoffBuild: 385))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("385", cutoffBuild: 385))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("400", cutoffBuild: 385))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("0", cutoffBuild: 385))

        // Xcode 沙盒默认 "1.0" 不误判为老付费用户
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("1.0"))
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("1.0", allowSandboxPlaceholder: true))

        // 语义化版本号兼容
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("1.3.1", cutoffSemver: "2.0.0"))
        XCTAssertTrue(LegacyVersionGate.isLegacyPaidVersion("1.9.9", cutoffSemver: "2.0.0"))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("2.0.0", cutoffSemver: "2.0.0"))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("2.1.0", cutoffSemver: "2.0.0"))

        // 空值与非法字符串
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion(""))
        XCTAssertFalse(LegacyVersionGate.isLegacyPaidVersion("invalid"))
    }

    // MARK: - ProAccessSnapshot（App Group 通知扩展只读状态）

    func testProAccessSnapshotExtensionFallbackAndToggle() throws {
        let suite = "test.pro.snapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // 从未写入（升级过渡期）默认放行，不误伤老买断用户
        XCTAssertTrue(ProAccessSnapshot.isAllowedForExtension(defaults: defaults))

        ProAccessSnapshot.write(isActive: false, defaults: defaults)
        XCTAssertFalse(ProAccessSnapshot.isAllowedForExtension(defaults: defaults))

        ProAccessSnapshot.write(isActive: true, defaults: defaults)
        XCTAssertTrue(ProAccessSnapshot.isAllowedForExtension(defaults: defaults))
    }

    // MARK: - 两档权益状态模型

    func testProAccessSourceTwoTierModel() {
        XCTAssertFalse(ProAccessSource.none.isPro)
        XCTAssertEqual(ProAccessSource.none.label, "免费版")

        XCTAssertTrue(ProAccessSource.lifetime.isPro)
        XCTAssertEqual(ProAccessSource.lifetime.label, "永久买断 Pro")

        XCTAssertTrue(ProAccessSource.legacyPaidUser.isPro)
        XCTAssertEqual(ProAccessSource.legacyPaidUser.label, "早期支持者 · 永久 Pro")

        XCTAssertTrue(ProAccessSource.testFlight.isPro)
        XCTAssertEqual(ProAccessSource.testFlight.label, "TestFlight 体验 · 全功能已解锁")
    }

    @MainActor
    func testTestFlightUnlockEnabledOnlyInTestFlightAndDoesNotAffectProduction() throws {
        let suite = "test.pro.tf.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // TestFlight 环境 + 开关打开：启动即解锁全功能
        let tfStore = ProEntitlementStore(defaults: defaults, isTestFlightOverride: true, unlockInTestFlight: true)
        XCTAssertTrue(tfStore.isPro)
        XCTAssertEqual(tfStore.access, .testFlight)

        // 生产 App Store 环境：即使开关仍为 true 也不会误解锁免费用户
        let prodStore = ProEntitlementStore(defaults: defaults, isTestFlightOverride: false, unlockInTestFlight: true)
        XCTAssertFalse(prodStore.isPro)
        XCTAssertEqual(prodStore.access, .none)

        // 后续关闭 TestFlight 解锁开关后，TF 也会按免费版走以便自测内购
        let tfLocked = ProEntitlementStore(defaults: defaults, isTestFlightOverride: true, unlockInTestFlight: false)
        XCTAssertFalse(tfLocked.isPro)
        XCTAssertEqual(tfLocked.access, .none)
    }
}
