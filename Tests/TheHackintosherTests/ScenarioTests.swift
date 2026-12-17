import XCTest
@testable import TheHackintosher

/// Verifica il motore completo (tutti i collector, regole, punteggio, esportazione)
/// su configurazioni hardware simulate diverse da quella del Mac che esegue i test.
final class ScenarioTests: XCTestCase {

    private func status(_ report: DiagnosticReport, _ id: String, file: StaticString = #filePath, line: UInt = #line) -> CheckStatus? {
        let s = report.allChecks.first { $0.id == id }?.status
        if s == nil { XCTFail("Controllo \(id) assente", file: file, line: line) }
        return s
    }

    private func assertCommonInvariants(_ report: DiagnosticReport, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(report.modules.count, DiagnosticCategory.allCases.count, file: file, line: line)
        XCTAssertEqual(Set(report.allChecks.map(\.id)).count, report.allChecks.count, "ID duplicati", file: file, line: line)
        XCTAssertTrue((0...100).contains(report.score.overall), file: file, line: line)
        for check in report.allChecks where check.status == .warning || check.status == .critical {
            XCTAssertNotNil(check.remediation, "\(check.id) non OK senza rimedio", file: file, line: line)
        }
        for format in ReportFormat.allCases {
            let output = ReportExporter.export(report, format: format, options: ExportOptions())
            XCTAssertFalse(output.isEmpty, file: file, line: line)
            for value in report.profile.sensitiveValues {
                XCTAssertFalse(output.localizedCaseInsensitiveContains(value), "\(format): dato sensibile visibile", file: file, line: line)
            }
            if format == .json {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                _ = try decoder.decode(DiagnosticReport.self, from: Data(output.utf8))
            }
        }
    }

    func testIdealCoffeeLake() async throws {
        let r = await HardwareScenario.idealCoffeeLake.run()
        try assertCommonInvariants(r)
        XCTAssertTrue(r.profile.isHackintosh)
        XCTAssertEqual(r.profile.cpuGeneration, 9)
        XCTAssertEqual(r.profile.macOSMajor, 15)
        XCTAssertEqual(r.profile.gpus.count, 2)
        for id in ["smbios.model", "smbios.osSupport", "smbios.gpuCoherence", "smbios.serial", "smbios.rom",
                   "cpu.xcpm", "cpu.temperature", "gpu.metal", "gpu.support", "gpu.framebuffer", "gpu.videoDecode",
                   "kext.conflicts", "kext.essentials", "kext.order", "boot.bootloader", "acpi.devices",
                   "usb.portLimit", "usb.mapping", "net.en0Builtin", "net.wifi", "net.continuity",
                   "audio.devices", "sleep.wakeReasons", "storage.smart", "storage.trim"] {
            XCTAssertEqual(status(r, id), .ok, id)
        }
        XCTAssertFalse(r.findings.contains { $0.severity == .critical }, r.findings.map(\.title).joined(separator: ", "))
        XCTAssertGreaterThanOrEqual(r.score.overall, 85)
        XCTAssertTrue(r.score.caps.isEmpty)
    }

    func testAMDRyzen() async throws {
        let r = await HardwareScenario.amdRyzen.run()
        try assertCommonInvariants(r)
        XCTAssertEqual(r.profile.cpuVendor, .amd)
        XCTAssertEqual(status(r, "cpu.model"), .warning)
        XCTAssertEqual(status(r, "cpu.xcpm"), .ok, "PM AMD tramite AMDRyzenCPUPowerManagement")
        XCTAssertEqual(status(r, "smbios.model"), .ok)
        XCTAssertEqual(status(r, "smbios.gpuCoherence"), .notApplicable)
        XCTAssertEqual(status(r, "gpu.framebuffer"), .notApplicable)
        XCTAssertEqual(status(r, "gpu.support"), .ok)
        XCTAssertGreaterThanOrEqual(r.score.overall, 70)
    }

    func testProblematicConfiguration() async throws {
        let r = await HardwareScenario.problematic.run()
        try assertCommonInvariants(r)
        XCTAssertEqual(status(r, "gpu.support"), .critical, "GTX 1080 senza driver")
        XCTAssertEqual(status(r, "kext.conflicts"), .critical, "FakeSMC + VirtualSMC")
        XCTAssertEqual(status(r, "usb.portLimit"), .critical, "26 porte su un controller")
        XCTAssertEqual(status(r, "net.en0Builtin"), .critical)
        XCTAssertEqual(status(r, "smbios.serial"), .critical)
        XCTAssertEqual(status(r, "security.sip"), .warning)
        XCTAssertEqual(status(r, "boot.bootargs"), .warning)
        XCTAssertEqual(status(r, "boot.bootloader"), .warning, "OpenCore vecchio di 30 mesi")
        XCTAssertEqual(status(r, "acpi.tables"), .warning, "SSDT duplicata")
        XCTAssertEqual(status(r, "gpu.displays"), .warning, "4K a 30 Hz")
        XCTAssertEqual(status(r, "cpu.throttling"), .critical)
        XCTAssertEqual(status(r, "storage.compatibility"), .critical, "PM981")
        XCTAssertEqual(status(r, "storage.trim"), .warning)
        let correlated = Set(r.findings.filter(\.isCorrelated).map(\.id))
        XCTAssertTrue(correlated.contains("corr.usbWake"), "\(correlated)")
        XCTAssertTrue(correlated.contains("corr.iServices"), "\(correlated)")
        XCTAssertTrue(correlated.contains("corr.sleepBlocked"), "\(correlated)")
        XCTAssertTrue(correlated.contains("corr.thermalNoXCPM"), "\(correlated)")
        XCTAssertLessThanOrEqual(r.score.overall, 70)
        // I tetti vengono elencati solo se abbassano davvero il punteggio: qui il punteggio grezzo
        // è già sotto tutti i tetti attivati, quindi si verifica che nessun tetto sia violato.
        for cap in ParityScoreCalculator.caps where status(r, cap.checkID) == .critical {
            XCTAssertLessThanOrEqual(r.score.overall, cap.maxScore, cap.reason)
        }
        // Le correlazioni assorbono i problemi singoli che spiegano.
        XCTAssertFalse(r.findings.contains { $0.id == "check.usb.portLimit" })
        // Ordinamento per priorità decrescente.
        XCTAssertEqual(r.findings.map(\.priority), r.findings.map(\.priority).sorted(by: >))
        // Ogni Critico precede ogni Attenzione.
        let ranks = r.findings.map(\.severity.rank)
        XCTAssertEqual(ranks, ranks.sorted(), "\(r.findings.map { "\($0.severity.label) \($0.title)" })")
        // La gravità in Problemi coincide con lo stato del controllo.
        for f in r.findings where !f.isCorrelated {
            let check = try XCTUnwrap(f.relatedCheckIDs.first)
            XCTAssertEqual(f.severity.label, status(r, check)?.label, f.title)
        }
        // GTX 1080 senza Metal con SMBIOS iMac: incoerente.
        XCTAssertEqual(status(r, "smbios.gpuCoherence"), .warning)
        // Display collegato all'iGPU con framebuffer con connettori: corretto.
        XCTAssertEqual(status(r, "gpu.framebuffer"), .ok)
    }

    func testLaptop() async throws {
        let r = await HardwareScenario.laptop.run()
        try assertCommonInvariants(r)
        XCTAssertTrue(r.profile.isLaptop)
        XCTAssertEqual(r.profile.macOSMajor, 14)
        XCTAssertEqual(status(r, "smbios.model"), .ok)
        XCTAssertEqual(status(r, "smbios.osSupport"), .ok)
        XCTAssertEqual(status(r, "net.wifi"), .warning)
        XCTAssertEqual(status(r, "net.continuity"), .warning)
        XCTAssertEqual(status(r, "acpi.devices"), .warning, "PNLF assente")
        XCTAssertEqual(status(r, "gpu.framebuffer"), .ok)
        XCTAssertEqual(status(r, "sleep.settings"), .ok, "hibernatemode 3 è corretto su portatile")
    }

    func testRealMacIsNotPenalised() async throws {
        let r = await HardwareScenario.realMac.run()
        try assertCommonInvariants(r)
        XCTAssertFalse(r.profile.isHackintosh)
        XCTAssertEqual(status(r, "boot.bootloader"), .notApplicable)
        XCTAssertNil(r.allChecks.first { $0.id == "kext.essentials" })
        XCTAssertNil(r.allChecks.first { $0.id == "usb.mapping" })
        XCTAssertFalse(r.findings.contains { $0.severity == .critical }, r.findings.map(\.title).joined(separator: ", "))
        XCTAssertGreaterThanOrEqual(r.score.overall, 85)
    }

    func testNoDataIsResilient() async throws {
        let r = await HardwareScenario.noData.run()
        try assertCommonInvariants(r)
        XCTAssertFalse(r.profile.isHackintosh)
        XCTAssertTrue(r.modules.allSatisfy { !$0.checks.isEmpty })
        // Senza dati la maggior parte dei controlli deve essere "Non applicabile", non "Critico" inventato.
        let critical = r.allChecks.filter { $0.status == .critical }.map(\.id)
        XCTAssertTrue(Set(critical).isSubset(of: ["gpu.metal", "system.nvram", "gpu.videoDecode"]), "\(critical)")
    }

    func testFixtureKeys() {
        XCTAssertEqual(FixtureRunner.key(for: .systemProfiler("SPUSBDataType")), "system_profiler SPUSBDataType")
        XCTAssertEqual(FixtureRunner.key(for: .ioregArchive(["-l", "-r", "-c", "AppleUSBXHCI", "-d", "3"])), "ioreg AppleUSBXHCI")
        XCTAssertEqual(FixtureRunner.key(for: .ioregText(["-p", "IOACPIPlane", "-w0"])), "ioreg IOACPIPlane")
        XCTAssertEqual(FixtureRunner.key(for: .pmsetAssertions), "pmset -g assertions")
        XCTAssertEqual(FixtureRunner.key(for: .sysctl(["hw.model"])), "sysctl")
    }
}

extension ScenarioTests {
    @MainActor
    func testInvalidDemoDoesNotSelectRealMachine() {
        let model = ScanViewModel(environment: ["HACKINTOSHER_DEMO": "ideal"])
        XCTAssertEqual(model.scenario?.id, "vuoto")
        XCTAssertNotNil(model.lastError)
        model.searchText = "vecchio"
        model.severityFilter = []
        model.useScenario(.amdRyzen)
        XCTAssertTrue(model.searchText.isEmpty)
        XCTAssertEqual(model.severityFilter, Set(FindingSeverity.allCases))
    }

    func testUnavailableProbes() async {
        let r = await HardwareScenario.noData.run()
        XCTAssertTrue(r.profile.macOSVersion.isEmpty)
        XCTAssertTrue(r.findings.isEmpty)
        XCTAssertFalse(r.score.available)
        XCTAssertEqual(r.score.displayValue, "n/d")
        XCTAssertTrue(r.allChecks.allSatisfy { $0.status == .notApplicable })
    }

    func testSimulationIsolation() async throws {
        let fixture = HardwareScenario.idealCoffeeLake
        let context = DiagnosticContext(runner: fixture.runner, includeDiskBenchmark: true)
        XCTAssertFalse(context.includeDiskBenchmark)
        XCTAssertTrue(context.native is FixedNativeProbes)
        let first = await fixture.run()
        var stale = first
        stale.profile.serialNumber = "VECCHIOSERIALE"
        let rebuilt = await DiagnosticEngine.run(categories: [.system], previous: stale,
                                                 runner: fixture.runner, native: fixture.native) { _ in }
        XCTAssertNotEqual(rebuilt.module(.storage)?.startedAt, first.module(.storage)?.startedAt)
        let other = HardwareScenario.amdRyzen
        let report = await DiagnosticEngine.run(categories: [.storage], previous: first,
                                                runner: other.runner, native: other.native) { _ in }
        XCTAssertEqual(report.modules.map(\.category), [.storage])
        XCTAssertEqual(report.simulationID, other.id)
        for format in ReportFormat.allCases {
            let output = ReportExporter.export(report, format: format, options: ExportOptions())
            XCTAssertTrue(output.contains(format == .json ? "simulationID" : "SIMULAZIONE"))
        }
        let refreshed = await DiagnosticEngine.run(categories: [.storage], previous: first,
                                                   runner: fixture.runner, native: fixture.native) { _ in }
        XCTAssertEqual(refreshed.modules.count, first.modules.count)
        XCTAssertEqual(refreshed.module(.system)?.startedAt, first.module(.system)?.startedAt)
    }
}

extension ScenarioTests {
    func testMalformedPartialResultsDoNotAffectScore() async throws {
        let scenario = HardwareScenario.idealCoffeeLake
        var outputs = scenario.outputs
        for key in ["ioreg IOEthernetInterface", "ioreg X86PlatformPlugin", "system_profiler SPAudioDataType",
                    "system_profiler SPHardwareDataType", "nvram", "csrutil", "fdesetup",
                    "pmset -g", "pmset -g log", "pmset -g therm", "pmset -g assertions"] {
            outputs[key] = "unrecognized output"
        }
        let report = await DiagnosticEngine.run(runner: FixtureRunner(outputs: outputs), native: scenario.native) { _ in }
        for id in ["net.en0Builtin", "cpu.xcpm", "cpu.throttling", "audio.devices", "smbios.serial",
                   "smbios.uuid", "smbios.mlb", "smbios.rom", "security.amfi", "security.sip",
                   "security.filevault", "boot.bootargs", "system.nvram", "sleep.settings",
                   "sleep.assertions", "sleep.wakeReasons"] {
            let check = try XCTUnwrap(report.allChecks.first { $0.id == id }, id)
            XCTAssertEqual(check.status, .notApplicable, id)
            XCTAssertNil(check.remediation, id)
            XCTAssertNil(check.status.scoreFactor, id)
        }
        XCTAssertEqual(status(report, "gpu.metal"), .ok)
        XCTAssertTrue(report.score.caps.isEmpty)
    }

    func testMissingFlagsAreNotExplicitFailures() async {
        var spec = ScenarioSpec()
        spec.xcpmMode = nil
        var outputs = spec.outputs()
        outputs["ioreg IOEthernetInterface"] = FixtureFormat.plist([
            FixtureFormat.node("en0", "IOEthernetInterface", ["BSD Name": "en0"])
        ])
        let r = await DiagnosticEngine.run(runner: FixtureRunner(outputs: outputs), native: spec.native) { _ in }
        XCTAssertEqual(status(r, "cpu.xcpm"), .notApplicable)
        XCTAssertEqual(status(r, "net.en0Builtin"), .notApplicable)
    }
}

extension ScenarioTests {
    func testMissingSysctl() async {
        let scenario = HardwareScenario.idealCoffeeLake
        var outputs = scenario.outputs
        outputs["sysctl"] = nil
        let r = await DiagnosticEngine.run(runner: FixtureRunner(outputs: outputs), native: scenario.native) { _ in }
        XCTAssertEqual(status(r, "smbios.model"), .notApplicable)
    }

    func testPmsetWhitespace() {
        let settings = TextParsers.parsePmsetSettings(" standby\t1\n hibernatemode\t 3")
        XCTAssertEqual(settings["standby"], "1")
        XCTAssertEqual(settings["hibernatemode"], "3")
        let assertions = TextParsers.parseAssertions("Assertion status system-wide:\n PreventSystemSleep\t1")
        XCTAssertTrue(assertions.blocksSleep)
    }
}
