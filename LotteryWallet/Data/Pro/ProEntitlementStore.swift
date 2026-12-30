import Foundation
import Observation
import StoreKit

/// 对个号 Pro 内购商品标识（两档制：免费版 + 单一永久买断非消耗型内购）。
enum ProProductID {
    static let lifetime = "com.wenjinliu.lotterywallet.pro.lifetime"
    static let fallbackTitle = "永久买断 Pro"
    static let fallbackPrice = "$19.99"
    static let subtitle = "一次买断，永久解锁全部 Pro 功能，无任何订阅续费"
}

/// 触发 Pro 权益介绍页时的关注点（用于高亮对应特性）。
enum ProFeature: String, Identifiable, CaseIterable, Sendable {
    case ocr
    case notifications
    case sync
    case stats

    var id: String { rawValue }
}

/// 2.0 免费转型配置。切换 App Store Connect 为免费下载前核对 `legacyPaidCutoffBuild` 与 `unlockInTestFlight`。
enum ProConfig {
    /// 首个免费下载版本的构建号门槛：所有低于此构建号的 1.x 付费买断用户自动永久继承 Pro。
    static let legacyPaidCutoffBuild = 385
    /// 语义化版本号门槛（兼容非纯数字原始版本字符串）。
    static let legacyPaidSemverCutoff = "2.0.0"
    /// TestFlight / Sandbox 自测阶段自动全功能解锁开关（仅在 Sandbox/TF 环境生效，正式 App Store 生产环境永远忽略）。
    /// 后续在 App Store Connect 建好内购商品并准备测试免费额度与支付流时改为 `false`。
    static let unlockInTestFlight = true
}

/// 老买断用户识别规则（纯函数，独立可测）。
///
/// iOS 正式版 `AppTransaction.originalAppVersion` 返回首次购买时的 `CFBundleVersion`（整数构建号，
/// 如 `73`、`129`）；Xcode StoreKit 沙盒环境下默认返回 `"1.0"`，默认不将其误判为老付费用户。
enum LegacyVersionGate {
    static func isLegacyPaidVersion(_ originalAppVersion: String,
                                    cutoffBuild: Int = ProConfig.legacyPaidCutoffBuild,
                                    cutoffSemver: String = ProConfig.legacyPaidSemverCutoff,
                                    allowSandboxPlaceholder: Bool = false) -> Bool {
        let trimmed = originalAppVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if let build = Int(trimmed) {
            return build > 0 && build < cutoffBuild
        }

        if trimmed == "1.0" && !allowSandboxPlaceholder {
            return false
        }

        let currentParts = parseSemver(trimmed)
        let cutoffParts = parseSemver(cutoffSemver)
        guard !currentParts.isEmpty, !cutoffParts.isEmpty else { return false }
        let count = max(currentParts.count, cutoffParts.count)
        for index in 0..<count {
            let lhs = index < currentParts.count ? currentParts[index] : 0
            let rhs = index < cutoffParts.count ? cutoffParts[index] : 0
            if lhs != rhs { return lhs < rhs }
        }
        return false
    }

    private static func parseSemver(_ raw: String) -> [Int] {
        let pieces = raw.split(separator: ".")
        guard !pieces.isEmpty else { return [] }
        var values: [Int] = []
        values.reserveCapacity(pieces.count)
        for piece in pieces {
            guard let number = Int(piece), number >= 0 else { return [] }
            values.append(number)
        }
        return values
    }
}

/// 当前用户的 Pro 权益来源（只有两档：免费版 vs 永久买断 Pro / 老用户自动继承 / TestFlight 体验）。
enum ProAccessSource: Equatable, Sendable {
    case none
    case legacyPaidUser
    case lifetime
    case testFlight

    var isPro: Bool { self != .none }

    var label: String {
        switch self {
        case .none: "免费版"
        case .legacyPaidUser: "早期支持者 · 永久 Pro"
        case .lifetime: "永久买断 Pro"
        case .testFlight: "TestFlight 体验 · 全功能已解锁"
        }
    }
}

/// StoreKit 2 单一买断权益中心：
/// - 启动监听 `Transaction.updates` 并校验 `Transaction.currentEntitlements` 中的永久买断商品；
/// - 校验 `AppTransaction.shared` 自动授予 1.x 老付费用户永久 Pro；
/// - 将只读状态写入 App Group 供通知扩展读取；若发生退款撤销则自动关闭远程开奖推送登记。
@MainActor
@Observable
final class ProEntitlementStore {
    private(set) var access: ProAccessSource = .none
    private(set) var lifetimeProduct: Product?
    private(set) var isLoadingProduct = false
    private(set) var isPurchasing = false
    private(set) var statusMessage: String?
    private(set) var loadError: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isTestFlightBuild: Bool
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    /// 识别当前运行包是否为真机 TestFlight（Sandbox 收据）。模拟器单测环境下恒为 `false`。
    static var isSandboxReceiptRuntime: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    private enum Keys {
        static let cachedPro = "pro.cached.active.v2"
        static let cachedLabel = "pro.cached.source.v2"
    }

    /// 实际生效的 Pro 状态：示例截图/UI 测试模式下默认放行，不阻塞现有界面测试流程。
    var isPro: Bool {
        #if DEBUG
        if DemoData.isEnabled { return true }
        #endif
        return access.isPro
    }

    var displayPrice: String {
        lifetimeProduct?.displayPrice ?? ProProductID.fallbackPrice
    }

    var displayLabel: String {
        if access.isPro { return access.label }
        return isPro ? ProAccessSource.lifetime.label : access.label
    }

    init(defaults: UserDefaults = .standard,
         isTestFlightOverride: Bool? = nil,
         unlockInTestFlight: Bool = ProConfig.unlockInTestFlight) {
        self.defaults = defaults
        let tf = isTestFlightOverride ?? Self.isSandboxReceiptRuntime
        self.isTestFlightBuild = unlockInTestFlight && tf
        if self.isTestFlightBuild {
            access = .testFlight
            ProAccessSnapshot.write(isActive: true)
        } else if defaults.bool(forKey: Keys.cachedPro) {
            let source = defaults.string(forKey: Keys.cachedLabel) ?? ""
            access = source == "legacy" ? .legacyPaidUser : .lifetime
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    func start() async {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard !hasStarted else { return }
        hasStarted = true
        startTransactionListener()
        async let entitlementTask: Void = refreshEntitlements()
        async let productTask: Void = loadProduct()
        _ = await (entitlementTask, productTask)
    }

    func loadProduct() async {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard !isLoadingProduct else { return }
        isLoadingProduct = true
        loadError = nil
        defer { isLoadingProduct = false }
        do {
            let fetched = try await Product.products(for: [ProProductID.lifetime])
            lifetimeProduct = fetched.first
            if lifetimeProduct == nil {
                loadError = "商品信息暂未同步，请稍后重试"
            }
        } catch {
            loadError = "暂时无法获取商品价格，请检查网络后重试"
        }
    }

    func refreshEntitlements() async {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        var resolved: ProAccessSource = .none

        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.revocationDate == nil else { continue }
            if transaction.productID == ProProductID.lifetime {
                resolved = .lifetime
                break
            }
        }

        if resolved == .none {
            if let verification = try? await AppTransaction.shared,
               case .verified(let appTransaction) = verification {
                if LegacyVersionGate.isLegacyPaidVersion(appTransaction.originalAppVersion) {
                    resolved = .legacyPaidUser
                } else if ProConfig.unlockInTestFlight && appTransaction.environment == .sandbox {
                    resolved = .testFlight
                }
            }
        }

        if resolved == .none && isTestFlightBuild {
            resolved = .testFlight
        }

        applyResolvedAccess(resolved)
    }

    @discardableResult
    func purchaseLifetime() async -> Bool {
        if lifetimeProduct == nil {
            await loadProduct()
        }
        guard let product = lifetimeProduct else {
            statusMessage = loadError ?? "商品信息尚未加载完成，请稍后重试"
            return false
        }
        guard !isPurchasing else { return false }
        isPurchasing = true
        statusMessage = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    statusMessage = "购买凭证校验未通过，请稍后重试"
                    return false
                }
                await transaction.finish()
                await refreshEntitlements()
                statusMessage = "已解锁 \(access.label)"
                return true
            case .userCancelled:
                return false
            case .pending:
                statusMessage = "交易正在等待批准，完成后将自动生效"
                return false
            @unknown default:
                return false
            }
        } catch {
            statusMessage = "未能完成购买：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func restorePurchases() async -> Bool {
        guard !isPurchasing else { return false }
        isPurchasing = true
        statusMessage = nil
        defer { isPurchasing = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isPro {
                statusMessage = "已恢复权益：\(access.label)"
                return true
            } else {
                statusMessage = "未找到可恢复的买断记录"
                return false
            }
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: - 内部同步

    private func startTransactionListener() {
        updatesTask?.cancel()
        updatesTask = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self.refreshEntitlements()
                }
            }
        }
    }

    private func applyResolvedAccess(_ resolved: ProAccessSource) {
        access = resolved
        defaults.set(resolved.isPro, forKey: Keys.cachedPro)
        switch resolved {
        case .none:
            defaults.removeObject(forKey: Keys.cachedLabel)
        case .legacyPaidUser:
            defaults.set("legacy", forKey: Keys.cachedLabel)
        case .lifetime:
            defaults.set("lifetime", forKey: Keys.cachedLabel)
        case .testFlight:
            // 不把 TestFlight 临时解锁写入永久缓存，避免后续关闭开关或切正式包残留
            defaults.set(false, forKey: Keys.cachedPro)
            defaults.removeObject(forKey: Keys.cachedLabel)
        }
        ProAccessSnapshot.write(isActive: resolved.isPro)

        // 若因退款撤销等原因失去 Pro 权益，自动取消远程开奖推送登记。
        if !resolved.isPro && DrawPushCenter.shared.isEnabled {
            Task { await DrawPushCenter.shared.disable() }
        }
    }
}
