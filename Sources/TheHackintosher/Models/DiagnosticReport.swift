import Foundation

/// Punteggio di una singola dimensione dell'Apple Parity Index.
struct DimensionScore: Codable, Identifiable, Hashable, Sendable {
    var id: ParityDimension { dimension }
    let dimension: ParityDimension
    /// 0–100, `nil` se nessun controllo applicabile.
    let score: Int?
    let okCount: Int
    let warningCount: Int
    let criticalCount: Int
}

/// Apple Parity Index complessivo.
struct ParityScore: Codable, Hashable, Sendable {
    /// 0–100.
    let overall: Int
    let dimensions: [DimensionScore]
    /// Motivi per cui il punteggio è stato limitato (es. assenza di Metal).
    let caps: [String]

    var available: Bool { dimensions.contains { $0.score != nil } }
    var displayValue: String { available ? "\(overall)/100" : L("n/d") }

    var grade: String {
        guard available else { return L("Dati insufficienti per il calcolo") }
        switch overall {
        case 90...: return L("Eccellente — praticamente indistinguibile da un Mac")
        case 75..<90: return L("Buono — piccoli scostamenti da un Mac reale")
        case 55..<75: return L("Discreto — alcune aree da sistemare")
        case 35..<55: return L("Scarso — problemi evidenti di parità")
        default: return L("Critico — configurazione lontana da un Mac reale")
        }
    }

    static let empty = ParityScore(overall: 0, dimensions: [], caps: [])
}

/// Report diagnostico completo, esportabile in Markdown/JSON/TXT.
struct DiagnosticReport: Codable, Sendable {
    let generatedAt: Date
    let appVersion: String
    var simulationID: String? = nil
    var profile: HardwareProfile
    var modules: [ModuleResult]
    var findings: [Finding]
    var score: ParityScore

    var allChecks: [DiagnosticCheck] { modules.flatMap(\.checks) }

    func module(_ category: DiagnosticCategory) -> ModuleResult? {
        modules.first { $0.category == category }
    }
}
