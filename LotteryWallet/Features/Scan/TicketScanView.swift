import SwiftUI
import SwiftData
import PhotosUI
import UIKit

/// 扫描纸质彩票：拍照或选图 → 本机 Vision 识别 → 逐张复核 → 导入票夹。
///
/// 入口是个半屏抽屉，认出票之后自动长到整屏 —— 只是选张照片而已，
/// 没必要一上来就把整个屏幕占满。
struct TicketScanView: View {
    /// 「手动录入」的出口。扫描抽屉是添加彩票的**唯一**入口，
    /// 手动录入是它里面的一个分支。
    ///
    /// 带着 `EntryReference` 出去，录入页就能把票面照片摆在手边 ——
    /// 认不出的票靠这条路才不至于走进死胡同。
    var onManualEntry: ((EntryReference?) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(DrawStore.self) private var drawStore
    @Environment(AppSettings.self) private var settings
    @Environment(ProEntitlementStore.self) private var entitlements
    @Environment(ScanQuotaStore.self) private var scanQuota
    @Environment(ToastCenter.self) private var showToast
    @Environment(CelebrationCenter.self) private var celebrate

    @State private var stage: Stage = .intro
    @State private var detent: PresentationDetent = .medium
    @State private var isCameraPresented = false
    @State private var photoItem: PhotosPickerItem?
    @State private var preview: UIImage?
    /// 矫正之后的正片。复核页顶上贴的就是它 —— 用户要核对的是「机器看到的」，
    /// 不是他自己拍的那张歪的。
    @State private var croppedPreview: UIImage?
    @State private var isPhotoZoomPresented = false
    @State private var zoomedImage: UIImage?
    @State private var rawText = ""
    @State private var tickets: [ScannedTicket] = []
    /// 每张票裁切矫正后的正片。复核、改号、补注时都要贴出来给人对照。
    @State private var ticketImages: [ScannedTicket.ID: UIImage] = [:]

    @State private var globalWarnings: [String] = []
    @State private var errorText: String?
    #if DEBUG
    /// 识别调试图。仅 Debug 构建编译，Release 正式版不包含调试视图。
    @State private var debugOverlay: UIImage?
    /// 配准后的号码区正片 —— 「正没正」一眼看出的就是它。
    @State private var debugZone: UIImage?
    @State private var debugNotes: [String] = []
    #endif
    /// 正在改期号 / 改号码的那张票。
    @State private var issuePickerTarget: IssuePickerTarget?
    /// 用户要求改的票面类型，等确认后转手动录入。
    @State private var shapeChange: ShapeChangeRequest?
    /// 盖在复核页上面的那张手动录入抽屉。
    @State private var manualEntry: ManualEntryHandoff?
    @State private var isResponsibleAlertPresented = false
    @State private var zoneEditorTarget: ZoneEditorTarget?
    @State private var paywallFeature: ProFeature?
    @State private var usedStandardFallback = false

    private var activeEngineTier: TicketVisionScanner.EngineTier {
        scanQuota.canUseAIEngine(isPro: entitlements.isPro) ? .aiEnhanced : .standard
    }

    /// 支持页上「反馈不支持的票」那一节。
    static let unsupportedTicketURL = URL(string: "https://wenjinliuu.github.io/lottery-ios/support.html#unsupported")!

    enum Stage {
        case intro, locate, crop, scanning, review
    }

    /// 预识别页上的框：自动找到的票，加上用户自己加的、改的。
    @State private var marks: [TicketLocateView.Mark] = []
    /// 预识别页上要说的话（上一次这些框里一张都没认出来）。
    @State private var locateNotice: String?
    /// 预识别页摆出来的同时，后台已经在逐张认了。认完的存在这里：
    /// 一来框上的彩种用**真正识别出来的**（整张照片上的小字常常读不出票头）；
    /// 二来用户没动过的框，点「识别」时不用再认一遍。
    @State private var prescans: [TicketLocateView.Mark.ID: Prescan] = [:]
    @State private var prescanTask: Task<Void, Never>?

    struct Prescan {
        /// 认的时候框在哪儿。用户拖过角之后就对不上了，要重认。
        var quad: TicketQuad
        /// 认的时候用户指定的彩种（没指定是 nil）。之后改了彩种也要重认。
        var forced: GameKey?
        var page: TicketVisionScanner.ScannedPage
        var image: UIImage
    }

    /// 一个 ForEach 里挂很多个 `.sheet` 是 SwiftUI 的经典坑（只有最后一个生效），
    /// 所以期号选择器和号码编辑器都提到根视图上，用 item 驱动。
    struct IssuePickerTarget: Identifiable {
        let ticketID: ScannedTicket.ID
        var id: ScannedTicket.ID { ticketID }
    }

    /// 改票面类型的请求。
    struct ShapeChangeRequest: Identifiable {
        let ticketID: ScannedTicket.ID
        let shape: TicketShape
        var id: ScannedTicket.ID { ticketID }
    }

    /// 转去手动录入时要带的东西，外加「是哪张票转过去的」。
    struct ManualEntryHandoff: Identifiable {
        let ticketID: ScannedTicket.ID
        let reference: EntryReference
        var id: ScannedTicket.ID { ticketID }
    }

    /// 要改哪一块号码。
    ///
    /// 单式票一张可以有好几注（票面上的 A/B/C 行），所以必须带上是**第几注**；
    /// 只带号码区的话，改完只会落到第一注上，其余几注的修正静默丢掉。
    struct ZoneEditorTarget: Identifiable {
        let ticketID: ScannedTicket.ID
        /// 单式票：第几注。复式/胆拖为 nil。
        var lineIndex: Int?
        /// 复式/胆拖：哪个号码区。单式为 nil（一次改一整注）。
        var key: SectionKey?
        var id: String { "\(ticketID)-\(lineIndex.map(String.init) ?? "-")-\(key?.rawValue ?? "-")" }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .intro: intro
                case .locate: locateStep
                case .crop: cropStep
                case .scanning: scanning
                case .review: review
                }
            }
            // 找票、预识别、识别、结果，几步之间淡入淡出，不是硬切
            .transition(.opacity)
            .animation(.smooth(duration: 0.28), value: stage)
            // 结果出来时震一下；预识别页加框、删框时轻点一下
            .sensoryFeedback(trigger: stage) { _, new in new == .review ? .success : nil }
            .sensoryFeedback(.impact(weight: .light), trigger: marks.count)
            // **必须和抽屉面板同一个底色。**
            //
            // 这里原来是 `.clear`（当年抽屉是半透明玻璃时的写法）。改成自绘
            // 抽屉之后，透明就会露出 NavigationStack 默认的 systemBackground（白），
            // 而面板铺的是 canvas（浅灰）—— 上下各拼出一条灰带，就是"背景不统一"。
            .background(Palette.canvas)
            .navigationTitle(stage == .review ? "核对识别结果" : "扫描票据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(stage == .crop || stage == .locate ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if stage == .review {
                    ToolbarItem(placement: .primaryAction) {
                        // 重新裁一次比重拍一张常见得多 —— 号码没认全往往是框歪了
                        Button("重新裁切") { recrop() }
                    }
                }
            }
            .alert("操作没有完成", isPresented: .init(
                get: { errorText != nil && stage == .review },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("好", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
        // 入口半屏，一旦开始处理图片就长到整屏。
        // 高度只在这一处按阶段决定 —— 各处再单独去改就会漏掉分支
        // （老代码里 reset 之后就没缩回去）。
        .presentationDetents(stage == .intro ? [.medium, .large] : [.large],
                             selection: $detent)
        .presentationDragIndicator(.visible)
        // 不透明底色，和页面同色。半透明材质会让背面那一层透上来，
        // 抽屉上下就会出现和内容对不上的色带。
        .presentationBackground(Palette.canvas)
        .presentationCornerRadius(28)
        .onChange(of: stage) { _, value in
            detent = value == .intro ? .medium : .large
        }
        // 示例模式：UI 测试给了一张票据照片，直接进裁切，省掉系统相册那一步。
        // 仅在 Debug 构建中编译；Release 包不包含任何示例入口或环境变量分支。
        .task {
            #if DEBUG
            guard stage == .intro, let image = DemoData.scanImage else { return }
            #if targetEnvironment(simulator)
            // Store photography uses three masked copies of the approved sample placed at varied sizes & angles.
            // Their captions illustrate multi-lottery detection; OCR runs on separate fixtures.
            if ProcessInfo.processInfo.arguments.contains("--store-display-pair") {
                preview = image
                marks = [
                    TicketLocateView.Mark(
                        quad: TicketQuad(
                            topLeft: CGPoint(x: 0.0763, y: 0.1150),
                            topRight: CGPoint(x: 0.4207, y: 0.0881),
                            bottomRight: CGPoint(x: 0.4704, y: 0.5067),
                            bottomLeft: CGPoint(x: 0.1260, y: 0.5335)
                        ),
                        game: .dlt
                    ),
                    TicketLocateView.Mark(
                        quad: TicketQuad(
                            topLeft: CGPoint(x: 0.6148, y: 0.1051),
                            topRight: CGPoint(x: 0.9168, y: 0.1330),
                            bottomRight: CGPoint(x: 0.8652, y: 0.5003),
                            bottomLeft: CGPoint(x: 0.5632, y: 0.4724)
                        ),
                        game: .ssq
                    ),
                    TicketLocateView.Mark(
                        quad: TicketQuad(
                            topLeft: CGPoint(x: 0.3470, y: 0.5829),
                            topRight: CGPoint(x: 0.6280, y: 0.5729),
                            bottomRight: CGPoint(x: 0.6464, y: 0.9144),
                            bottomLeft: CGPoint(x: 0.3653, y: 0.9244)
                        ),
                        game: .qlc
                    )
                ]
                stage = .locate
                return
            }
            #endif
            if ProcessInfo.processInfo.environment["DEMO_SCAN_LOCATE"] == "1" {
                await locateTickets(image)
            } else {
                preview = image
                stage = .crop
            }
            #endif
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraPicker { image in
                begin(image)
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $isPhotoZoomPresented) {
            if let image = zoomedImage ?? croppedPreview ?? preview {
                PhotoZoomView(image: image)
            }
        }
        .sheet(item: $zoneEditorTarget) { target in
            zoneEditor(target)
        }
        .sheet(item: $issuePickerTarget) { target in
            issuePicker(target)
        }
        .sheet(item: $paywallFeature) { feature in
            ProPaywallView(highlightedFeature: feature)
        }
        // 手动录入盖在复核页**上面**，不关掉复核页。
        // 下滑关掉就回到复核页，这张票原样还在、票型也没动过。
        .sheet(item: $manualEntry) { handoff in
            EntryFlowView(reference: handoff.reference,
                          onSaved: { finishHandoff(handoff) })
        }
        // 改票面类型**不做就地转换**，而是转到手动录入重录。
        //
        // 单式的每一注是一组独立号码；复式是一个区多选几个号再展开；
        // 胆拖还要再分出胆码。三种票的号码结构根本不是一回事，
        // 识别出来的号码没有任何一种安全的转换方式 —— 硬转出来的结果
        // 必然和用户手里那张票对不上，而这张票后面是要拿来核对中奖的。
        // 与其给一个「看起来成功了」的错误结果，不如老老实实让人重录一遍。
        .confirmationDialog("改成\(shapeChange?.shape.label ?? "")？",
                            isPresented: .init(get: { shapeChange != nil },
                                               set: { if !$0 { shapeChange = nil } }),
                            titleVisibility: .visible,
                            presenting: shapeChange) { request in
            Button("转去手动录入") { handOffToManualEntry(request) }
            Button("取消", role: .cancel) { shapeChange = nil }
        } message: { request in
            Text("单式票、复式票、胆拖票的号码结构不一样，已经识别出来的号码没法直接换成\(request.shape.label)。接下来会打开手动录入，票面照片和期号都带过去，你对照票面把号码重录一遍即可。不想改就返回，这张票原样保留。")
        }
        .alert(Disclaimer.noticeTitle, isPresented: $isResponsibleAlertPresented) {
            Button("我已了解") { settings.responsibleAcknowledged = true; importAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(Disclaimer.notice)
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    errorText = "这张图片读不出来"
                    return
                }
                begin(image)
            }
        }
        .task { await drawStore.loadYearCalendars() }
    }

    // MARK: - 入口

    /// 入口。
    ///
    /// 用 ScrollView 兜底：半屏抽屉的高度是固定的，而这一页有图标、两段说明、
    /// 三个按钮，还可能多一条错误提示 —— 小屏上会顶出去，被裁掉的正好是
    /// 最底下那个「手动录入」。
    private var intro: some View {
        ScrollView {
            introContent
                .frame(minHeight: 420)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var introContent: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            VStack(spacing: 6) {
                Text("把整张票放进取景框")
                    .font(.headline)
                Text("识别全部在这台设备上完成，照片不上传也不保存。支持双色球、大乐透、快乐8、七乐彩、排列3、3D、排列5、七星彩的单式、复式及对应胆拖票。\n一张照片里有几张票都可以，会自动分开；找不到票时再手动框。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            // 进入拍照之前先把预期摆正：这东西会认错，你得自己核。
            DisclaimerBanner(text: Disclaimer.scanIntro)
                .padding(.horizontal, 22)

            if !entitlements.isPro {
                quotaStatusBanner
                    .padding(.horizontal, 22)
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Button("拍摄票据") { isCameraPresented = true }
                    .buttonStyle(ProminentGlassButton(tint: .accentColor))
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))

                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("从相册选择", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .foregroundStyle(Color.accentColor)
                .glassPill(tint: .accentColor)

                // 手动录入放在这里，而不是让标签栏那颗按钮先弹一个二级菜单。
                // 「扫描」是主路径，「手动」是它的退路 —— 退路就该摆在
                // 主路径旁边，而不是和主路径平起平坐地占一层菜单。
                Button {
                    onManualEntry?(nil)
                    dismiss()
                } label: {
                    Label("手动录入号码", systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .foregroundStyle(.secondary)
                .glassPill(interactive: true)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private var quotaStatusBanner: some View {
        let remaining = scanQuota.remaining()
        return Button {
            paywallFeature = .ocr
        } label: {
            HStack(spacing: 8) {
                Image(systemName: remaining > 0 ? "sparkles" : "bolt.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(remaining > 0 ? Color.accentColor : Palette.warning)
                Text(remaining > 0
                     ? "本月 AI 高精度识票剩余 \(remaining) / \(ScanQuotaStore.monthlyFreeLimit) 次"
                     : "本月 \(ScanQuotaStore.monthlyFreeLimit) 次 AI 识票已用完，当前使用基础识别")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text("买断 Pro")
                    .scaledFont(11, weight: .semibold)
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.right")
                    .scaledFont(9, weight: .bold)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Palette.surfaceChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("scan.quota.banner")
    }

    private var standardFallbackBanner: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("本次采用基础视觉识别")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("本月 \(ScanQuotaStore.monthlyFreeLimit) 次离线 AI 识别已用完，买断 Pro 解锁无限次 6 模型高精度识别与多张连扫。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("买断 Pro") {
                paywallFeature = .ocr
            }
            .buttonStyle(SecondaryGlassButton(tint: .accentColor))
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 裁切。识别之前必经的一步。
    @ViewBuilder
    private var cropStep: some View {
        if let preview {
            TicketCropView(image: preview) {
                // 「重拍」：回到入口，别把用户困在裁切界面里
                reset()
            } onConfirm: { quad in
                Task { await run(preview, quad: quad) }
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    /// 预识别：找到的票框出来给人看，可以改、可以加、可以删，点头了才去认号码。
    @ViewBuilder
    private var locateStep: some View {
        if let preview {
            TicketLocateView(image: preview, marks: $marks, notice: locateNotice) {
                reset()
            } onConfirm: {
                Task { await scanMarks(preview) }
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    /// 「重新裁切」：有预识别的框就回预识别页（框还在，改哪个都行），没有就回单框裁切。
    private func recrop() {
        locateNotice = nil
        stage = marks.isEmpty ? .crop : .locate
    }

    /// 识别中。
    ///
    /// 摆的是**裁切矫正之后**的那张图，铺满整块区域 —— 一来等待时有东西看，
    /// 二来这一眼就能确认「机器拿到的是不是我框的那张」。
    /// 原来图被压在 240pt 高、左右各留一大片白，看着像出错了。
    private var scanning: some View {
        ZStack {
            if let image = croppedPreview ?? preview {
                Image(uiImage: DemoData.masked(image))
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 2)
                    .opacity(0.35)
                    .ignoresSafeArea()
            }
            VStack(spacing: 16) {
                if let image = croppedPreview ?? preview {
                    Image(uiImage: DemoData.masked(image))
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Palette.separator))
                        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
                        .padding(.horizontal, 24)
                }
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在本机识别号码…")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassPill(interactive: false)
            }
            .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 复核

    @ViewBuilder
    private var review: some View {
        if tickets.isEmpty {
            ScrollView {
                VStack(spacing: 16) {
                    photoCard
                    debugCard
                    if usedStandardFallback && !entitlements.isPro {
                        standardFallbackBanner
                    }
                    ContentUnavailableView {
                        Label("没有识别出票面号码", systemImage: "doc.questionmark")
                    } description: {
                        Text(rawText.isEmpty
                             ? "这张图上一个字都没认出来。多半是太糊或光线太暗，换个角度重拍试试。"
                             : "字认出来了，但没能拼成一张票。看看下面的原文缺了哪一行 —— 多半是框的时候切掉了号码或者期号那一行。")
                    }
                    // 「一个字都没认出来」和「认出字但拼不成票」是完全不同的两件事，
                    // 前者要重拍，后者只要重裁。把原文摆出来才分得清。
                    if !rawText.isEmpty { rawTextCard }
                    DisclaimerNote(text: Disclaimer.card, alignment: .center)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button("重新裁切") { recrop() }
                            .buttonStyle(SecondaryGlassButton(tint: .accentColor))
                            .fixedSize()
                        Button("重新拍摄") { reset() }
                            .buttonStyle(ProminentGlassButton(tint: .accentColor))
                    }
                    // **认不出也得有路走。**
                    //
                    // 没有这一颗的话，机器认不出的票就是死路一条：用户手里明明
                    // 有票，重拍几次还是认不出，最后只能退出去从头找手动录入，
                    // 而且照片还带不过去。现在照片跟着一起过去，对着敲就行。
                    Button {
                        onManualEntry?(manualReference)
                        dismiss()
                    } label: {
                        Label("对照票面手动录入", systemImage: "square.and.pencil")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .foregroundStyle(Color.accentColor)
                    .glassPill(interactive: true)
                    // 这种票 App 还不认识：请用户把票面发过来，我们来适配。说明在支持页上。
                    Link(destination: Self.unsupportedTicketURL) {
                        Text("这种票认不出来？把票面发给我们适配")
                            .font(.footnote)
                            .underline()
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scan.feedback")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .floatingGlassPanel(cornerRadius: 28)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    photoCard
                    debugCard
                    if usedStandardFallback && !entitlements.isPro {
                        standardFallbackBanner
                    }
                    // 复核页是保存前的最后一道关口，提示摆在号码**上面**，
                    // 不能放页脚 —— 人是从上往下核对的，看完才提醒就晚了。
                    DisclaimerBanner(text: Disclaimer.review,
                                     icon: "exclamationmark.circle.fill")
                    ForEach(globalWarnings, id: \.self) { warning in
                        warningRow(warning)
                    }
                    ForEach($tickets) { $ticket in
                        ticketCard($ticket)
                    }
                    rawTextCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .safeAreaInset(edge: .bottom) { importBar }
        }
    }

    /// 原图。识别对不对，最终还是要人拿眼睛跟票面比一遍，
    /// 所以原图必须一直在手边，而且要能放大看清那几行小字。
    @ViewBuilder
    private var photoCard: some View {
        if let preview = croppedPreview ?? preview {
            Button {
                zoomedImage = croppedPreview ?? preview
                isPhotoZoomPresented = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    // **完整显示，不裁。**
                    // 这一张是"机器拿到的整张票"，用来确认框对没框对 ——
                    // 用 scaledToFill 裁掉边缘，恰恰把最该看的边界切没了。
                    Image(uiImage: DemoData.masked(preview))
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        // 它的职责是"确认框对没框对"，一眼扫过即可；
                        // 真要看清小字有「放大核对」。给太高会把下面的识别结果
                        // 挤出屏幕，而那才是这一页的主角。
                        .frame(maxHeight: 170)
                    Label("放大核对", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassEffect(.regular.tint(.black.opacity(0.45)), in: Capsule())
                        .padding(9)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Palette.separator))
            }
            .buttonStyle(.plain)
        }
    }

    /// 识别调试图。设置 →「识别调试图」打开才出现，默认关闭。
    ///
    /// 摆在原图**下面**、号码**上面**：用户是顺着页面往下核对的，
    /// 先看见票、再看见机器怎么划的格子、最后看见读出来的号码 ——
    /// 哪一步歪了正好顺着这个顺序找。
    @ViewBuilder
    private var debugCard: some View {
        #if DEBUG
        if settings.debugVision, debugOverlay != nil || !debugNotes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label("识别调试图", systemImage: "ruler")
                    .font(.subheadline.weight(.semibold))

                if let debugOverlay {
                    Button {
                        zoomedImage = debugOverlay
                        isPhotoZoomPresented = true
                    } label: {
                        Image(uiImage: debugOverlay)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Palette.separator))
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 10) {
                        legend(.green, "基准")
                        legend(.blue, "号码区")
                        legend(.purple, "票头/票尾")
                        legend(.pink, "格子")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                if let debugZone {
                    Text("配准后的号码区")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    // 这一张就是验收标准：号码排成整齐的横行就是配准对了，
                    // 还是歪的就是基准找错了。
                    Image(uiImage: debugZone)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Palette.separator))
                }

                // 用下标当 id：两条一模一样的记录（比如两条边界都没认出来）
                // 撞 id 会让其中一条静默不显示
                ForEach(Array(debugNotes.enumerated()), id: \.offset) { _, note in
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentCard(cornerRadius: 18, padding: 14)
        }
        #else
        EmptyView()
        #endif
    }

    #if DEBUG
    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 14, height: 3)
            Text(text)
        }
    }
    #endif

    /// 转到手动录入时带过去的东西：矫正后的票面照片 + 认出来的彩种。
    ///
    /// 彩种往往是认得出来的（票头那几个大字），认不出的只是号码 ——
    /// 先替用户把彩种选上，能省掉一步。
    private var manualReference: EntryReference? {
        guard let image = croppedPreview ?? preview else { return nil }
        return EntryReference(image: image, game: TicketTextParser.detectGame(rawText))
    }

    private func warningRow(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(Palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentCard(cornerRadius: 16, padding: 12)
    }

    // MARK: - 单张票

    /// 复核页票头那一枚标签，写法和票夹里那张卡片**完全一致**。
    ///
    /// 之前这里只写 `单式 / 复式 / 胆拖`，票夹却写「组选单式」「选八单式」
    /// —— 同一张票在两个页面上叫两个名字，用户没法确认自己扫对了没有。
    /// 现在两边都走 `Game.ticketLabel`，玩法是从**每一注**的集合里取的：
    /// 排列3 的组选票一眼能看出是组选还是直选，快乐8 看得出是选几。
    private func headLabel(_ ticket: ScannedTicket) -> String {
        let label = ticket.game.ticketLabel(modes: playModes(ticket), shape: ticket.play.shape)
        // 套餐票在内部按单式存那几注，票头照票面写「套餐票」。
        return ticket.isPackage
            ? label.replacingOccurrences(of: TicketShape.single.label, with: TicketShape.packageLabel)
            : label
    }

    /// 这张票上出现过的玩法。
    ///
    /// 大乐透的玩法不在 `playMode` 里，而是「追不追加」那个开关，
    /// 要翻译成 `ticketLabel` 认得的键，否则追加票的票头少写两个字。
    private func playModes(_ ticket: ScannedTicket) -> Set<String> {
        if ticket.game == .dlt { return [ticket.addOn ? "add" : "normal"] }
        let modes = ticket.lineModes.filter { !$0.isEmpty }
        return modes.isEmpty ? [ticket.playMode] : Set(modes)
    }

    @ViewBuilder
    private func lineModeBadge(_ ticket: ScannedTicket, index: Int) -> some View {
        let label = lineModeLabel(ticket, index: index)
        if !label.isEmpty {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ticket.game.accent.accentColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(ticket.game.tint.opacity(0.16), in: Capsule())
                .fixedSize()
                .padding(.top, 2)
        }
    }

    /// 这一注自己要不要标玩法。判据和票夹那边是同一条
    /// （`TicketCard.showsLineModes`）：3D 的实体票逐注印玩法，
    /// 其余彩种只在一张票混了两种玩法时才标。
    private func lineModeLabel(_ ticket: ScannedTicket, index: Int) -> String {
        guard index < ticket.lineModes.count else { return "" }
        let modes = Set(ticket.lineModes.filter { !$0.isEmpty })
        guard !modes.isEmpty, ticket.game == .fc3d || modes.count > 1 else { return "" }
        return ticket.game.playLabel(playMode: ticket.lineModes[index], addOn: ticket.addOn)
    }

    private func ticketCard(_ ticket: Binding<ScannedTicket>) -> some View {
        let value = ticket.wrappedValue
        let game = value.game
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(game.label)
                    .font(.headline)
                    .foregroundStyle(game.accent.accentColor)
                shapeMenu(value)
                Spacer(minLength: 8)
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        tickets.removeAll { $0.id == value.id }
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .glassCircle(interactive: true)
                        .contentShape(Circle().inset(by: -4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删掉这张票")
            }

            TicketDivider(tint: game.tint).padding(.vertical, 10)

            if let cropped = ticketImages[value.id] {
                Button {
                    isPhotoZoomPresented = true
                    zoomedImage = cropped
                } label: {
                    Image(uiImage: DemoData.masked(cropped))
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 132)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.separator))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 10)
            }

            numbersEditor(value)

            TicketDivider(tint: game.tint).padding(.vertical, 10)

            issueRow(value)
            optionRows(ticket)

            ForEach(value.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.circle")
                    .font(.caption2)
                    .foregroundStyle(Palette.warning)
                    .padding(.top, 8)
            }

            costRow(value)
        }
        .contentCard(cornerRadius: 22, padding: 16, game: game)
    }

    /// 算出来的金额，旁边永远摆着**票面上印的那个合计**。
    ///
    /// 这是整张复核页最便宜也最有用的一道校验：注数是识别出来的，
    /// 而合计是票面上白纸黑字印的。多认一注、少认一注、倍数看错，
    /// 三样都会让这两个数对不上 —— 用户一眼就能发现，不用逐注去数。
    /// 对得上的时候也要显示，让人知道这道校验确实跑过了。
    ///
    /// **金额本身不给改**（用户明确要的）：它是票面事实，不是可编辑字段。
    /// 对不上就去改号码、改倍数，改到两个数一致为止。
    private func costRow(_ value: ScannedTicket) -> some View {
        let game = value.game
        let printed = value.totalAmount
        let matches = printed.map { abs($0 - value.totalCost) < 0.5 }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("票面共 \(value.count) 注 × \(value.multiple) 倍\(value.periods > 1 ? " × \(value.periods) 期" : "")")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(MoneyText.format(value.totalCost))
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(game.accent.accentColor)
            }
            if let printed {
                HStack(spacing: 6) {
                    Image(systemName: matches == true
                          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text(matches == true
                         ? "票面合计 \(MoneyText.format(printed))，和上面一致"
                         : "票面合计 \(MoneyText.format(printed))，和上面对不上 —— 多半是多认或少认了一注，请核对")
                        .font(.caption2)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }
                .foregroundStyle(matches == true ? Color.secondary : Palette.warning)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle").font(.caption2)
                    Text("没认出票面合计金额，这张票少了一道校验，请逐注核对")
                        .font(.caption2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 10)
    }

    /// 号码。**每一颗球都可以点** —— 点开就是录入页那套选号盘，
    /// 识别错一个号不用整张重扫。
    private func numbersEditor(_ ticket: ScannedTicket) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            switch ticket.play {
            case .single:
                ForEach(Array(ticket.lines.enumerated()), id: \.offset) { index, numbers in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            zoneEditorTarget = ZoneEditorTarget(ticketID: ticket.id,
                                                                lineIndex: index)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                // 序号，和票面一致。玩法一般标在这张票的头部，
                                // 3D 那种逐注印玩法的票则每一注各标各的。
                                Text("\(index + 1).")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, alignment: .leading)
                                    .padding(.top, 3)
                                lineModeBadge(ticket, index: index)
                                TicketNumbersSnapshotView(game: ticket.game,
                                                          numbers: numbers.values, size: 26)
                                Spacer(minLength: 0)
                                Image(systemName: "square.and.pencil")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // **多认出一注也得能删掉。** 折痕、票底的流水号、
                        // 合计那一行都可能被当成一注；以前只能整张票删了重扫，
                        // 而重扫大概率还是多认出来。和「补一注」是一对。
                        Button {
                            removeLine(from: ticket.id, at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删掉第 \(index + 1) 注")
                    }
                }
            case .system, .dantuo:
                zoneBlock(ticket)
            }
            // 套餐票：单式那几注下面还有一块复式选号，照票面的样子接在后面。
            if ticket.isPackage {
                Divider()
                zoneBlock(ticket)
            }
            HStack(spacing: 10) {
                Text(ticket.play == .single ? "点一注可以改这一注的号码" : "点号码球可以改这一区")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                // 少认出一注是很常见的（折痕、反光压住一行）。没有这个入口的话
                // 用户只能整张重扫，而重扫大概率还是认不出那一行。
                if ticket.play == .single {
                    Button {
                        addLine(to: ticket.id)
                    } label: {
                        Label("补一注", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ticket.game.accent.accentColor)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .glassPill(tint: ticket.game.tint, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 复式 / 胆拖的整票选号：一个号码区一行（胆拖是胆、拖各一行）。
    /// 套餐票下半截那一块复式也是它。
    @ViewBuilder
    private func zoneBlock(_ ticket: ScannedTicket) -> some View {
                ForEach(zoneRows(ticket), id: \.label) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Text(row.label)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .leading)
                            .padding(.top, 3)
                        if row.values.isEmpty {
                            // **这一区没认出来时必须能补。** 原来只画一个「—」，
                            // 选号盘只能从号码球点开 —— 一颗球都没有就是死路：
                            // 双色球复式票红球认出来、蓝球是空的，用户手里明明有票也导不进去。
                            Button {
                                zoneEditorTarget = ZoneEditorTarget(ticketID: ticket.id, key: row.key)
                            } label: {
                                Label("没认出来，点这里补上", systemImage: "plus.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ticket.game.accent.accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassPill(tint: ticket.game.tint, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("补上\(row.label)的号码")
                        } else {
                            BallRowView(values: row.values, color: row.color, size: 26, padded: row.padded) { _ in
                                zoneEditorTarget = ZoneEditorTarget(ticketID: ticket.id, key: row.key)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
    }

    /// 删掉多认出来的那一注。
    ///
    /// 号码路偶尔会把票底的流水号、合计那一行当成一注收进来。
    /// 票面金额那一行现在就摆在卡片下面（见 `costRow`），
    /// 多一注就会对不上，用户照着删一注就好。
    private func removeLine(from id: ScannedTicket.ID, at index: Int) {
        guard let ticket = tickets.firstIndex(where: { $0.id == id }),
              tickets[ticket].lines.indices.contains(index) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            tickets[ticket].lines.remove(at: index)
            // 逐注玩法和号码一一对应，删了号码就得跟着删，否则整列错位
            if tickets[ticket].lineModes.indices.contains(index) {
                tickets[ticket].lineModes.remove(at: index)
            }
        }
    }

    /// 手工补一注：先塞一注空号码，再直接打开编辑器让人填。
    private func addLine(to id: ScannedTicket.ID) {
        guard let index = tickets.firstIndex(where: { $0.id == id }) else { return }
        tickets[index].lines.append(NumberSet())
        zoneEditorTarget = ZoneEditorTarget(ticketID: id, lineIndex: tickets[index].lines.count - 1)
    }

    private struct ZoneRow {
        let key: SectionKey
        let label: String
        let color: BallColor
        let values: [Int]
        var padded: Bool = true
    }

    /// 复式 / 胆拖按票面的排版分行：红胆 / 红拖 / 蓝复、前区胆 / 前区拖、胆码 / 拖码、第①位…第⑤位。
    private func zoneRows(_ ticket: ScannedTicket) -> [ZoneRow] {
        var rows: [ZoneRow] = []
        let playMode = ticket.effectivePlayMode()
        for section in ticket.game.sections {
            let selection = ticket.selections[section.key] ?? SectionSelection()
            let need = ticket.pickCount(for: section)
            if ticket.play == .system, ticket.game.usesPositionalSystem(for: section, playMode: playMode) {
                for pos in 0..<need {
                    let vals = pos < selection.positional.count ? selection.positional[pos] : []
                    let label = pos < TicketPreviewBuilder.positionLabels.count
                        ? TicketPreviewBuilder.positionLabels[pos] : "第\(pos + 1)位"
                    rows.append(ZoneRow(key: section.key, label: label, color: section.color,
                                        values: vals, padded: false))
                }
                continue
            }
            let pfx = TicketPreviewBuilder.prefix(ticket.game, section.key)
            if ticket.play == .dantuo, need > 1 {
                rows.append(ZoneRow(key: section.key, label: pfx.isEmpty ? "胆码" : pfx + "胆",
                                    color: section.color, values: selection.dan, padded: section.padsNumbers))
                rows.append(ZoneRow(key: section.key, label: pfx.isEmpty ? "拖码" : pfx + "拖",
                                    color: section.color, values: selection.tuo, padded: section.padsNumbers))
            } else {
                let suffix = ticket.game == .ssq ? (selection.selected.count > need ? "复" : "单") : ""
                let label = pfx.isEmpty ? (ticket.play == .system ? "复式" : section.label) : pfx + suffix
                rows.append(ZoneRow(key: section.key, label: label,
                                    color: section.color, values: selection.selected, padded: section.padsNumbers))
            }
        }
        return rows
    }

    /// 期号。绑的是票面印的那一期，点开从整年开奖日历里挑，
    /// 识别错了也能顺手改对。
    private func issueRow(_ ticket: ScannedTicket) -> some View {
        Button {
            issuePickerTarget = IssuePickerTarget(ticketID: ticket.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "calendar")
                    .foregroundStyle(ticket.game.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ticket.issue.isEmpty ? "选择期号" : "第 \(ticket.issue) 期")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ticket.issue.isEmpty ? Palette.warning : .primary)
                    Text(issueSubtitle(ticket))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func issuePicker(_ target: IssuePickerTarget) -> some View {
        if let index = tickets.firstIndex(where: { $0.id == target.ticketID }) {
            IssuePickerSheet(game: tickets[index].game, current: tickets[index].issue) { issue in
                guard let index = tickets.firstIndex(where: { $0.id == target.ticketID }) else { return }
                tickets[index].issue = issue.issue
                tickets[index].drawDate = issue.drawDate
            }
        }
    }

    private func issueSubtitle(_ ticket: ScannedTicket) -> String {
        if ticket.periods > 1 {
            let issues = drawStore.issuesFollowing(game: ticket.game, from: ticket.issue, count: ticket.periods)
            if issues.count == ticket.periods, let last = issues.last {
                return "连打 \(ticket.periods) 期，到第 \(last.issue) 期 · 导入时拆成 \(ticket.periods) 张票"
            }
            return "连打 \(ticket.periods) 期 · 后续期号还没从日历里找到"
        }
        if !ticket.drawDate.isEmpty { return "\(DateText.monthDay(ticket.drawDate)) 开奖" }
        return "点按从开奖日历里选"
    }

    /// 票头那枚彩色胶囊 —— 同时也是改票面类型的入口。
    ///
    /// 它本来就写着这张票是什么（「追加单式票」「组选单式票」），
    /// 要改票型的人第一眼看的就是它。再在下面单开一行「票面类型」，
    /// 等于把同一件事说两遍，而且**改的地方离显示的地方很远**。
    ///
    /// 只有双色球和大乐透能改：其余彩种本来就只有单式票，
    /// 给个点不出东西的菜单是骗人。判据用 `EntryMode.modes(for:)`，
    /// 和录入页那个分段控件是同一条。
    @ViewBuilder
    private func shapeMenu(_ value: ScannedTicket) -> some View {
        let allowedShapes = EntryMode.modes(for: value.game, playMode: value.effectivePlayMode()).map(\.shape)
        let canSwitch = allowedShapes.count > 1
        let capsule = HStack(spacing: 3) {
            Text(headLabel(value))
            if canSwitch {
                Image(systemName: "chevron.down").scaledFont(8, weight: .bold)
            }
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(value.game.onTint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .glassProminentPill(tint: value.game.tint, interactive: canSwitch)
        .overlay(Capsule().strokeBorder(value.game.accent.solidStroke, lineWidth: 1))

        if canSwitch {
            Menu {
                ForEach(allowedShapes) { shape in
                    Button {
                        guard value.isPackage || shape != value.play.shape else { return }
                        if shape == .single, let index = tickets.firstIndex(where: { $0.id == value.id }),
                           tickets[index].correctPackageToSingle() { return }
                        shapeChange = ShapeChangeRequest(ticketID: value.id, shape: shape)
                    } label: {
                        if !value.isPackage && shape == value.play.shape {
                            Label(shape.label, systemImage: "checkmark")
                        } else {
                            Text(shape.label)
                        }
                    }
                }
            } label: {
                capsule
            }
            .accessibilityLabel("票面类型 \(value.shapeLabel)，点按可以改")
        } else {
            capsule
        }
    }

    /// 改票面类型 → 转手动录入。
    ///
    /// **不 dismiss 自己，而是在自己上面盖一张抽屉。** 先关掉再由根视图排队开下一张
    /// 是两段完整的抽屉动画（一down一up），中间还会闪一下底下的页面，很生硬；
    /// 盖在上面只有一段向上的动画，而且「返回」天然就回到复核页。
    ///
    /// 带过去的是**这张票自己**的正片，不是整张原图 —— 一张照片里可能有好几张票，
    /// 给错照片等于让用户对着别人的票录号码。期号也一并带上：改票型只是重录号码，
    /// 没有理由让人再选一遍期。
    private func handOffToManualEntry(_ request: ShapeChangeRequest) {
        shapeChange = nil
        guard let ticket = tickets.first(where: { $0.id == request.ticketID }),
              let image = ticketImages[ticket.id] ?? croppedPreview ?? preview else { return }
        manualEntry = ManualEntryHandoff(
            ticketID: ticket.id,
            reference: EntryReference(image: image,
                                      game: ticket.game,
                                      shape: request.shape,
                                      issue: drawStore.issuesFollowing(game: ticket.game,
                                                                       from: ticket.issue,
                                                                       count: 1).first)
        )
    }

    /// 手动录入存完之后，这张票就算处理完了，从复核列表里摘掉。
    /// 摘光了就把复核页也关掉 —— 留一张空列表在那儿没有任何意义。
    private func finishHandoff(_ handoff: ManualEntryHandoff) {
        withAnimation(.easeOut(duration: 0.18)) {
            tickets.removeAll { $0.id == handoff.ticketID }
        }
        ticketImages[handoff.ticketID] = nil
        guard tickets.isEmpty else { return }
        // 最后一张也处理完了，复核页没有存在的意义了。
        // 但**不能当场关** —— 录入页那张抽屉这会儿正在往下收，
        // 两张一起关会打架（和 `wrapIfNeeded` 那里等动画的理由一样）。
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            dismiss()
        }
    }

    @ViewBuilder
    private func optionRows(_ ticket: Binding<ScannedTicket>) -> some View {
        let game = ticket.wrappedValue.game
        VStack(spacing: 4) {
            // 玩法和「追不追加」排在最上面，两个加减号的 Stepper 挨在一起。
            // 开关和 Stepper 交错着放，手指要在两种交互之间来回切，很别扭。
            //
            // 这几行的措辞和手动录入页保持一致：一律是「票面……」，
            // 说的是**那张纸上印着什么**，不是在这儿决定要买什么。
            playModeRow(ticket)
            if game == .dlt {
                Toggle("票面追加（3 元一注）", isOn: ticket.addOn)
                    .font(.subheadline)
            }
            Stepper("票面倍数 \(ticket.wrappedValue.multiple)", value: ticket.multiple, in: 1...99)
                .font(.subheadline)
            if game == .dlt {
                Stepper("票面连打 \(ticket.wrappedValue.periods) 期", value: ticket.periods, in: 1...20)
                    .font(.subheadline)
            }
        }
        .padding(.top, 6)
        .tint(game.tint)
    }

    /// 玩法可以改。
    ///
    /// 识别出来的玩法要是错了，以前是**死路** —— 票头那个胶囊只是显示，点不动，
    /// 用户只能整张删了重扫，而重扫大概率还是认成同一个。
    ///
    /// **只给快乐8。** 它的玩法决定一注选几个号，也决定整张奖级表，
    /// 认错了整张票的核对都是错的。
    ///
    /// 3D 和排列3 的直选·组三·组六不在这儿改 —— 那是**逐注**的东西
    /// （实体票每注各印各的），票头改一下就把每一注都盖成同一种，
    /// 反而比认错更糟。大乐透的票面玩法就是「追不追加」，上面那个开关管着。
    /// 双色球、七乐彩、排列5、七星彩本来就只有一种玩法。
    @ViewBuilder
    private func playModeRow(_ ticket: Binding<ScannedTicket>) -> some View {
        let value = ticket.wrappedValue
        let modes: [PlayMode] = {
            if value.game == .k8 { return value.game.playModes }
            if (value.game == .pl3 || value.game == .fc3d), value.play != .single {
                return value.play == .dantuo
                    ? value.game.playModes.filter { $0.key != "single" }
                    : value.game.playModes
            }
            return []
        }()
        if modes.count > 1 {
            let current = value.playMode.isEmpty ? value.game.defaultPlayMode : value.playMode
            let currentLabel = modes.first(where: { $0.key == current })?.label ?? current
            HStack(spacing: 8) {
                Text("票面玩法").font(.subheadline)
                Spacer(minLength: 8)
                Menu {
                    ForEach(modes) { mode in
                        Button {
                            ticket.playMode.wrappedValue = mode.key
                            // 逐注玩法（3D 的实体票每注各印各的）和整票玩法冲突时，
                            // 用户手动选的说了算 —— 否则改了票头、每一注还标着旧玩法。
                            ticket.lineModes.wrappedValue = []
                        } label: {
                            if mode.key == current {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(currentLabel)
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .scaledFont(10, weight: .bold)
                    }
                    .foregroundStyle(value.game.accent.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassPill(tint: value.game.tint, interactive: true)
                }
                .accessibilityLabel("票面玩法，当前 \(currentLabel)")
            }
        }
    }

    private var rawTextCard: some View {
        DisclosureGroup("查看识别原文") {
            Text(rawText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        }
        .contentCard(cornerRadius: 18)
    }

    // MARK: - 号码编辑

    @ViewBuilder
    private func zoneEditor(_ target: ZoneEditorTarget) -> some View {
        if let index = tickets.firstIndex(where: { $0.id == target.ticketID }) {
            if let lineIndex = target.lineIndex {
                ScanLineEditor(ticket: $tickets[index],
                               lineIndex: lineIndex,
                               image: ticketImages[target.ticketID].map(DemoData.masked))
            } else if let key = target.key {
                ScanZoneEditor(ticket: $tickets[index], key: key,
                               image: ticketImages[target.ticketID].map(DemoData.masked))
            }
        }
    }

    // MARK: - 底栏

    /// 底栏。
    ///
    /// 原来是一条 `.bar` 材质 + 一根 Divider —— 那是导航栏的语言，
    /// 压在一屏卡片下面显得又平又硬。现在整条做成一块浮起来的玻璃：
    /// 内容从它下面滑过去看得见，和抽屉本身的层级也对得上。
    private var importBar: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(importCount) 张票 · \(totalLines) 注")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    if let blocker = importBlocker {
                        Text(blocker)
                            .font(.caption2)
                            .foregroundStyle(Palette.warning)
                    }
                }
                Spacer(minLength: 8)
                // 和录入页底栏同一个写法：金额要有「票面金额」这行小字，
                // 否则一个跟着识别结果变的 ¥ 数字看着就像结账页。
                VStack(alignment: .trailing, spacing: 1) {
                    Text("票面金额")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(MoneyText.format(tickets.reduce(0) { $0 + $1.totalCost }))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(barTint)
                }
                .fixedSize()
            }

            Button("加入票夹") {
                if settings.responsibleAcknowledged {
                    importAll()
                } else {
                    isResponsibleAlertPresented = true
                }
            }
            .buttonStyle(ProminentGlassButton(tint: barTint))
            .disabled(!canImport)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .floatingGlassPanel(cornerRadius: 28)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// 底栏配色跟着这一批票的彩种走，和录入页一致。
    ///
    /// 一次扫描目前就是一张票（多彩种混扫还没做），所以取第一张的彩种色即可；
    /// 真的混了彩种就退回中性的强调色，免得用一个彩种的颜色去代表另一个。
    private var barTint: Color {
        let games = Set(tickets.map(\.game))
        guard games.count == 1, let game = games.first else { return .accentColor }
        return game.tint
    }

    /// 不能导入时说清楚卡在哪一步，别只把按钮变灰。
    private var importBlocker: String? {
        if tickets.isEmpty { return "还没有可导入的票" }
        if tickets.contains(where: { $0.count == 0 }) { return "有票没读出号码，点进去补一下" }
        let missing = tickets.reduce(0) { $0 + $1.unknownCount }
        if missing > 0 {
            let affected = tickets.filter { $0.unknownCount > 0 }.count
            return "\(affected) 张票共 \(missing) 位号码待核对，点问号球补上再导入"
        }
        if tickets.contains(where: \.packageBlockMissing) { return "套餐票下面「前区 / 后区」那一块没读全，补上再导入" }
        if tickets.contains(where: { $0.issue.isEmpty }) { return "有票还没选期号" }
        if let ticket = unresolvedPeriods.first {
            return "第 \(ticket.issue) 期往后 \(ticket.periods) 期没在开奖日历里查到，先把期号选对"
        }
        return nil
    }

    /// 追加多期的票导入后是好几张，这里按拆开之后的张数报。
    private var importCount: Int { tickets.reduce(0) { $0 + $1.periods } }
    private var totalLines: Int { tickets.reduce(0) { $0 + $1.count * $1.periods } }
    private var canImport: Bool {
        !tickets.isEmpty
            && tickets.allSatisfy { $0.count > 0 && !$0.issue.isEmpty && !$0.hasUnknown }
            && unresolvedPeriods.isEmpty
    }

    // MARK: - 动作

    /// 拿到一张照片：先找票，把找到的框摆出来给用户看（`locateStep`），点头了再认。
    private func begin(_ image: UIImage) {
        preview = image
        croppedPreview = nil
        Task { await locateTickets(image) }
    }

    private func locateTickets(_ image: UIImage) async {
        stage = .scanning
        errorText = nil
        locateNotice = nil
        let located = await TicketLocator.findTickets(in: image)
        // 横着或倒着拍的照片，找票时已经转正了；之后都用转正的那张。
        preview = located.image
        marks = located.tickets.map { TicketLocateView.Mark(quad: $0.quad, game: $0.game, isResolving: true) }
        prescans = [:]
        stage = .locate
        prescan(located.image)
    }

    /// 后台把预识别页上的每个框先认一遍，认出来的彩种写回框上。
    private func prescan(_ image: UIImage) {
        prescanTask?.cancel()
        let pending = marks
        let tier = activeEngineTier
        prescanTask = Task {
            for mark in pending {
                guard !Task.isCancelled else { return }
                // 不管认没认出来，这个框的「识别中」都要收掉
                defer {
                    if let index = marks.firstIndex(where: { $0.id == mark.id }) { marks[index].isResolving = false }
                }
                let corrected = await TicketImagePreprocessor.prepare(image, quad: mark.quad)
                guard var page = try? await TicketVisionScanner.scan(corrected, calendars: drawStore.yearCalendars, tier: tier), !Task.isCancelled else { continue }
                polish(&page)
                // 认的这会儿用户可能已经把这个框拖走、删了，或者自己指定了彩种
                guard let index = marks.firstIndex(where: { $0.id == mark.id }), marks[index].quad == mark.quad,
                      marks[index].forcedGame == nil else { continue }
                prescans[mark.id] = Prescan(quad: mark.quad, forced: nil, page: page, image: corrected)
                if let game = page.headerGame ?? page.result.tickets.first?.game { marks[index].game = game }
            }
        }
    }

    /// 按预识别页上的框逐张识别。
    ///
    /// 每张票各走一遍和单张**完全相同**的识别流程（摆正 → 识别 → 校验）。
    private func scanMarks(_ image: UIImage) async {
        if !entitlements.isPro && marks.count > 1 {
            locateNotice = "多张票据同拍连扫属于 Pro 权益。可先保留 1 个票框继续识别，或升级 Pro 解锁多张连扫。"
            paywallFeature = .ocr
            return
        }
        prescanTask?.cancel()
        stage = .scanning
        errorText = nil
        let tier = activeEngineTier
        usedStandardFallback = !entitlements.isPro && tier == .standard
        var found: [ScannedTicket] = []
        var images: [ScannedTicket.ID: UIImage] = [:]
        var warnings: [String] = []
        var texts: [String] = []
        var missed: [Int] = []
        #if DEBUG
        var last: (registration: TicketRegistration.Result, image: UIImage)?
        var notes: [String] = []
        #endif
        for (index, mark) in marks.enumerated() {
            let page: TicketVisionScanner.ScannedPage
            let corrected: UIImage
            if let ready = prescans[mark.id], ready.quad == mark.quad, ready.forced == mark.forcedGame,
               ready.page.engineTier == tier {
                // 预识别时已经认过、框也没动且引擎分级一致：直接用
                (page, corrected) = (ready.page, ready.image)
                croppedPreview = corrected
            } else {
                corrected = await TicketImagePreprocessor.prepare(image, quad: mark.quad)
                croppedPreview = corrected
                guard var scanned = try? await TicketVisionScanner.scan(corrected, game: mark.forcedGame, calendars: drawStore.yearCalendars, tier: tier) else {
                    missed.append(index + 1)
                    continue
                }
                polish(&scanned)
                page = scanned
            }
            texts.append(marks.count > 1 ? "第 \(index + 1) 张\n\(page.result.rawText)" : page.result.rawText)
            guard !page.result.tickets.isEmpty else {
                missed.append(index + 1)
                continue
            }
            found += page.result.tickets
            images.merge(page.images) { current, _ in current }
            warnings += page.result.warnings
            #if DEBUG
            last = (page.registration, corrected)
            notes += page.registration.debug.notes.map { marks.count > 1 ? "第 \(index + 1) 张：\($0)" : $0 }
            #endif
        }
        guard !found.isEmpty else {
            // 框都在，却一张都没认出来：回到预识别页让用户调框。
            croppedPreview = nil
            locateNotice = "这\(marks.count > 1 ? "几个" : "个")框里没认出票。把框拖到票面四个角上，再试一次"
            stage = .locate
            return
        }
        // 少认了必须说出来 —— 三张票只进来两张，不说的话用户不会发现。
        if !missed.isEmpty {
            let which = missed.map { "第 \($0) 张" }.joined(separator: "、")
            warnings.insert("框出了 \(marks.count) 张票，\(which)没认出来。点右上角「重新裁切」调一下那一张的框。", at: 0)
        }
        rawText = texts.joined(separator: "\n\n")
        tickets = found
        ticketImages = images
        globalWarnings = warnings
        #if DEBUG
        // 多张票时调试图只画最后一张；要看某一张的格子，回预识别页只留那一个框再认。
        if let last { applyDebug(last.registration, on: last.image) }
        // 说明文字每张票的都留着：哪一张的模型读行没到位，要看得出来。
        if settings.debugVision { debugNotes = notes }
        #endif
        if marks.count > 1 { croppedPreview = nil }
        if !entitlements.isPro && tier == .aiEnhanced && !found.isEmpty {
            scanQuota.consumeOne()
        }
        stage = .review
    }

    /// 单价对不上时把追加标志纠正过来，再把提示重算一遍。
    /// 纠正本身必须说出来 —— 单注价格从 2 元变成 3 元是记账口径的变化，
    /// 悄悄改掉的话用户看到金额对不上也不知道是哪一步动的。
    private func polish(_ page: inout TicketVisionScanner.ScannedPage) {
        for index in page.result.tickets.indices {
            let disagreements = page.result.tickets[index].warnings.filter { $0.contains("两种读法不一致") }
            let note = TicketTextParser.reconcileAddOn(&page.result.tickets[index])
            page.result.tickets[index].warnings =
                (note.map { [$0] } ?? []) + TicketTextParser.validate(page.result.tickets[index]) + disagreements
            ModelFusion.refreshWarnings(&page.result.tickets[index])
        }
    }

    private func run(_ image: UIImage, quad: TicketQuad) async {
        stage = .scanning
        errorText = nil
        // 按用户框的四个角摆正，再把文字基线拉平，最后放大。
        // 第二步（拉平）是关键：透视矫正只保证四个角是正的，
        // 框成梯形或者票本身印歪时，里面的字照样斜着 —— 那正是
        // 「裁得很准却识别错位」的来源。
        let corrected = await TicketImagePreprocessor.prepare(image, quad: quad)
        croppedPreview = corrected
        let tier = activeEngineTier
        usedStandardFallback = !entitlements.isPro && tier == .standard
        do {
            var page = try await TicketVisionScanner.scan(corrected, calendars: drawStore.yearCalendars, tier: tier)
            polish(&page)
            rawText = page.result.rawText
            tickets = page.result.tickets
            ticketImages = page.images
            globalWarnings = page.result.warnings
            if !entitlements.isPro && tier == .aiEnhanced && !page.result.tickets.isEmpty {
                scanQuota.consumeOne()
            }
            #if DEBUG
            applyDebug(page.registration, on: corrected)
            #endif
            stage = .review
        } catch {
            errorText = error.localizedDescription
            stage = .intro
        }
    }

    #if DEBUG
    /// 把配准的结果画出来。开关没开就一点活都不干 ——
    /// 画一张 1400px 的标注图不贵，但没人看的东西不该占用户的电。
    private func applyDebug(_ registration: TicketRegistration.Result, on image: UIImage) {
        guard settings.debugVision else {
            debugOverlay = nil
            debugZone = nil
            debugNotes = []
            return
        }
        debugOverlay = ScanDebugOverlay.render(on: image, report: registration.debug)
        debugZone = registration.rectified
        debugNotes = registration.debug.notes
    }
    #endif

    private func reset() {
        stage = .intro
        marks = []
        locateNotice = nil
        usedStandardFallback = false
        prescanTask?.cancel()
        prescans = [:]
        preview = nil
        croppedPreview = nil
        photoItem = nil
        tickets = []
        ticketImages = [:]
        globalWarnings = []
        rawText = ""
        errorText = nil
        #if DEBUG
        debugOverlay = nil
        debugZone = nil
        debugNotes = []
        #endif
    }

    /// 导入。
    ///
    /// 追加多期的票在这里**拆开**：票面上是一张，但它其实是同一组号码连打 N 期，
    /// 每期各自开奖、各自中奖。合成一张记录的话，后面 N-1 期的开奖结果永远对不上。
    /// 拆开之后每张绑一期，金额自然就是票面合计的 1/N。
    private func importAll() {
        let service = RecordService(context: context, drawStore: drawStore)
        var saved = 0
        do {
            for ticket in tickets {
                for target in targets(for: ticket) {
                    let built = ticket.expandedLines.enumerated().map { index, numbers -> Ticket in
                        // 玩法必须跟着存，而且**要精确到每一注**：
                        // 快乐8 的「选几」决定按哪一档奖级算；3D 和排列3 一张票上
                        // 每一注可以是不同玩法（组三/组六/单选），奖级完全不同。
                        let mode: String = {
                            if ticket.game == .dlt { return ticket.addOn ? "add" : "normal" }
                            if ticket.lineModes.indices.contains(index),
                               !ticket.lineModes[index].isEmpty {
                                return ticket.lineModes[index]
                            }
                            return ticket.playMode
                        }()
                        // entryLabel 存的是**票面类型**（单式票 / 复式票 / 胆拖票），
                        // 不是录入方式 —— 票夹卡片上要拼成票面那句话
                        // 「组选单式票」「选八单式票」，而「扫描」两个字对核对毫无帮助。
                        var item = Ticket(numbers: numbers,
                                          playMode: mode,
                                          // 套餐票：前几注是单式，后面是复式那一块展开的，标签分开存，
                                          // 票夹才能照票面的样子画回来。
                                          entryLabel: !ticket.isPackage ? ticket.play.label
                                              : (index < ticket.packageSingleCount
                                                 ? TicketShape.packageLabel : TicketShape.packageSystemLabel))
                        item.addOn = ticket.addOn
                        if ticket.game == .k8, let count = Int(mode) { item.playCount = count }
                        return item
                    }
                    guard !built.isEmpty else { continue }
                    try service.save(tickets: built,
                                     game: ticket.game,
                                     entryKind: .scan,
                                     price: ticket.unitPrice,
                                     multiple: ticket.multiple,
                                     target: target,
                                     source: "ticket_scan")
                    saved += built.count
                }
            }
            let checked = try? service.checkAll()
            showToast("已导入 \(saved) 注", symbol: "checkmark.seal.fill", feedback: .success)
            if let checked, checked.won > 0 { celebrate() }
            dismiss()
        } catch {
            errorText = "导入失败：\(error.localizedDescription)"
        }
    }

    /// 这张票要绑的期次。连打 N 期就返回 N 个。
    private func targets(for ticket: ScannedTicket) -> [DrawTarget] {
        let issues = drawStore.issuesFollowing(game: ticket.game, from: ticket.issue, count: ticket.periods)
        if issues.count == ticket.periods, !issues.isEmpty {
            return issues.map { $0.target(source: "ticket_scan") }
        }
        // 只有单期票才允许退回「照票面记一期」。
        //
        // 连打 N 期的票查不到连续期号时**绝不能**退回一期：底栏按 N 期收了钱，
        // 却只落一条记录，账目当场就差了 (N-1)/N。这种情况由 `unresolvedPeriods`
        // 拦在导入之前，这里再兜一道底。
        guard ticket.periods == 1 else { return [] }
        var fallback = DrawTarget()
        fallback.expect = ticket.issue
        fallback.openDate = ticket.drawDate
        fallback.status = .review
        fallback.source = "ticket_scan"
        fallback.isAvailable = true
        return [fallback]
    }

    /// 连打多期但日历里查不到那么多连续期号的票。
    private var unresolvedPeriods: [ScannedTicket] {
        tickets.filter { ticket in
            ticket.periods > 1 &&
            drawStore.issuesFollowing(game: ticket.game, from: ticket.issue,
                                      count: ticket.periods).count != ticket.periods
        }
    }
}

// MARK: - 号码区编辑

/// 改复式 / 胆拖的一个号码区。直接复用录入页那套选号盘，不另造一套。
private struct ScanZoneEditor: View {
    @Binding var ticket: ScannedTicket
    let key: SectionKey
    var image: UIImage?

    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var showToast
    @State private var selection = SectionSelection()
    @State private var danPicking = true

    private var section: GameSection? { ticket.game.sections.first { $0.key == key } }

    var body: some View {
        NavigationStack {
            // 不再套 ScrollView：号码盘按自己需要的高度贴在下面，
            // 剩下的竖向空间全部让给票面图。原来是图固定 210、底下空一大截。
            VStack(spacing: 12) {
                TicketReferenceImage(image: image, expands: true)
                    .frame(maxHeight: .infinity)
                if let section {
                    VStack(alignment: .leading, spacing: 14) {
                        // 胆码要留得出拖码的位置，判据是**按玩法算的个数**，
                        // 不是彩种默认的 `section.count`。
                        if ticket.play == .dantuo, ticket.pickCount(for: section) > 1 {
                            Picker("选号类型", selection: $danPicking) {
                                Text("选胆码").tag(true)
                                Text("选拖码").tag(false)
                            }
                            .pickerStyle(.segmented)
                        }
                        NumberPadSection(section: section,
                                         selection: $selection,
                                         required: ticket.pickCount(for: section),
                                         // 套餐票的这一块是复式，哪怕整张票按单式存着那几注
                                         mode: ticket.isPackage ? .system : ticket.play.entryMode,
                                         danPicking: danPicking,
                                         game: ticket.game,
                                         playMode: ticket.effectivePlayMode(),
                                         onReject: { showToast($0, symbol: "hand.raised", feedback: .warning) })
                    }
                    .contentCard()
                    // 号码盘先拿走它要的高度，图再吃剩下的
                    .layoutPriority(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
            .navigationTitle("修改\(section?.label ?? "号码")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        ticket.selections[key] = selection
                        dismiss()
                    }
                }
            }
            .onAppear { selection = ticket.selections[key] ?? SectionSelection() }
        }
    }
}

/// 改单式票里的一注。
///
/// **本体是 `TicketLineEditor`**，三处共用同一个。这里只负责两件扫描页
/// 特有的事：把票面参照图传进去，以及「补一注」取消时要把那一注空的删掉。
///
/// 上一版这里是一份独立实现，把「要选几个」写成了 `section.count` ——
/// 快乐8 选五的票让用户去点 20 个号，选够 5 个之后「完成」还是灰的。
private struct ScanLineEditor: View {
    @Binding var ticket: ScannedTicket
    let lineIndex: Int
    /// 这张票裁切矫正后的正片。改号的时候人是拿着票面在核对，
    /// 让他一边翻回上一页看图一边改号是最容易改错的做法。
    var image: UIImage?

    var body: some View {
        TicketLineEditor(
            game: ticket.game,
            // 每一注可以有自己的玩法（3D 一张票上混着组六和组三），
            // 所以要按**这一注**解析，不能只看整票那个。
            playMode: ticket.effectivePlayMode(lineIndex: lineIndex),
            title: "修改第 \(lineIndex + 1) 注",
            image: image,
            // 识别出来的票可能有某一位是问号，滚轮得先能显示这个状态。
            allowsUnknown: true,
            initial: ticket.lines.indices.contains(lineIndex) ? ticket.lines[lineIndex] : NumberSet(),
            onCancel: {
                // 「补一注」是先塞一注空号码再打开这个页面的。用户点取消
                // 就该当没发生过，不能在票上留一注空的。
                if ticket.lines.indices.contains(lineIndex), ticket.lines[lineIndex].isEmpty {
                    ticket.lines.remove(at: lineIndex)
                }
            },
            onDone: { numbers in
                guard ticket.lines.indices.contains(lineIndex) else { return }
                ticket.lines[lineIndex] = numbers
            }
        )
    }
}

// MARK: - 原图放大

/// 原图全屏查看，可捏合放大。核对小字全靠它。
/// 放大看照片。扫描复核页和手动录入页共用 —— 两边都要「对着票面核一遍」。
struct PhotoZoomView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var committed: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        ZStack {
            // 点空白处关掉。放大看完一眼就想退出，让人去够右上角那颗小叉太费事。
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
            Image(uiImage: DemoData.masked(image))
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { scale = min(max(committed * $0, 1), 8) }
                        .onEnded { _ in
                            committed = scale
                            if scale <= 1 { offset = .zero; committedOffset = .zero }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: committedOffset.width + value.translation.width,
                                            height: committedOffset.height + value.translation.height)
                        }
                        .onEnded { _ in committedOffset = offset }
                )
                // 双击在原始大小和 3 倍之间切换，比反复捏合快得多
                .onTapGesture(count: 2) {
                    withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                        if scale > 1 {
                            scale = 1; committed = 1; offset = .zero; committedOffset = .zero
                        } else {
                            scale = 3; committed = 3
                        }
                    }
                }
                // 单击图片：没放大就直接退出；放大着的先还原，
                // 免得刚放大想看细节，手一抖就把整页关了。
                //
                // 必须写在双击**之后** —— 顺序反过来，单击会把双击吃掉。
                .onTapGesture {
                    guard scale > 1 else {
                        dismiss()
                        return
                    }
                    withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                        scale = 1; committed = 1; offset = .zero; committedOffset = .zero
                    }
                }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.tint(.black.opacity(0.45)).interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(16)
        }
        .statusBarHidden()
    }
}

/// 系统相机。彩票是静态平面物体，用 UIImagePickerController 足够，
/// 也省掉一整套 AVCapture 会话管理。
struct CameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onFinish: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onFinish: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onFinish: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onFinish = onFinish
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            onFinish()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish()
        }
    }
}
