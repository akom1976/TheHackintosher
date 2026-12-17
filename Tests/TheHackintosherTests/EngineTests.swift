import XCTest
@testable import TheHackintosher

final class ParserTests: XCTestCase {

    func testKmutilParsing() {
        let sample = """
        Index Refs Address            Size       Wired      Name (Version) UUID <Linked Against>
           64    6 0xffffff7f9a6d1000 0x5000     0x5000     as.vit9696.Lilu (1.6.7) 6A0F1C3E-1111-2222-3333-444455556666 <8 6 5 3 2 1>
           70    0 0xffffff7f9a6e0000 0x9000     0x9000     as.vit9696.WhateverGreen (1.6.6) 7B0F1C3E-1111-2222-3333-444455556666 <64 8 6 5 3 2 1>
        """
        let kexts = TextParsers.parseLoadedKexts(sample)
        XCTAssertEqual(kexts.count, 2)
        XCTAssertEqual(kexts[0].bundleID, "as.vit9696.Lilu")
        XCTAssertEqual(kexts[0].version, "1.6.7")
        XCTAssertEqual(kexts[1].index, 70)
    }

    func testAssertionsParsing() {
        let sample = """
        Assertion status system-wide:
           BackgroundTask                 0
           PreventUserIdleSystemSleep     1
           PreventSystemSleep             0
        Listed by owning process:
           pid 345(coreaudiod): [0x0001] 00:01:23 PreventUserIdleSystemSleep named: "com.apple.audio.context"
        """
        let a = TextParsers.parseAssertions(sample)
        XCTAssertTrue(a.blocksSleep)
        XCTAssertEqual(a.sleepBlockers.count, 1)
    }

    func testWakeReasons() {
        let sample = """
        2024-05-01 10:00:00 +0200 Wake                	Wake from Deep Idle [CDNVA] : due to XHC1/UserActivity Assertion Using AC
        2024-05-01 11:00:00 +0200 DarkWake            	DarkWake from Deep Idle [CDN] : due to RTC/Maintenance Using AC
        """
        let w = TextParsers.parseWakeReasons(sample)
        XCTAssertEqual(w.count, 2)
        XCTAssertEqual(w[0].reason, "XHC1/UserActivity Assertion")
        XCTAssertTrue(w[1].isDarkWake)
    }

    func testCPUIdentification() {
        let id = KnowledgeBase.identifyCPU(brand: "Intel(R) Core(TM) i9-10900K CPU @ 3.70GHz")
        XCTAssertEqual(id.vendor, .intel)
        XCTAssertEqual(id.generation, 10)
        XCTAssertEqual(id.codename, "Comet Lake")
        XCTAssertFalse(id.isMobile)

        let mobile = KnowledgeBase.identifyCPU(brand: "Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz")
        XCTAssertEqual(mobile.generation, 8)
        XCTAssertTrue(mobile.isMobile)
    }

    func testModelSupport() {
        XCTAssertEqual(KnowledgeBase.isModelSupported("iMac20,1", macOSMajor: 26), true)
        XCTAssertEqual(KnowledgeBase.isModelSupported("iMac19,1", macOSMajor: 26), false)
        XCTAssertEqual(KnowledgeBase.isModelSupported("iMacPro1,1", macOSMajor: 15), true)
        XCTAssertTrue(KnowledgeBase.isAppleSiliconModel("Mac14,3"))
        XCTAssertFalse(KnowledgeBase.isAppleSiliconModel("MacPro7,1"))
    }

    func testVersionCompare() {
        XCTAssertTrue(SimpleVersion("1.5.9")! < SimpleVersion("1.6.0")!)
        XCTAssertFalse(SimpleVersion("1.6.10")! < SimpleVersion("1.6.9")!)
    }
}

final class ScoreTests: XCTestCase {

    private func check(_ id: String, _ dim: ParityDimension, _ status: CheckStatus) -> DiagnosticCheck {
        DiagnosticCheck(id: id, category: .system, dimension: dim, title: id, status: status,
                        detected: "", expected: "", impact: .medium, summary: "")
    }

    func testAllOKGives100() {
        let checks = ParityDimension.allCases.map { check("c.\($0.rawValue)", $0, .ok) }
        XCTAssertEqual(ParityScoreCalculator.compute(checks: checks).overall, 100)
    }

    func testNotApplicableIsExcluded() {
        let checks = [check("a", .graphics, .ok), check("b", .graphics, .notApplicable)]
        let score = ParityScoreCalculator.compute(checks: checks)
        XCTAssertEqual(score.dimensions.first { $0.dimension == .graphics }?.score, 100)
        XCTAssertNil(score.dimensions.first { $0.dimension == .usb }?.score)
    }

    func testMetalCapApplies() {
        var checks = ParityDimension.allCases.map { check("c.\($0.rawValue)", $0, .ok) }
        checks.append(check("gpu.metal", .graphics, .critical))
        let score = ParityScoreCalculator.compute(checks: checks)
        XCTAssertLessThanOrEqual(score.overall, 40)
        XCTAssertFalse(score.caps.isEmpty)
    }

    func testSanitizerMasksSerial() {
        var p = HardwareProfile()
        p.serialNumber = "C02ABCDEFGH1"
        let out = Sanitizer(profile: p).sanitize("Serial: C02ABCDEFGH1, mac aa:bb:cc:dd:ee:ff")
        XCTAssertFalse(out.contains("C02ABCDEFGH1"))
        XCTAssertTrue(out.hasSuffix("aa:bb:cc:xx:xx:xx"))
    }
}
