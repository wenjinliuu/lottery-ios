import SwiftUI
import SwiftData
import UIKit
import UserNotifications
import Observation

@main
struct LotteryWalletApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var drawStore: DrawStore
    @State private var settings: AppSettings
    /// 数据库的健康状态。建库和它一起产生，见 `ModelStore`。
    @State private var storeHealth: StoreHealth
    @State private var backupCenter = BackupCenter()
    @State private var entitlements = ProEntitlementStore()
    @State private var scanQuota = ScanQuotaStore()
    #if DEBUG && targetEnvironment(simulator)
    @State private var storeNotificationStatus = "请求系统通知权限"
    #endif
    private let container: ModelContainer

    /// **建库不再用 `.modelContainer(for:)`。**
    ///
    /// 那一行默认 `cloudKitDatabase: .automatic` —— 只要 App 带着 iCloud
    /// 权限，本地库就会被自动切成 CloudKit 同步，而 `TicketRecord` 上的
    /// `@Attribute(.unique)` 是 CloudKit 镜像不支持的。加一个权限就能让库
    /// 打不开，这种耦合必须断掉。理由全写在 `ModelStore` 里。
    ///
    /// `--demo-data` 启动时换成装着示例票据的内存库，见 `DemoData`。
    init() {
        let health = StoreHealth()
        let draws = DrawStore()
        #if DEBUG
        if DemoData.isEnabled {
            // 偏好的默认值要在 AppSettings 读取之前注册好
            DemoData.registerDefaults()
            container = DemoData.makeContainer()
            if DemoData.isStoreWalletEnabled {
                draws.merge(DemoData.storeWalletDraws())
            }
        } else {
            container = ModelStore.makeContainer(health: health)
        }
        // 开奖通知在后台把 App 叫起来时没有任何视图，数据库只能从这里拿。
        // 示例模式的内存库不交出去：那里面是假票据。
        if !DemoData.isEnabled && health.isHealthy { DrawPushCenter.shared.connectWallet(container) }
        #else
        container = ModelStore.makeContainer(health: health)
        if health.isHealthy { DrawPushCenter.shared.connectWallet(container) }
        #endif
        _drawStore = State(initialValue: draws)
        _storeHealth = State(initialValue: health)
        _settings = State(initialValue: AppSettings())
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG && targetEnvironment(simulator)
                if DemoData.isEnabled, ProcessInfo.processInfo.arguments.contains("--open-notification-settings") {
                    Text("跳转系统通知设置")
                        .task {
                            try? await Task.sleep(for: .milliseconds(350))
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                await UIApplication.shared.open(url)
                            }
                        }
                } else if DemoData.isEnabled, ProcessInfo.processInfo.arguments.contains("--store-notification") {
                    Text(storeNotificationStatus)
                        .accessibilityIdentifier("store.notification.status")
                        .task { await scheduleStoreNotifications() }
                } else {
                    RootView()
                }
                #else
                RootView()
                #endif
            }
                .environment(drawStore)
                .environment(settings)
                .environment(storeHealth)
                .environment(backupCenter)
                .environment(entitlements)
                .environment(scanQuota)
                .preferredColorScheme(settings.colorScheme)
        }
        .modelContainer(container)
    }
    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    private func scheduleStoreNotifications() async {
        // 等 App 窗口真正进入 active 并完成首帧展示再弹系统权限框，
        // 避免 iOS 模拟器在 scene 激活前调用 requestAuthorization 导致弹窗丢失、异步永久挂起。
        for _ in 0..<20 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(150))
        }
        try? await Task.sleep(for: .milliseconds(450))
        let allowProvisional = ProcessInfo.processInfo.arguments.contains("--store-notification-provisional")
        let authOptions: UNAuthorizationOptions = allowProvisional ? [.alert, .sound, .provisional] : [.alert, .sound]
        let center = UNUserNotificationCenter.current()
        var freshlyAuthorized = false
        do {
            let existing = await center.notificationSettings()
            let alreadyAuthorized = existing.authorizationStatus == .authorized
                || (allowProvisional && existing.authorizationStatus == .provisional)
            if allowProvisional || !alreadyAuthorized {
                guard try await center.requestAuthorization(options: authOptions) else {
                    storeNotificationStatus = "系统权限已关闭"
                    return
                }
                freshlyAuthorized = true
            }
        } catch {
            storeNotificationStatus = "排程失败：\(error.localizedDescription)"
            return
        }
        storeNotificationStatus = "已授权，等待排程"
        // iOS 27 模拟器点完「允许」后 usernoted 偶尔滞后才把授权写入通知仓库，
        // 立刻调 add() 会抛 Source is not authorized，这里确认状态并给仓库落盘留出缓冲。
        for _ in 0..<8 {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .authorized
                || (allowProvisional && settings.authorizationStatus == .provisional) {
                break
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        if freshlyAuthorized {
            try? await Task.sleep(for: .milliseconds(1000))
        }
        let examples: [(GameKey, String, String)] = [
            (.pl5, "排列 5 26308 期开奖", "3 6 2 9 1"),
            (.dlt, "大乐透 26132 期开奖", "02 09 16 26 35 + 06 11"),
            (.ssq, "双色球 2026134 期开奖", "04 05 10 17 21 32 + 08")
        ]
        center.removeAllDeliveredNotifications()
        do {
            for (index, example) in examples.enumerated() {
                let (game, title, numbers) = example
                let raw = UNMutableNotificationContent()
                raw.title = title
                raw.body = numbers
                var draw = Draw()
                draw.gameKey = game
                var summary = DrawNotificationStore.Summary()
                summary.purchased = game == .pl5 ? 1 : 2
                summary.cost = Double(summary.purchased * 2)
                if game == .ssq {
                    summary.winners = 1
                    summary.prize = 5
                }
                guard let content = DrawPushPayload.personalizedContent(raw, draw: draw, summary: summary) else { return }
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(5 + index), repeats: false)
                let request = UNNotificationRequest(identifier: "store-" + game.rawValue,
                                                    content: content, trigger: trigger)
                var lastError: Error?
                for attempt in 0..<6 {
                    do {
                        try await center.add(request)
                        lastError = nil
                        break
                    } catch {
                        lastError = error
                        if attempt == 2 {
                            _ = try? await center.requestAuthorization(options: authOptions)
                        }
                        if attempt < 5 {
                            try? await Task.sleep(for: .milliseconds(700))
                        }
                    }
                }
                if let lastError { throw lastError }
            }
            storeNotificationStatus = "已排程 3 条"
        } catch {
            let s = await center.notificationSettings()
            storeNotificationStatus = "排程失败[auth=\(s.authorizationStatus.rawValue),alert=\(s.alertSetting.rawValue)]：\(error.localizedDescription)"
            return
        }
    }
    #endif
}

/// 用户偏好。全部落在 UserDefaults，和票据数据分开。
@MainActor
@Observable
final class AppSettings {
    /// 开奖后自动核对。
    var autoCheck: Bool {
        didSet { defaults.set(autoCheck, forKey: Keys.autoCheck) }
    }

    /// 外观：跟随系统 / 浅色 / 深色。
    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    /// 上次导出备份的时间，超过 7 天在设置页提醒。
    var lastBackupAt: Date? {
        didSet { defaults.set(lastBackupAt?.timeIntervalSince1970 ?? 0, forKey: Keys.lastBackup) }
    }

    /// 自动备份存到 iCloud。**默认关闭** —— 数据出不出这台设备
    /// 是用户的选择，不该由我们替他决定，隐私政策也是照着这个写的。
    var iCloudBackupEnabled: Bool {
        didSet { defaults.set(iCloudBackupEnabled, forKey: Keys.iCloudBackup) }
    }

    /// 理性购彩提示是否已确认过。
    var responsibleAcknowledged: Bool {
        didSet { defaults.set(responsibleAcknowledged, forKey: Keys.responsible) }
    }

    #if DEBUG
    /// 识别调试图。**仅 Debug 构建编译，Release 正式版不包含调试开关。**
    var debugVision: Bool {
        didSet { defaults.set(debugVision, forKey: Keys.debugVision) }
    }
    #endif

    /// 「结果已读」这个状态是后加的，老库里全是 nil。
    /// 首次启动时回填一次，之后不再重复扫全表。
    var seenBackfilled: Bool {
        didSet { defaults.set(seenBackfilled, forKey: Keys.seenBackfilled) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let autoCheck = "lottery.autoCheck"
        static let appearance = "lottery.appearance"
        static let lastBackup = "lottery.lastBackupAt"
        static let responsible = "lottery.responsibleAck"
        static let seenBackfilled = "lottery.resultSeenBackfilled.v1"
        #if DEBUG
        static let debugVision = "lottery.debugVision"
        #endif
        static let iCloudBackup = "lottery.iCloudBackup"
    }

    init() {
        autoCheck = defaults.object(forKey: Keys.autoCheck) as? Bool ?? true
        appearance = Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        let stamp = defaults.double(forKey: Keys.lastBackup)
        lastBackupAt = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        responsibleAcknowledged = defaults.bool(forKey: Keys.responsible)
        seenBackfilled = defaults.bool(forKey: Keys.seenBackfilled)
        #if DEBUG
        debugVision = defaults.bool(forKey: Keys.debugVision)
        #endif
        iCloudBackupEnabled = defaults.bool(forKey: Keys.iCloudBackup)
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// 距上次备份的天数，从未备份返回 nil。
    var daysSinceBackup: Int? {
        guard let lastBackupAt else { return nil }
        return Calendar.current.dateComponents([.day], from: lastBackupAt, to: Date()).day
    }

    var backupNeedsAttention: Bool {
        guard let days = daysSinceBackup else { return true }
        return days >= 7
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark

        var id: String { rawValue }

        var label: String {
            switch self {
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }

        var symbol: String {
            switch self {
            case .system: "circle.lefthalf.filled"
            case .light: "sun.max"
            case .dark: "moon"
            }
        }
    }
}
