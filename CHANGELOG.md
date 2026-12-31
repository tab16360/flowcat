# 更新记录

## 1.7.4

- Fixed [#2](https://github.com/tab16360/flowcat/issues/2). Network rankings now show Chinese and other non-ASCII app names correctly.
- When loading older history, FlowCat recovers names and paths from recognizable byte escapes and combines matching counters. Network totals and recorded time stay unchanged. No manual reset is needed.

## 1.7.4（中文）

- 修复 [#2](https://github.com/tab16360/flowcat/issues/2)，网络排行中的中文等非 ASCII 应用名不再显示为一串以 `M-` 开头的字符。
- 读取旧账本时自动还原能识别的应用名和路径，合并同名流量。整机总量和记录时长不变，无需清空历史。

## 1.7.3

- Network sampling updates large process tables in place. The panel computes totals and sorts apps once per refresh.
- Fixed missing process details in single-day Wi-Fi lookups and kept network counters from overflowing.
- Hourly charts now follow the local day, including 23-hour and 25-hour days when daylight saving time changes.

## 1.7.3（中文）

- 网络采样时直接更新进程表，减少大账本的复制开销。面板每次刷新只需汇总一次、排序一次。
- 修复按 Wi-Fi 查询单日记录时进程明细缺失的问题，避免网络计数溢出导致应用退出。
- 小时趋势图按当地实际时间展示，夏令时切换日也能正确显示 23 或 25 个小时。

## 1.7.2

Cut FlowCat's own disk writes by over 99%: completed past days are now archived once into `ledger-archive.json` and `disk-ledger-archive.json`, while periodic saves rewrite only today's active data every 5 minutes (plus on pause, sleep, shutdown and quit) instead of rewriting all history every minute. Disk history omits duplicate per-process path strings (~30% smaller JSON), network path tracking records only processes with actual traffic, and the bounded 64px app-icon cache stays in memory across panel opens so reopening the popover no longer re-reads app bundles from disk. Existing v1/v6 history migrates automatically without data loss.

## 1.7.2（中文）

大幅降低流量喵自身的磁盘读写（日写入量下降 99% 以上）：已完成的历史天数归档至 `ledger-archive.json` 与 `disk-ledger-archive.json`（仅在跨天时更新一次），日常定时落盘改为每 5 分钟及暂停、休眠、关机、退出时仅写入当日活跃数据，不再每分钟全量重写全部历史。磁盘账本去除与键名重复的进程路径字段（体积缩减约 30%），网络路径表仅记录实际产生流量的进程；保留最多 128 个 64px 应用图标缩略图缓存（约 ≤2 MB），避免每次打开面板重复读取应用包图标资源。旧版历史自动平滑迁移，不丢失任何记录。

## 1.7.1

Removed the sponsor entry from the app menus, Settings, website and README.

## 1.7.1（中文）

移除应用菜单、设置、官网和 README 中的赞助入口。

## 1.7.0

FlowCat is now licensed under the Apache License 2.0 (previously MIT).

English is now the base language for the app, website and README; Simplified Chinese stays available and can be chosen in the new Settings window (System default / English / 简体中文). Dates, CSV headers, alerts, update dialogs and permission prompts follow the chosen language, and Finder shows the app as FlowCat on English systems. New English landing page with real screenshots, a Chinese version under /zh/, and a sponsor entry in the app, site and README. `scripts/screenshots.sh` renders all screenshots, the hero, the comparison image and the demo GIF in both languages.

Panel redesign: Network, Disk Activity and Disk Health tabs (⌘1/⌘2/⌘3); the current Wi-Fi moved into the network menu; a 7-day period and hourly or daily traffic charts for network (hourly data starts with this version); numbers use three significant digits and the menu bar item keeps a stable width; compact ranking rows that show the sorted value, a hover ⋯ menu and click-to-expand disk rows; one sort control everywhere; explanations behind ⓘ; Include LAN moved to the More menu and Settings; a paused banner; alerts in the header bell; day-by-day stepping; the disk picker only when there is more than one disk; per-app alert state merged into On / Pause 1 hour / Mute.

## 1.7.0（中文）

开源许可由 MIT 改为 Apache License 2.0。

英文成为应用、官网与 README 的基础语言，简体中文保留，可在新的设置窗口中切换（跟随系统 / English / 简体中文）。日期、CSV 表头、提醒、更新对话框与权限说明跟随所选语言，英文系统的 Finder 中显示为 FlowCat。新增英文官网（含真实截图）、/zh/ 中文版，以及应用、官网和 README 中的赞助入口。`scripts/screenshots.sh` 一键生成中英文截图、主视觉、对比图与演示 GIF。

界面梳理：顶部改为网络、磁盘读写、磁盘健康三个标签（⌘1／⌘2／⌘3），当前 Wi-Fi 并入网络筛选并置顶。网络新增“7 天”和按小时／按日流量趋势，小时数据从本版起累计。数字统一为三位有效数字，菜单栏宽度不再随数值跳动。排行改为紧凑行，按下载或上传排序时右侧数字随排序显示；悬停出现“⋯”操作，磁盘行点击整行展开；网络与磁盘排序控件统一。说明文字收进 ⓘ 弹出层；“包含局域网”移入更多菜单与新的设置窗口（⌘,），关闭时总量显示“估算”标签，实时网速注明含局域网。暂停按钮移入菜单，暂停时面板顶部显示横幅。写入提醒入口移到顶部铃铛；按日查看可逐日翻页，选中日期直接生效；只有一块磁盘时隐藏磁盘切换。提醒窗口把暂停、不再提醒、恢复合并为一个控件，应用列表可筛选并按今日写入排序，已授权时不再显示通知按钮。

## 1.6.0

新增通用磁盘写入提醒：持续高写入、小时／每日预算、单应用阈值、忽略一小时和不再提醒；提供分钟写入曲线与最近提醒。系统通知按需授权，拒绝授权仍保留面板记录。复用 10 秒采样，分钟数据只在内存保留一小时，最多跟踪 512 个写入应用，最近提醒限 40 条。缺失采样中断持续判断，提醒跨启动去重。无新采样时不再重复保存网络和磁盘历史，磁盘保存成功后统一更新时间，避免两个保存入口重复写盘。

## 1.5.7

网络与磁盘排行统一通过右键菜单“打开位置”在 Finder 定位，取消左键直接跳转。路径不可用时仅禁用菜单项；磁盘详情仍可通过箭头展开。

## 1.5.6

菜单栏新增“显示累计流量”，按今日上传与下载合计显示；与网速同时开启时上累计、下网速，磁盘读写保持独立列。点击网络排行的应用，或磁盘排行的应用图标、名称，可在 Finder 定位可用路径；已记录路径随历史保存。

## 1.5.5

当前 Wi-Fi 连接移到“网络 / 磁盘”导航同行右侧，保留点击切换；窄窗口仅显示网络名，长名称自动省略并可悬停查看完整名称。

## 1.5.4

移除“互联网 / 局域网”分项，只在总量卡片提供“包含局域网”开关，默认开启并保存选择。关闭时扣除已识别的局域网传输（估算），不再隐藏经过代理或 VPN 的应用。估算按采样区间归零截断后单独累计，旧历史保持原值；不依赖或修改任何代理配置。

## 1.5.3

菜单栏的磁盘读取、写入速度合并为一列，上读下写，减少横向占用；网速开关、暂停和右键操作保持独立。

## 1.5.2

网络页顶部与磁盘页对齐：范围切换移到导航右侧，时间与网络选择同位；统一白底选中态、圆角、字号与行高。保留当前 Wi-Fi 点击切换，无法识别时仅显示全部网络，去掉无操作的灰色占位提示。

## 1.5.1

还原确认后的磁盘面板设计：下划线主导航、白底选中态、日期入口、记录状态点与健康状态胶囊；健康指标改为相连四格，统一字号和间距。保留真实权限覆盖提示，合并到排行信息入口。

## 1.5.0

新增磁盘监控：按今日、近 7 天、近 30 天、累计及所选日期查看进程读写，默认写入排行，支持搜索、排序、展开归属和 CSV。磁盘历史单独持久化，跨午夜/小时分账，处理 PID 复用、计数回退、暂停及休眠间隙，保持现有网络历史不变。

新增物理磁盘健康页：原生读取 SMART 状态、温度、耐久度已用、累计主机读写、通电时间及介质错误。内外置磁盘按实际能力展示，缺失指标不补零；不依赖第三方命令行工具。菜单栏可独立开启磁盘读写速度，默认关闭，保留现有网速设置。

## 1.4.0

检查更新支持“安装并重启”：应用内下载官方安装包，验证 SHA-256、ZIP 路径、应用身份、版本和代码签名。独立更新进程等待旧版保存退出，再整体替换应用；启动确认失败则恢复旧版，保留上一版用于恢复。支持取消下载，历史与设置不变。安装位置不可写时提示先移到可写目录，不提权或覆盖其他应用。

## 1.3.11

采用确认后的 B 版图标：透明背景的猫咪线稿与流量柱，去掉底板、边框和填充；应用、菜单栏、面板及站点图标同步。菜单栏默认显示网速，已有手动开关选择继续保留。

## 1.3.10

新增与站点猫咪线稿一致的应用图标和菜单栏模板图标。菜单栏默认只显示主图标，右键和面板“更多”菜单可切换网速显示，选择自动保存并立即生效。隐藏网速不影响流量采集，暂停时仍可通过悬停提示查看状态。

## 1.3.9

流量范围默认选择互联网；网卡总量和局域网仍可切换查看，旧历史无法补分的提示保留。包含 1.3.7 的分类和交互修复、1.3.8 的当前网络同行布局。

## 1.3.8

当前连接移到流量范围筛选右侧，与全部流量、互联网、局域网位于同一行；长 Wi-Fi 名称截短并提供悬停说明。包含 1.3.7 的流量分类及网络筛选交互修复。

## 1.3.7

新增全部流量、互联网、局域网筛选。分项按物理网卡上的连接对端及当前子网估算，排除回环、代理与 VPN 虚拟接口；保持网卡总量和旧历史不变，分项只覆盖升级后的采样。CSV 增加分项记录，连接地址不持久化。修复网络选择菜单使用后点击面板外未收起的问题；点击当前连接可直接切换到该 Wi-Fi。

## 1.3.6

应用／代理切换与排行标题、排序放在同一行。默认应用排行与已识别的代理、VPN 转发分开展示，避免代理累计量遮住原始应用。保留历史及原始计数，不反推缺失的应用归属，明确说明两类进程数据不能相加。

## 1.3.5

网站按钮直接下载安装 ZIP；右键和“更多”菜单支持检查更新，有新版可直接下载。验证稳定版本和官方仓库下载地址，避免降级。

## 1.3.4

面板按需创建与关闭释放；应用图标按显示需要加载，缩小并限制缓存；采样临时对象及时释放。区分 RSS 与物理内存占用，补充复测结果和限制。

## 1.3.3

日期切换控件明确左对齐，修复可伸缩区域内默认居中的问题。

## 1.3.2

隐藏日期筛选的冗余标签，统一日期切换与网络筛选的尺寸、对齐和间距。

## 1.3.1

右键菜单改为 macOS 菜单栏原生定位，修复屏幕顶部截断菜单项并显示滚动箭头的问题；关闭菜单后恢复左键统计面板。

## 1.3.0

完整项目与介绍站点、搜索排序、明暗配色和布局优化；右键快捷控制；公开构建和发布流程。

## 1.2.0

网络按真实 SSID 命名；请求可拒绝的定位权限；无法识别时仅显示全部网络；兼容旧历史。

## 1.1.0

按网络保存历史、根据屏幕尺寸调整弹窗。

## 1.0.0

菜单栏实时速度、整机与进程统计、今日／昨日／本月、CSV、登录启动及本地历史。
