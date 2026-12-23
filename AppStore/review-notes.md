# App 审核信息 · 备注（App Review Notes）

用途：App Store Connect →「App 审核信息 → 备注」。上限 4000 字符（含换行）。

**纯英文，不放中文摘要。** 审核队列以英文处理，中英各写一遍只会把 4000 字符预算浪费一半。

**措辞原则（沿用 1.2.0 (73) 过审模板）：**
- 开门见山说明这是「记录用户线下已购纸质彩票的个人工具」，不避讳 lottery ticket，不点名发行机构，不在标题里堆砌条款编号或防御性辩论。
- 功能清单、本次变更、外链列表与当前 1.3.1 (129) Release 包保持 100% 事实一致（无备案号、无 `识别调试图`、无示例代码）。

**提交前必须同步核对两处：**
1. **App Store 商店描述与更新说明**：必须与 [AppStore/description.md](description.md) 保持一致，开门见山写明纸质彩票记录用途，1:1 覆盖全部功能，并删掉所有关于备案号的描述。
2. **App 隐私标签**：与 [docs/index.html](../docs/index.html) 保持一致——仅在用户主动开启「开奖通知」时收集「设备 ID（APNs 推送令牌）」，用途仅限「App 功能」，「不与用户身份关联」、「不用于追踪」。

每次提交前照文末的对照表复核一遍，避免备注和实现漂移。

---

## 可直接粘贴的正文

```text
DEMO ACCOUNT: Not required. No accounts, login, or paywall; every feature works on first launch.

WHAT THIS APP IS (1.3.1, build 129 — update to approved 1.2.0)
"对个号" is a local record-keeping app for paper LOTTERY TICKETS already bought in person at retail outlets. Users photograph their paper tickets or enter printed numbers manually; when public results publish, the app checks saved tickets, highlights matched numbers/prize tiers, and summarises spending and winnings. Games: 双色球, 大乐透, 快乐8, 3D, 排列3, 排列5, 七乐彩, 七星彩. The App Store description states this directly. Independent developer, unaffiliated with any lottery operator or government entity.

COMPLETE FEATURE LIST (1:1 with App Store Description; nothing else exists)
1. Home (首页): spending/winnings summary, ball jar / curve / daily grid (persistent This Month / This Year / All filter), latest draw carousel ("更多" shows past results), spending by game.
2. Wallet (票夹): local tickets (New Results / Waiting / Viewed), filters, hit details, edit/delete.
3. Scan & Entry (camera on tab bar right): on-device framing & OCR (single/multiple slips) or manual entry (single, system, dantuo, positional).
4. Settings (设置): auto-check, optional "开奖通知" (Draw Notifications, OFF by default), appearance, data status, record count, refresh, backup & restore (local Files; optional iCloud Drive Documents, OFF by default; JSON export/import; clear all), version, About.

CHANGES SINCE 1.2.0 (AND IN BUILD 129)
- Unified Home & Statistics (ball jar, curve, daily grid, persistent filter).
- Upgraded offline OCR (CoreML + Vision, multi-ticket framing, system/dantuo/positional layouts).
- Added optional Draw Notifications with local matching in DrawNotificationService via App Group.
- Strictly #if DEBUG-only: UI-test demo data, launch flags, fixed clock, and scan debug toggle are absent from Release; removed embedded.mobileprovision checks.
- Removed China MIIT ICP filing and beian.miit.gov.cn link from About (not distributed in Mainland China).

NO HIDDEN OR REMOTE FUNCTIONALITY
Everything above is visible on first launch and identical across users, regions, and dates. No remote config, feature flags, server switches, time unlocks, or review-only modes exist. Bundled CoreML models run 100% offline strictly for ticket framing and digit OCR—never predictions.

WHAT IT DOES NOT DO
- No selling, ordering, brokering, purchase links, or sale status.
- No payments, balances, prize claims, or IAP (no StoreKit).
- No random number generator, predictions, odds, trends, or recommendations.
- No WebView (WKWebView/SFSafariViewController), third-party SDK, analytics, ads, or tracking. Safari links are only our static Privacy Policy & Support pages (About, plus Scan's unsupported-layout help link).

HOW TO TEST (no account or physical ticket needed)
A. Scan: save attached sample ("审核测试用票") to Photos. Tap camera > "从相册选择", pick it, adjust corners if needed, tap "识别这张" (issue 26082, 3 lines, add-on x2, 18 yuan) > "加入票夹", confirm "使用提示" ("我已了解"). Result appears in Wallet.
B. Manual entry: camera > "手动录入号码", pick game, enter numbers, pick published issue ("已开奖") > "加入票夹".

NETWORK & PRIVACY
- Camera/Photos: Scan only; photos stay on-device, never uploaded or stored.
- Public draws: HTTPS GET from Tencent CloudBase (ap-shanghai.app.tcloudbase.com, fixed read key header for rate protection, zero user data), fallback raw.githubusercontent.com.
- Optional Draw Notifications: when enabled, registers only APNs token, push environment, bundle ID, and toggle state to CloudBase (no identity, tickets, or game choices). Server broadcasts public draws; DrawNotificationService matches pending tickets locally via App Group and alerts only on matches.
- Local records stay on-device (CloudKit off).

Support: https://wenjinliuu.github.io/lottery-ios/support.html
Privacy Policy: https://wenjinliuu.github.io/lottery-ios/

Thank you for your review.
```

---

## 与备注对应的代码事实（每次提交前复核）

| 备注里的断言 | 验证方式 |
| --- | --- |
| Release 包不含示例模式 / 假数据 / 调试开关 / 描述文件读取 / 备案号 | `python3 -m unittest discover -s Engineering -p test_api_config.py`（`ReleaseHygieneTests` 自动剥离 `#if DEBUG` 校验全部源码） |
| 无第三方 SDK | `project.yml` 无 `packages:` 段 |
| 无内购 / 无内嵌网页 | `ReleaseHygieneTests` 校验无 `StoreKit` / `WKWebView` / `SFSafariViewController` |
| 无随机选号 / 随机填充入口 | `ReleaseHygieneTests` 校验无 `随机填充` / `fillRandomSelection` / `randomDigits` |
| 仅有的外链是隐私政策与技术支持（含扫描页反馈锚点），无备案外链 | `grep -rn 'Link(destination\|openURL' LotteryWallet/` 只命中 `SettingsView.swift` 的两条（`privacyURL`、`supportURL`）与 `TicketScanView.swift` 的 `unsupportedTicketURL`（指向 `support.html#unsupported`） |
| 公开开奖数据只读端点 | `LotteryWallet/Data/V2/LotteryAPIClient.swift`：`cloudBase`（腾讯云 CloudBase，上海，仅带固定应用级 `X-Lottery-Api-Key` 限流头、不带用户数据）为主、`github`（raw.githubusercontent.com）兜底 |
| 可选开奖通知默认关闭、本机核对 | `DrawPushCenter.swift`（仅在主动开启后向 `/lottery/v2/devices` 登记 APNs token / 环境 / bundle_id / 开关状态）+ `DrawNotificationService/NotificationService.swift`（通过 App Group `group.com.wenjinliu.lotterywallet` 在本机核对） |
| CoreML 模型全离线仅用于票面 OCR | `LotteryWallet/Resources/Models/*.mlpackage` 与 `CoreMLModels.swift` 只做找票、版面和数字识别 |
| 权限用途 | `project.yml` 的 NSCameraUsageDescription / NSPhotoLibraryUsageDescription |
| 各处免责声明 | `grep -rn 'Disclaimer\.' LotteryWallet/`，文案集中在 `Design/Disclaimer.swift` |
| 保存按钮写的是「加入票夹」 | `grep -rn '加入票夹' LotteryWallet/` 命中 `EntryFlowView.swift` 与 `TicketScanView.swift` |
| 界面不出现销售状态 | `grep -rn '停售\|已截止\|可购买\|在售\|投注' LotteryWallet/ --include=*.swift` 只应命中注释与内部字段名，无用户可见字符串 |
| 首次保存「使用提示」两条保存路径都拦 | `grep -rn 'responsibleAcknowledged' LotteryWallet/` 同时命中 `EntryFlowView.swift` 与 `TicketScanView.swift` |
| 「自动备份到 iCloud」默认关闭 | `AppSettings.iCloudBackupEnabled` 初值来自 `defaults.bool`，未设置即 false |
| 数据库不做任何云同步 | `ModelStore.makeContainer` 显式传 `cloudKitDatabase: .none` |
| iCloud 只用 Documents，不用 CloudKit | `LotteryWallet.entitlements` 的 `icloud-services` 只有 `CloudDocuments` |
| 不再提供奖级对照表 | `grep -rn 'PrizeTable' LotteryWallet/` 为空 |
| 不点名发行机构、不说「官方」「兑奖」「购彩」 | `grep -rn '福彩\|体彩\|官方\|兑奖\|购彩' LotteryWallet/ --include=*.swift` 在用户可见字符串里为空；「福彩3D」显示为「3D」 |
| 测试票导入后当场出结果 | 附件「审核测试用票」是大乐透 26082 期（2026-07-22 已开奖，开奖号 16 26 27 28 34 + 02 06）：三注分别中 1+0、1+0、0+0，**未中奖**；追加 2 倍、合计 18 元 |
| 附件 | 提交时附上 `Tests/LotteryWalletUITests/Fixtures/review-ticket.jpg`（以及完整演示录屏） |
