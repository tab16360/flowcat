import Foundation

@main struct DiskIntegration {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError("FAIL: \(message)") }; print("PASS: \(message)")
    }
    static func wait(_ condition: () -> Bool) {
        let limit = Date().addingTimeInterval(5)
        while !condition() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.025)) }
    }
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("flowcat-disk-test-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("disk-ledger.json")
        let monitor = DiskMonitor(file: file)
        monitor.sample(); wait { monitor.lastSample != nil }
        check(monitor.lastSample != nil && monitor.sampledProcesses > 0, "real process sampler establishes a baseline asynchronously")
        check(monitor.ledger.days.isEmpty, "first real sample does not import lifetime counters")
        let firstTime = monitor.lastSample!
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        monitor.sample(); wait { (monitor.lastSample ?? .distantPast) > firstTime }
        check(monitor.ledger.sum(Array(monitor.ledger.days.keys)).seconds > 0, "second real sample records observed coverage")
        monitor.save()
        let savedDate = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
        monitor.save()
        let duplicateDate = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
        check(duplicateDate == savedDate, "duplicate save without new sample never rewrites disk history")
        let restored = DiskMonitor(file: file)
        check(restored.ledger.days.count == monitor.ledger.days.count && restored.storageError.isEmpty, "real disk history is persisted and restored")
        let baselineBytes = restored.ledger.sum(Array(restored.ledger.days.keys)).bytes
        restored.setPaused(true); restored.sample()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        check(restored.lastSample == nil && restored.ledger.sum(Array(restored.ledger.days.keys)).bytes == baselineBytes, "paused monitor does not collect or alter restored history")
        restored.setPaused(false); restored.sample(); wait { restored.lastSample != nil }
        check(restored.ledger.sum(Array(restored.ledger.days.keys)).bytes == baselineBytes, "resume establishes a new baseline without backfill")
        let corruptFile = directory.appendingPathComponent("corrupt.json"), corrupt = Data("not valid history".utf8)
        try corrupt.write(to: corruptFile)
        let broken = DiskMonitor(file: corruptFile); broken.save()
        let preserved = try Data(contentsOf: corruptFile)
        check(preserved == corrupt && !broken.storageError.isEmpty, "corrupt disk history is preserved verbatim and writes are stopped")
        let futureFile = directory.appendingPathComponent("future.json")
        var future = DiskLedger(); future.version = 99
        let futureData = try JSONEncoder().encode(future); try futureData.write(to: futureFile)
        let newer = DiskMonitor(file: futureFile); newer.save()
        let futurePreserved = try Data(contentsOf: futureFile)
        check(futurePreserved == futureData && !newer.storageError.isEmpty, "future-version disk history cannot be overwritten by older code")
        check(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("ledger.json").path), "disk persistence never creates or rewrites network history")

        // Legacy monolithic v1 migration into archive + hot active file without rewriting archive on subsequent saves.
        let splitFile = directory.appendingPathComponent("split-disk.json")
        let splitArchive = DiskLedger.archiveURL(for: splitFile)
        var legacyMonolithic = DiskLedger(version: 1, firstStarted: Date(timeIntervalSince1970: 1_700_000_000))
        legacyMonolithic.days["2026-10-01"] = DiskDay(processes: ["/Applications/A.app": DiskProcessUsage(name: "A", path: "/Applications/A.app", bytes: DiskBytes(read: 100, written: 500))], seconds: 60)
        legacyMonolithic.days["2026-10-02"] = DiskDay(processes: ["/Applications/B.app": DiskProcessUsage(name: "B", path: "/Applications/B.app", bytes: DiskBytes(read: 200, written: 700))], seconds: 120)
        try JSONEncoder().encode(legacyMonolithic).write(to: splitFile)
        let migrated = DiskMonitor(file: splitFile)
        check(migrated.ledger.days.count == 2 && migrated.storageError.isEmpty, "legacy monolithic disk history loads before archive exists")
        migrated.sample(); wait { migrated.lastSample != nil }
        let s1 = migrated.lastSample!
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        migrated.sample(); wait { (migrated.lastSample ?? .distantPast) > s1 }
        migrated.save()
        check(FileManager.default.fileExists(atPath: splitArchive.path), "first save splits completed historical days into archive file")
        let hotAfterSplit = try JSONDecoder().decode(DiskLedger.self, from: Data(contentsOf: splitFile))
        let archiveAfterSplit = try JSONDecoder().decode(DiskLedger.self, from: Data(contentsOf: splitArchive))
        check(archiveAfterSplit.days.keys.sorted() == ["2026-10-01", "2026-10-02"] && !hotAfterSplit.days.keys.contains("2026-10-01"), "hot disk file retains only current day after migration")
        let archiveMod1 = try FileManager.default.attributesOfItem(atPath: splitArchive.path)[.modificationDate] as! Date
        let s2 = migrated.lastSample!
        RunLoop.current.run(until: Date().addingTimeInterval(1.1))
        migrated.sample(); wait { (migrated.lastSample ?? .distantPast) > s2 }
        migrated.save()
        let archiveMod2 = try FileManager.default.attributesOfItem(atPath: splitArchive.path)[.modificationDate] as! Date
        check(archiveMod2 == archiveMod1, "subsequent same-day saves never rewrite cold disk archive")
        let reloaded = DiskMonitor(file: splitFile)
        check(reloaded.ledger.days["2026-10-01"]?.bytes.written == 500 && reloaded.ledger.days["2026-10-02"]?.bytes.written == 700 && reloaded.ledger.days.count == migrated.ledger.days.count, "reloaded monitor merges cold archive and hot today file seamlessly")

        let corruptArchiveMain = directory.appendingPathComponent("archive-corrupt.json")
        let corruptArchiveFile = DiskLedger.archiveURL(for: corruptArchiveMain)
        let badArchiveBytes = Data("broken archive".utf8)
        try badArchiveBytes.write(to: corruptArchiveFile)
        let brokenArchiveMonitor = DiskMonitor(file: corruptArchiveMain)
        brokenArchiveMonitor.save()
        let preservedArchive = try Data(contentsOf: corruptArchiveFile)
        check(preservedArchive == badArchiveBytes && !brokenArchiveMonitor.storageError.isEmpty, "corrupt disk archive is preserved verbatim and blocks overwriting")

        print("All 16 disk integration checks passed.")
    }
}
