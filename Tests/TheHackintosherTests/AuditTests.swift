import XCTest
@testable import TheHackintosher

final class AuditTests: XCTestCase {
    func testMaskedExport() throws {
        var profile = HardwareProfile()
        let serial = "ABCD\"123456"
        profile.serialNumber = serial
        let module = ModuleBuilder(.storage)
        module.note("BASE64_PRIVATE")
        let evidence = Evidence(kind: .note, label: "Test", content: serial)
        module.check("test", .stability, title: "Test", status: .ok, detected: serial,
                     expected: "", summary: "", evidence: [evidence])
        let report = DiagnosticEngine.buildReport(profile: profile, modules: [module.result()])
        for format in ReportFormat.allCases {
            let output = ReportExporter.export(report, format: format, options: ExportOptions(includeRawLogs: true))
            XCTAssertFalse(output.contains("BASE64_PRIVATE"))
            XCTAssertFalse(output.contains("ABCD"))
            XCTAssertTrue(output.contains(Sanitizer.mask(serial)))
            if format == .json {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let decoded = try decoder.decode(DiagnosticReport.self, from: Data(output.utf8))
                XCTAssertEqual(decoded.allChecks.first?.evidence.first?.id, evidence.id)
            }
            let full = ReportExporter.export(report, format: format, options: ExportOptions(maskSensitiveData: false, includeRawLogs: true))
            XCTAssertTrue(full.contains("BASE64_PRIVATE"))
        }
    }

    func testSmart() {
        XCTAssertEqual(StorageCollector.smartStatus(["Verified", nil]), .notApplicable)
        XCTAssertEqual(StorageCollector.smartStatus(["Unknown", "Not Supported"]), .notApplicable)
        XCTAssertEqual(StorageCollector.smartStatus(["Verified", "Failing", nil]), .critical)
        XCTAssertEqual(StorageCollector.smartStatus(["Verified "]), .ok)
    }

    func testTrim() {
        XCTAssertEqual(StorageCollector.trimStatus([]), .notApplicable)
        XCTAssertEqual(StorageCollector.trimStatus([nil, true]), .notApplicable)
        XCTAssertEqual(StorageCollector.trimStatus([nil, false]), .warning)
        XCTAssertEqual(StorageCollector.trimStatus([true]), .ok)
    }

    func testBenchmark() {
        XCTAssertNil(DiskBenchmark.run(sizeMB: 0))
        XCTAssertNil(DiskBenchmark.run(sizeMB: -1))
        XCTAssertNotNil(DiskBenchmark.run(sizeMB: 1))
    }

    func testTimeout() async {
        let result = await CommandRunner().run(SystemCommand(executable: "/bin/sleep", arguments: ["2"], timeout: 0.1))
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.succeeded)
    }

    func testCancelledContext() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await DiagnosticContext().run(SystemCommand(executable: "/usr/bin/true", arguments: []))
        }
        let result = await task.value
        XCTAssertNotNil(result.launchError)
    }
}

final class HardwareIntegrationTests: XCTestCase {
    func testRealScan() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HACKINTOSHER_SCAN"] == "1")
        let report = await DiagnosticEngine.run { _ in }
        XCTAssertEqual(report.modules.count, DiagnosticCategory.allCases.count)
        XCTAssertTrue(report.modules.allSatisfy { !$0.checks.isEmpty })
        XCTAssertEqual(Set(report.allChecks.map(\.id)).count, report.allChecks.count)
        print("Controlli eseguiti: \(report.allChecks.count)")
        for format in ReportFormat.allCases {
            let output = ReportExporter.export(report, format: format, options: ExportOptions())
            for value in report.profile.sensitiveValues {
                XCTAssertFalse(output.localizedCaseInsensitiveContains(value))
            }
            if format == .json {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let decoded = try decoder.decode(DiagnosticReport.self, from: Data(output.utf8))
                XCTAssertEqual(decoded.allChecks.count, report.allChecks.count)
            }
        }
    }
}
