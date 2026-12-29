import Observation
import SwiftUI

/// 原生 iOS 26 彩球摇号下拉刷新控制器：
/// - 正常下滑浏览列表时 overscroll 恒为 0，不触发任何视图重绘；
/// - 下拉超顶时按 0→1 进度驱动 4 颗彩球波浪升起，越过阈值给一记清晰触感；
/// - 松手后平滑落位为 52pt 刷新槽位，4 颗彩球做 3D 景深轨道交错旋转，彻底规避系统刷新控件卡顶问题。
@MainActor
@Observable
final class BallRefreshController {
    enum Phase: Equatable {
        case idle
        case pulling
        case refreshing
        case done
    }

    static let threshold: CGFloat = 64

    private(set) var phase: Phase = .idle
    private(set) var pullDistance: CGFloat = 0
    private(set) var isArmed = false
    /// 每次越过触发阈值时递增，用于驱动单次触感反馈。
    private(set) var armHapticTick = 0
    /// 每次刷新完成时递增，用于驱动完成轻震。
    private(set) var doneHapticTick = 0

    private var isInteracting = false

    var progress: Double {
        min(max(Double(pullDistance / Self.threshold), 0), 1.25)
    }

    var clampedProgress: Double {
        min(max(Double(pullDistance / Self.threshold), 0), 1)
    }

    func updatePull(_ overscroll: CGFloat) {
        guard phase == .idle || phase == .pulling else { return }
        pullDistance = overscroll
        if overscroll > 2 {
            if phase != .pulling { phase = .pulling }
            if !isArmed && overscroll >= Self.threshold {
                isArmed = true
                armHapticTick &+= 1
            } else if isArmed && overscroll < Self.threshold * 0.72 {
                isArmed = false
            }
        } else {
            if phase != .idle { phase = .idle }
            isArmed = false
        }
    }

    func updateScrollPhase(old: ScrollPhase, new: ScrollPhase, action: @escaping () async -> Void) {
        isInteracting = new == .interacting
        if old == .interacting && new != .interacting {
            guard phase == .pulling, isArmed else { return }
            trigger(action: action)
        }
    }

    func trigger(action: @escaping () async -> Void) {
        guard phase != .refreshing else { return }
        isArmed = false
        pullDistance = 0
        withAnimation(.spring(duration: 0.34, bounce: 0.14)) {
            phase = .refreshing
        }
        Task { @MainActor in
            let started = Date()
            await action()
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 0.55 {
                try? await Task.sleep(for: .milliseconds(Int((0.55 - elapsed) * 1000)))
            }
            doneHapticTick &+= 1
            withAnimation(.spring(duration: 0.28, bounce: 0.18)) {
                phase = .done
            }
            try? await Task.sleep(for: .milliseconds(320))
            withAnimation(.spring(duration: 0.34, bounce: 0.06)) {
                phase = .idle
            }
        }
    }
}

/// 彩球下拉刷新顶槽：
/// - 静止时高度为 0，零占位；
/// - 下拉时悬浮居中在顶部回弹空隙（`-pullDistance / 2`），不改变列表高度（零抖动）也不被筛选条遮挡；
/// - 松手进入刷新态后平滑展开为 52pt 顶槽，4 颗彩球在胶囊内做 3D 景深轨道交错旋转。
struct BallPullRefreshSlot: View {
    let controller: BallRefreshController
    var pullLabel: String = "下拉刷新"
    var armedLabel: String = "松手开始刷新"
    var refreshingLabel: String = "正在同步…"
    var doneLabel: String = "已同步"

    private var showsDockedSlot: Bool {
        controller.phase == .refreshing || controller.phase == .done
    }

    private var showsPullingPill: Bool {
        controller.phase == .pulling && controller.pullDistance > 8
    }

    var body: some View {
        ZStack {
            if showsDockedSlot {
                BallRefreshPill(
                    phase: controller.phase,
                    progress: 1,
                    isArmed: false,
                    pullLabel: pullLabel,
                    armedLabel: armedLabel,
                    refreshingLabel: refreshingLabel,
                    doneLabel: doneLabel
                )
                .transition(.scale(scale: 0.86).combined(with: .opacity))
            } else if showsPullingPill {
                let p = controller.clampedProgress
                BallRefreshPill(
                    phase: .pulling,
                    progress: p,
                    isArmed: controller.isArmed,
                    pullLabel: pullLabel,
                    armedLabel: armedLabel,
                    refreshingLabel: refreshingLabel,
                    doneLabel: doneLabel
                )
                .opacity(min(p * 1.35, 1))
                .scaleEffect(0.84 + 0.16 * p)
                .offset(y: -min(controller.pullDistance * 0.5, 48))
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: showsDockedSlot ? 52 : 0)
        .animation(.spring(duration: 0.34, bounce: 0.14), value: showsDockedSlot)
        .accessibilityHidden(!showsDockedSlot)
    }
}

private struct BallRefreshPill: View {
    let phase: BallRefreshController.Phase
    let progress: Double
    let isArmed: Bool
    let pullLabel: String
    let armedLabel: String
    let refreshingLabel: String
    let doneLabel: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let colors: [BallColor] = [.red, .blue, .yellow, .k8orange]

    private var caption: String {
        switch phase {
        case .idle, .pulling: isArmed ? armedLabel : pullLabel
        case .refreshing: refreshingLabel
        case .done: doneLabel
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if phase == .done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Palette.live)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            } else if phase == .refreshing {
                orbitingBalls
            } else {
                pullingBalls
            }

            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isArmed ? Color.primary : Color.secondary)
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassPill(interactive: false)
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 2)
    }

    /// 下拉阶段：4 颗彩球随拉动距离呈波浪依次弹起，越过阈值时紧凑齐平。
    private var pullingBalls: some View {
        HStack(spacing: isArmed ? 4 : 3) {
            ForEach(Array(Self.colors.enumerated()), id: \.element.rawValue) { index, color in
                let delay = Double(index) * 0.14
                let local = min(max((progress - delay) / (1 - delay * 0.6), 0), 1)
                let wave = isArmed ? 0 : -sin(local * .pi) * 5.5
                BallSurface(color: color)
                    .frame(width: 12, height: 12)
                    .scaleEffect(0.55 + 0.45 * local)
                    .offset(y: wave)
                    .shadow(color: isArmed ? color.deep.opacity(0.35) : .clear, radius: 2, y: 1)
            }
        }
        .frame(width: 58, height: 18)
        .animation(.spring(duration: 0.24, bounce: 0.28), value: isArmed)
    }

    /// 刷新中：4 颗彩球在透明胶囊内沿 3D 景深椭圆轨道交错翻滚，宛如摇号机。
    private var orbitingBalls: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * 3.4
            let states: [(index: Int, color: BallColor, x: CGFloat, y: CGFloat, depth: Double)] =
                Self.colors.enumerated().map { index, color in
                    let angle = t + Double(index) * (.pi / 2)
                    let x = CGFloat(cos(angle)) * 19
                    let y = CGFloat(sin(angle * 2)) * 3.2
                    let depth = (sin(angle) + 1) * 0.5 // 0(后) ... 1(前)
                    return (index, color, x, y, depth)
                }
                .sorted { $0.depth < $1.depth }

            ZStack {
                ForEach(states, id: \.index) { ball in
                    let scale = 0.74 + ball.depth * 0.34
                    BallSurface(color: ball.color)
                        .frame(width: 12, height: 12)
                        .scaleEffect(scale)
                        .opacity(0.68 + ball.depth * 0.32)
                        .shadow(color: ball.color.deep.opacity(0.28 * ball.depth), radius: 2, y: 1)
                        .offset(x: ball.x, y: ball.y)
                }
            }
            .frame(width: 58, height: 18)
        }
    }
}

/// 给任意 ScrollView 挂载彩球下拉刷新手势追踪与触感反馈。
extension View {
    func ballPullToRefresh(controller: BallRefreshController,
                           action: @escaping () async -> Void) -> some View {
        self
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                let overscroll = -(geo.contentOffset.y + geo.contentInsets.top)
                return overscroll > 2 ? min(overscroll, 140) : 0
            } action: { _, overscroll in
                controller.updatePull(overscroll)
            }
            .onScrollPhaseChange { oldPhase, newPhase in
                controller.updateScrollPhase(old: oldPhase, new: newPhase, action: action)
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: controller.armHapticTick)
            .sensoryFeedback(.success, trigger: controller.doneHapticTick)
    }
}
