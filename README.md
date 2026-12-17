# The Hackintosher

The Hackintosher is a native macOS app for checking how an Intel or AMD Hackintosh behaves compared with a Mac. Run a scan, inspect the evidence behind each finding, and review suggested fixes before changing your setup.

[Download v0.1.0 for Intel macOS](https://github.com/akom1976/TheHackintosher/releases/download/v0.1.0/TheHackintosher-0.1.0-macOS.zip) · [Release notes](CHANGELOG.md) · [Architecture](docs/ARCHITECTURE.md) · [Italian guide](docs/README.it.md)

## Getting started

1. On macOS 13 Ventura or later, extract the ZIP and move **The Hackintosher.app** to Applications. The binary targets x86_64. It is ad hoc signed and has no Apple notarization. macOS may block it. You can also build from source.
2. Run a full scan with **⌘R**. To explore simulated hardware first, choose a scenario from the Diagnostics menu.
3. Open a module to compare detected and expected values. Check the evidence and back up your EFI before applying any suggested changes yourself.

The app reads system information without editing EFI, NVRAM or system settings. The optional storage benchmark writes, reads and removes a 256 MiB temporary file. It is disabled in demo mode.

## What the scan covers

| Module | Examples |
| --- | --- |
| Identity and SMBIOS | Model compatibility, serial format, SIP and FileVault |
| CPU and power | XCPM, temperature, throttling and power management |
| Graphics | Metal, hardware video acceleration and framebuffer properties |
| Boot and extensions | Boot arguments, loaded kexts, conflicts and ACPI tables |
| USB | Port counts, connector types and controller mapping |
| Connectivity | Ethernet, Wi-Fi, Bluetooth, audio and sleep |
| Storage | NVMe and SATA devices, TRIM and available SMART data |

The **Apple Parity Index** is a project-specific score from 0 to 100. Missing measurements can change which checks contribute. Compare individual findings before drawing conclusions from a score. Apple does not certify the results.

## Reports and privacy

Export reports as Markdown, JSON or plain text. Identifier masking is enabled by default and excludes raw logs. Review the report before sharing it. Technical evidence can still contain network names, device names and boot arguments. Keep unmasked logs private.

## Build and test

Use Xcode 15 or later with Swift 5.9 or later and Python 3. Full Xcode is required for XCTest.

```sh
./Scripts/build-app.sh
swift test
# Optional integration test on the current machine
HACKINTOSHER_SCAN=1 swift test
```

The build produces `build/The Hackintosher.app`. You can also open `Package.swift` in Xcode. Running with `swift run` uses Italian source strings. The app bundle includes English, Italian, Spanish, French, German, Brazilian Portuguese, Japanese and Simplified Chinese. macOS selects the preferred available language, with English as the fallback.

## License

[MIT](LICENSE) © 2026 akom1976. The license covers the original code, documentation, translations and artwork in this repository. Third-party products and trademarks belong to their respective owners. This independent project is not affiliated with Apple.
