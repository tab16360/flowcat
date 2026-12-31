import Foundation

@main enum LedgerBenchmark {
    static func main() {
        let wifi = NetworkContext(key: "wifi:test", name: "test", identified: true)
        let one = Bytes(received: 3, sent: 2)
        for count in [32, 512, 4096, 16384] {
            let seed = Dictionary(uniqueKeysWithValues: (0..<count).map { ("app\($0)", one) })
            let updates = Dictionary(uniqueKeysWithValues: (0..<8).map { ("app\($0)", one) })
            var times = [UInt64]()
            for _ in 0..<5 {
                var ledger = Ledger()
                func sample(_ data: [String: Bytes]) {
                    ledger.add(day: "2026-12-31", physical: one, processes: data, seconds: 1,
                               network: wifi, breakdown: TrafficBreakdown(internetProcesses: data), hour: "0")
                }
                sample(seed)
                sample(updates)
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<500 { sample(updates) }
                times.append((DispatchTime.now().uptimeNanoseconds - start) / 500)
                precondition(ledger.networks[wifi.key]?.days["2026-12-31"]?.processes["app0"]?.received == 1506)
            }
            print(count, times.sorted()[2], "ns/sample")
        }
    }
}
