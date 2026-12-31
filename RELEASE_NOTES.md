# FlowCat 1.7.3

- Network sampling updates large process tables in place. The panel computes totals and sorts apps once per refresh.
- Fixed missing process details in single-day Wi-Fi lookups and kept network counters from overflowing.
- Hourly charts now follow the local day, including 23-hour and 25-hour days when daylight saving time changes.

Requires macOS 13 or later on Apple Silicon. Your network and disk history stays in place. From 1.4.0 or later, choose Check for Updates → Install and Relaunch.

---

# 流量喵 1.7.3

- 网络采样时直接更新进程表，减少大账本的复制开销。面板每次刷新只需汇总一次、排序一次。
- 修复按 Wi-Fi 查询单日记录时进程明细缺失的问题，避免网络计数溢出导致应用退出。
- 小时趋势图按当地实际时间展示，夏令时切换日也能正确显示 23 或 25 个小时。

适用于 Apple Silicon Mac，要求 macOS 13 或更高版本。升级保留已有网络和磁盘历史。1.4.0 及以上版本可在“检查更新”中选择“安装并重启”。
