"""macOS. Run from project root. Builds an isolated temporary copy."""
import datetime, json, os, resource, shutil, subprocess, sys, tempfile, time, uuid
from pathlib import Path

def seed_history(data, count):
    now = datetime.date.today()
    days = [(now-datetime.timedelta(days=i)).isoformat() for i in range(7)]
    processes = {f"App{i}": {"received": i+1, "sent": i} for i in range(count)}
    usage = {f"/Applications/App{i}.app": {"name":f"App{i}", "bytes":{"read":i, "written":i+1}} for i in range(count)}
    network = dict(physical=dict(received=count*(count+1)//2, sent=count*(count-1)//2),
                   processes=processes, monitoredSeconds=60)
    disk = dict(processes=usage, seconds=60, hours={})
    for file, record, version in [("ledger", network, 6), ("disk-ledger", disk, 2)]:
        for suffix, keys in [("",days[:1]), ("-archive",days[1:])]:
            (data/(file+suffix+".json")).write_text(json.dumps(dict(
                version=version, firstStarted=0, days=dict.fromkeys(keys, record))))

count = int(os.environ.get("APPS","0"))
properties = sys.argv[1:] == ["--properties"]
probe = """
        let start = ProcessInfo.processInfo.systemUptime
        func mark(_ name: String) {
            print(name, ProcessInfo.processInfo.systemUptime - start)
            fflush(stdout)
        }
        if (ProcessInfo.processInfo.environment["APPS"].flatMap(Int.init) ?? 0) > 0 {
            monitor.period = 3
            monitor.disk.period = .seven
            precondition(monitor.ledger.days.count == 7 && monitor.disk.ledger.days.count == 7)
        }
        mark("ready")
        precondition(monitor.includeLAN)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let t = ProcessInfo.processInfo.systemUptime
            self.openStatistics()
            self.hosting?.view.layoutSubtreeIfNeeded()
            print("open_ms", (ProcessInfo.processInfo.systemUptime - t) * 1000)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            print("network_visible", self.popover.isShown)
            self.monitor.diskTab = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 13) {
            print("disk_visible", self.popover.isShown)
            self.popover.performClose(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) {
            print("network_seconds", self.monitor.ledger.days.values.reduce(0) { $0 + $1.monitoredSeconds })
            print("disk_seconds", self.monitor.disk.ledger.days.values.reduce(0) { $0 + $1.seconds })
            self.monitor.save()
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
            print("self_ms", (user + system) * 1000)
            print("peak_mib", Double(usage.ru_maxrss) / 1048576)
            mark("saved")
            NSApp.terminate(nil)
        }
"""
def build(root, rev):
    root.mkdir()
    paths = ['Sources','scripts/build.sh','Resources','assets/FlowCat.icns','Info.plist']
    if rev == 'current':
        for name in paths:
            src = Path(name)
            (root/name).parent.mkdir(exist_ok=True, parents=True)
            (shutil.copytree if src.is_dir() else shutil.copy2)(src, root/name)
    else:
        subprocess.run(['tar','-x','-C',root],input=subprocess.check_output(['git','archive',rev,*paths]),check=True)
    def replace(file, old, new):
        path = root/'Sources'/file
        content = path.read_text()
        assert content.count(old)==1, old
        path.write_text(content.replace(old,new))
    replace('main.swift','let monitor = TrafficMonitor()', 'let monitor = TrafficMonitor(file: URL(fileURLWithPath: ProcessInfo.processInfo.environment["BENCH_FILE"]!))')
    if properties:
        replace("Monitor.swift", "private func apply(proc:", "func apply(proc:")
        replace("main.swift", "        button.performClick(nil)", "        precondition(button === item.button && item.menu === menu)")
        replace("main.swift", "        UpdateInstaller.acknowledgeLaunch()", "")
        replace("main.swift", "        started = true; monitor.start()", '        checkApplication(); exit(0)')
        replace("LedgerView.swift", "horizontalPadding: panelSize.width < 380 ? 7 : 9)", "horizontalPadding: panelSize.width < 380 ? 7 : 9).background(SegmentProbe())")
        with (root/"Sources/main.swift").open("a") as f:
            f.write("\n" + Path("Tests/AppProperties.swift").read_text())
    else:
        replace('main.swift','popover.behavior = .transient','popover.behavior = .applicationDefined')
        replace('main.swift','            startOutsideDismissal()', '')
        replace('main.swift','UpdateInstaller.acknowledgeLaunch()',probe)
    replace('Network.swift','location.requestWhenInUseAuthorization()', 'return')
    replace('Network.swift','NSApp.activate(ignoringOtherApps: true)', '')
    replace('main.swift','NSApp.activate(ignoringOtherApps: true)\n            popover.show', 'popover.show')
    subprocess.run(['plutil','-replace','CFBundleIdentifier','-string','local.flowcat.test'+uuid.uuid4().hex,root/'Info.plist'],check=True)
    subprocess.run(['bash','scripts/build.sh'],cwd=root,check=True)
    exe = root/'build/流量喵.app/Contents/MacOS/FlowCat'
    if properties:
        subprocess.run([exe],env=dict(os.environ,BENCH_FILE=str(root/'ledger.json')),check=True,timeout=30)
        return
    return exe

def measure(root, rev, exe, n):
    data = root/str(n)
    data.mkdir()
    if count: seed_history(data, count)
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.monotonic()
    with subprocess.Popen([exe],env=dict(os.environ,BENCH_FILE=str(data/'ledger.json')),stdout=subprocess.PIPE,text=True) as app:
        try:
            import select
            if not select.select([app.stdout],[],[],15)[0]: raise TimeoutError()
            assert app.stdout.readline().startswith("ready")
            ready = time.monotonic()-start
            out = app.communicate(timeout=35)[0]
            assert app.returncode==0, app.returncode
            assert "network_visible true" in out and "disk_visible true" in out, out
            for metric in ["network_seconds", "disk_seconds"]:
                assert float(out.split(metric)[1].split()[0]) > (420 if count else 0), out
            for name in ["ledger.json", "disk-ledger.json"]:
                assert json.loads((data/name).read_text())["days"]
        finally:
            if app.poll() is None: app.kill()
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    print("cpu_ms",round(1000*(after.ru_utime+after.ru_stime-before.ru_utime-before.ru_stime)))
    print(rev, n, 'launch_ms',round(ready*1000),out, 'bytes', {p.name:p.stat().st_size for p in data.glob('*.json')},flush=True)

with tempfile.TemporaryDirectory() as tmp:
    versions = ['current'] if properties else sys.argv[1:] or ['e125943', 'current']
    builds = []
    for rev in versions:
        root = Path(tmp)/('run'+uuid.uuid4().hex)
        exe = build(root, rev)
        if exe: builds.append((root, rev, exe))
    for n in range(int(os.environ.get('ROUNDS', '1'))):
        for args in (builds if n % 2 == 0 else reversed(builds)):
            measure(*args, n)
