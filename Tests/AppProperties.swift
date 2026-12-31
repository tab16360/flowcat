// Compiled into a disposable app by AppBenchmark.py --properties.
// The probe replaces only the blocking native menu click, not menu construction.
struct SegmentProbe: NSViewRepresentable {
    static weak var latest: NSView?
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Self.latest = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

extension AppDelegate {
    func checkApplication() {
        checkSampling()
        precondition(monitor.includeLAN && monitor.selectedNetwork == "__all__")
        let today = DateKeys.day(Date())
        let counters = ["Clash": Bytes(sent: 100), "Browser": Bytes(received: 200)]
        monitor.ledger.add(day: today, physical: Bytes(received: 300), processes: counters, seconds: 1,
                           breakdown: TrafficBreakdown(local: Bytes(received: 100)))
        for language in [AppLanguage.english, .chinese] {
            Localization.shared.forced = language
            for flags in 0..<32 {
                monitor.includeLAN = flags & 1 != 0
                monitor.paused = flags & 2 != 0
                monitor.showMenuBarSpeed = flags & 4 != 0
                monitor.showMenuBarTotal = flags & 8 != 0
                monitor.disk.showMenuBarDiskSpeed = flags & 16 != 0
                precondition(monitor.selected.processes == counters)
                precondition(monitor.menuBarTotal?.received == (monitor.includeLAN ? 300 : 200))
                showContextMenu()
                guard let menu = item.menu, let display = menu.items.compactMap({ $0.submenu }).first else { fatalError("missing native menu") }
                precondition(menu.delegate === self && display.items.map { $0.state == .on } == [monitor.showMenuBarTotal, monitor.showMenuBarSpeed, monitor.disk.showMenuBarDiskSpeed])
                menuDidClose(display)
                precondition(item.menu === menu)
                menuDidClose(menu)
                precondition(item.menu == nil)
            }
            monitor.paused = false
            for width in [342, 380, 460] {
                for height in [452, 640] {
                    let size = CGSize(width: width, height: height)
                    let host = NSHostingView(rootView: LedgerView(monitor: monitor, panelSize: size))
                    host.frame = NSRect(origin: .zero, size: size)
                    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    guard let view = SegmentProbe.latest, view.window === window else { fatalError("missing date controls") }
                    let x = view.convert(view.bounds, to: host).minX
                    print("date", width, height, x)
                    precondition(abs(x - (height < 540 ? 12 : 16)) <= 1, "date alignment")
                }
            }
        }
        for expanded in [nil, false, true] as [Bool?] {
            for count in 0...8 {
                var clicks = 0, reveals = 0
                let actions = (0..<count).map { _ in PanelMenuEntry(title: "Reveal") { reveals += 1 } }
                let row = RankRow(name: "App", value: "", fraction: 0, subtitle: "", actions: actions,
                                  expanded: expanded, toggle: { clicks += 1 }, icon: { EmptyView() }, detail: { EmptyView() })
                for _ in 0..<10 { row.activateRow() }
                precondition(clicks == (expanded == nil ? 0 : 10) && reveals == 0)
                row.actions.first?.action()
                precondition(reveals == (count == 0 ? 0 : 1))
            }
        }
        startOutsideDismissal()
        for depth in 1...8 {
            for _ in 0..<depth { NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil) }
            for _ in 0..<depth {
                precondition(!menus.canDismiss)
                NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: nil)
            }
            precondition(menus.canDismiss)
        }
        stopOutsideDismissal()
        print("PASS: native menu lifecycle, defaults, date alignment, row actions and picker tracking")
    }
}

extension AppDelegate {
    func checkSampling() {
        let a = NetworkContext(key: "wifi:A", name: "A", identified: true)
        let b = NetworkContext(key: "wifi:B", name: "B", identified: true)
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-5)
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BENCH_FILE"]!).deletingLastPathComponent()
        for delay in [-1, 0, 1, 10, 44, 45, 3600] {
            for flags in 0..<16 {
                let url = root.appendingPathComponent("sample-\(delay)-\(flags).json")
                let sampler = TrafficMonitor(file: url)
                let changed = flags & 1 != 0, multiple = flags & 2 != 0
                let failed = flags & 4 != 0, reset = flags & 8 != 0
                func feed(_ bytes: Int, _ time: Date, _ network: NetworkContext, _ valid: Bool) {
                    let net = "en0 1500 <Link#1> x 1 0 \(bytes) 1 0 0\nen1 1500 <Link#2> x 1 0 \(multiple ? bytes : 0) 1 0 0"
                    let proc = ",bytes_in,bytes_out,\nApp.42,\(bytes),0,"
                    sampler.currentNetwork = network
                    sampler.apply(proc: (proc,valid), net: (net,true), names: "42 /Applications/App.app/Contents/MacOS/App",
                                  addresses: "", now: time, network: network)
                }
                feed(10, start, a, true)
                let end = start.addingTimeInterval(Double(delay))
                feed(reset ? 1 : 30, end, changed ? b : a, !failed)
                let accepted = !changed && !failed && (1..<45).contains(delay)
                let day = DateKeys.day(end)
                let record = sampler.ledger.day(day)
                let amount: UInt64 = accepted && !reset ? 20 : 0
                precondition(record.physical.received == amount * (multiple ? 2 : 1))
                precondition(record.monitoredSeconds == (accepted ? Double(delay) : 0))
                precondition((record.processes["App"]?.received ?? 0) == amount)
                precondition(sampler.ledger.day(day, networkName: "A").physical.received == (multiple ? 0 : amount))
                precondition(sampler.ledger.networks[b.key] == nil)
                if accepted {
                    let restored = TrafficMonitor(file: url).ledger.day(day)
                    precondition(restored.physical == record.physical && restored.processes == record.processes)
                }
            }
        }
        print("PASS: 112 monitor transitions including midnight, sleep gaps, resets, multiple interfaces, failed reads and Wi-Fi switches")
    }
}
