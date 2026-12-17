import Foundation

/// Gravità di un problema o suggerimento nella vista "Problemi e Ottimizzazioni".
enum FindingSeverity: String, Codable, CaseIterable, Identifiable, Sendable {
    case critical
    case warning
    case suggestion

    var id: String { rawValue }

    var label: String {
        switch self {
        case .critical: return L("Critico")
        case .warning: return L("Attenzione")
        case .suggestion: return L("Suggerimento")
        }
    }

    var rank: Int {
        switch self {
        case .critical: return 0
        case .warning: return 1
        case .suggestion: return 2
        }
    }

    /// Converte lo stato di un controllo nella gravità del problema corrispondente.
    init?(status: CheckStatus, impact: Impact) {
        switch status {
        case .critical: self = .critical
        // Stessa etichetta del controllo: l'impatto basso abbassa solo la priorità.
        case .warning: self = .warning
        case .ok, .notApplicable: return nil
        }
    }
}

/// Un problema o un'ottimizzazione da presentare all'utente.
///
/// Può derivare da un singolo controllo oppure da una regola di correlazione
/// che combina più segnali (es. "porte USB non mappate" + "wake da XHC").
struct Finding: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let severity: FindingSeverity
    let category: DiagnosticCategory
    let title: String
    /// Cosa non va, in linguaggio semplice.
    let problem: String
    /// Perché conta su un Mac.
    let whyItMatters: String
    /// Come risolverlo, passo per passo.
    let steps: [String]
    let example: String?
    let risk: String?
    /// Controlli che hanno generato il problema.
    let relatedCheckIDs: [String]
    /// `true` se generato da una regola che correla più segnali.
    let isCorrelated: Bool
    /// Priorità numerica (più alta = più urgente), usata per l'ordinamento.
    let priority: Int
}
