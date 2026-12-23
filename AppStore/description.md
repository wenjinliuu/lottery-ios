# App Store 商店信息（简体中文 · 1.3.1）

用途：App Store Connect →「App 信息 / 版本信息」里的副标题、宣传文本、描述、关键词与「此版本的新增内容」。

**核对原则（吸取 1.2.0 (71) 教训，避免触发 2.3.1 / 5.6）：**
- 副标题、关键词、描述开头必须开门见山写明「纸质彩票的个人记录与开奖核对工具」，不要用「本地票据」刻意淡化「彩票」二字（1.2.0 (71) 曾因淡化彩票被判 2.3.1(a) 并升级为 5.6，1.2.0 (73) 改回直白表述后过审）。
- App 里有的每一项功能都必须在这里明文写出，与 [review-notes.md](review-notes.md) 中的功能清单 1:1 对应；同时明确声明不卖票、不碰钱、不选号、不预测，与任何发行机构无关。
- 非中国大陆上架版本不含工信部 ICP 备案信息，文案中不再提及备案号。

---

## 副标题（上限 30 字）

纸质彩票记录与开奖核对

## 宣传文本（上限 170 字）

把买好的纸质彩票记下来，拍照识别或手动录入，开奖后自动帮你对号，花了多少、中了多少一目了然。票据只存在你的手机上，不注册、不上传。

## 关键词（上限 100 字符，英文逗号分隔，不加空格）

彩票记录,彩票核对,对奖,开奖查询,双色球,大乐透,快乐8,排列3,排列5,七乐彩,七星彩,票夹,记账,收支

## 描述（上限 4000 字）

对个号是一款纸质彩票的个人记录与开奖核对工具。

在线下零售网点买好纸质彩票后，你可以拍照识别票面号码或对照票面手动录入，保存在本机票夹中。公开开奖结果发布后，应用自动比对你的记录，标出命中号码、奖级与奖金，并帮助你整理个人购票花费与中奖收支。

【支持的彩种与票型】
支持双色球、大乐透、快乐8、3D、排列3、排列5、七乐彩、七星彩的纸质彩票记录，覆盖单式、复式、胆拖与定位复式等多种常见票面。

【主要功能】
· 离线拍照识别与多张框选：全部在设备本地完成票面定位与号码识别，支持一次拍摄框选多张纸质彩票，入库前可逐注核对与修改；也可对照票面手动录入号码
· 首页收支与命中概览：支持按「本月 / 本年 / 全部」查看累计投入、奖金与盈亏（自动记住上次选择），提供互动命中号码球罐、累计收支曲线、逐日方格视图及各彩种投入分布
· 最新与往期开奖查询：首页轮播展示各彩种最新公开开奖号码与奖级信息，点击「更多」可按年份翻阅往期开奖记录
· 本地票夹管理：按「新结果 / 待开奖 / 已看过」与彩种筛选已保存的彩票记录，支持查看逐球命中详情、编辑与删除
· 自动核对与可选「开奖通知」：打开应用时自动核对待开奖记录；也可在设置中按需开启「开奖通知」（默认关闭），仅在设备本地核对你的待开奖记录并提醒，票据内容不上传服务器
· 本地与 iCloud 备份恢复：支持自动及手动备份到本机文件、导入导出 JSON，或按需开启备份到你自己的 iCloud 云盘（默认关闭）；可在设置中查看数据更新状态与外观设置

【本应用不做的事】
· 不销售彩票、不代购、不提供任何购买渠道或外部购票链接
· 不涉及任何资金交易：没有支付、充值、余额、内购，也不提供兑奖服务
· 不提供随机选号、号码推荐、中奖预测或走势分析
· 由个人独立开发，与任何彩票发行或销售机构均无关联

【数据与隐私】
无需注册账号，所有彩票记录均保存在你的设备本地，不上传服务器。应用仅联网读取公开开奖数据；只有在你主动开启「开奖通知」时，才会登记设备推送令牌用于接收公开开奖推送并在本机完成核对。

开奖信息整理自公开数据，仅供个人核对参考，号码和中奖结果一切以实体票为准。请理性对待，量力而行。

---

## 此版本的新增内容（What's New · 1.3.1，简体中文主栏位）

本次更新（1.3.1）全面升级了纸质彩票的离线识别、首页统计体验与本机核对提醒：

· 首页与统计合二为一：全新视觉与导航体验，新增互动「号码球罐」与分区命中明细，可与累计收支曲线、逐日方格自由切换；时间筛选默认显示「全部」并记住你的上次选择。
· 全离线端侧识别升级：内置全新端侧离线识别模型，支持单张与多张纸质彩票同时框选识别，进一步支持复式、胆拖与定位复式等票面类型，照片与识别全程留在设备本地。
· 可选本机核对「开奖通知」：设置中新增「开奖通知」（默认关闭），开奖后在设备本地核对票夹中的待开奖记录并提醒，票据数据不上传服务器。
· 票夹与细节优化：票夹新增「新结果 / 等开奖 / 已看过」分区与固定筛选栏；优化最新开奖卡片轮播与 3D 奖级展示。

## What's New（仅在 App Store Connect 已配置 English 栏位时使用）

Version 1.3.1 updates on-device paper lottery ticket recognition, unified home statistics, and optional local draw notifications (app interface is in Simplified Chinese):

- Unified Home & Statistics: redesigned navigation and cards featuring an interactive hit-number ball jar with per-zone hit breakdown, switchable with the cumulative curve and daily grid; period filter now defaults to All and remembers your last choice.
- Upgraded Offline On-Device OCR: new bundled CoreML models support framing and scanning single or multiple paper lottery tickets at once, adding support for system, dantuo, and positional layouts—all processed locally without uploading photos.
- Optional Local Draw Notifications: toggle "Draw Notifications" in Settings (OFF by default) to check your pending tickets on-device when public draw results publish; ticket data never leaves your phone.
- Wallet & Polish: added New Results / Waiting / Viewed sections with a pinned filter bar, smoother latest-draw carousel, and cleaner 3D prize-tier labels.
