# FlowCat 1.7.2

- **99%+ less self disk writes:** Completed past days are now split into `ledger-archive.json` and `disk-ledger-archive.json` and only updated on day rollover. Periodic saves run every 5 minutes (plus on pause, sleep, shutdown and quit) and write only today's active counters instead of rewriting months of history every minute.
- **Smaller history files:** Disk records omit duplicate process path strings when they match the dictionary key (~30% smaller JSON), and network path tracking only persists processes that actually transfer data.
- **Fewer disk reads on panel open:** FlowCat now keeps a bounded 64px app-icon cache (up to 128 apps, ≤ 2 MB) across popover closes instead of re-reading `.app` bundles every time you open the menu bar panel.
- Existing history migrates automatically on first save.

macOS 13+ on Apple Silicon. Updating keeps your network and disk history. From 1.4.0 or later, use Check for Updates › Install and Relaunch.

---

# 流量喵 1.7.2

- **自身磁盘写入降低 99% 以上**：历史已完成天数自动归档至 `ledger-archive.json` 与 `disk-ledger-archive.json`（仅跨天更新一次）；日常定时保存改为每 5 分钟（以及暂停、休眠、关机、退出时）只写当日活跃数据，不再每分钟全量重写数月历史。
- **历史文件瘦身**：磁盘记录去除与字典键名重复的路径字符串（JSON 体积减小约 30%），网络进程路径仅持久化实际产生流量的进程。
- **减少打开面板时的读盘**：关闭面板时仅释放视图树，保留有上限的 64px 应用图标缩略图缓存（最多 128 个，≤ 2 MB），避免每次点开面板重新读取应用包资源。
- 已有历史首次保存时自动平滑拆分迁移，记录完整保留。

macOS 13+，Apple Silicon。升级保留已有网络、磁盘历史。1.4.0 及以上可在“检查更新”中选择“安装并重启”。
