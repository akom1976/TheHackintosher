# The Hackintosher 0.1.0

This release brings seven diagnostic modules, the Apple Parity Index and six simulated hardware configurations to macOS. Reports include evidence, suggested fixes and optional identifier masking. The app supports eight languages.

The storage, CPU, identity, network, audio and sleep checks now distinguish missing measurements from confirmed issues in more cases. The diagnostic engine was tested with 31 passing tests, including a real hardware scan.

## Download and verify

Download **TheHackintosher-0.1.0-macOS.zip** for macOS 13 or later on x86_64. The app is ad hoc signed and not notarized. The archive includes the MIT license. Extract the ZIP and move the application to Applications.

To verify the archive, download SHA256SUMS.txt into the same folder and run:

```sh
shasum -a 256 -c SHA256SUMS.txt
```

The scan does not change EFI or NVRAM. The optional benchmark uses a temporary 256 MiB file. Check exported evidence for personal information before posting reports.
