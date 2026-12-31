import Foundation

func checkProperties() throws {
    let edges: [UInt64] = [0, 1, 255, 1 << 53, .max - 1, .max]
    for x in edges {
        for y in edges {
            var pair = Bytes(received: x, sent: y)
            let (sum, overflow) = x.addingReportingOverflow(y)
            let expected = overflow ? UInt64.max : sum
            precondition(pair.total == expected)
            let reverse = Bytes(received: y, sent: x)
            let delta = pair.difference(from: reverse)
            precondition(delta.received == x - min(x, y) && delta.sent == y - min(x, y))
            pair.add(reverse)
            precondition(pair == Bytes(received: expected, sent: expected))
        }
    }
    for octet in 0...255 {
        for prefix in ["10.0", "192.168", "169.254", "172.16", "172.31"] {
            let ip = "\(prefix).\(octet).1"
            precondition(ConnectionTraffic.addressScope(ip) == .local)
            precondition(ConnectionTraffic.addressScope("::ffff:" + ip) == .local)
        }
        precondition(ConnectionTraffic.addressScope("127.0.0.\(octet)") == nil)
        precondition(ProcessLocation.existingURL("relative/\(octet)") == nil)
    }
    for mask in 0..<1024 {
        var menus = MenuTracking(), stack = [Int]()
        for bit in 0..<10 {
            if mask & (1 << bit) == 0 { menus.begin(); stack.append(bit) }
            else { menus.end(); _ = stack.popLast() }
            precondition(menus.canDismiss == stack.isEmpty)
        }
    }
    var ledger = Ledger(), expected = [String: Bytes]()
    let wifi = NetworkContext(key: "wifi:Home", name: "Home", identified: true)
    var seed: UInt64 = 0xF10C_A7
    func draw(_ limit: UInt64) -> UInt64 {
        seed = seed &* 6364136223846793005 &+ 1
        return (seed >> 32) % limit
    }
    let keys = (10...19).map { "2026-12-\($0)" }
    for i in 0..<2000 {
        let key = keys[Int(draw(10))], app = "proxy-\(draw(20))"
        let bytes = Bytes(received: draw(1000), sent: draw(1000))
        let local = Bytes(received: draw(1200), sent: draw(1200))
        let previous = ledger.days[key]?.withoutLAN?.bytes ?? Bytes()
        let known = draw(3) != 0
        ledger.add(day: key, physical: bytes, processes: [app: bytes], seconds: 1, network: wifi,
                   breakdown: known ? TrafficBreakdown(local: local, localProcesses: [app: local]) : nil,
                   hour: String(draw(24)))
        expected[app, default: Bytes()].add(bytes)
        let day = ledger.day(key, networkName: wifi.name)
        let single = ledger.sum(keys: [key], networkName: wifi.name)
        precondition(day.processes == single.processes && day.breakdown?.localProcesses == single.breakdown?.localProcesses)
        var estimate = previous
        if known { estimate.add(bytes.difference(from: local)) }
        precondition((day.withoutLAN?.bytes ?? Bytes()) == estimate, "LAN sample \(i)")
        precondition(day.hours?.values.reduce(into: Bytes()) { $0.add($1) } == day.physical)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let original = try encoder.encode(ledger)
    for cutoff in keys + ["2027"] {
        let cold = ledger.archiveSlice(before: cutoff)
        let hot = ledger.hotSlice(from: cutoff, archivedPaths: cold.processPaths)
        let restored = Ledger.merged(archive: cold, active: hot)
        let data = try encoder.encode(restored)
        precondition(data == original && restored.sum(keys: keys).processes == expected)
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    for before in 1...43 {
        for bytes in edges {
            var disk = DiskLedger()
            let amount = DiskBytes(read: bytes, written: bytes)
            let start = Date(timeIntervalSince1970: 86400 - Double(before))
            let touched = disk.add(from: start, to: start.addingTimeInterval(44),
                processes: ["p": DiskProcessUsage(name: "p", path: "p", bytes: amount)], calendar: calendar)
            precondition(touched.count == 2)
            let parts = disk.days.values.flatMap { $0.hours.values }
            precondition(parts.reduce(UInt64(0)) { $0 + $1.bytes.read } == bytes)
            precondition(parts.reduce(UInt64(0)) { $0 + $1.bytes.written } == bytes)
        }
    }
    print("PASS: counter, subnet, path, menu, ledger and disk properties")
}

func checkRegressionProperties() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    var counts = Set<Int>()
    for year in 2024...2030 {
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
        for offset in 0..<366 {
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            let hours = DateKeys.hours(on: date, calendar: calendar)
            counts.insert(hours.count)
            precondition(hours.allSatisfy { calendar.isDate($0, inSameDayAs: date) })
            let keys = Set(hours.map { DateKeys.hour($0, calendar: calendar) })
            precondition(keys.count == hours.count && hours.first == date)
            precondition(hours.last!.addingTimeInterval(3600) == calendar.date(byAdding: .day, value: 1, to: date))
            let week = DateKeys.keys(period: 3, now: date, available: [], calendar: calendar)
            precondition(Set(week).count == 7 && week == week.sorted() && week.last == DateKeys.day(date, calendar: calendar))
        }
    }
    precondition(counts == [23,24,25])
    for flags in 0..<16 {
        func option(_ bit: Int) -> String? { flags & bit != 0 ? String(bit) : nil }
        let columns = MenuBarSpeeds.columns(total: option(1), network: option(2), read: option(4), write: option(8))
        let traffic = [option(1), option(2)].compactMap { $0 }
        precondition(columns.count == (traffic.isEmpty ? 0 : 1) + (flags & 12 == 12 ? 1 : 0))
        if !traffic.isEmpty { precondition(columns.first == traffic) }
        precondition(columns.allSatisfy { (1...2).contains($0.count) })
    }
    for name in ["A", "中文", "App Name", "a.b", "a'b", "a\"b", "🚀"] {
        let path = "/Applications/\(name).app"
        for suffix in ["/Contents/MacOS/test", "/Contents/Helpers/X.app/Contents/MacOS/X"] {
            let identity = processIdentity(path + suffix)
            precondition(identity.name == name && identity.path == path)
        }
        for first in ["=", "+", "-", "@", "\t", "\r", "\n", "\r\n", ""] {
            let field = csvField(first + name)
            let decoded = field.dropFirst().dropLast().replacingOccurrences(of: "\"\"", with: "\"")
            precondition(decoded == (first.isEmpty ? "" : "'") + first + name)
        }
        for relay in ["Clash", "SURGE", "WireGuard", "Tailscale"] {
            let values = [relay: Bytes(sent: 2), name: Bytes(received: 3)]
            let apps = ProcessTraffic.rows(values, relay: false)
            let proxies = ProcessTraffic.rows(values, relay: true)
            precondition(apps.count == 1 && apps.first?.0 == name && proxies.first?.0 == relay)
            precondition(Dictionary(uniqueKeysWithValues: apps + proxies) == values)
        }
    }
    for value in 0..<128 {
        let version = "1.\(value).0"
        let filename = "FlowCat-\(version)-arm64.zip"
        let url = URL(string: "https://github.com/tab16360/flowcat/releases/download/v\(version)/\(filename)")!
        for size in [0, 1, UpdateArchive.maximumBytes, UpdateArchive.maximumBytes + 1] {
            let asset = ReleaseInfo.Asset(name: filename, browser_download_url: url,
                digest: "sha256:" + String(repeating: "a", count: 64), size: size)
            let release = ReleaseInfo(tag_name: "v" + version, body: nil, draft: false, prerelease: false, assets: [asset])
            precondition((release.installationAsset != nil) == (1...UpdateArchive.maximumBytes).contains(size))
            precondition(release.isNewer(than: "1.9.0") == (value > 9))
        }
    }
    let text = String(repeating: "x", count: 70000)
    let output = try commandOutput("/usr/bin/printf", ["%s", text])
    precondition(output.success && output.data == Data(text.utf8))
    let failed = try commandOutput("/usr/bin/false", [])
    precondition(!failed.success)
    print("PASS: DST boundaries, menu combinations, process identity, CSV, relay partition, releases and command output")
}

func checkStateProperties() throws {
    let base = Date(timeIntervalSince1970: 1_792_598_400)
    for offset in 0..<60 {
        var engine = DiskAlertEngine(), memory = DiskAlertMemory()
        var prefs = DiskAlertPreferences()
        prefs.enabled = true
        prefs.policy = DiskAlertPolicy(sustainedMBps: 0, hourlyGB: 1, dailyGB: 1)
        let start = base.addingTimeInterval(Double(offset))
        let amount = UInt64(1_000_000_000 + offset)
        let processes = ["p": DiskProcessUsage(name: "app", path: "p", bytes: .init(written: amount))]
        for duration in [-1, 0, 45, 3600] {
            let invalid = engine.ingest(from: start, to: start.addingTimeInterval(Double(duration)),
                processes: processes, daily: processes, preferences: prefs, memory: &memory)
            precondition(invalid.isEmpty && engine.series.isEmpty)
        }
        let end = start.addingTimeInterval(44)
        let result = engine.ingest(from: start, to: end, processes: processes, daily: processes, preferences: prefs, memory: &memory)
        let slots = engine.minutes(for: "p", now: end)
        precondition(result.count == 1 && result.first?.kind == .hourly)
        precondition(slots.reduce(0) { $0 + $1.bytes } == amount && slots.reduce(0) { $0 + $1.seconds } == 44)
        memory = try JSONDecoder().decode(DiskAlertMemory.self, from: JSONEncoder().encode(memory))
        engine.clear()
        let replay = engine.ingest(from: end, to: end.addingTimeInterval(1), processes: processes,
                                   daily: processes, preferences: prefs, memory: &memory)
        precondition(replay.isEmpty && memory.recent.count == 1)
    }
    for count in [1, 39, 40, 41, 511, 512, 513, 1000] {
        var engine = DiskAlertEngine(), memory = DiskAlertMemory()
        var prefs = DiskAlertPreferences()
        prefs.enabled = true
        let processes = Dictionary(uniqueKeysWithValues: (0..<count).map { i in
            ("p\(i)", DiskProcessUsage(name: "shared", path: "p\(i)", bytes: .init(written: 11_000_000_000 + UInt64(i))))
        })
        let alerts = engine.ingest(from: base, to: base.addingTimeInterval(10), processes: processes,
                                   daily: processes, preferences: prefs, memory: &memory)
        precondition(engine.series.count == min(count, 512) && alerts.count == engine.series.count)
        precondition(Set(alerts.map(\.path)).count == alerts.count && memory.recent.count == min(40, count))
    }
    for key in ["wifi:A", "wifi:B", "__all__", "en0"] {
        for identified in [false, true] {
            var ledger = Ledger()
            let context = NetworkContext(key: key, name: "same", identified: identified)
            for i in 0..<64 {
                let bytes = Bytes(received: UInt64(i), sent: 1)
                ledger.add(day: "2026-01-01", physical: bytes, processes: ["p": bytes], seconds: 1, network: context)
                let day = ledger.day("2026-01-01")
                let wifi = ledger.day("2026-01-01", networkName: "same")
                precondition(day.physical.sent == i+1)
                precondition(wifi.physical == (identified && key.hasPrefix("wifi:") ? day.physical : Bytes()))
            }
        }
    }
    for language in AppLanguage.allCases {
        Localization.shared.forced = language
        for version in ["1.0.0", "1.10.1", "99.99.99"] {
            precondition(ReleaseInfo.validVersion(version))
            for prefix in ["流量喵.app/", "__MACOSX/"] {
                precondition(UpdateArchive.validName(prefix + version))
                for malformed in [".", "..", "", "\\", "\0"] {
                    precondition(!UpdateArchive.validName(prefix + malformed + "/" + version))
                }
            }
        }
    }
    Localization.shared.forced = nil
    print("PASS: restart, interval, ring, cap, Wi-Fi eligibility and localized updater properties")
}

// Regression #2. Encode independently using the BSD vis rules for UTF-8 bytes.
func checkLegacyProcessNames() throws {
    func escaped(_ value: String) -> String {
        value.utf8.map { byte in
            let low = byte & 127
            if byte < 128 { return String(UnicodeScalar(byte)) }
            if low == 32 { return "\\240" }
            if low < 32 { return "M^" + String(UnicodeScalar(low + 64)) }
            return "M-" + String(UnicodeScalar(low))
        }.joined()
    }
    let issue = "M-eM->M-.M-dM-?M-!M-eM^HM^FM-hM-:M-+"
    precondition(LegacyProcessNames.decode(issue) == "微信分身")
    precondition(LegacyProcessNames.decode("M-dM-=\\240M-eM-%M-=") == "你好")
    for literal in ["M-Player", "M-ABC", "M-1", "M-eM->", "M^@", "M-BM^@", "M-pM^@M^@M^@", "M-mM^ M^@", "M-eM-!M-A", "\\240", "M-中文", "正常应用"] {
        precondition(LegacyProcessNames.decode(literal) == literal, literal)
    }
    for number in stride(from: 0xA0, through: 0x10FFFF, by: 73) {
        guard let scalar = UnicodeScalar(number) else { continue }
        let name = "A-" + String(scalar) + " Pro"
        precondition(LegacyProcessNames.decode(escaped(name)) == name, String(number))
    }

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bundle = tmp.appendingPathComponent("微信分身 你好 🚀.app")
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let executable = bundle.appendingPathComponent("Demo")
    try FileManager.default.createSymbolicLink(atPath: executable.path, withDestinationPath: "/bin/sleep")
    let child = Process()
    child.executableURL = executable
    child.arguments = ["15"]
    try child.run()
    defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
    let line = processListing().split(separator: "\n").first { $0.split(separator: " ").first.map(String.init) == String(child.processIdentifier) }
    precondition(line?.hasSuffix("/微信分身 你好 🚀.app/Demo") == true, "ps must return native UTF-8 paths")

    let wifi = NetworkContext(key: "wifi:" + issue, name: issue, identified: true)
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    encoder.outputFormatting = [.sortedKeys]
    for name in ["微信分身", "流量喵", "你好", "可用", "App 名称 🚀", "é", "日本語", "한글"] {
        let old = escaped(name), path = "/Applications/" + name + ".app"
        for version in [1, 5, 6] {
            var ledger = Ledger()
            ledger.version = version
            ledger.processPaths = [old: escaped(path)]
            let a = Bytes(received: UInt64(version), sent: 7), b = Bytes(received: 5, sent: 2)
            var total = a
            total.add(b)
            let split = TrafficBreakdown(internet: b, local: a, internetProcesses: [old: b], localProcesses: [old: a])
            ledger.add(day: "2026-12-01", physical: total, processes: [old: a, name: b], seconds: 10,
                       network: wifi, breakdown: split, hour: "1")
            let repaired = try decoder.decode(Ledger.self, from: encoder.encode(ledger))
            precondition(repaired.processPaths == [name: path])
            for network in [nil, wifi.name] as [String?] {
                let day = repaired.day("2026-12-01", networkName: network)
                precondition(day.processes == [name: total] && day.physical == total)
                precondition(day.breakdown?.internetProcesses == [name: b] && day.breakdown?.localProcesses == [name: a])
                precondition(day.monitoredSeconds == 10 && day.hours == ["1": total] && day.withoutLAN?.bytes == b)
            }
            let once = try encoder.encode(repaired)
            let twice = try encoder.encode(decoder.decode(Ledger.self, from: once))
            precondition(once == twice)
            var hot = Ledger()
            hot.processPaths = [name: "/new/" + name + ".app"]
            hot.add(day: "2026-12-02", physical: a, processes: [name: a], seconds: 10, network: wifi)
            let merged = Ledger.merged(archive: repaired, active: hot)
            var expected = total
            expected.add(a)
            precondition(merged.sum(keys: ["2026-12-01", "2026-12-02"]).processes == [name: expected])
            precondition(merged.processPaths == hot.processPaths)
        }
    }
    // In 可 (E5 8F AF), the last byte becomes M-/ and used to split the app path.
    let rawPath = escaped("/Applications/可用.app")
    let truncated = processIdentity(rawPath + "/Contents/MacOS/Demo").name
    precondition(truncated != escaped("可用"))
    var legacy = Ledger()
    legacy.processPaths = [truncated: rawPath, issue: "/old/" + issue + ".app", "微信分身": "/new/微信分身.app"]
    legacy.add(day: "d", physical: Bytes(sent: 9), processes: [truncated: Bytes(sent: 9)], seconds: 1)
    var json = try JSONSerialization.jsonObject(with: encoder.encode(legacy)) as! [String: Any]
    json.removeValue(forKey: "version")
    let restored = try decoder.decode(Ledger.self, from: JSONSerialization.data(withJSONObject: json))
    precondition(restored.day("d").processes == ["可用": Bytes(sent: 9)])
    precondition(restored.processPaths == ["可用": "/Applications/可用.app", "微信分身": "/new/微信分身.app"])

    var literal = Ledger()
    literal.processPaths = [issue: "/Applications/" + issue + ".app"]
    let native = try decoder.decode(Ledger.self, from: encoder.encode(literal))
    precondition(native.processPaths == literal.processPaths)
    print("PASS: #2 UTF-8 escape decoding, migration, duplicate merging, Wi-Fi, archive and repeat saves")
}
