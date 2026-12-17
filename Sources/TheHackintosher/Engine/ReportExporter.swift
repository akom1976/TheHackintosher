import Foundation

/// Formati di esportazione del report.
enum ReportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown, json, text

    var id: String { rawValue }
    var label: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .json: return L("JSON (.json)")
        case .text: return L("Testo (.txt)")
        }
    }
    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .json: return "json"
        case .text: return "txt"
        }
    }
}

struct ExportOptions: Sendable {
    /// Maschera seriale, MLB, ROM, UUID e indirizzi MAC.
    var maskSensitiveData = true
    /// Include i log grezzi (output completi dei comandi).
    var includeRawLogs = false
    /// Include le prove tecniche di ciascun controllo.
    var includeEvidence = true
}

/// Maschera i dati sensibili prima dell'esportazione.
struct Sanitizer {
    let sensitiveValues: [String]

    init(profile: HardwareProfile) {
        // Ordine per lunghezza decrescente: evita sostituzioni parziali.
        sensitiveValues = profile.sensitiveValues.sorted { $0.count > $1.count }
    }

    func sanitize(_ text: String) -> String {
        var out = text
        for value in sensitiveValues {
            out = out.replacingOccurrences(of: value, with: Self.mask(value), options: .caseInsensitive)
        }
        // UUID generici (tranne i GUID pubblici dei vendor NVRAM).
        out = Self.replace(pattern: #"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#, in: out) { match in
            KnowledgeBase.publicGUIDs.contains(match.uppercased()) ? match : "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXX" + String(match.suffix(4)).uppercased()
        }
        // Indirizzi MAC.
        out = Self.replace(pattern: #"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b"#, in: out) { match in
            String(match.prefix(8)) + ":xx:xx:xx"
        }
        return out
    }

    /// Mantiene gli ultimi 3 caratteri per permettere di distinguere le macchine.
    static func mask(_ value: String) -> String {
        guard value.count > 4 else { return "****" }
        return String(repeating: "•", count: value.count - 3) + value.suffix(3)
    }

    private static func replace(pattern: String, in text: String, transform: (String) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += transform(ns.substring(with: m.range))
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

/// Genera il report diagnostico nei vari formati.
enum ReportExporter {

    static func export(_ report: DiagnosticReport, format: ReportFormat, options: ExportOptions) -> String {
        var options = options
        if options.maskSensitiveData { options.includeRawLogs = false }
        let raw: String
        switch format {
        case .json: return json(report, options: options)
        case .markdown: raw = markdown(report, options: options)
        case .text: raw = text(report, options: options)
        }
        return options.maskSensitiveData ? Sanitizer(profile: report.profile).sanitize(raw) : raw
    }

    static func suggestedFileName(for report: DiagnosticReport, format: ReportFormat) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return "TheHackintosher-Report_\(f.string(from: report.generatedAt)).\(format.fileExtension)"
    }

    // MARK: JSON

    private static func json(_ report: DiagnosticReport, options: ExportOptions) -> String {
        var r = report
        if !options.includeRawLogs || !options.includeEvidence {
            r.modules = report.modules.map { mod in
                ModuleResult(category: mod.category,
                             checks: options.includeEvidence ? mod.checks : mod.checks.map(stripEvidence),
                             rawLogs: options.includeRawLogs ? mod.rawLogs : [],
                             startedAt: mod.startedAt, duration: mod.duration)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(r) else { return "{}" }
        guard options.maskSensitiveData else { return String(decoding: data, as: UTF8.self) }
        // Sanifica le stringhe prima dell'escaping, preservando chiavi e UUID delle prove.
        let sanitizer = Sanitizer(profile: r.profile)
        func clean(_ value: Any) -> Any {
            if let string = value as? String { return sanitizer.sanitize(string) }
            if let array = value as? [Any] { return array.map(clean) }
            if let dict = value as? [String: Any] {
                var result = dict.mapValues(clean)
                if let id = dict["id"] as? String, UUID(uuidString: id) != nil,
                   dict["kind"] != nil, dict["content"] != nil { result["id"] = id }
                return result
            }
            return value
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let masked = try? JSONSerialization.data(withJSONObject: clean(object), options: [.prettyPrinted, .sortedKeys])
        else { return "{}" }
        return String(decoding: masked, as: UTF8.self)
    }

    private static func stripEvidence(_ c: DiagnosticCheck) -> DiagnosticCheck {
        DiagnosticCheck(id: c.id, category: c.category, dimension: c.dimension, title: c.title, status: c.status,
                        detected: c.detected, expected: c.expected, impact: c.impact, summary: c.summary,
                        weight: c.weight, evidence: [], remediation: c.remediation)
    }

    // MARK: Markdown

    private static func header(_ r: DiagnosticReport) -> [(String, String)] {
        let p = r.profile
        return [
            (L("Generato"), ISO8601DateFormatter().string(from: r.generatedAt)),
            (L("Versione app"), r.appVersion),
            (L("Modello SMBIOS"), "\(p.modelIdentifier) \(p.modelName.isEmpty ? "" : "(\(p.modelName))")"),
            ("macOS", "\(p.macOSVersion) (\(p.macOSBuild))"),
            ("CPU", "\(p.cpuBrand) — \(p.cpuCodename ?? "?") · \(p.physicalCores)C/\(p.logicalCores)T"),
            (L("Memoria"), p.memoryDescription),
            ("GPU", p.gpus.map(\.name).joined(separator: ", ").ifEmpty("—")),
            (L("Bootloader"), p.bootloader ?? "—"),
            ("Boot-args", p.bootArgs.ifEmpty("—")),
            (L("Hackintosh"), p.isHackintosh ? L("Sì") : L("No (nessun indizio)")),
            (L("Seriale"), p.serialNumber ?? "—"),
            (L("UUID hardware"), p.hardwareUUID ?? "—"),
            ("MLB", p.mlb ?? "—"),
            ("ROM", p.romHex ?? "—")
        ]
    }

    private static func markdown(_ r: DiagnosticReport, options: ExportOptions) -> String {
        var md = L("# The Hackintosher — Report diagnostico\n\n")
        if let id = r.simulationID { md += L("> **SIMULAZIONE** — scenario %@\n\n", "\(id)") }
        md += "## Apple Parity Index: **\(r.score.displayValue)**\n\n_\(r.score.grade)_\n\n"
        for cap in r.score.caps { md += "> ⚠️ \(cap)\n" }
        if !r.score.caps.isEmpty { md += "\n" }
        md += L("| Dimensione | Punteggio | OK | Attenzione | Critico |\n|---|---|---|---|---|\n")
        for d in r.score.dimensions {
            md += "| \(d.dimension.title) | \(d.score.map { "\($0)" } ?? L("n/d")) | \(d.okCount) | \(d.warningCount) | \(d.criticalCount) |\n"
        }
        md += L("\n## Sistema\n\n| Campo | Valore |\n|---|---|\n")
        for (k, v) in header(r) { md += "| \(k) | \(v.replacingOccurrences(of: "|", with: "\\|")) |\n" }

        md += L("\n## Problemi e ottimizzazioni (%@)\n\n", "\(r.findings.count)")
        for (i, f) in r.findings.enumerated() {
            md += "### \(i + 1). [\(f.severity.label)] \(f.title)\n\n"
            md += L("**Cosa non va:** %@\n\n**Perché conta su un Mac:** %@\n\n**Come risolverlo:**\n", "\(f.problem)", "\(f.whyItMatters)")
            for s in f.steps { md += "1. \(s)\n" }
            if let ex = f.example { md += "\n```\n\(ex)\n```\n" }
            if let risk = f.risk { md += L("\n> Rischio: %@\n", "\(risk)") }
            md += "\n"
        }

        md += L("## Dettaglio controlli\n\n")
        for mod in r.modules {
            md += L("### %@\n\n| Stato | Controllo | Rilevato | Atteso | Impatto |\n|---|---|---|---|---|\n", "\(mod.category.title)")
            for c in mod.checks {
                md += "| \(c.status.label) | \(c.title) | \(cell(c.detected)) | \(cell(c.expected)) | \(c.impact.label) |\n"
            }
            md += "\n"
            if options.includeEvidence {
                for c in mod.checks where !c.evidence.isEmpty {
                    md += L("<details><summary>Prove tecniche — %@</summary>\n\n", "\(c.title)")
                    for e in c.evidence { md += "**\(e.kind.label): \(e.label)**\n\n```\n\(e.content)\n```\n\n" }
                    md += "</details>\n\n"
                }
            }
        }

        if options.includeRawLogs {
            md += L("## Log grezzi\n\n")
            for mod in r.modules {
                for log in mod.rawLogs {
                    md += "### \(mod.category.title) — \(log.label)\n\n```\n\(log.content)\n```\n\n"
                }
            }
        }
        return md
    }

    private static func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
    }

    // MARK: Testo

    private static func text(_ r: DiagnosticReport, options: ExportOptions) -> String {
        let line = String(repeating: "=", count: 72)
        var t = L("THE HACKINTOSHER — REPORT DIAGNOSTICO\n%@\n", "\(line)")
        if let id = r.simulationID { t += L("SIMULAZIONE — scenario %@\n", "\(id)") }
        t += "Apple Parity Index: \(r.score.displayValue) — \(r.score.grade)\n"
        for cap in r.score.caps { t += "  ! \(cap)\n" }
        for d in r.score.dimensions {
            t += "  - \(d.dimension.title.padding(toLength: 24, withPad: " ", startingAt: 0)) \(d.score.map { "\($0)" } ?? L("n/d"))\n"
        }
        t += L("\nSISTEMA\n%@\n", "\(line)")
        for (k, v) in header(r) { t += "\(k.padding(toLength: 16, withPad: " ", startingAt: 0)) \(v)\n" }

        t += L("\nPROBLEMI E OTTIMIZZAZIONI\n%@\n", "\(line)")
        for (i, f) in r.findings.enumerated() {
            t += "\n\(i + 1). [\(f.severity.label.uppercased())] \(f.title)\n"
            t += L("   Cosa non va: %@\n   Perché conta: %@\n   Come risolverlo:\n", "\(f.problem)", "\(f.whyItMatters)")
            for (n, s) in f.steps.enumerated() { t += "     \(n + 1)) \(s)\n" }
            if let ex = f.example { t += L("   Esempio:\n") + ex.split(separator: "\n").map { "     \($0)" }.joined(separator: "\n") + "\n" }
            if let risk = f.risk { t += L("   Rischio: %@\n", "\(risk)") }
        }

        t += L("\nCONTROLLI\n%@\n", "\(line)")
        for mod in r.modules {
            t += "\n[\(mod.category.title)]\n"
            for c in mod.checks {
                t += "  \(c.status.label.padding(toLength: 16, withPad: " ", startingAt: 0)) \(c.title)\n"
                t += L("      rilevato: %@\n", "\(c.detected.replacingOccurrences(of: "\n", with: " | "))")
                t += L("      atteso:   %@\n", "\(c.expected)")
                if options.includeEvidence {
                    for e in c.evidence {
                        t += L("      prova (%@) %@:\n", "\(e.kind.label)", "\(e.label)") + e.content.split(separator: "\n").prefix(40).map { "        \($0)" }.joined(separator: "\n") + "\n"
                    }
                }
            }
        }
        if options.includeRawLogs {
            t += L("\nLOG GREZZI\n%@\n", "\(line)")
            for mod in r.modules {
                for log in mod.rawLogs { t += "\n--- \(mod.category.title): \(log.label) ---\n\(log.content)\n" }
            }
        }
        return t
    }
}
