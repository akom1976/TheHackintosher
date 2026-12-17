import Foundation

// MARK: - Stato di un controllo

/// Stato semantico di un singolo controllo diagnostico.
enum CheckStatus: String, Codable, CaseIterable, Sendable {
    case ok
    case warning
    case critical
    case notApplicable

    /// Etichetta mostrata in UI e nei report.
    var label: String {
        switch self {
        case .ok: return "OK"
        case .warning: return L("Attenzione")
        case .critical: return L("Critico")
        case .notApplicable: return L("Non applicabile")
        }
    }

    /// Contributo al punteggio della dimensione. `nil` = escluso dal calcolo.
    var scoreFactor: Double? {
        switch self {
        case .ok: return 1.0
        case .warning: return 0.5
        case .critical: return 0.0
        case .notApplicable: return nil
        }
    }

    /// Ordine di gravità (0 = più grave) usato per ordinare liste.
    var severityRank: Int {
        switch self {
        case .critical: return 0
        case .warning: return 1
        case .ok: return 2
        case .notApplicable: return 3
        }
    }
}

// MARK: - Impatto stimato

enum Impact: String, Codable, CaseIterable, Sendable {
    case low, medium, high

    var label: String {
        switch self {
        case .low: return L("Basso")
        case .medium: return L("Medio")
        case .high: return L("Alto")
        }
    }

    /// Moltiplicatore usato nella priorità dei problemi.
    var multiplier: Int {
        switch self {
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        }
    }
}

// MARK: - Aree di diagnostica (moduli)

/// Ogni categoria corrisponde a un modulo di scansione e a una sezione della sidebar.
enum DiagnosticCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case cpuPower
    case graphics
    case kextsBoot
    case usb
    case connectivity
    case storage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("Identità e SMBIOS")
        case .cpuPower: return L("CPU e Power Management")
        case .graphics: return L("Grafica e Accelerazione")
        case .kextsBoot: return L("Kext, Bootloader e ACPI")
        case .usb: return L("Porte USB e Mappatura")
        case .connectivity: return L("Rete, Audio e Sleep")
        case .storage: return L("Storage e I/O")
        }
    }

    /// Nome SF Symbol per sidebar e card.
    var symbol: String {
        switch self {
        case .system: return "desktopcomputer"
        case .cpuPower: return "cpu"
        case .graphics: return "display"
        case .kextsBoot: return "puzzlepiece.extension"
        case .usb: return "cable.connector"
        case .connectivity: return "wifi"
        case .storage: return "internaldrive"
        }
    }

    /// Descrizione della fase mostrata durante la scansione.
    var phaseDescription: String {
        switch self {
        case .system: return L("Lettura SMBIOS, SIP, FileVault e NVRAM")
        case .cpuPower: return L("Analisi CPU, XCPM, temperature e throttling")
        case .graphics: return L("Verifica GPU, Metal, VideoToolbox e display")
        case .kextsBoot: return L("Elenco kext, bootloader e tabelle ACPI")
        case .usb: return L("Ispezione controller e porte USB (IORegistry)")
        case .connectivity: return L("Wi-Fi, Bluetooth, audio, sleep e wake")
        case .storage: return L("Dischi, TRIM e stato SMART")
        }
    }
}

// MARK: - Dimensioni dell'Apple Parity Index

/// Le sei dimensioni che compongono l'Apple Parity Index, con il loro peso.
enum ParityDimension: String, Codable, CaseIterable, Identifiable, Sendable {
    case smbios
    case graphics
    case power
    case usb
    case stability
    case services

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smbios: return L("Coerenza SMBIOS")
        case .graphics: return L("Accelerazione grafica")
        case .power: return L("Power management")
        case .usb: return L("Mappatura USB")
        case .stability: return L("Stabilità")
        case .services: return L("Servizi di sistema")
        }
    }

    /// Peso relativo nel punteggio complessivo (la somma è 1).
    var weight: Double {
        switch self {
        case .smbios: return 0.15
        case .graphics: return 0.20
        case .power: return 0.20
        case .usb: return 0.15
        case .stability: return 0.15
        case .services: return 0.15
        }
    }

    var symbol: String {
        switch self {
        case .smbios: return "person.text.rectangle"
        case .graphics: return "cube.transparent"
        case .power: return "bolt.fill"
        case .usb: return "cable.connector"
        case .stability: return "checkmark.shield"
        case .services: return "icloud"
        }
    }
}

// MARK: - Prova tecnica

/// Una prova tecnica a supporto di un controllo: output di comando, proprietà IORegistry, ecc.
struct Evidence: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case command, ioreg, nvram, kext, api, sysctl, systemProfiler, smc, note

        var label: String {
            switch self {
            case .command: return L("Comando")
            case .ioreg: return "IORegistry"
            case .nvram: return "NVRAM"
            case .kext: return "Kext"
            case .api: return L("API di sistema")
            case .sysctl: return "sysctl"
            case .systemProfiler: return "system_profiler"
            case .smc: return "SMC"
            case .note: return L("Nota")
            }
        }
    }

    var id = UUID()
    let kind: Kind
    let label: String
    let content: String

    init(kind: Kind, label: String, content: String) {
        self.kind = kind
        self.label = label
        self.content = content
    }
}

// MARK: - Rimedio

/// Spiegazione e passi per risolvere un controllo non OK.
struct Remediation: Codable, Hashable, Sendable {
    /// Perché conta su un Mac (prestazioni, consumi, sleep, audio, stabilità…).
    let whyItMatters: String
    /// Passaggi concreti, in ordine.
    let steps: [String]
    /// Esempio di configurazione (config.plist, comando, boot-arg…). Facoltativo.
    var example: String? = nil
    /// Avvertenza sui rischi della modifica suggerita. Facoltativa.
    var risk: String? = nil
}
