import AppKit
import Foundation
import ServiceManagement

struct CommandResult { var text: String; var error: String; var success: Bool }
func command(_ path: String, _ arguments: [String]) -> CommandResult {
    let process = Process()
    let output = Pipe(), errors = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = errors
    var environment = ProcessInfo.processInfo.environment
    environment["LC_ALL"] = "C"
    process.environment = environment
    do { try process.run() } catch { return CommandResult(text: "", error: error.localizedDescription, success: false) }
    // Drain both pipes concurrently to avoid blocking on machines with many sockets.
    let group = DispatchGroup()
    var stdout = Data(), stderr = Data()
    group.enter(); DispatchQueue.global().async { stdout = output.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    group.enter(); DispatchQueue.global().async { stderr = errors.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    let deadline = Date().addingTimeInterval(8)
    while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
    if process.isRunning { process.terminate() }
    process.waitUntilExit(); group.wait()
    return CommandResult(text: String(decoding: stdout, as: UTF8.self),
        error: String(decoding: stderr, as: UTF8.self), success: process.terminationStatus == 0)
}
final class TrafficMonitor: ObservableObject {
    static let saveInterval: TimeInterval = 300
    let disk: DiskMonitor
    @Published var diskTab = false
    @Published var searchFocusRequest = 0
    @Published var ledger: Ledger
    @Published var status = tr("Starting…", "正在开始采集…")
    // Drives the error banner; status text is localized and must not be parsed.
    @Published var statusIsError = false
    @Published var download: Double = 0
    @Published var upload: Double = 0
    @Published var period = 0
    @Published var includeLAN = UserDefaults.standard.object(forKey: "includeLAN") as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeLAN, forKey: "includeLAN"); onUpdate?() }
    }
    @Published var showMenuBarSpeed = UserDefaults.standard.object(forKey: "showMenuBarSpeed") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMenuBarSpeed, forKey: "showMenuBarSpeed"); onUpdate?() }
    }
    @Published var showMenuBarTotal = UserDefaults.standard.bool(forKey: "showMenuBarTotal") {
        didSet { UserDefaults.standard.set(showMenuBarTotal, forKey: "showMenuBarTotal"); onUpdate?() }
    }
    var menuBarTotal: Bytes? {
        let today = ledger.days[DateKeys.day(Date())]
        return includeLAN ? today?.physical ?? Bytes() : today?.withoutLAN?.bytes
    }
    @Published var selectedNetwork = "__all__"
    @Published var currentNetwork = NetworkContext(key: "__all__", name: "全部网络", identified: false)
    @Published var paused = false
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var lastSample: Date?
    @Published var icons: [String: NSImage] = [:]
    var onUpdate: (() -> Void)?
    private var timer: Timer?
    private var inFlight = false
    private var oldConnections: [String: ConnectionCounter] = [:]
    private var oldProcesses: [String: ProcessCounter] = [:]
    private var oldInterfaces: [String: Bytes] = [:]
    private var oldTime: Date?
    private var lastSaved = Date.distantPast
    private var oldNetwork: NetworkContext?
    private var appPaths: [String: String] = [:]
    private var iconOrder: [String] = []
    private var missingIcons: Set<String> = []
    private let detector = NetworkDetector()
    private let queue = DispatchQueue(label: "local.trafficledger.sampling", qos: .utility)
    let file: URL
    var archiveFile: URL { Ledger.archiveURL(for: file) }
    private var brokenStore: URL?
    private var storeWritable = true
    private var dirty = false
    private var archivedDays: Set<String> = []
    private var archivedPaths: [String: String] = [:]
    private var dirtyDays: Set<String> = []
    init(file: URL? = nil) {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("流量账本", isDirectory: true) // Keep the existing history directory across the rename.
        self.file = file ?? directory.appendingPathComponent("ledger.json")
        self.disk = DiskMonitor(file: self.file.deletingLastPathComponent().appendingPathComponent("disk-ledger.json"))
        let archiveURL = Ledger.archiveURL(for: self.file)
        var loadedArchive: Ledger?
        var loadedActive: Ledger?
        var broken: URL?
        var writable = true
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            do { loadedArchive = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: archiveURL)) }
            catch {
                let backup = archiveURL.deletingLastPathComponent().appendingPathComponent("ledger-archive-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                broken = backup
                do { try FileManager.default.moveItem(at: archiveURL, to: backup) } catch { writable = false }
            }
        }
        if FileManager.default.fileExists(atPath: self.file.path) {
            do { loadedActive = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: self.file)) }
            catch {
                let backup = self.file.deletingLastPathComponent().appendingPathComponent("ledger-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                broken = backup
                do { try FileManager.default.moveItem(at: self.file, to: backup) } catch { writable = false }
            }
        }
        self.brokenStore = broken
        self.storeWritable = writable
        self.archivedDays = loadedArchive?.allDayKeys ?? []
        self.archivedPaths = loadedArchive?.processPaths ?? [:]
        self.ledger = Ledger.merged(archive: loadedArchive, active: loadedActive)
        if broken != nil {
            status = tr("History could not be read; the original file was kept", "历史文件无法读取，原件未删除"); statusIsError = true
        }
    }
    var selected: DayRecord {
        ledger.sum(keys: DateKeys.keys(period: period, now: Date(), available: Array(ledger.days.keys)),
                   networkName: selectedNetwork == "__all__" ? nil : selectedNetwork)
    }
    var networkNames: [String] {
        guard currentNetwork.identified else { return [] }
        return Array(Set(ledger.networks.values.map(\.name) + [currentNetwork.name])).sorted()
    }
    var rows: [(String, Bytes)] { selected.processes.sorted { $0.value.total > $1.value.total } }
    func refreshLoginStatus() { loginEnabled = SMAppService.mainApp.status == .enabled }
    func setLogin(_ enabled: Bool) throws {
        defer { refreshLoginStatus() }
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
    func path(for name: String) -> URL? {
        let known = ledger.processPaths[name] ?? appPaths[name]
        if let known, let url = ProcessLocation.existingURL(known) { return url }
        guard !name.contains("/") else { return nil }
        for directory in ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications", "/System/Applications/Utilities"] {
            if let url = ProcessLocation.existingURL(directory + "/" + name + ".app") { return url }
        }
        return nil
    }
    func reveal(_ name: String) { if let url = path(for: name) { ProcessLocation.reveal(url.path) } }
    func clearIcons() { icons.removeAll(); iconOrder.removeAll(); missingIcons.removeAll() }
    func loadDiskIcon(_ name: String, path: String) {
        if path.hasSuffix(".app") {
            if appPaths[name] != path { appPaths[name] = path; missingIcons.remove(name) }
            loadIcon(name)
        }
    }
    func loadIcon(_ name: String) {
        guard icons[name] == nil, !missingIcons.contains(name) else { return }
        guard let path = path(for: name)?.path, path.hasSuffix(".app") else {
            if missingIcons.count >= 512 { missingIcons.removeAll() }
            missingIcons.insert(name)
            return
        }
        let thumbnail: NSImage? = autoreleasepool {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: 64, height: 64),
                from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            guard let image = bitmap.cgImage else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: 32, height: 32))
        }
        guard let thumbnail else { return }
        if iconOrder.count >= 128 { icons.removeValue(forKey: iconOrder.removeFirst()) }
        iconOrder.append(name)
        icons[name] = thumbnail
    }
    func start() {
        detector.onAuthorizationChange = { [weak self] in self?.oldTime = nil; self?.sample() }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.sample() }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.oldTime = nil; self?.disk.reset(); self?.sample()
        }
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.save()
        }
        center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.save()
        }
    }
    func togglePause() {
        if !paused { save() }
        paused.toggle(); oldTime = nil; disk.setPaused(paused)
        download = 0; upload = 0
        status = paused ? tr("Paused", "已暂停统计") : tr("Resuming…", "正在恢复采集…"); statusIsError = false
        if !paused { sample() }
        onUpdate?()
    }
    func sample() {
        disk.sample()
        guard !inFlight && !paused else { return }
        inFlight = true
        let context = detector.current()
        currentNetwork = context
        if !context.identified { selectedNetwork = "__all__" }
        let samplingNetwork = context
        queue.async { [weak self] in
          autoreleasepool {
            let proc = command("/usr/bin/nettop", ["-L", "1", "-n", "-J", "interface,bytes_in,bytes_out"])
            let net = command("/usr/sbin/netstat", ["-ibn"])
            let addresses = command("/sbin/ifconfig", [])
            let names = command("/bin/ps", ["-axo", "pid=,comm="])
            let now = Date()
            DispatchQueue.main.async { self?.apply(proc: proc, net: net, names: names.text, addresses: addresses.text, now: now, network: samplingNetwork) }
          }
        }
    }
    private func processNames(_ text: String) -> [String: (String, String)] {
        var result: [String: (String, String)] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2 else { continue }
            let path = String(parts[1])
            if let end = path.range(of: ".app/") {
                let app = String(path[..<end.lowerBound]) + ".app"
                result[String(parts[0])] = (URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent, app)
            } else if path.contains("/claude/") || path.contains("/claude-code/") {
                result[String(parts[0])] = ("Claude Code", path)
            } else { result[String(parts[0])] = (URL(fileURLWithPath: path).lastPathComponent, path) }
        }
        return result
    }
    private func apply(proc: CommandResult, net: CommandResult, names: String, addresses: String, now: Date, network: NetworkContext) {
        inFlight = false
        guard !paused else { oldTime = nil; return }
        let processes = Parsers.processes(proc.text), interfaces = Parsers.interfaces(net.text)
        guard proc.success, !processes.isEmpty, net.success, !interfaces.isEmpty else {
            status = tr("Sampling unavailable: launch from Finder, not inside a restricted sandbox", "采集不可用：请从 Finder 启动，勿在受限沙箱中运行"); statusIsError = true
            download = 0; upload = 0; oldTime = nil; onUpdate?(); return
        }
        let connections = ConnectionTraffic.parse(proc.text, localSubnets: LocalSubnet.parse(addresses))
        let mapping = processNames(names)
        for (_, item) in mapping where item.1.hasPrefix("/") {
            if appPaths[item.0] != item.1 {
                appPaths[item.0] = item.1
                missingIcons.remove(item.0)
            }
        }
        if let previous = oldTime {
            let interval = now.timeIntervalSince(previous)
            // Do not attribute sleep, pause or missed samples as observed history.
            if interval > 0 && interval < 45 && oldNetwork == network && currentNetwork == network {
                var physical = Bytes(), deltas: [String: Bytes] = [:]
                var activeInterfaces: [String] = []
                for (name, value) in interfaces {
                    if let old = oldInterfaces[name] {
                        let difference = value.difference(from: old)
                        physical.add(difference)
                        if difference.total > 0 { activeInterfaces.append(name) }
                    }
                }
                for (key, value) in processes {
                    guard let old = oldProcesses[key], old.name == value.name else { continue }
                    let pid = key.split(separator: ".").last.map(String.init) ?? ""
                    let item = mapping[pid]
                    let name = item?.0 ?? value.name
                    let delta = value.bytes.difference(from: old.bytes)
                    guard delta.total > 0 else { continue }
                    var sum = deltas[name] ?? Bytes(); sum.add(delta); deltas[name] = sum
                    if let path = item?.1, path.hasPrefix("/"), ledger.processPaths[name] != path {
                        ledger.processPaths[name] = path
                    }
                }
                let bucket = activeInterfaces.count > 1
                    ? NetworkContext(key: "__all__", name: "全部网络", identified: false) : network
                let breakdown = ConnectionTraffic.delta(current: connections, previous: oldConnections,
                    seconds: interval, names: mapping.mapValues { $0.0 })
                let dayKey = DateKeys.day(now)
                ledger.add(day: dayKey, physical: physical, processes: deltas, seconds: interval, network: bucket, breakdown: breakdown, hour: DateKeys.hour(now))
                dirty = true; dirtyDays.insert(dayKey)
                download = Double(physical.received) / interval
                upload = Double(physical.sent) / interval
                if now.timeIntervalSince(lastSaved) >= Self.saveInterval { save(now: now) }
            } else { download = 0; upload = 0 }
        }
        oldConnections = connections
        oldProcesses = processes; oldInterfaces = interfaces; oldTime = now; oldNetwork = network; lastSample = now
        status = brokenStore == nil ? tr("Recording · updates every 10 s", "采集中 · 每 10 秒更新") : tr("Recording · the unreadable old history was kept", "采集中 · 旧历史损坏文件已保留"); statusIsError = false
        onUpdate?()
    }
    func save(now: Date = Date()) {
        disk.save(now: now)
        guard storeWritable else { status = tr("Old history is unreadable and could not be backed up; writing stopped to keep the original", "旧历史无法读取且备份失败，已停止写入以保留原件"); statusIsError = true; return }
        guard dirty else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let cutoff = DateKeys.day(now)
            let pastKeys = ledger.allDayKeys.filter { $0 < cutoff }
            if pastKeys != archivedDays || !dirtyDays.isDisjoint(with: pastKeys) {
                let archive = ledger.archiveSlice(before: cutoff)
                if !pastKeys.isEmpty || FileManager.default.fileExists(atPath: archiveFile.path) {
                    try encoder.encode(archive).write(to: archiveFile, options: .atomic)
                    archivedPaths = archive.processPaths
                }
                archivedDays = pastKeys
                dirtyDays.subtract(pastKeys)
            }
            let hot = ledger.hotSlice(from: cutoff, archivedPaths: archivedPaths)
            try encoder.encode(hot).write(to: file, options: .atomic)
            dirty = false; dirtyDays.removeAll(); lastSaved = now
        } catch { status = tr("Could not save history: ", "统计保存失败：") + error.localizedDescription; statusIsError = true }
    }
    func export() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = tr("FlowCat-network-", "流量喵-") + "\(DateKeys.day(Date())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let all = tr("All networks", "全部网络"), interface = tr("Physical interfaces", "整机网卡")
        var content = tr("Date,Network,Category,Bytes downloaded,Bytes uploaded,Monitored seconds\n", "日期,网络,分类,下载字节,上传字节,监控秒数\n")
        for key in ledger.days.keys.sorted() {
            let d = ledger.days[key]!
            content += "\(key),\(all),\(interface),\(d.physical.received),\(d.physical.sent),\(Int(d.monitoredSeconds))\n"
            for (name, b) in d.processes.sorted(by: { $0.key < $1.key }) {
                let escaped = name.replacingOccurrences(of: "\"", with: "\"\"")
                // Prevent spreadsheet formula interpretation of executable names.
                let safe = ["=", "+", "-", "@"].contains(String(escaped.prefix(1))) ? "'" + escaped : escaped
                content += "\(key),\(all),\"\(safe)\",\(b.received),\(b.sent),\n"
            }
        }
        func csvField(_ value: String) -> String {
            var escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            if ["=", "+", "-", "@"].contains(String(escaped.prefix(1))) { escaped = "'" + escaped }
            return "\"" + escaped + "\""
        }
        for history in ledger.networks.values.sorted(by: { $0.name < $1.name }) {
            for key in history.days.keys.sorted() {
                let d = history.days[key]!
                content += "\(key),\(csvField(history.name)),\(interface),\(d.physical.received),\(d.physical.sent),\(Int(d.monitoredSeconds))\n"
                for (name, b) in d.processes.sorted(by: { $0.key < $1.key }) {
                    content += "\(key),\(csvField(history.name)),\(csvField(name)),\(b.received),\(b.sent),\n"
                }
            }
        }
        func estimateCSV(day: String, network: String, record: DayRecord) {
            guard let estimate = record.withoutLAN else { return }
            content += "\(day),\(csvField(network)),\(tr("Physical interfaces (LAN excluded, estimate)", "整机网卡（扣除局域网估算）")),\(estimate.bytes.received),\(estimate.bytes.sent),\(Int(estimate.seconds))\n"
        }
        for (day, record) in ledger.days.sorted(by: { $0.key < $1.key }) { estimateCSV(day: day, network: all, record: record) }
        for history in ledger.networks.values.sorted(by: { $0.name < $1.name }) {
            for (day, record) in history.days.sorted(by: { $0.key < $1.key }) { estimateCSV(day: day, network: history.name, record: record) }
        }
        do { try ("\u{FEFF}" + content).write(to: url, atomically: true, encoding: .utf8) }
        catch { status = tr("Export failed: ", "导出失败：") + error.localizedDescription; statusIsError = true }
    }
}
