import Foundation

struct DiskBytes: Codable, Equatable {
    var read: UInt64 = 0
    var written: UInt64 = 0
    var total: UInt64 { Self.plus(read, written) }
    static func plus(_ a: UInt64, _ b: UInt64) -> UInt64 { let (v, overflow) = a.addingReportingOverflow(b); return overflow ? .max : v }
    mutating func add(_ b: DiskBytes) { read = Self.plus(read, b.read); written = Self.plus(written, b.written) }
    func delta(_ old: DiskBytes) -> DiskBytes { .init(read: read >= old.read ? read-old.read : 0, written: written >= old.written ? written-old.written : 0) }
}
struct DiskProcessUsage: Codable, Equatable {
    var name: String
    var path: String
    var bytes = DiskBytes()
}
struct DiskProcessCounter {
    var identity: String // PID + kernel process start time; PID reuse must not reuse a baseline.
    var group: String
    var usage: DiskProcessUsage
}
struct DiskSnapshot {
    var date: Date
    var counters: [String: DiskProcessCounter]
    var denied: Int = 0
    var valid = true
}
struct DiskBucket: Codable {
    var bytes = DiskBytes()
    var seconds: Double = 0
}
struct DiskDay: Codable {
    var processes: [String: DiskProcessUsage] = [:]
    var hours: [String: DiskBucket] = [:]
    var seconds: Double = 0
    var bytes: DiskBytes { processes.values.reduce(into: DiskBytes()) { $0.add($1.bytes) } }
    private enum CodingKeys: String, CodingKey { case processes, hours, seconds }
    // Omit path in JSON when it matches the dictionary key; legacy v1 entries decode seamlessly.
    private struct StoredProcess: Codable {
        var name: String
        var path: String?
        var bytes = DiskBytes()
    }
    init(processes: [String: DiskProcessUsage] = [:], hours: [String: DiskBucket] = [:], seconds: Double = 0) {
        self.processes = processes; self.hours = hours; self.seconds = seconds
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode([String: StoredProcess].self, forKey: .processes)
        var decoded: [String: DiskProcessUsage] = [:]
        decoded.reserveCapacity(raw.count)
        for (key, value) in raw {
            decoded[key] = DiskProcessUsage(name: value.name, path: value.path ?? key, bytes: value.bytes)
        }
        processes = decoded
        hours = try container.decode([String: DiskBucket].self, forKey: .hours)
        seconds = try container.decode(Double.self, forKey: .seconds)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var compact: [String: StoredProcess] = [:]
        compact.reserveCapacity(processes.count)
        for (key, value) in processes {
            compact[key] = StoredProcess(name: value.name, path: value.path == key ? nil : value.path, bytes: value.bytes)
        }
        try container.encode(compact, forKey: .processes)
        try container.encode(hours, forKey: .hours)
        try container.encode(seconds, forKey: .seconds)
    }
}
enum DiskPeriod: String, CaseIterable {
    case today, seven, thirty, all, date
    var title: String {
        switch self {
        case .today: return tr("Today", "今日"); case .seven: return tr("Last 7 days", "近 7 天"); case .thirty: return tr("Last 30 days", "近 30 天")
        case .all: return tr("All time", "累计"); case .date: return tr("Selected day", "所选日期")
        }
    }
    var short: String { switch self { case .seven: return tr("7D", "7 天"); case .thirty: return tr("30D", "30 天"); default: return title } }
    func keys(now: Date, date: Date, available: [String], calendar: Calendar = .current) -> [String] {
        switch self {
        case .all: return available.filter { $0 <= DateKeys.day(now, calendar: calendar) }.sorted()
        case .date: return [DateKeys.day(date, calendar: calendar)]
        default:
            let count = self == .seven ? 7 : self == .thirty ? 30 : 1
            return (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: now) }.map { DateKeys.day($0, calendar: calendar) }
        }
    }
}
struct DiskLedger: Codable {
    static let currentVersion = 2
    var version = DiskLedger.currentVersion
    var firstStarted: Date = Date()
    var days: [String: DiskDay] = [:]
    static func archiveURL(for file: URL) -> URL {
        let directory = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        return directory.appendingPathComponent(ext.isEmpty ? "\(stem)-archive" : "\(stem)-archive.\(ext)")
    }
    static func merged(archive: DiskLedger?, active: DiskLedger?) -> DiskLedger {
        guard archive != nil || active != nil else { return DiskLedger() }
        var combined = DiskLedger(version: currentVersion,
            firstStarted: [archive?.firstStarted, active?.firstStarted].compactMap { $0 }.min() ?? Date(),
            days: archive?.days ?? [:])
        for (day, record) in active?.days ?? [:] { combined.days[day] = record }
        return combined
    }
    func sum(_ keys: [String]) -> DiskDay {
        var result = DiskDay()
        for key in keys { if let day = days[key] {
            result.seconds += day.seconds
            for (id, value) in day.processes {
                var item = result.processes[id] ?? DiskProcessUsage(name: value.name, path: value.path)
                item.bytes.add(value.bytes); result.processes[id] = item
            }
        } }
        return result
    }
    // Split short samples at local hour/day boundaries. Distribute integer remainders to the last bucket.
    @discardableResult
    mutating func add(from start: Date, to end: Date, processes: [String: DiskProcessUsage], calendar: Calendar = .current) -> Set<String> {
        let duration = end.timeIntervalSince(start)
        guard duration > 0, duration < 45 else { return [] }
        var cursor = start, remaining = processes.mapValues(\.bytes), touched: Set<String> = []
        while cursor < end {
            guard let boundary = calendar.dateInterval(of: .hour, for: cursor)?.end, boundary > cursor else { return touched }
            let next = min(end, boundary), seconds = next.timeIntervalSince(cursor)
            let dayKey = DateKeys.day(cursor, calendar: calendar)
            // An absolute hour key keeps the two repeated local hours at the DST fall-back separate.
            let hourKey = String(Int((calendar.dateInterval(of: .hour, for: cursor)?.start ?? cursor).timeIntervalSince1970))
            var day = days[dayKey] ?? DiskDay(), bucket = day.hours[hourKey] ?? DiskBucket()
            day.seconds += seconds; bucket.seconds += seconds
            for (id, process) in processes {
                let rest = remaining[id] ?? DiskBytes()
                func fraction(_ original: UInt64, _ remaining: UInt64) -> UInt64 {
                    if next == end { return remaining }
                    let value = Double(original) * seconds / duration
                    return value >= Double(remaining) ? remaining : UInt64(max(0, value))
                }
                let part = DiskBytes(read: fraction(process.bytes.read, rest.read), written: fraction(process.bytes.written, rest.written))
                remaining[id] = DiskBytes(read: rest.read-part.read, written: rest.written-part.written)
                guard part.total > 0 else { continue }
                var item = day.processes[id] ?? DiskProcessUsage(name: process.name, path: process.path)
                item.bytes.add(part); day.processes[id] = item; bucket.bytes.add(part)
            }
            day.hours[hourKey] = bucket; days[dayKey] = day; touched.insert(dayKey); cursor = next
        }
        return touched
    }
}
struct DiskAccumulator {
    private(set) var lastChanges: [String: DiskProcessUsage] = [:]
    private(set) var lastTouchedDays: Set<String> = []
    private var previous: DiskSnapshot?
    mutating func reset() { previous = nil; lastChanges = [:]; lastTouchedDays = [] }
    mutating func apply(_ sample: DiskSnapshot, ledger: inout DiskLedger) -> DiskBytes? {
        lastChanges = [:]; lastTouchedDays = []
        guard sample.valid else { reset(); return nil }
        defer { previous = sample }
        guard let old = previous else { return nil }
        let seconds = sample.date.timeIntervalSince(old.date)
        guard seconds > 0, seconds < 45 else { return nil }
        var changes: [String: DiskProcessUsage] = [:], total = DiskBytes()
        for (key, counter) in sample.counters {
            guard let before = old.counters[key], before.group == counter.group else { continue }
            let delta = counter.usage.bytes.delta(before.usage.bytes)
            var item = changes[counter.group] ?? DiskProcessUsage(name: counter.usage.name, path: counter.usage.path)
            item.bytes.add(delta); changes[counter.group] = item; total.add(delta)
        }
        lastChanges = changes
        lastTouchedDays = ledger.add(from: old.date, to: sample.date, processes: changes)
        return total
    }
}
enum DiskHealthStatus: String, Codable { case normal, warning, unavailable, permission, failed }
struct DiskDevice: Codable, Identifiable {
    var id: String
    var name: String
    var model: String
    var internalDisk: Bool
    var capacity: UInt64
    var solidState: Bool
    var status: DiskHealthStatus = .unavailable
    var message = tr("This connection does not provide SMART health data.", "此连接未提供 SMART 健康信息。")
    var temperature: Int?
    var enduranceUsed: Int?
    var availableSpare: Int?
    var hostRead: UInt64?
    var hostWritten: UInt64?
    var powerOnHours: UInt64?
    var mediaErrors: UInt64?
    var updated: Date = Date()
    static func fromPlist(_ info: [String: Any], id: String) -> DiskDevice {
        func string(_ key: String) -> String { info[key] as? String ?? "" }
        var disk = DiskDevice(id: id, name: string("MediaName"), model: string("MediaName"),
            internalDisk: info["Internal"] as? Bool ?? false, capacity: (info["TotalSize"] as? NSNumber)?.uint64Value ?? 0,
            solidState: info["SolidState"] as? Bool ?? false)
        if disk.name.isEmpty { disk.name = id }
        switch string("SMARTStatus").lowercased() {
        case "verified": disk.status = .normal; disk.message = tr("The drive reports no hardware warnings.", "磁盘自身报告未检测到硬件警告。")
        case "failing", "failed": disk.status = .warning; disk.message = tr("Back up important data soon and check the drive.", "建议尽快备份重要数据，并检查磁盘。")
        default: break
        }
        // Newer macOS exposes these optional NVMe fields. Older systems use the native IOKit fallback.
        if let values = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] {
            func u(_ key: String) -> UInt64? { (values[key] as? NSNumber)?.uint64Value }
            func low(_ key: String) -> UInt64? { guard (u(key+"_1") ?? 0) == 0 else { return nil }; return u(key+"_0") }
            func units(_ key: String) -> UInt64? { guard let v = low(key) else { return nil }; let (n,o) = v.multipliedReportingOverflow(by: 512_000); return o ? nil : n }
            if let t = u("TEMPERATURE"), t > 0 { disk.temperature = Int(t)-273 }
            disk.enduranceUsed = u("PERCENTAGE_USED").map(Int.init)
            disk.availableSpare = u("AVAILABLE_SPARE").map(Int.init)
            disk.hostRead = units("DATA_UNITS_READ"); disk.hostWritten = units("DATA_UNITS_WRITTEN")
            disk.powerOnHours = low("POWER_ON_HOURS"); disk.mediaErrors = low("MEDIA_ERRORS")
        }
        return disk
    }
}
func diskVolume(_ bytes: UInt64) -> String { bytes >= 1_000_000_000_000 ? significant(Double(bytes)/1e12) + " TB" : volume(bytes) }
