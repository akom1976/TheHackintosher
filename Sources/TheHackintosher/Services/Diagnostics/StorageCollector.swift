import Foundation

/// Storage: dischi NVMe/SATA, TRIM, SMART, NVMeFix, modelli problematici e benchmark opzionale.
struct StorageCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .storage

    struct Drive {
        let name: String
        let bus: String
        let trim: Bool?
        let smart: String?
        let isSSD: Bool
        let link: String?
    }

    static func smartStatus(_ values: [String?]) -> CheckStatus {
        let states = values.map { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
        if states.contains(where: { ["failed", "failing", "failure", "fatal"].contains($0) }) { return .critical }
        return !states.isEmpty && states.allSatisfy { $0 == "verified" } ? .ok : .notApplicable
    }

    static func trimStatus(_ values: [Bool?]) -> CheckStatus {
        if values.contains(false) { return .warning }
        return !values.isEmpty && values.allSatisfy { $0 == true } ? .ok : .notApplicable
    }

    /// SSD con problemi noti in macOS.
    private static let problematicModels: [(needle: String, note: String, status: CheckStatus)] = [
        ("PM981", L("Samsung PM981/PM981a: kernel panic frequenti in macOS, va sostituito o disattivato"), .critical),
        ("PM991", L("Samsung PM991: non supportato in modo affidabile da macOS"), .critical),
        ("2200S", L("Micron 2200S: problemi di compatibilità noti"), .warning),
        ("SSD 970 EVO Plus", L("Samsung 970 EVO Plus: aggiorna il firmware (2B2QEXM7 o successivo) per evitare boot lenti"), .warning)
    ]

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        async let nvmeTask = context.systemProfiler("SPNVMeDataType")
        async let sataTask = context.systemProfiler("SPSerialATADataType")
        let (nvme, nvmeResult) = await nvmeTask
        let (sata, sataResult) = await sataTask
        let (kexts, _) = await context.loadedKexts()
        m.log(nvmeResult); m.log(sataResult)

        var drives: [Drive] = []
        for controller in nvme {
            for d in controller["_items"]?.array ?? [] {
                let width = d["spnvme_linkwidth"]?.string
                let speed = d["spnvme_linkspeed"]?.string
                drives.append(Drive(name: d.first("device_model", "_name")?.string ?? "NVMe",
                                    bus: "NVMe", trim: d["spnvme_trim_support"]?.bool,
                                    smart: d["smart_status"]?.string, isSSD: true,
                                    link: [width, speed].compactMap { $0 }.joined(separator: " @ ").ifEmpty("—")))
            }
        }
        for controller in sata {
            for d in controller["_items"]?.array ?? [] {
                let medium = d["spsata_medium_type"]?.string ?? ""
                drives.append(Drive(name: d.first("device_model", "_name")?.string ?? "SATA",
                                    bus: "SATA", trim: d["spsata_trim_support"]?.bool,
                                    smart: d["smart_status"]?.string, isSSD: medium.lowercased().contains("solid"),
                                    link: d["spsata_negotiated_link_speed"]?.string))
            }
        }

        let ev = Evidence(kind: .systemProfiler, label: "SPNVMeDataType + SPSerialATADataType",
                          content: drives.map { "\($0.bus)\t\($0.name)\tTRIM=\($0.trim.map { $0 ? "Yes" : "No" } ?? L("n/d"))\tSMART=\($0.smart ?? L("n/d"))\t\($0.link ?? "")" }.joined(separator: "\n").ifEmpty(L("(nessun disco)")))

        guard !drives.isEmpty else {
            m.check("storage.devices", .stability, title: L("Dischi"), status: .notApplicable,
                    detected: L("Nessun disco NVMe/SATA riportato"), expected: "—", impact: .low,
                    summary: L("system_profiler non ha restituito dischi NVMe o SATA (possibili dischi USB/Thunderbolt)."), evidence: [ev])
            return m.result()
        }

        // SMART.
        let smart = Self.smartStatus(drives.map(\.smart))
        m.check("storage.smart", .stability, title: L("Stato di salute (SMART)"), status: smart,
                detected: drives.map { "\($0.name): \($0.smart ?? L("n/d"))" }.joined(separator: "\n"),
                expected: L("Verified su tutti i dischi"), impact: .high,
                summary: smart == .notApplicable ? L("Stato SMART non verificabile per tutti i dischi.") : smart == .ok ? L("SMART verificato su tutti i dischi.") : L("Uno o più dischi segnalano un guasto imminente: esegui subito un backup."),
                weight: 2, evidence: [ev],
                fix: Remediation(whyItMatters: L("Un disco in errore SMART può perdere dati in qualsiasi momento."),
                                 steps: [L("Esegui subito un backup completo (Time Machine)."),
                                         L("Sostituisci il disco segnalato.")]))

        // TRIM.
        let trim = Self.trimStatus(drives.filter(\.isSSD).map(\.trim))
        m.check("storage.trim", .stability, title: "TRIM", status: trim,
                detected: drives.filter(\.isSSD).map { "\($0.name): \($0.trim.map { $0 ? L("attivo") : L("non attivo") } ?? L("n/d"))" }.joined(separator: "\n").ifEmpty(L("Nessun SSD")),
                expected: L("TRIM attivo su tutti gli SSD"), impact: .medium,
                summary: trim == .notApplicable ? L("Nessun SSD o dati TRIM incompleti.") : trim == .ok ? L("TRIM attivo su tutti gli SSD.") : L("TRIM disattivato su almeno un SSD."),
                evidence: [ev],
                fix: Remediation(whyItMatters: L("Su un Mac gli SSD Apple hanno sempre TRIM attivo; senza TRIM le scritture rallentano e l'usura aumenta."),
                                 steps: [L("Per SSD SATA di terze parti esegui `sudo trimforce enable` e riavvia."),
                                         L("Per NVMe TRIM è nativo; se manca verifica il firmware del disco.")],
                                 example: "sudo trimforce enable",
                                 risk: L("Apple avverte che alcuni SSD non gestiscono correttamente TRIM: abilitalo solo con un backup recente.")))

        // Modelli problematici.
        var known: [(String, CheckStatus)] = []
        for d in drives {
            for entry in Self.problematicModels where d.name.localizedCaseInsensitiveContains(entry.needle) {
                known.append(("\(d.name): \(entry.note)", entry.status))
            }
        }
        let worst: CheckStatus = known.contains { $0.1 == .critical } ? .critical : (known.isEmpty ? .ok : .warning)
        m.check("storage.compatibility", .stability, title: L("Compatibilità dei modelli"), status: worst,
                detected: known.isEmpty ? L("Nessun modello problematico") : known.map(\.0).joined(separator: "\n"),
                expected: L("SSD compatibili con macOS"), impact: .high,
                summary: known.isEmpty ? L("Nessun SSD noto per problemi con macOS.") : L("Sono presenti SSD con problemi noti in macOS."),
                evidence: [ev],
                fix: Remediation(whyItMatters: L("Alcuni controller SSD causano kernel panic, blocchi o boot molto lenti in macOS."),
                                 steps: [L("Sostituisci i modelli non supportati o disattivali (SSDT/DeviceProperties) se non usati da macOS."),
                                         L("Aggiorna il firmware degli SSD Samsung con Samsung Magician.")]))

        // NVMeFix.
        let hasNVMe = drives.contains { $0.bus == "NVMe" }
        let nonApple = drives.filter { $0.bus == "NVMe" && !$0.name.uppercased().hasPrefix("APPLE") }
        if hasNVMe && p.isHackintosh {
            let nvmeFix = kexts.first { $0.bundleID.lowercased().contains("nvmefix") }
            m.check("storage.nvmefix", .power, title: L("Power management NVMe (NVMeFix)"),
                    status: nonApple.isEmpty || nvmeFix != nil ? .ok : .warning,
                    detected: nvmeFix.map { "NVMeFix \($0.version)" } ?? L("NVMeFix non caricato"),
                    expected: nonApple.isEmpty ? "—" : L("NVMeFix con SSD NVMe di terze parti"), impact: .low,
                    summary: nvmeFix != nil || nonApple.isEmpty ? L("Gestione energetica NVMe ottimizzata.") : L("Gli SSD NVMe di terze parti senza NVMeFix non usano gli stati a basso consumo (APST): consumi e temperature più alti."),
                    weight: 0.75, evidence: [ev],
                    fix: Remediation(whyItMatters: L("Gli SSD Apple gestiscono gli stati di risparmio energetico in modo nativo; NVMeFix porta un comportamento simile sugli SSD di terze parti."),
                                     steps: [L("Aggiungi NVMeFix.kext (dopo Lilu) in EFI/OC/Kexts e in Kernel ▸ Add.")]))
        }

        // Benchmark opzionale.
        if context.includeDiskBenchmark && !Task.isCancelled {
            let bench = DiskBenchmark.run(sizeMB: 256)
            if let b = bench {
                let writeOK = b.writeMBps >= 300
                m.check("storage.benchmark", .stability, title: L("Prestazioni sequenziali (disco di sistema)"),
                        status: writeOK ? .ok : .warning,
                        detected: String(format: L("Scrittura %.0f MB/s · Lettura %.0f MB/s · latenza 4K %.2f ms"), b.writeMBps, b.readMBps, b.latencyMs),
                        expected: "SSD: > 300 MB/s (SATA ~500, NVMe > 1500)", impact: .low,
                        summary: writeOK ? L("Prestazioni in linea con un SSD.") : L("Prestazioni basse: possibile disco meccanico, TRIM assente o collegamento PCIe ridotto."),
                        weight: 0.5,
                        evidence: [Evidence(kind: .api, label: L("Benchmark interno (file temporaneo 256 MB, cache disattivata)"),
                                            content: String(format: "write=%.1f MB/s read=%.1f MB/s latency4k=%.3f ms", b.writeMBps, b.readMBps, b.latencyMs))],
                        fix: Remediation(whyItMatters: L("Il disco di avvio influenza la reattività di tutto il sistema."),
                                         steps: [L("Verifica il link PCIe dell'NVMe (larghezza x4) e TRIM."),
                                                 L("Usa un SSD NVMe per il volume di sistema.")]))
            } else if !Task.isCancelled {
                m.check("storage.benchmark", .stability, title: L("Prestazioni sequenziali"), status: .notApplicable,
                        detected: L("Misura non disponibile"), expected: L("Test completato"), impact: .low,
                        summary: L("Impossibile completare il test sul file temporaneo."))
            }
        }
        return m.result()
    }
}

/// Mini-benchmark sequenziale con cache disattivata (F_NOCACHE). Il file temporaneo viene sempre rimosso.
enum DiskBenchmark {
    struct Result { let writeMBps: Double; let readMBps: Double; let latencyMs: Double }

    static func run(sizeMB: Int) -> Result? {
        guard sizeMB > 0, sizeMB <= Int.max / (1 << 20), !Task.isCancelled else { return nil }
        return try? measure(sizeMB: sizeMB)
    }

    private static func measure(sizeMB: Int) throws -> Result? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hackintosher-bench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = Data(count: 1 << 20)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let writer = try? FileHandle(forWritingTo: url) else { return nil }
        guard fcntl(writer.fileDescriptor, F_NOCACHE, 1) == 0 else { return nil }
        let w0 = Date()
        for _ in 0..<sizeMB {
            try Task.checkCancellation()
            try writer.write(contentsOf: chunk)
        }
        try writer.synchronize()
        let writeTime = Date().timeIntervalSince(w0)
        try writer.close()

        guard let reader = try? FileHandle(forReadingFrom: url) else { return nil }
        guard fcntl(reader.fileDescriptor, F_NOCACHE, 1) == 0 else { return nil }
        let r0 = Date()
        var remaining = sizeMB * chunk.count
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try reader.read(upToCount: min(remaining, chunk.count)), !data.isEmpty else { return nil }
            remaining -= data.count
        }
        let readTime = Date().timeIntervalSince(r0)

        // Latenza: 64 letture casuali da 4 KB.
        let l0 = Date()
        for _ in 0..<64 {
            let offset = UInt64(Int.random(in: 0..<(sizeMB * 256))) * 4096
            try Task.checkCancellation()
            try reader.seek(toOffset: offset)
            guard try reader.read(upToCount: 4096)?.count == 4096 else { return nil }
        }
        let latency = Date().timeIntervalSince(l0) / 64 * 1000
        try reader.close()

        guard writeTime > 0, readTime > 0 else { return nil }
        return Result(writeMBps: Double(sizeMB) / writeTime, readMBps: Double(sizeMB) / readTime, latencyMs: latency)
    }
}
