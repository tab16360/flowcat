# FlowCat verification on macOS

Run from the project root on a logged-in Mac desktop. Z3 is only needed for proofs.

```sh
bash scripts/test.sh
bash scripts/build.sh
bash scripts/test-update-helper.sh
python3 Tests/AppBenchmark.py --properties
uv run --with z3-solver python Tests/prove.py
ROUNDS=2 python3 Tests/AppBenchmark.py
APPS=512 ROUNDS=2 python3 Tests/AppBenchmark.py
```

## Whole app measurements for 1.7.3

The harness builds optimized arm64 copies with separate bundle IDs and temporary ledgers. It suppresses location prompts, activation and updater acknowledgement. The timed version disables outside dismissal so both panels remain visible. The installed app stayed running.

Each new process uses live network and disk counters, opens statistics at 3 s, switches to disk at 6 s, closes the panel at 13 s and saves at about 24 s. Both ledgers gained about 20 s. The large fixture selects seven days, each with 512 synthetic names in both ledgers. The harness checks panel visibility, time recorded and JSON output.

Launch measures process creation through the ready signal after starting sampling. Open measures synchronous panel opening and layout, excluding animation completion. CPU measures the parent’s RUSAGE_CHILDREN user and system time delta over the app lifetime, including reaped subprocesses. Self measures RUSAGE_SELF after save. Peak RSS measures ru_maxrss in MiB at save. It differs from physical footprint.

| Run | Version | Launch ms | Open ms | CPU ms | Self ms | Peak RSS MiB |
|---|---|---:|---:|---:|---:|---:|
| Empty 1 | e125943 | 592.0 | 155.7 | 1916.0 | — | 121.5 |
| Empty 2 | e125943 | 92.0 | 118.4 | 1778.0 | — | 120.7 |
| Empty 3 | current | 420.0 | 139.3 | 1714.0 | — | 121.8 |
| Empty 4 | current | 106.0 | 113.1 | 1753.0 | — | 119.5 |
| 7 days 1 | current | 475.0 | 162.0 | 2154.0 | — | 123.9 |
| 7 days 2 | current | 111.0 | 126.3 | 1994.0 | — | 124.9 |
| 7 days 3 | e125943 | 462.0 | 154.2 | 1415.0 | — | 123.9 |
| 7 days 4 | e125943 | 105.0 | 134.9 | 1319.0 | — | 124.4 |
| 7 days paired 1 | e125943 | 472.0 | 148.2 | 2406.0 | 794.6 | 125.0 |
| 7 days paired 2 | current | 470.0 | 158.8 | 2095.0 | 653.0 | 124.7 |
| 7 days paired 3 | current | 142.0 | 137.0 | 2107.0 | 659.4 | 124.8 |
| 7 days paired 4 | e125943 | 109.0 | 145.3 | 2352.0 | 728.4 | 123.9 |

In the paired 7-day repeat, mean self CPU fell from 761.5 to 656.2 ms and CPU including children from 2,379 to 2,101 ms. Mean open time rose from 146.7 to 147.9 ms, mean launch from 290.5 to 306 ms and peak RSS from 124.5 to 124.7 MiB. The earlier 7-day run showed a 51.7% CPU increase, while the empty fixture showed a 6.1% decrease. Treat the results as workload observations.

Initial batches ran one build at a time. For the paired repeat, both builds finished before timing and the order reversed on round two. The initial runs show how much the workload can vary. Short samples with live system processes cannot establish a fixed speedup. They do not cover a five-minute timer save or a full day.

## Sampling benchmark

```sh
d=$(mktemp -d)
git show e125943:Sources/Core.swift > "$d/Core.swift"
swiftc -O "$d/Core.swift" Tests/LedgerBenchmark.swift -o "$d/base"
swiftc -O Sources/Core.swift Tests/LedgerBenchmark.swift -o "$d/current"
"$d/base"
"$d/current"
```

Apple silicon, Swift 6.4.4. Each row reports median ns per Ledger.add across five batches of 500 samples after warmup. Eight existing names change in both physical and internet process tables, with one identified Wi-Fi network. The large cases stress dictionary copying. No sampling subprocess, SwiftUI rendering, serialization or I/O is timed.

| Resident process names | e125943 | Current |
|---:|---:|---:|
|32|1975|804|
|512|8383|769|
|4096|53421|729|
|16384|208510|778|

## Regression coverage

| History | Automated check | Remaining boundary |
|---|---|---|
| #2 | Launch a process under a Unicode path and inspect real ps output. Generate UTF-8 escapes, repair old network ledgers and verify totals across hot and cold slices, Wi-Fi and repeated saves. | Truncated names without a recorded path may be unrecoverable. |
| 2bb959e | Native menu ownership, submenu close and root detachment for 32 settings combinations in both languages. | The test intercepts the blocking click. Actual screen-edge clipping depends on AppKit. |
| a85d23f | Measure the leading edge of the date controls in hosted windows across 3 widths, 2 heights and 2 languages. | Other display and text sizes. |
| c361d27 | Private and mapped IPs, 1,024 menu event sequences and native nested tracking notifications. | Physical outside clicks. |
| 5f97a18 | Fresh LAN setting, relay partition and toggling totals without losing app rows. | Historical traffic cannot be reclassified. |
| 304b7ba | Call row activation with 3 expansion states and 0–8 actions. Only explicit actions reveal. | No real Finder window opens. |
| c3cb575 | Compile helper with localization, vary test language and target name, replace isolated app and verify backup. | Detached child uses system language. |
| f609553 | This commit updated Windows DPI documentation. | Windows code and runtime are outside this checkout. |

The disposable app also replays 112 monitor transitions across gaps of −1 to 3,600 seconds, midnight, counter resets, failed reads, simultaneous interfaces and Wi-Fi changes. Each accepted transition checks persistence by reloading the ledger. These inputs simulate network changes and sleep gaps without disconnecting the Mac or putting it to sleep.

A Wi-Fi day lookup previously lost process counts. UInt64.max plus one trapped in network totals. A fixed 24-hour chart skipped the last hour on a 25-hour day and entered tomorrow on a 23-hour day. New tests include 2024–2030 Los Angeles date boundaries.

## Formal scope

The solver checks that assumptions are satisfiable before searching for counterexamples. The 32 checks include 11 exponent ranges for one conversion bound. They cover saturation, grouping, subset and LAN bounds, attribution, split conservation, archive and path lookup, menu nesting and ownership, alert capacity, retention and cooldown. Assumptions include a valid initial state, matching identities, representable menu depth, a consistent snapshot and ordered date keys. Conversion bounds use a finite nonnegative quotient and IEEE binary64 spacing. These models do not verify Swift execution, macOS rendering, crash consistency or notification delivery.
