# 对个号 2.0 商业化转型与演进方案

> 本文档作为「对个号（LotteryWallet）」2.0 阶段的产品、商业化与工程设计基准，覆盖收费模式切换、权益切分、端侧与云同步架构、统计体验升级及 App Store 合规守卫。

---

## 1. 商业模式转型：免费下载 + 订阅 + 永久买断

### 1.1 背景与目标
- **现状（1.x）**：一次性付费买断下载（Paid Upfront），无 StoreKit 内购。前置付费门槛限制自然下载与口碑传播，且单用户买断定价受限。
- **目标（2.0）**：转型为 **Freemium（免费下载）+ Pro 权益（月订阅 / 年订阅 / 永久买断）**。
  - 用高质量免费功能获取下载与日常高频留存；
  - 用高粘性省心能力（高精度离线 AI 识票、开奖推送、多设备 iCloud 同步、深度数据统计）驱动订阅与高客单价永久买断。

### 1.2 定价阶梯建议（海外区参考，待最终上架微调）
| 方案 | 建议定价（USD / 港台近似） | 定位 |
| :--- | :--- | :--- |
| **免费版** | $0 | 普惠工具：全部开奖、手动录入、自动对号、基础统计、本机备份、每月 6 次 AI 识票 |
| **月订阅** | $1.99 / 月 | 价格锚点与轻度体验入口 |
| **年订阅（主推）** | $9.99 – $12.99 / 年（配 7 天免费试用） | 转化主力，覆盖持续推送基础设施与模型演进成本 |
| **永久买断（Lifetime）** | $24.99 – $29.99（一次性） | 锚定约 2.5 倍年费，满足买断偏好用户并显著拉升 ARPU |

### 1.3 老买断用户权益继承（Grandfathering）
- 通过 StoreKit 2 的 `AppTransaction.shared` 读取 `originalAppVersion`（完全离线可验，零后端、零账号）。
- 凡 `originalAppVersion < "2.0.0"` 的历史付费下载用户，**自动永久授予 Pro（Lifetime）全部权益**，无需重新购买或联系客服，并在设置页显示「早期支持者 · 永久 Pro」徽章。

---

## 2. 功能与权益分层矩阵（已定口径）

核心原则：**免费版完整可用、开奖速度不设限、数据主权不绑架；Pro 聚焦「更高精度与效率、主动自动化提醒、跨设备同步、深度分析」。**

| 能力模块 | 免费版 | Pro（订阅 / 永久买断） |
| :--- | :--- | :--- |
| **最新开奖与往期查询** | 全部 8 彩种最新开奖（不限速）、今日开奖倒计时、往期开奖按年翻阅 | 同左 |
| **记录录入与自动核对** | 手动录入（全彩种与全票型）、打开应用自动核对、本地票夹管理 | 同左 |
| **拍照识票（OCR）** | **每月赠送 6 次完整离线 AI 高精度识别**（贴合双色球 3 期 + 大乐透 3 期的一周 6 期节奏）；月度额度用尽后自动回退至 **Apple Vision 基础单张识别** | **无限次自训 6 模型离线 CoreML AI 识别引擎**（号码行/元数据交叉复核）+ **多张同拍框选连扫** + 复式/胆拖/定位复式全票型增强 |
| **开奖通知** | 不开启远程推送（打开应用时自动核对待开奖记录） | **整体归属 Pro**：开奖后自动推送并在本机 `DrawNotificationService` 扩展内私密核对票夹，锁屏直报中奖结果与金额，未购期次静默；后续可扩展自定义提醒 |
| **云同步与数据备份** | 本机 SwiftData 存储 + 手动 JSON 导出与导入（随时可完整带走数据） | **iCloud 多设备增量云同步**（`CKSyncEngine` 私有库）+ iCloud 自动云备份快照 |
| **首页统计与数据分析** | 累计收支总览、互动号码球罐、累计收支曲线、方格/月历热力图、彩种投入环形图 | **彩种深度统计详情**（月度柱状图、玩法表现、个人高频命中号）、**往期开奖客观频次与间隔统计**、后续年度公益金/战绩分享长图、CSV 报表导出、桌面小组件 |

---

## 3. 核心子系统技术设计

### 3.1 StoreKit 2 权益中心（Phase 2）
- 新增 `EntitlementManager`（`@MainActor @Observable`），统一作为全应用唯一权益真源：
  - 启动时并发监听 `Transaction.updates`、校验 `Transaction.currentEntitlements`，并检查 `AppTransaction.shared` 的 `originalAppVersion`；
  - 将最新状态缓存于 `UserDefaults` + App Group（`group.com.wenjinliu.lotterywallet` 的 `pro.active` 只读快照），确保冷启动无闪烁、且 `DrawNotificationService` / 未来 Widget 扩展可离线读取。
- 本地调试与 CI 覆盖：添加 `.storekit` 配置文件（仅 Debug/Test scheme 引用），覆盖月订阅、年订阅、永久买断、过期降级、退款撤销与老版本继承的单测。

### 3.2 OCR 引擎分层与月度 6 次体验额度（Phase 2）
- 现有 `TicketVisionScanner` 天然分为两层：
  1. **基础层**：Apple Vision 文本识别 + 规则解析（单张票）；
  2. **AI 增强层**：`CoreMLHeaderClassifier` + `CoreMLZoneLayout` + `CoreMLMetaReader` + `CoreMLLineReader` + `DigitClassifier` + `TicketDetector`（多票框选 + 复杂票型整票重建）。
- **月度额度设计（`ScanQuotaStore`）**：
  - 按北京时间年月（`yyyy-MM`）记账，每月 1 日 00:00 自动重置为 `6` 次；
  - 仅在用户实际完成一次 AI 识别（产出可用票据）时扣减 1 次，失败或取消不扣次；
  - 额度耗尽时清晰提示「本月 6 次 AI 高精度识别已用完，本次使用基础识别」，并给出温和的 Pro 升级入口（不阻断单张录入与基础识别）。

### 3.3 开奖通知权益绑定（Phase 2）
- 「设置 → 开奖通知」开关在非 Pro 状态下点击即引导至 Pro 介绍页；
- 若用户 Pro 过期降级：
  - App 启动/回前台时 `DrawPushCenter` 自动调用 `disable()` 取消 APNs 登记，释放服务端推送负载；
  - `DrawNotificationService` 扩展同步读取 App Group 中的 `pro.active` 快照，过期设备在过渡窗口内不再触发个性化主动提醒。
- **零服务端账号改造**：继续沿用「服务端仅广播公开开奖 + 本机私密核对」的无身份架构。

### 3.4 iCloud 云端同步架构（Phase 3）
- **同步范围（电子记录，绝不存原票图片）**：
  - 同步实体：`TicketRecord` 的结构化字段（`id`、`batchId`、`gameRaw`、`playMode`、`numbersData`、`entryKindRaw`、`entryLabel`、目标期次元数据、`price`、`multiple`、核对状态/奖金/命中标记、`resultSeenAt`、`createdAt`、`updatedAt`、`deletedAt` 软删除标记）及未来的常用号组。
  - **严格排除**：原始照片、裁切图、App Group 临时通知回执。单条记录约 0.5 KB，千条记录仅数百 KB。
- **为什么用 `CKSyncEngine` 而不是 SwiftData `.automatic` CloudKit？**
  - 历史教训（1.2.0 build 59）：SwiftData 自动 CloudKit 与 `@Attribute(.unique) var id` 冲突，会直接触发建库失败/空库事故；`ModelStore` 已显式锁死 `cloudKitDatabase: .none`。
  - 最低部署目标已是 **iOS 26**，采用原生 **`CKSyncEngine`** 对接用户私有 `CKDatabase.private`：
    - 保持本地 SwiftData 模型和存储完全独立与可控；
    - 通过 `recordID = TicketRecord.id` + `updatedAt`（Last-Write-Wins + 已核对状态优先）做冲突合并，用 `isDeleted` / tombstone 处理跨设备删除；
    - 保留现有 iCloud Drive JSON 快照（`ICloudBackupService`）作为独立的时间点恢复保险，两者互不干扰；
    - **零自建后端成本、零登录账号体系**，完全使用用户个人 iCloud 配额。

### 3.5 首页图表与统计体验升级（Phase 1，立即落地）
1. **逐日方格图升级（`HomeHeatmapView`）**：
   - 保持「本月 / 本年 / 全部」统一筛选，按范围自适应形态：
     - **本月**：标准 **7 列月历热力格**（周一至周日），大方格内直接显示日期数字，红/绿深浅表达中奖/投入强度，点击任意一天在下方展开当日投入、奖金与注数明细；
     - **本年 / 全部**：加大版逐日方格热力图（最小格径由 `11pt` 提升至 `15pt`，视觉高度与曲线图齐平），补全左侧星期刻度（一/三/五/日）、顶部活跃摘要与 3 档色阶图例，支持点按单个有记录日期查看当日与当周详情。
2. **彩种投入分布升级（`SpendDonutCard` + `GameStatsDetailView`）**：
   - 首页「彩种投入分布」由细长色带改为 Swift Charts 原生 **圆角分离式环形图（`SectorMark`）**，环心动态展示总投入或选中彩种占比，右侧配可点选彩种明细与「详细统计」入口；
   - 点击卡片或任一彩种进入 **「彩种统计详情页」**：支持全部/单彩种切换、核心指标（投入/奖金/净盈亏/返奖率/中奖率/公益金）、复用 `ProfitFlowChart` 现成按月堆叠柱状图、票型表现对比（单式/复式/胆拖）以及个人历史高频选中/命中号码统计。
3. **往期开奖客观频次与间隔统计（`DrawFrequencyStats`）**：
   - 在「往期开奖」顶部新增「开奖列表 / 号码统计」切换；
   - 直接复用 `DrawStore` 已拉取的近 30 期与按年归档数据（零后端改动），端侧计算近 30 / 50 / 100 期或全部已加载期次中各号码的**历史出现次数**与**当前连续间隔期数**，附奇偶比/大小比/和值分布参考；
   - 严守中性客观表述与随机性免责声明，绝不做选号推荐、预测或概率承诺。

---

## 4. App Store 审核与合规守卫清单（2.0 提审必查）

1. **发版节奏**：先确保 `1.3.1 (129)` 正常通过复审；商业化改动在 `2.0.0` 一次性整齐发布。
2. **文案与代码 1:1 对齐**：
   - `Engineering/test_api_config.py`（`ReleaseHygieneTests`）：2.0 接入内购时移除对 `StoreKit` 的禁止词，继续严禁 `DemoDataset` / `debugVision` / `embedded.mobileprovision` / `WKWebView` / 非大陆备案号 / 随机选号接口；
   - `AppStore/description.md` 与 `AppStore/review-notes.md`：明确列明免费与 Pro 权益差异、订阅周期/自动续费说明、老买断用户自动继承逻辑，以及“号码频次统计仅基于历史公开开奖，不提供预测或选号推荐”；
   - 全站用户可见文案继续遵守既有口径：**不出现**“福彩/体彩/官方/兑奖/购彩/停售/可购买/投注”等敏感或易误解词。
3. **Extension Entitlements**：若 Phase 3 新增 WidgetKit 小组件，必须在 `.ios-ci.yml` 的 `testflight.extension_entitlements` 中同步声明其 `.entitlements`。

---

## 5. 分阶段实施路线图

- **Phase 1（本轮落地 · 纯体验与统计升级）**：
  - 首页方格图月历化 + 放大优化；
  - 首页彩种投入环形图 + 彩种统计详情页（含月度柱状图、票型分布、个人号码统计）；
  - 往期开奖页新增客观号码频次与间隔统计；
  - 全套核心统计算法单元测试。
- **Phase 2（2.0.0 商业化与权益切分）**：
  - StoreKit 2 `EntitlementManager` + 老用户 `AppTransaction` 自动继承；
  - OCR 6 次/月 AI 额度与基础 Vision 回退 + 优雅转化引导；
  - 开奖推送 Pro 权益接入 + Liquid Glass Paywall；
  - 商店文案、隐私政策、审核备注与 CI 守卫同步更新。
- **Phase 3（云同步与生态扩展）**：
  - `CKSyncEngine` iCloud 私有库多设备电子票据增量同步；
  - 桌面与锁屏 WidgetKit 小组件（最新开奖 + 待核对提醒）；
  - 常用号组（守号记录 + 历史核对对照）、月度预算护栏、年度公益金/战绩分享卡片、CSV 导出。
