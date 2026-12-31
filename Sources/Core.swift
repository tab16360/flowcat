import Foundation
import Darwin
import Combine

// English is the base language; Simplified Chinese is kept as an option.
// "System" follows the first preferred macOS language.
enum AppLanguage: String, CaseIterable {
    case system, english, chinese
}
final class Localization: ObservableObject {
    static let shared = Localization()
    @Published var preference: AppLanguage {
        didSet { defaults.set(preference.rawValue, forKey: "appLanguage"); onChange?() }
    }
    // Tests pin a language without touching user defaults.
    var forced: AppLanguage?
    var onChange: (() -> Void)?
    private let defaults = UserDefaults.standard
    init() { preference = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .system }
    var isChinese: Bool {
        switch forced ?? preference {
        case .chinese: return true
        case .english: return false
        case .system: return Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        }
    }
}
// Dates follow the app language rather than the system region.
var appLocale: Locale { Locale(identifier: Localization.shared.isChinese ? "zh_Hans_CN" : "en_US") }
func appDate(_ date: Date, date dateStyle: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
    date.formatted(Date.FormatStyle(date: dateStyle, time: time).locale(appLocale))
}
// Chart axes always use a 24-hour clock so the last label can read 24:00.
func hourLabel(_ date: Date, calendar: Calendar = .current) -> String { String(format: "%02d:00", calendar.component(.hour, from: date)) }
func tr(_ english: String, _ chinese: String) -> String { Localization.shared.isChinese ? chinese : english }

func saturatingAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
    a > UInt64.max - b ? .max : a + b
}

struct Bytes: Codable, Equatable {
    var received: UInt64 = 0
    var sent: UInt64 = 0
    var total: UInt64 { saturatingAdd(received, sent) }
    mutating func add(_ other: Bytes) { received = saturatingAdd(received, other.received); sent = saturatingAdd(sent, other.sent) }
    func difference(from old: Bytes) -> Bytes {
        Bytes(received: received >= old.received ? received - old.received : 0,
              sent: sent >= old.sent ? sent - old.sent : 0)
    }
}
struct ProcessCounter: Codable {
    var name: String
    var bytes: Bytes
}
struct LANExcludedTotal: Codable {
    var bytes = Bytes()
    var seconds: Double = 0
    mutating func add(_ other: LANExcludedTotal) { bytes.add(other.bytes); seconds += other.seconds }
}
struct DayRecord: Codable {
    var physical = Bytes()
    var processes: [String: Bytes] = [:]
    var monitoredSeconds: Double = 0
    var breakdown: TrafficBreakdown? = nil
    var withoutLAN: LANExcludedTotal? = nil
    // Hour buckets keyed by the hour's start epoch; absent for history recorded before 1.7.
    var hours: [String: Bytes]? = nil
    var hoursWithoutLAN: [String: Bytes]? = nil
    mutating func accumulate(_ sample: DayRecord) {
        physical.add(sample.physical)
        monitoredSeconds += sample.monitoredSeconds
        for (name, bytes) in sample.processes { processes[name, default: Bytes()].add(bytes) }
        if let value = sample.breakdown {
            if breakdown == nil { breakdown = TrafficBreakdown() }
            breakdown?.add(value)
        }
        if let value = sample.withoutLAN {
            if withoutLAN == nil { withoutLAN = LANExcludedTotal() }
            withoutLAN?.add(value)
        }
    }
    mutating func add(_ sample: DayRecord, hour: String?) {
        accumulate(sample)
        guard let hour else { return }
        if hours == nil { hours = [:] }
        hours?[hour, default: Bytes()].add(sample.physical)
        if let value = sample.withoutLAN {
            if hoursWithoutLAN == nil { hoursWithoutLAN = [:] }
            hoursWithoutLAN?[hour, default: Bytes()].add(value.bytes)
        }
    }
}
struct NetworkContext: Equatable {
    var key: String
    var name: String
    var identified: Bool
}
struct NetworkHistory: Codable {
    var name: String
    var days: [String: DayRecord] = [:]
}
struct Ledger: Codable {
    private static let nativeNamesVersion = 7
    var version = Ledger.nativeNamesVersion
    var processPaths: [String: String] = [:]
    var firstStarted: Date
    var days: [String: DayRecord] = [:]
    var networks: [String: NetworkHistory] = [:]
    init(firstStarted: Date = Date()) { self.firstStarted = firstStarted }
    static func archiveURL(for file: URL) -> URL {
        let directory = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        return directory.appendingPathComponent(ext.isEmpty ? "\(stem)-archive" : "\(stem)-archive.\(ext)")
    }
    var allDayKeys: Set<String> {
        var keys = Set(days.keys)
        for history in networks.values { keys.formUnion(history.days.keys) }
        return keys
    }
    static func merged(archive: Ledger?, active: Ledger?) -> Ledger {
        guard archive != nil || active != nil else { return Ledger() }
        var combined = Ledger(firstStarted: [archive?.firstStarted, active?.firstStarted].compactMap { $0 }.min() ?? Date())
        combined.days = archive?.days ?? [:]
        for (day, record) in active?.days ?? [:] { combined.days[day] = record }
        combined.networks = archive?.networks ?? [:]
        for (key, history) in active?.networks ?? [:] {
            var target = combined.networks[key] ?? NetworkHistory(name: history.name)
            target.name = history.name
            for (day, record) in history.days { target.days[day] = record }
            combined.networks[key] = target
        }
        combined.processPaths = archive?.processPaths ?? [:]
        for (name, path) in active?.processPaths ?? [:] { combined.processPaths[name] = path }
        return combined
    }
    private func slice(paths: [String: String], including keep: (String) -> Bool) -> Ledger {
        var result = Ledger(firstStarted: firstStarted)
        result.processPaths = paths
        result.days = days.filter { keep($0.key) }
        for (key, history) in networks {
            let selected = history.days.filter { keep($0.key) }
            if !selected.isEmpty { result.networks[key] = NetworkHistory(name: history.name, days: selected) }
        }
        return result
    }
    func archiveSlice(before cutoff: String) -> Ledger {
        slice(paths: processPaths) { $0 < cutoff }
    }
    func hotSlice(from cutoff: String, archivedPaths: [String: String]) -> Ledger {
        slice(paths: processPaths.filter { archivedPaths[$0.key] != $0.value }) { $0 >= cutoff }
    }
    enum CodingKeys: String, CodingKey { case version, firstStarted, days, networks, processPaths }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        firstStarted = try container.decode(Date.self, forKey: .firstStarted)
        days = try container.decode([String: DayRecord].self, forKey: .days)
        processPaths = try container.decodeIfPresent([String: String].self, forKey: .processPaths) ?? [:]
        networks = try container.decodeIfPresent([String: NetworkHistory].self, forKey: .networks) ?? [:]
        networks = networks.filter { $0.key.hasPrefix("wifi:") }
        for key in networks.keys {
            networks[key]?.name = String(key.dropFirst(5))
        }
        // v7 stores native process names. Read old cold archives without forcing a disk rewrite.
        if ((try? container.decode(Int.self, forKey: .version)) ?? 0) < Self.nativeNamesVersion {
            let legacy = LegacyProcessNames(paths: processPaths)
            processPaths = legacy.paths
            legacy.repair(&days)
            for key in Array(networks.keys) { legacy.repair(&networks[key]!.days) }
        }
    }
    mutating func add(day: String, physical: Bytes, processes: [String: Bytes], seconds: Double,
                      network: NetworkContext = NetworkContext(key: "__all__", name: "全部网络", identified: false),
                      breakdown: TrafficBreakdown? = nil, hour: String? = nil) {
        // Subtract only observed physical-interface LAN deltas from the same interval.
        // Clamp each direction independently; never infer older intervals from aggregate history.
        let withoutLAN = breakdown.map { LANExcludedTotal(bytes: physical.difference(from: $0.local), seconds: seconds) }
        let sample = DayRecord(physical: physical, processes: processes, monitoredSeconds: seconds,
                               breakdown: breakdown, withoutLAN: withoutLAN)
        days[day, default: DayRecord()].add(sample, hour: hour)
        guard network.identified, network.key.hasPrefix("wifi:") else { return }
        networks[network.key, default: NetworkHistory(name: network.name)].name = network.name
        networks[network.key]?.days[day, default: DayRecord()].add(sample, hour: hour)
    }
    func day(_ key: String, networkName: String? = nil) -> DayRecord {
        guard let networkName else { return days[key] ?? DayRecord() }
        var matches = networks.values.lazy.filter { $0.name == networkName }.compactMap { $0.days[key] }.makeIterator()
        guard var result = matches.next() else { return DayRecord() }
        while let day = matches.next() {
            result.accumulate(day)
            for (hour, bytes) in day.hours ?? [:] {
                if result.hours == nil { result.hours = [:] }
                result.hours?[hour, default: Bytes()].add(bytes)
            }
            for (hour, bytes) in day.hoursWithoutLAN ?? [:] {
                if result.hoursWithoutLAN == nil { result.hoursWithoutLAN = [:] }
                result.hoursWithoutLAN?[hour, default: Bytes()].add(bytes)
            }
        }
        return result
    }
    func sum(keys: [String], networkName: String? = nil) -> DayRecord {
        var result = DayRecord()
        let sources = networkName.map { selected in
            networks.values.filter { $0.name == selected }.map(\.days)
        } ?? [days]
        for source in sources {
            for key in keys {
                if let day = source[key] { result.accumulate(day) }
            }
        }
        return result
    }
}
enum PanelLayout {
    static func size(screenWidth: Double, availableHeight: Double) -> (width: Double, height: Double) {
        (min(460, max(240, screenWidth - 24)), min(640, max(240, availableHeight - 28)))
    }
}
enum Parsers {
    static func processes(_ text: String) -> [String: ProcessCounter] {
        var result: [String: ProcessCounter] = [:]
        let header = text.split(separator: "\n").first?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        let receivedIndex = header.firstIndex(of: "bytes_in") ?? 1
        let sentIndex = header.firstIndex(of: "bytes_out") ?? 2
        for line in text.split(separator: "\n") {
            let values = line.split(separator: ",", omittingEmptySubsequences: false)
            guard !values[0].contains("<->"), values.count > max(receivedIndex, sentIndex),
                  let separator = values[0].lastIndex(of: "."),
                  Int(values[0][values[0].index(after: separator)...]) != nil,
                  let received = UInt64(values[receivedIndex]), let sent = UInt64(values[sentIndex]) else { continue }
            result[String(values[0])] = ProcessCounter(name: String(values[0][..<separator]),
                bytes: Bytes(received: received, sent: sent))
        }
        return result
    }
    static func interfaces(_ text: String) -> [String: Bytes] {
        var result: [String: Bytes] = [:]
        for line in text.split(separator: "\n") {
            let values = line.split(whereSeparator: { $0.isWhitespace })
            guard values.count >= 10, values[0].hasPrefix("en"), values[2].hasPrefix("<Link#"),
                  let received = UInt64(values[6]), let sent = UInt64(values[9]) else { continue }
            result[String(values[0])] = Bytes(received: received, sent: sent)
        }
        return result
    }
}
enum DateKeys {
    // Iterate absolute hour boundaries, including repeated hours and partial DST transitions.
    static func hours(on date: Date, calendar: Calendar = .current) -> [Date] {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        var cursor = day.start, result: [Date] = []
        while cursor < day.end {
            guard let hour = calendar.dateInterval(of: .hour, for: cursor), hour.end > cursor else { break }
            result.append(hour.start)
            cursor = hour.end
        }
        return result
    }
    static func hour(_ date: Date, calendar: Calendar = .current) -> String {
        let start = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        return String(Int(start.timeIntervalSince1970))
    }
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    // Assign each short interval to its ending day. Midnight uncertainty is <= polling interval.
    static func keys(period: Int, now: Date, available: [String], calendar: Calendar = .current) -> [String] {
        switch period {
        case 1: return [day(calendar.date(byAdding: .day, value: -1, to: now)!, calendar: calendar)]
        case 2: return available.filter { $0.hasPrefix(String(day(now, calendar: calendar).prefix(7))) }
        case 3: return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: now) }.map { day($0, calendar: calendar) }
        default: return [day(now, calendar: calendar)]
        }
    }
}
// Three significant digits keep panel rows and the menu bar readable without hiding scale.
func volume(_ bytes: UInt64) -> String {
    let value = Double(bytes)
    for (unit, divisor) in [("GB", 1e9), ("MB", 1e6), ("KB", 1e3)] {
        if value >= divisor { return significant(value / divisor) + " " + unit }
    }
    return "\(bytes) B"
}
func significant(_ value: Double) -> String {
    // Round first so 9.996 becomes "10.0" instead of "10.00".
    let rounded2 = (value * 100).rounded() / 100, rounded1 = (value * 10).rounded() / 10
    if rounded2 < 10 { return String(format: "%.2f", rounded2) }
    if rounded1 < 100 { return String(format: "%.1f", rounded1) }
    return String(format: "%.0f", value.rounded())
}
func coverageText(_ seconds: Double) -> String {
    let value = max(0, Int(seconds))
    if value < 60 { return tr("Recorded \(value)s", "已记录 \(value) 秒") }
    if value < 3600 { return tr("Recorded \(value/60)m", "已记录 \(value/60) 分") }
    return tr("Recorded \(value/3600)h \((value%3600)/60)m", "已记录 \(value/3600) 小时 \((value%3600)/60) 分")
}

// Classify presentation only; never subtract relayed bytes or rewrite historical counters.
enum ProcessTraffic {
    static func isRelay(_ name: String) -> Bool {
        let name = name.lowercased()
        let known = ["verge-mihomo", "mihomo", "clash", "clash verge", "clash verge rev",
                     "clashx", "clashx pro", "clash meta", "tailscale", "proxifier",
                     "sing-box", "singbox", "surge", "surge helper", "openvpn", "wireguard"]
        return known.contains(name) || name == "io.tailscale.ipn.macsys.network-extension"
    }
    static func rows(_ processes: [String: Bytes], relay: Bool) -> [(String, Bytes)] {
        processes.filter { isRelay($0.key) == relay }.map { ($0.key, $0.value) }
    }
}

enum TrafficScope: Int { case all, internet, local }
struct TrafficBreakdown: Codable {
    var internet = Bytes()
    var local = Bytes()
    var internetProcesses: [String: Bytes] = [:]
    var localProcesses: [String: Bytes] = [:]
    var seconds: Double = 0
    mutating func add(_ other: TrafficBreakdown) {
        internet.add(other.internet); local.add(other.local); seconds += other.seconds
        for (name, bytes) in other.internetProcesses { internetProcesses[name, default: Bytes()].add(bytes) }
        for (name, bytes) in other.localProcesses { localProcesses[name, default: Bytes()].add(bytes) }
    }
}
extension DayRecord {
    func scoped(_ scope: TrafficScope) -> DayRecord {
        guard scope != .all else { return self }
        var result = DayRecord()
        result.physical = scope == .internet ? breakdown?.internet ?? Bytes() : breakdown?.local ?? Bytes()
        result.processes = scope == .internet ? breakdown?.internetProcesses ?? [:] : breakdown?.localProcesses ?? [:]
        result.monitoredSeconds = breakdown?.seconds ?? 0
        result.breakdown = breakdown
        return result
    }
}
struct ConnectionCounter {
    var processKey: String
    var processName: String
    var scope: TrafficScope
    var bytes: Bytes
}
enum ConnectionTraffic {
    static func addressScope(_ address: String, localSubnets: [LocalSubnet] = []) -> TrafficScope? {
        guard !address.isEmpty else { return nil }
        let ip = String(address.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)[0])
        if localSubnets.contains(where: { $0.contains(ip) }) { return .local }
        if ip.contains(":") {
            var bytes = [UInt8](repeating: 0, count: 16)
            guard inet_pton(AF_INET6, ip, &bytes) == 1 else { return nil }
            if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 255 && bytes[11] == 255 {
                return addressScope(bytes.suffix(4).map(String.init).joined(separator: "."), localSubnets: localSubnets)
            }
            if bytes[0] & 0xfe == 0xfc || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) { return .local }
            if bytes[0] == 0xff && bytes[1] & 0x0f == 2 { return .local }
            guard bytes[0] & 0xe0 == 0x20, !(bytes[0...3] == [0x20, 0x01, 0x0d, 0xb8]) else { return nil }
            return .internet
        }
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        let b = parts.compactMap { UInt8($0) }
        guard parts.count == 4, b.count == 4 else { return nil }
        if b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || b[0] == 224 { return .local }
        // Unspecified, loopback, CGNAT/overlay, benchmark/fake-IP and documentation ranges are not public internet.
        if b[0] == 0 || b[0] == 127 || b[0] >= 224 || (b[0] == 100 && (64...127).contains(b[1])) || (b[0] == 198 && (18...19).contains(b[1])) || (b[0] == 192 && b[1] == 0) || (b[0] == 198 && b[1] == 51 && b[2] == 100) || (b[0] == 203 && b[1] == 0 && b[2] == 113) { return nil }
        return .internet
    }
    static func parse(_ text: String, localSubnets: [LocalSubnet] = []) -> [String: ConnectionCounter] {
        var result: [String: ConnectionCounter] = [:]
        let lines = text.split(separator: "\n")
        guard let first = lines.first else { return result }
        let header = first.split(separator: ",", omittingEmptySubsequences: false)
        guard let interfaceIndex = header.firstIndex(of: "interface"), let receivedIndex = header.firstIndex(of: "bytes_in"), let sentIndex = header.firstIndex(of: "bytes_out") else { return result }
        var processKey = "", processName = ""
        for line in lines.dropFirst() {
            let values = line.split(separator: ",", omittingEmptySubsequences: false)
            guard let name = values.first else { continue }
            if !name.contains("<->") {
                processKey = ""; processName = ""
                if let separator = name.lastIndex(of: "."), Int(name[name.index(after: separator)...]) != nil {
                    processKey = String(name); processName = String(name[..<separator])
                }
                continue
            }
            guard !processKey.isEmpty, values.count > max(interfaceIndex, max(receivedIndex, sentIndex)),
                let received = UInt64(values[receivedIndex]), let sent = UInt64(values[sentIndex]) else { continue }
            let interface = values[interfaceIndex]
            guard interface.hasPrefix("en"), Int(interface.dropFirst(2)) != nil,
                let remote = name.components(separatedBy: "<->").last else { continue }
            let separator: Character = name.hasPrefix("tcp6 ") || name.hasPrefix("udp6 ") ? "." : ":"
            guard let port = remote.lastIndex(of: separator), let scope = addressScope(String(remote[..<port]), localSubnets: localSubnets) else { continue }
            let key = processKey + "|" + String(name) + "|" + String(interface)
            var bytes = result[key]?.bytes ?? Bytes(); bytes.add(Bytes(received: received, sent: sent))
            result[key] = ConnectionCounter(processKey: processKey, processName: processName, scope: scope, bytes: bytes)
        }
        return result
    }
    static func delta(current: [String: ConnectionCounter], previous: [String: ConnectionCounter], seconds: Double, names: [String: String]) -> TrafficBreakdown {
        var result = TrafficBreakdown(); result.seconds = seconds
        for (key, c) in current {
            guard let old = previous[key], old.scope == c.scope else { continue }
            let bytes = c.bytes.difference(from: old.bytes)
            guard bytes.total > 0 else { continue }
            let pid = c.processKey.split(separator: ".").last.map(String.init) ?? ""
            let name = names[pid] ?? c.processName
            if c.scope == .internet {
                result.internet.add(bytes)
                result.internetProcesses[name, default: Bytes()].add(bytes)
            } else {
                result.local.add(bytes)
                result.localProcesses[name, default: Bytes()].add(bytes)
            }
        }
        return result
    }
}

struct LocalSubnet {
    var address: [UInt8]
    var prefix: Int
    static func bytes(_ text: String) -> [UInt8]? {
        guard !text.isEmpty else { return nil }
        let text = String(text.split(separator: "%", maxSplits: 1)[0])
        var bytes = [UInt8](repeating: 0, count: text.contains(":") ? 16 : 4)
        guard inet_pton(bytes.count == 16 ? AF_INET6 : AF_INET, text, &bytes) == 1 else { return nil }
        return bytes
    }
    func contains(_ ip: String) -> Bool {
        guard let bytes = Self.bytes(ip), bytes.count == address.count, prefix > 0, prefix <= bytes.count * 8 else { return false }
        for i in 0..<bytes.count {
            let bits = min(8, max(0, prefix - i * 8))
            let mask = bits == 0 ? UInt8(0) : UInt8(255 << (8 - bits) & 255)
            if bytes[i] & mask != address[i] & mask { return false }
        }
        return true
    }
    static func parse(_ text: String) -> [LocalSubnet] {
        var physical = false, result: [LocalSubnet] = []
        for line in text.split(separator: "\n") {
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                let name = line.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
                physical = name.hasPrefix("en") && Int(name.dropFirst(2)) != nil
            }
            guard physical else { continue }
            let words = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard words.count >= 4, let bytes = bytes(words[1]) else { continue }
            if words[0] == "inet6", let i = words.firstIndex(of: "prefixlen"), words.count > i + 1, let prefix = Int(words[i + 1]), (1...128).contains(prefix) {
                result.append(LocalSubnet(address: bytes, prefix: prefix))
            } else if words[0] == "inet", let i = words.firstIndex(of: "netmask"), words.count > i + 1, let mask = UInt32(words[i + 1].replacingOccurrences(of: "0x", with: ""), radix: 16), mask > 0 {
                result.append(LocalSubnet(address: bytes, prefix: mask.nonzeroBitCount))
            }
        }
        return result
    }
}

struct MenuTracking {
    private var depth = 0
    var canDismiss: Bool { depth == 0 }
    mutating func begin() { depth += 1 }
    mutating func end() { depth = max(0, depth - 1) }
}

func csvField(_ text: String) -> String {
    let prefix = text.utf8.first.map { "=+-@\t\r\n".utf8.contains($0) } == true ? "'" : ""
    return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

func processIdentity(_ path: String, groupClaude: Bool = false) -> (name: String, path: String) {
    if let suffix = path.range(of: ".app/") {
        let app = String(path[..<suffix.lowerBound]) + ".app"
        return (URL(fileURLWithPath: app, isDirectory: true).deletingPathExtension().lastPathComponent, app)
    }
    if groupClaude && (path.contains("/claude/") || path.contains("/claude-code/")) { return ("Claude Code", path) }
    return (URL(fileURLWithPath: path, isDirectory: false).lastPathComponent, path)
}

// Drain stdout while the child runs. None of the samplers consume stderr.
func commandOutput(_ path: String, _ arguments: [String], locale: String? = nil) throws -> (data: Data, success: Bool) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    if let locale { process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": locale]) { _, new in new } }
    try process.run()
    let timeout = DispatchWorkItem {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: timeout)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    timeout.cancel()
    return (data, process.terminationStatus == 0)
}

// BSD ps escapes non-ASCII path bytes in the C locale. Keep numeric samplers separate.
func processListing() -> String {
    guard let output = try? commandOutput("/bin/ps", ["-axo", "pid=,comm="], locale: "en_US.UTF-8"),
          output.success else { return "" }
    return String(decoding: output.data, as: UTF8.self)
}

struct LegacyProcessNames {
    private(set) var paths: [String: String] = [:]
    private var aliases: [String: String] = [:]

    // Accept only complete multibyte UTF-8 scalars in ps's M-x, M^X and octal space notation.
    // Leave ASCII, literal backslashes and incomplete escapes untouched.
    static func decode(_ text: String) -> String {
        guard text.contains("M-"), text.utf8.allSatisfy({ $0 < 128 }) else { return text }
        let bytes = Array(text.utf8)
        var result = [UInt8](), i = 0
        while i < bytes.count {
            guard i + 2 < bytes.count, bytes[i] == UInt8(ascii: "M"), bytes[i+1] == UInt8(ascii: "-"),
                  (0x42...0x74).contains(bytes[i+2]) else {
                result.append(bytes[i]); i += 1
                continue
            }
            let lead = bytes[i+2] | 0x80
            let length = lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4
            var scalar = [lead], j = i + 3
            while scalar.count < length && j + 2 < bytes.count {
                if bytes[j...].starts(with: "\\240".utf8) {
                    scalar.append(0xA0); j += 4
                } else if bytes[j] == UInt8(ascii: "M"), bytes[j+1] == UInt8(ascii: "^"), (64...95).contains(bytes[j+2]) {
                    scalar.append(bytes[j+2] + 64); j += 3
                } else if bytes[j] == UInt8(ascii: "M"), bytes[j+1] == UInt8(ascii: "-"), (33...63).contains(bytes[j+2]) {
                    scalar.append(bytes[j+2] | 0x80); j += 3
                } else { break }
            }
            guard scalar.count == length, let value = String(bytes: scalar, encoding: .utf8),
                  let codePoint = value.unicodeScalars.first, codePoint.value >= 0xA0 else {
                result.append(bytes[i]); i += 1
                continue
            }
            result += scalar
            i = j
        }
        return String(decoding: result, as: UTF8.self)
    }

    init(paths old: [String: String]) {
        for (key, raw) in old.sorted(by: { $0.key < $1.key }) {
            let path = Self.decode(raw)
            var name = Self.decode(key)
            // A legacy M-/ byte could have been mistaken for a path separator.
            if raw != path, raw.hasSuffix(".app"),
               processIdentity(raw + "/").name == key {
                name = processIdentity(path + "/").name
            }
            if key != name { aliases[key] = name }
            if paths[name] == nil || key == name { paths[name] = path }
        }
    }

    private func repair(_ counters: inout [String: Bytes]) {
        for key in Array(counters.keys) where aliases[key] != nil || key.contains("M-") {
            let name = aliases[key] ?? Self.decode(key)
            if name != key, let bytes = counters.removeValue(forKey: key) {
                counters[name, default: Bytes()].add(bytes)
            }
        }
    }

    func repair(_ days: inout [String: DayRecord]) {
        for key in Array(days.keys) {
            repair(&days[key]!.processes)
            if days[key]!.breakdown != nil {
                repair(&days[key]!.breakdown!.internetProcesses)
                repair(&days[key]!.breakdown!.localProcesses)
            }
        }
    }
}
