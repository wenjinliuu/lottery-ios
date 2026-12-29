# 对个号 2.0 商业化转型与演进方案

> 本文档作为「对个号（LotteryWallet）」2.0 阶段的产品、商业化与工程设计基准，覆盖收费模式切换、权益切分、端侧与云同步架构、统计体验升级及 App Store 合规守卫。

---

## 1. 商业模式转型：免费下载 + 单一永久买断 Pro

### 1.1 背景与目标
- **现状（1.x）**：付费买断下载（Paid Upfront），无 StoreKit 内购。前置付费门槛限制自然下载与口碑传播，且难以在未体验前定高客单价。
- **目标（2.0）**：转型为 **「免费下载 + 单一永久买断（Non-Consumable）」两档制**，不设月/年订阅，一次买断终身使用。
  - 免费下载大幅降低尝试门槛，让用户先体验开奖查询、自动对号、玻璃球罐与每月 6 次 AI 识票；
  - 认可体验后再通过唯一付费档「永久买断 Pro」一次性解锁全部进阶能力，兼顾更高客单价与零订阅心理负担。

### 1.2 档位结构（海外区参考，最终售价可在 App Store Connect 调整）
| 档位 | 内购类型 | 定位 |
| :--- | :--- | :--- |
| **免费版** | $0 免费下载 | 普惠工具：全部开奖不限速、手动录入、自动核对、本机备份与导入导出、每月 6 次离线 AI 识票体验 |
| **永久买断 Pro** | 单一非消耗型内购（`com.wenjinliu.lotterywallet.pro.lifetime`） | 一次买断永久拥有：无限离线 AI 识票与多张连扫、开奖直达通知、iCloud 备份与后续多端同步及新特性 |

### 1.3 老买断用户权益继承（Grandfathering）
- 通过 StoreKit 2 的 `AppTransaction.shared` 读取 `originalAppVersion`（完全离线可验，零后端、零账号）。
- 凡 2.0 免费转型之前（`originalAppVersion < legacyPaidCutoffBuild`）已付费下载的老用户，**自动永久授予「早期支持者 · 永久 Pro」全部权益**，无需重复购买。

---

## 2. 功能与权益分层矩阵（已定口径）

核心原则：**免费版完整可用、开奖速度不设限、数据主权不绑架；永久买断 Pro 聚焦「更高精度与效率、主动开奖提醒、跨设备同步与持续演进权益」。**

| 能力模块 | 免费版 | 永久买断 Pro |
| :--- | :--- | :--- |
| **最新开奖与往期查询** | 全部 8 彩种最新开奖（不限速）、今日开奖倒计时、往期开奖按年翻阅与客观号码频次统计 | 同左 |
| **记录录入与自动核对** | 手动录入（全彩种与全票型）、打开应用自动核对、本地票夹管理 | 同左 |
| **拍照识票（OCR）** | **每月赠送 6 次完整离线 AI 高精度识别**（贴合双色球 3 期 + 大乐透 3 期的一周 6 期节奏）；月度额度用尽后自动回退至 **Apple Vision 基础单张识别** | **无限次自训 6 模型离线 CoreML AI 识别引擎**（号码行/元数据交叉复核）+ **多张同拍框选连扫** + 复式/胆拖/定位复式全票型增强 |
| **开奖通知** | 不开启远程推送（打开应用或下拉刷新时自动核对待开奖记录） | **整体归属 Pro**：开奖后自动推送并在本机 `DrawNotificationService` 扩展内私密核对票夹，锁屏直报中奖结果与金额，未购期次静默 |
| **云同步与数据备份** | 本机 SwiftData 存储 + 手动 JSON 导出与导入（随时可完整带走数据） | **iCloud 多设备增量云同步**（Phase 3 `CKSyncEngine` 私有库）+ iCloud 自动云备份快照 |
| **首页图表与统计** | 累计收支总览、互动号码球罐、累计收支曲线、月历/放大方格图、彩种投入环形图与详情页 | 同左，后续新增桌面小组件、年度账单海报、CSV 报表导出等一并永久包含 |

---

## 3. 核心子系统技术设计

### 3.1 StoreKit 2 单一买断权益中心（Phase 2）
- `ProEntitlementStore`（`@MainActor @Observable`）作为全应用唯一权益真源：
  - 启动监听 `Transaction.updates`、校验 `Transaction.currentEntitlements` 中的非消耗型商品 `com.wenjinliu.lotterywallet.pro.lifetime`，并校验 `AppTransaction.shared` 自动识别 1.x 老付费用户；
  - 将只读状态写入 App Group（`group.com.wenjinliu.lotterywallet` 的 `ProAccessSnapshot`），`DrawNotificationService` 扩展零 StoreKit 依赖即可判断权益状态。
- 本地调试配置放在仓库工程目录 [Engineering/Products.storekit](../Engineering/Products.storekit)，不打入 Release 安装包。

### 3.2 OCR 引擎分层与月度 6 次体验额度（Phase 2）
- `TicketVisionScanner.EngineTier` 区分两层：
  1. `.standard`：纯 Apple Vision 文本识别 + 规则解析（单张票，零 CoreML 神经模型推理）；
  2. `.aiEnhanced`：完整自训 6 模型离线 CoreML 引擎（票头分类、分区布局、元数据补全、号码行重建与交叉复核）。
- `ScanQuotaStore` 按北京时间年月（`yyyy-MM`）记账，每月 1 日自动重置为 `6` 次；仅在一次 AI 识别成功产出可用票据时扣减 1 次，失败或取消不扣次。多张同拍连扫归属 Pro。

### 3.3 开奖通知权益绑定（Phase 2）
- 「设置 → 开奖通知」在免费态点击即弹出永久买断 Pro 介绍页；
- 若出现退款撤销等导致 Pro 失效的情况，主 App 自动调用 `DrawPushCenter.shared.disable()` 取消推送登记，通知扩展同步读取 App Group 中的 `ProAccessSnapshot` 停止个性化升级提醒。

### 3.4 iCloud 云端同步架构（Phase 3）
- **同步范围（仅电子记录，绝不存原票照片）**：同步 `TicketRecord` 结构化字段及后续常用号组，千条记录仅数百 KB。
- **技术选型**：继续锁死本地 `ModelStore` 的 `cloudKitDatabase: .none`（彻底规避 1.2.0 build 59 SwiftData 自动 CloudKit 与 `@Attribute(.unique)` 冲突导致的空库雷区），使用 iOS 原生 **`CKSyncEngine`** 直接对接用户私有 `CKDatabase.private`，按 `updatedAt` 合并 + tombstone 软删除；零服务端月费、零账号体系，同时保留 iCloud Drive JSON 快照作时间点恢复兜底。

### 3.5 首页图表与统计体验升级（Phase 1，已完成）
- **逐日方格图升级**：选中「本月」自动展开 7 列带日期数字月历热力格，「本年 / 全部」放大最小格径并补齐左侧星期轴、3 档色阶与点按明细条；
- **彩种投入分布升级**：原生 `SectorMark` 圆角分离式环形图 + 彩种统计详情页（核心 KPI、按月堆叠柱状图、票型构成与个人号码记录）；
- **往期开奖客观统计**：复用 `DrawStore` 已拉取数据端侧实时计算出现频次、当前间隔、奇偶比、大小比与主区均值和，严守客观回顾口径。

---

## 4. App Store 审核与合规守卫清单（2.0 提审必查）

1. **发版节奏**：先确保 `1.3.1 (129)` 正常过审；2.0 切换免费下载前在 `ProConfig.legacyPaidCutoffBuild` 对齐精确构建号门槛。
2. **文案与代码 1:1 对齐**：
   - `Engineering/test_api_config.py`（`ReleaseHygieneTests`）：2.0 引入单一买断内购后移除 `StoreKit` 禁用项，继续严禁 `DemoDataset` / `debugVision` / `embedded.mobileprovision` / `WKWebView` / 非大陆备案号 / 随机选号接口；
   - `AppStore/description.md` 与 `AppStore/review-notes.md`：明文说明免费功能与单一「永久买断 Pro」差异、老付费用户自动永久解锁机制，以及“号码频次统计仅基于历史公开数据，不提供预测或选号推荐”；
   - 全站用户可见文案继续遵守既有口径：**不出现**“福彩/体彩/官方/兑奖/购彩/停售/可购买/投注”等敏感词。
3. **Extension Entitlements**：Phase 3 新增 WidgetKit 小组件时必须在 `.ios-ci.yml` 的 `testflight.extension_entitlements` 中同步声明其 `.entitlements`。

---

## 5. 分阶段实施路线图

- **Phase 1（已完成）**：首页方格月历/放大热力图、彩种投入环形图与详情页、往期开奖客观频次与间隔统计。
- **Phase 2（本轮落地）**：StoreKit 2 单一永久买断 Pro 权益中心 + 老用户 `AppTransaction` 自动继承、每月 6 次 AI OCR 额度与基础 Vision 回退、开奖推送 Pro 门控与 Liquid Glass Paywall、票夹下拉刷新号码球命中同步修复与彩球轨道下拉动效。
- **Phase 3（下一阶段）**：`CKSyncEngine` iCloud 私有库多设备电子记录增量同步、WidgetKit 桌面/锁屏小组件、常用号组/月度预算护栏/年度公益金海报/CSV 导出。
