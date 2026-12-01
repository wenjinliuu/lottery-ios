# App 审核信息 · 备注（App Review Notes）

用途：App Store Connect →「App 审核信息 → 备注」。上限 4000 字符（正文 3,917 字符，含 CRLF 3,951 字符）。

**纯英文，不放中文摘要。** 审核队列以英文处理，中英各写一遍只会把 4000 字符预算浪费一半。

**提交前必须同步更新两处：**
1. **App Store 商店描述**：必须与 [AppStore/description.md](description.md) 保持一致，确保 App 里的每一项功能（拍照多张识别、手动录入、首页球罐/曲线/方格与收支、票夹、可选开奖通知、本地/iCloud 备份、关于与备案号）都在商店描述里明文列出。
2. **App 隐私标签**：与 [docs/index.html](../docs/index.html)（2026-11-12 版）保持一致——声明仅在用户主动开启「开奖通知」时收集「设备 ID（APNs 推送令牌）」，用途仅限「App 功能」，「不与用户身份关联」、「不用于追踪」。

每次提交前照文末的对照表复核一遍，避免备注和实现漂移。

---

## 可直接粘贴的正文

```text
REGARDING THE PREVIOUS GUIDELINE 5.6 DECISION
Nothing in this app is hidden, remotely enabled, time-locked, or different during review. In response to Guideline 5.6, we audited the Release build and removed all non-production artifacts that could appear suspicious:
- All UI-test demo launch flags, demo dataset, and fixed test clock are strictly #if DEBUG only (completely absent from Release).
- Removed the scan debug overlay toggle from Release Settings (#if DEBUG only).
- Removed embedded.mobileprovision inspection from iCloud backup checks.
- Updated our App Description so every feature in 1.3.1 is listed 1:1.

WHAT THE APP IS (1.3.1, update to approved 1.2.0)
A local personal record-keeping tool for paper lottery tickets already bought offline—like an expense tracker for receipts. No accounts, remote config, or feature flags exist.

Complete feature list (identical to App Description; nothing else exists):
1. Home (首页): spending/winnings summary, hit-number ball jar / cumulative curve / daily grid (persistent This Month / This Year / All filter), latest published draws carousel ("更多" shows past results), and spending by game.
2. Wallet (票夹): locally saved tickets (New Results / Waiting / Viewed) with filtering, editing, and deletion.
3. Scan & Manual Entry (camera button on tab bar right): on-device framing & OCR (single or multiple slips) or manual entry of numbers from the user's own paper slips.
4. Settings (设置): auto-check, optional "开奖通知" (Draw Notifications, OFF by default), appearance, data status, local record count, refresh results, backup & restore (local Files sandbox; optional user iCloud Drive Documents, OFF by default), and About (including the China MIIT App ICP filing 沪ICP备2026015335号-2A).

GUIDELINES 5.3.4 & 5.2.1
- No gaming/lottery facilitation (5.3.4): Does NOT sell, order, broker, or facilitate purchases; shows no sale status or purchase links; handles NO money, payments, prize claims, or IAP (no StoreKit); offers NO random number generator, predictions, odds, trends, or recommendations.
- No operator affiliation (5.2.1): Independent individual developer, unrelated to any lottery operator or government entity. Uses no operator names, logos, emblems, or materials; game names appear only as plain text matching printed slips. Disclaimers appear on Home, Wallet cards, Scan/Entry, Settings > About, and a first-save alert.

TECHNICAL & PRIVACY DISCLOSURE
- Offline CoreML models: run solely on-device to detect ticket borders and read printed digits—never for prediction or upload.
- Camera/Photos: requested only on Scan; photos stay on-device and are never uploaded or stored.
- Public draw data: HTTPS GET from Tencent CloudBase (ap-shanghai.app.tcloudbase.com, fixed app-level read key header for rate protection, zero user data), falling back to raw.githubusercontent.com.
- Optional Draw Notifications (OFF by default): when enabled, registers only the APNs token, push environment, and toggle state to CloudBase (no identity, tickets, or game preferences). Server broadcasts public draw results; DrawNotificationService matches pending tickets locally via App Group and alerts only on local matches.
- No web view (WKWebView/SFSafariViewController), no third-party SDK, no analytics/ads/tracking. Safari links are limited to our static Privacy Policy & Support pages (Settings > About and Scan's unsupported-layout help link) plus the MIIT ICP lookup (https://beian.miit.gov.cn/) in Settings > About.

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
| Release 包不含示例模式 / 假数据 / 调试开关 / 描述文件读取 | `python3 -m unittest discover -s Engineering -p test_api_config.py`（`ReleaseHygieneTests` 自动剥离 `#if DEBUG` 校验全部源码） |
| 无第三方 SDK | `project.yml` 无 `packages:` 段 |
| 无内购 / 无内嵌网页 | `ReleaseHygieneTests` 校验无 `StoreKit` / `WKWebView` / `SFSafariViewController` |
| 无随机选号 / 随机填充入口 | `ReleaseHygieneTests` 校验无 `随机填充` / `fillRandomSelection` / `randomDigits` |
| 仅有的外链是隐私政策、技术支持（含扫描页反馈锚点）和备案查询 | `grep -rn 'Link(destination\|openURL' LotteryWallet/` 只命中 `SettingsView.swift` 的三条（`privacyURL`、`supportURL`、`icpLookupURL`）与 `TicketScanView.swift` 的 `unsupportedTicketURL`（指向 `support.html#unsupported`） |
| 公开开奖数据只读端点 | `LotteryWallet/Data/V2/LotteryAPIClient.swift`：`cloudBase`（腾讯云 CloudBase，上海，仅带固定应用级 `X-Lottery-Api-Key` 限流头、不带用户数据）为主、`github`（raw.githubusercontent.com）兜底 |
| 可选开奖通知默认关闭、本机核对 | `DrawPushCenter.swift`（仅在主动开启后向 `/lottery/v2/devices` 登记 APNs token / 环境 / 开关状态）+ `DrawNotificationService/NotificationService.swift`（通过 App Group `group.com.wenjinliu.lotterywallet` 在本机核对） |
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
| 备案号 | 关于页最底部 `AboutView.icpFiling`（沪ICP备2026015335号-2A），点了打开 beian.miit.gov.cn；所有地区都显示 |
