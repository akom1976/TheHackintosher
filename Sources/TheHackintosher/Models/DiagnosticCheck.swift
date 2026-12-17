import Foundation

/// Un singolo controllo diagnostico verificabile.
///
/// Ogni controllo dichiara: stato, valore rilevato, valore atteso su un Mac reale,
/// impatto stimato e le prove tecniche (output di comando, IORegistry, NVRAM…)
/// che permettono all'utente di verificarne la correttezza.
struct DiagnosticCheck: Identifiable, Codable, Hashable, Sendable {
    /// Identificatore stabile, es. `smbios.model`. Usato dal motore di regole.
    let id: String
    let category: DiagnosticCategory
    /// Dimensione dell'Apple Parity Index a cui contribuisce.
    let dimension: ParityDimension
    let title: String
    let status: CheckStatus
    /// Valore rilevato sul sistema.
    let detected: String
    /// Valore atteso/ideale per un Mac reale.
    let expected: String
    let impact: Impact
    /// Spiegazione breve in linguaggio semplice.
    let summary: String
    /// Peso relativo all'interno della dimensione (default 1).
    let weight: Double
    let evidence: [Evidence]
    /// Presente quando lo stato non è OK: cosa fare per risolvere.
    let remediation: Remediation?

    init(
        id: String,
        category: DiagnosticCategory,
        dimension: ParityDimension,
        title: String,
        status: CheckStatus,
        detected: String,
        expected: String,
        impact: Impact = .medium,
        summary: String,
        weight: Double = 1,
        evidence: [Evidence] = [],
        remediation: Remediation? = nil
    ) {
        self.id = id
        self.category = category
        self.dimension = dimension
        self.title = title
        self.status = status
        self.detected = detected
        self.expected = expected
        self.impact = impact
        self.summary = summary
        self.weight = weight
        self.evidence = evidence
        self.remediation = remediation
    }
}

/// Risultato di un modulo di scansione.
struct ModuleResult: Codable, Identifiable, Sendable {
    var id: DiagnosticCategory { category }
    let category: DiagnosticCategory
    let checks: [DiagnosticCheck]
    /// Log grezzi del modulo (comandi eseguiti, dump IORegistry…), per il report.
    let rawLogs: [Evidence]
    let startedAt: Date
    let duration: TimeInterval

    var criticalCount: Int { checks.filter { $0.status == .critical }.count }
    var warningCount: Int { checks.filter { $0.status == .warning }.count }
    var okCount: Int { checks.filter { $0.status == .ok }.count }

    /// Stato peggiore tra i controlli del modulo.
    var worstStatus: CheckStatus {
        checks.map(\.status).filter { $0 != .notApplicable }.min { $0.severityRank < $1.severityRank } ?? .notApplicable
    }
}
