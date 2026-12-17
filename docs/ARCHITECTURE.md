# Architecture and diagnostics

## Scan lifecycle

`ScanViewModel` starts a scan through `DiagnosticEngine`. The shared `DiagnosticContext` actor caches command results and coalesces concurrent calls. `HardwareProbe` collects a hardware profile before seven collectors run in a Swift task group. Each collector returns checks, evidence and logs. A partial scan reuses unaffected modules when the scenario and sensitive identifiers still match.

The command runner launches absolute paths with separate arguments, sets the output language to English, reads both pipes concurrently and limits output size and execution time. Native probes use IOKit, Metal and VideoToolbox. Cancelling a scan restores the previous report. A running command may continue until its timeout.

## Findings and scoring

`RuleEngine` groups related signals before generating individual findings. For example, it checks whether wake events involving XHC coincide with USB mapping problems. Findings are sorted by priority.

The index weights graphics and power at 20% each. SMBIOS, USB, stability and services receive 15% each. Within a dimension, each check contributes its configured weight multiplied by its impact (1, 2 or 3). Passing checks earn full credit, warnings half credit and critical checks zero. Non-applicable checks are excluded, and the remaining dimension weights are normalized.

Critical failures can cap the score. The limits are 40 for missing Metal, 60 for SMART failure, 65 for XCPM failure, 70 for USB port count, SMBIOS or kext conflicts, and 75 for an en0 interface that is not built in. When all dimensions lack scores, the UI shows an unavailable result. The JSON overall field stays numeric for compatibility.

## Simulation and testing

Run `HACKINTOSHER_DEMO=problemi swift run` to explore a simulated machine. Available identifiers are `ideale`, `amd`, `problemi`, `portatile`, `macreale` and `vuoto`. Fixture commands and native probe results replace host measurements. Reports identify simulated results.

To render example screens, set both `HACKINTOSHER_DEMO` and `HACKINTOSHER_SNAPSHOT_DIR`. Without a demo, the images may expose real hardware details. SwiftUI ImageRenderer may omit AppKit controls.

The v0.1.0 audit ran 31 tests, including a local integration scan with 53 checks. The number of checks varies with the hardware. Regression tests cover partial and malformed command output, cancellation, score caps, report masking and simulation isolation.

## Localization

Italian strings are the keys in `Scripts/l10n/keys.json`. Translation entries contain an index, a key prefix and the translated text separated by pipes. An equals sign preserves the original. Keep format arguments in order. Run `python3 Scripts/l10n/check.py` to validate all catalogs, then `python3 Scripts/l10n/gen.py` to regenerate the strings files. The bundle build checks for stale resources.

[Detailed audit history in Italian](ARCHITECTURE.it.md)
