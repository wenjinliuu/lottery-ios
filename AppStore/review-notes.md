# App 审核信息 · 备注（App Review Notes）

用途：App Store Connect →「App 审核信息 → 备注」。上限 4000 字符（正文 3,828 字符，含 CRLF 3,861 字符）。

**纯英文，不放中文摘要。** 审核队列以英文处理，中英各写一遍只会把 4000 字符预算浪费一半。

**提交前核对 App Store Connect 隐私标签：** 因新增可选「开奖通知」（默认关闭），App Store Connect 的 App 隐私需与 [docs/index.html](../docs/index.html)（2026-11-12 版）保持一致——声明仅在用户主动开启开奖通知时收集「设备 ID（APNs 推送令牌）」，用途仅限「App 功能」，「不与用户身份关联」、「不用于追踪」。

每次提交前照文末的对照表复核一遍，避免备注和实现漂移。

---

## 可直接粘贴的正文

```text
UPDATE SUMMARY (1.3.1, update to approved 1.2.0)
- Unified Home & Statistics (hit-number ball jar, cumulative curve, daily grid, persistent period filter).
- Upgraded offline paper-ticket OCR (CoreML + Apple Vision, multi-ticket framing, system/dantuo/positional layouts).
- Added optional "开奖通知" (Draw Notifications, OFF by default) with local matching in a Notification Service Extension.
- Removed the previous random-fill button so users only record numbers from their own paper slips.
- Restored the China MIIT App ICP filing (沪ICP备2026015335号-2A) in Settings > About.

TRANSPARENCY & COMPLETE FEATURE LIST (Guideline 5.6)
Nothing is hidden, remotely enabled, time-locked, or different during review. No accounts, remote config, or feature flags exist.
1. Home (首页): spending/winnings summary, ball jar / curve / daily grid (This Month / This Year / All), latest draw carousel ("更多" shows past results), and spending by game.
2. Wallet (票夹): locally saved tickets (New Results / Waiting / Viewed) with filtering, editing, and deletion.
3. Scan & Manual Entry (camera button on tab bar right): on-device photo framing/OCR (single or multiple slips) or manual entry.
4. Settings (设置): auto-check, optional Draw Notifications (off by default), appearance, data status, local record count, refresh results, backup & restore (local Files sandbox; optional user iCloud Drive Documents, off by default), scan debug overlay ("识别调试图", draws grid lines on review solely to diagnose OCR misreads), and About.

GUIDELINES 5.3.4 & 5.2.1
"对个号" is strictly a local personal ledger for paper tickets already bought offline—like an expense tracker recording receipts.
- No gaming/lottery facilitation (5.3.4): Does NOT sell, order, broker, or facilitate purchases; shows no sale status or purchase links; handles NO money, payments, prize claims, or IAP (no StoreKit); offers NO number generator, predictions, odds, trends, or recommendations.
- No operator affiliation (5.2.1): Independent individual developer, unrelated to any lottery operator or government entity. Uses no operator names, logos, emblems, or materials; game names appear only as plain text matching printed slips. Disclaimers appear on Home, Wallet cards, Scan/Entry, Settings > About, and a first-save alert.

TECHNICAL & PRIVACY DISCLOSURE
- Offline CoreML models: run solely on-device to detect ticket borders and read printed digits—never for prediction or upload.
- Camera/Photos: requested only on Scan; photos stay on-device and are never uploaded or stored.
- Public draw data: fetched via HTTPS GET from Tencent CloudBase (ap-shanghai.app.tcloudbase.com, with a fixed app-level read key header for rate protection and zero user data), falling back to raw.githubusercontent.com.
- Optional Draw Notifications (off by default): when enabled, registers only the APNs token, push environment, and toggle state to CloudBase (no identity, tickets, or game preferences). Server broadcasts public draw results; DrawNotificationService matches pending tickets locally via App Group and alerts only on local matches.
- No web view (WKWebView/SFSafariViewController), no third-party SDK, no analytics/ads/tracking. Safari links are limited to our static Privacy Policy & Support pages (Settings > About and an unsupported-layout help link in Scan) plus the MIIT ICP lookup (https://beian.miit.gov.cn/) in Settings > About.

HOW TO REVIEW (no account or physical ticket needed)
- Scan: save the attached sample ("审核测试用票") to Photos, tap camera > "从相册选择", pick it, tap "重置" if needed, then "识别这张" > "加入票夹" (issue 26082, 3 lines, x2, total 18 yuan).
- Manual entry: camera > "手动录入号码", enter numbers and an issue, then "加入票夹".

Support: https://wenjinliuu.github.io/lottery-ios/support.html
Privacy Policy: https://wenjinliuu.github.io/lottery-ios/

Thank you for your review.
```

---

## 与备注对应的代码事实（每次提交前复核）

| 备注里的断言 | 验证方式 |
| --- | --- |
| 无第三方 SDK | `project.yml` 无 `packages:` 段 |
| 无内购 / 无内嵌网页 | `grep -rn 'StoreKit\|WKWebView\|SFSafariViewController' LotteryWallet/` 为空 |
| 无随机选号 / 随机填充入口 | `grep -rn '随机填充\|fillRandomSelection\|randomDigits' LotteryWallet/` 为空 |
| 仅有的外链是隐私政策、技术支持（含扫描页反馈锚点）和备案查询 | `grep -rn 'Link(destination\|openURL' LotteryWallet/` 只命中 `SettingsView.swift` 的三条（`privacyURL`、`supportURL`、`icpLookupURL`）与 `TicketScanView.swift` 的 `unsupportedTicketURL`（指向 `support.html#unsupported`） |
| 公开开奖数据只读端点 | `LotteryWallet/Data/V2/LotteryAPIClient.swift`：`cloudBase`（腾讯云 CloudBase，上海，仅带固定应用级 `X-Lottery-Api-Key` 限流头、不带用户数据）为主、`github`（raw.githubusercontent.com）兜底 |
| 可选开奖通知默认关闭、本机核对 | `DrawPushCenter.swift`（仅在主动开启后向 `/lottery/v2/devices` 登记 APNs token / 环境 / 开关状态）+ `DrawNotificationService/NotificationService.swift`（通过 App Group `group.com.wenjinliu.lotterywallet` 在本机核对） |
| CoreML 模型全离线仅用于票面 OCR | `LotteryWallet/Resources/Models/*.mlpackage` 与 `CoreMLModels.swift` 只做找票、版面和数字识别 |
| 权限用途 | `project.yml` 的 NSCameraUsageDescription / NSPhotoLibraryUsageDescription |
| 各处免责声明 | `grep -rn 'Disclaimer\.' LotteryWallet/`，文案集中在 `Design/Disclaimer.swift` |
| 保存按钮写的是「加入票夹」 | `grep -rn '加入票夹' LotteryWallet/` 命中 `EntryFlowView.swift` 与 `TicketScanView.swift` |
| 界面不出现销售状态 | `grep -rn '停售\|已截止\|可购买\|在售\|投注' LotteryWallet/ --include=*.swift` 只应命中注释与内部字段名，无用户可见字符串 |
| 票面类型三条路径同源 | `EntryMode.shape` / `ScanPlay.shape` / `EntryKind.shape` 全部返回 `TicketShape`，显示名只在 `Models/TicketShape.swift` |
| 首次保存「使用提示」两条保存路径都拦 | `grep -rn 'responsibleAcknowledged' LotteryWallet/` 同时命中 `EntryFlowView.swift` 与 `TicketScanView.swift` |
| 公益金按彩种计提 | `GameKey.welfareRate`，比例由 `Tests/` 里的真实样票反推 |
| 「自动备份到 iCloud」默认关闭 | `AppSettings.iCloudBackupEnabled` 初值来自 `defaults.bool`，未设置即 false |
| 数据库不做任何云同步 | `ModelStore.makeContainer` 显式传 `cloudKitDatabase: .none` |
| iCloud 只用 Documents，不用 CloudKit | `LotteryWallet.entitlements` 的 `icloud-services` 只有 `CloudDocuments` |
| 不再提供奖级对照表 | `grep -rn 'PrizeTable' LotteryWallet/` 为空（1.2.0 (70) 因 5.2.1 被拒后删除） |
| 不点名发行机构、不说「官方」「兑奖」「购彩」 | `grep -rn '福彩\|体彩\|官方\|兑奖\|购彩' LotteryWallet/ --include=*.swift` 在用户可见字符串里为空（票面识别规则、注释除外）；「福彩3D」显示为「3D」 |
| 测试票导入后当场出结果 | 附件「审核测试用票」是大乐透 26082 期（2026-07-22 已开奖，开奖号 16 26 27 28 34 + 02 06）：三注分别中 1+0、1+0、0+0，**未中奖**；追加 2 倍、合计 18 元 |
| 附件 | 提交时附上 `Tests/LotteryWalletUITests/Fixtures/review-ticket.jpg` |
| 备案号 | 关于页最底部 `AboutView.icpFiling`（沪ICP备2026015335号-2A），点了打开 beian.miit.gov.cn；所有地区都显示 |
