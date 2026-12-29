import SwiftUI

/// 「对个号 Pro」永久买断升级页（两档制：免费版 vs 单一永久买断，无任何订阅续费）。
struct ProPaywallView: View {
    var highlightedFeature: ProFeature? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(ProEntitlementStore.self) private var entitlements
    @Environment(ScanQuotaStore.self) private var scanQuota
    @Environment(ToastCenter.self) private var showToast

    private struct HeroBall: Identifiable {
        let color: BallColor
        let offsetY: CGFloat
        var id: String { color.rawValue }
    }

    private static let heroBalls: [HeroBall] = [
        HeroBall(color: .red, offsetY: -3),
        HeroBall(color: .blue, offsetY: 3),
        HeroBall(color: .yellow, offsetY: -3),
        HeroBall(color: .k8orange, offsetY: 3)
    ]

    private struct FeatureItem: Identifiable {
        let feature: ProFeature
        let symbol: String
        let tint: Color
        let title: String
        let detail: String

        var id: ProFeature { feature }
    }

    private var features: [FeatureItem] {
        [
            FeatureItem(
                feature: .ocr,
                symbol: "viewfinder.circle.fill",
                tint: BallColor.blue.accentColor,
                title: "无限次离线 AI 高精度识票",
                detail: "自训 6 模型离线交叉复核、多张同拍连扫与复式/胆拖全票型支持（免费版每月含 \(ScanQuotaStore.monthlyFreeLimit) 次 AI 体验）"
            ),
            FeatureItem(
                feature: .notifications,
                symbol: "bell.badge.fill",
                tint: BallColor.red.accentColor,
                title: "开奖直达通知",
                detail: "开奖后自动推送并在手机本地私密核对票夹，锁屏直报中奖与金额，票据永不上传"
            ),
            FeatureItem(
                feature: .sync,
                symbol: "icloud.fill",
                tint: BallColor.fc3d.accentColor,
                title: "iCloud 自动云备份与后续云同步",
                detail: "支持 iCloud 自动快照备份，并永久包含后续多设备电子记录增量同步（不传原票照片）"
            ),
            FeatureItem(
                feature: .stats,
                symbol: "sparkles",
                tint: BallColor.yellow.accentColor,
                title: "一次买断，持续更新全包含",
                detail: "未来新增桌面小组件、年度账单卡片、CSV 导出等进阶能力全部直接解锁，绝无二次订阅"
            )
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroHeader
                    featureListCard
                    purchaseCard
                    footerSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .background { HomeAmbientBackdrop() }
            .navigationTitle("对个号 Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if entitlements.lifetimeProduct == nil {
                    await entitlements.loadProduct()
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    // MARK: - 顶部视觉焦点

    private var heroHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: -6) {
                ForEach(Self.heroBalls) { ball in
                    BallSurface(color: ball.color)
                        .frame(width: 30, height: 30)
                        .shadow(color: ball.color.deep.opacity(0.28), radius: 5, y: 2)
                        .offset(y: ball.offsetY)
                }
            }
            .padding(.top, 6)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("对个号 Pro")
                    .font(.system(.title, design: .rounded, weight: .bold))
                Text("一次买断，永久解锁全部进阶能力\n无月费、无年费、不自动续订")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 权益清单

    private var featureListCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("免费版与永久买断 Pro 对比")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 12) {
                ForEach(features) { item in
                    let isHighlighted = highlightedFeature == item.feature
                    HStack(alignment: .top, spacing: 12) {
                        SettingsIcon(symbol: item.symbol, tint: item.tint, size: 32)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(isHighlighted ? 10 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isHighlighted ? item.tint.opacity(0.10) : Color.clear)
                    )
                }
            }

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(Palette.live)
                Text("免费版永久保留：全部 8 彩种实时开奖、手动录入、打开应用自动核对、本机备份与 JSON 导出导入，以及每月 \(ScanQuotaStore.monthlyFreeLimit) 次离线 AI 识票。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentCard(cornerRadius: 22)
    }

    // MARK: - 单一永久买断卡片

    private var purchaseCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if entitlements.isPro {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(Palette.live)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("已解锁 \(entitlements.displayLabel)")
                            .font(.headline)
                        Text("所有 Pro 能力已在这台设备上永久生效，感谢支持独立开发。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(ProProductID.fallbackTitle)
                                .font(.headline)
                            Text("一次性买断")
                                .scaledFont(10, weight: .bold)
                                .foregroundStyle(BallColor.blue.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(BallColor.blue.accentColor.opacity(0.14), in: Capsule())
                        }
                        Text(ProProductID.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if entitlements.isLoadingProduct && entitlements.lifetimeProduct == nil {
                        ProgressView()
                    } else {
                        Text(entitlements.displayPrice)
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                }

                if let status = entitlements.statusMessage ?? entitlements.loadError {
                    HStack(spacing: 8) {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(Palette.warning)
                        Spacer(minLength: 4)
                        if entitlements.lifetimeProduct == nil {
                            Button("重试") {
                                Task { await entitlements.loadProduct() }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }

                Button {
                    Task {
                        let ok = await entitlements.purchaseLifetime()
                        if ok {
                            showToast("已解锁永久买断 Pro", symbol: "checkmark.seal.fill", feedback: .success)
                            dismiss()
                        }
                    }
                } label: {
                    if entitlements.isPurchasing {
                        ProgressView()
                            .tint(Palette.onAccent)
                    } else {
                        Text("立即买断 · \(entitlements.displayPrice)")
                    }
                }
                .buttonStyle(ProminentGlassButton(tint: BallColor.blue.accentColor, foreground: Palette.onAccent))
                .disabled(entitlements.isPurchasing)
                .accessibilityIdentifier("pro.purchase.lifetime")
            }
        }
        .contentCard(cornerRadius: 22, tint: entitlements.isPro ? Palette.live : BallColor.blue.accentColor)
    }

    // MARK: - 底部恢复与合规链接

    private var footerSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                Button("恢复购买") {
                    Task {
                        let restored = await entitlements.restorePurchases()
                        if restored {
                            showToast("已恢复 \(entitlements.displayLabel)", symbol: "checkmark.seal.fill", feedback: .success)
                            dismiss()
                        } else if let msg = entitlements.statusMessage {
                            showToast(msg, symbol: "info.circle")
                        }
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .disabled(entitlements.isPurchasing)

                Text("·").foregroundStyle(.tertiary)

                Link("隐私政策", destination: AboutView.privacyURL)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text("·").foregroundStyle(.tertiary)

                Link("技术支持", destination: AboutView.supportURL)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Text("费用由你的 Apple 账户一次性扣除，非订阅制，不会自动续费。历史已付费下载的老用户将自动永久继承 Pro 权益，也可点按「恢复购买」同步。")
                .scaledFont(10)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
    }
}
