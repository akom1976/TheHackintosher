import Foundation

enum CPUVendor: String, Codable, Sendable {
    case intel, amd, apple, unknown

    var label: String {
        switch self {
        case .intel: return "Intel"
        case .amd: return "AMD"
        case .apple: return "Apple"
        case .unknown: return L("Sconosciuto")
        }
    }
}

enum GPUVendor: String, Codable, Sendable {
    case intel, amd, nvidia, apple, unknown

    var label: String {
        switch self {
        case .intel: return "Intel"
        case .amd: return "AMD"
        case .nvidia: return "NVIDIA"
        case .apple: return "Apple"
        case .unknown: return L("Sconosciuto")
        }
    }

    init(pciVendorID: Int?) {
        switch pciVendorID {
        case 0x8086: self = .intel
        case 0x1002: self = .amd
        case 0x10DE: self = .nvidia
        case 0x106B: self = .apple
        default: self = .unknown
        }
    }

    /// Deduce il produttore dal nome commerciale quando l'ID PCI non è disponibile.
    init(name: String) {
        let n = name.lowercased()
        if n.contains("intel") || n.contains("uhd") || n.contains("iris") { self = .intel }
        else if n.contains("amd") || n.contains("radeon") || n.contains("ati ") { self = .amd }
        else if n.contains("nvidia") || n.contains("geforce") || n.contains("quadro") { self = .nvidia }
        else if n.contains("apple") { self = .apple }
        else { self = .unknown }
    }
}

/// Monitor collegato a una GPU.
struct DisplayInfo: Codable, Hashable, Sendable {
    let name: String
    let resolution: String?
    let connection: String?
    let isMain: Bool
    let isInternal: Bool
}

/// GPU rilevata (da system_profiler, IORegistry e Metal).
struct GPUInfo: Codable, Hashable, Identifiable, Sendable {
    var id: String { "\(vendor.rawValue)-\(deviceID.map { String($0, radix: 16) } ?? name)" }
    let name: String
    let vendor: GPUVendor
    let deviceID: Int?
    let isIntegrated: Bool
    /// Famiglia Metal riportata da system_profiler (es. "Metal 3"), `nil` se assente.
    let metalSupport: String?
    let vram: String?
    let displays: [DisplayInfo]
}

/// Fatti di base sul sistema, raccolti una sola volta prima dei moduli
/// e condivisi tra collector e motore di regole.
struct HardwareProfile: Codable, Sendable {
    var modelIdentifier: String = L("Sconosciuto")
    var modelName: String = ""
    var cpuBrand: String = L("Sconosciuto")
    var cpuVendor: CPUVendor = .unknown
    /// Generazione Intel Core (es. 9 per i9-9900K), se deducibile.
    var cpuGeneration: Int? = nil
    var cpuCodename: String? = nil
    var cpuIsMobile: Bool = false
    var physicalCores: Int = 0
    var logicalCores: Int = 0
    var memoryBytes: UInt64 = 0
    var macOSVersion: String = ""
    var macOSBuild: String = ""
    var macOSMajor: Int = 0
    var isLaptop: Bool = false
    /// `true` se sono presenti indizi di Hackintosh (OpenCore/Clover, Lilu, VirtualSMC…).
    var isHackintosh: Bool = false
    /// Es. "OpenCore REL-101-2024-08-05" o "Clover".
    var bootloader: String? = nil
    var gpus: [GPUInfo] = []
    var bootArgs: String = ""

    // Dati sensibili: mascherabili in esportazione.
    var serialNumber: String? = nil
    var hardwareUUID: String? = nil
    var mlb: String? = nil
    var romHex: String? = nil
    var primaryMAC: String? = nil

    var memoryDescription: String {
        memoryBytes > 0 ? "\(memoryBytes / 1_073_741_824) GB" : "—"
    }

    var hasIntelIGPU: Bool { gpus.contains { $0.vendor == .intel } }
    var hasDiscreteGPU: Bool { gpus.contains { !$0.isIntegrated && $0.vendor != .intel } }

    /// Valori sensibili da mascherare nei report.
    var sensitiveValues: [String] {
        [serialNumber, hardwareUUID, mlb, romHex, primaryMAC].compactMap { $0 }.filter { $0.count >= 4 }
    }
}
