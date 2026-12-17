import Foundation

/// Base di conoscenza statica: generazioni CPU, SMBIOS consigliati, supporto macOS,
/// kext noti e GPU problematiche. Fonti: Dortania OpenCore Install Guide e note Apple
/// sul supporto hardware. Va aggiornata a ogni nuova major di macOS.
enum KnowledgeBase {

    // MARK: - CPU

    struct CPUIdentity: Sendable {
        let vendor: CPUVendor
        let generation: Int?
        let codename: String?
        let isMobile: Bool
    }

    /// Deduce produttore, generazione e codename dalla brand string.
    static func identifyCPU(brand: String) -> CPUIdentity {
        let b = brand.lowercased()
        if b.contains("amd") {
            return CPUIdentity(vendor: .amd, generation: nil, codename: b.contains("ryzen") ? "Ryzen (Zen)" : "AMD", isMobile: false)
        }
        if b.contains("apple") {
            return CPUIdentity(vendor: .apple, generation: nil, codename: "Apple Silicon", isMobile: false)
        }
        guard b.contains("intel") else {
            return CPUIdentity(vendor: .unknown, generation: nil, codename: nil, isMobile: false)
        }
        // Core Ultra (Meteor Lake / Arrow Lake): non supportati da macOS.
        if b.contains("ultra") {
            return CPUIdentity(vendor: .intel, generation: 15, codename: "Core Ultra", isMobile: b.contains("h") || b.contains("u"))
        }
        // Es. "i7-9700K", "i9-10900K", "i5-8250U".
        if let g = Regex.firstMatch(#"i[3579]-(\d{4,5})([a-z]*)"#, in: b) {
            let digits = g[1]
            let suffix = g[2]
            let gen = digits.count == 5 ? Int(digits.prefix(2)) : Int(digits.prefix(1))
            let mobile = suffix.contains("u") || suffix.contains("h") || suffix.contains("y") || suffix.contains("g")
            return CPUIdentity(vendor: .intel, generation: gen,
                               codename: gen.map { codename(forGeneration: $0, mobile: mobile, suffix: suffix) },
                               isMobile: mobile)
        }
        if b.contains("xeon") {
            return CPUIdentity(vendor: .intel, generation: nil, codename: "Xeon", isMobile: false)
        }
        return CPUIdentity(vendor: .intel, generation: nil, codename: nil, isMobile: false)
    }

    static func codename(forGeneration gen: Int, mobile: Bool, suffix: String) -> String {
        switch gen {
        case 2: return "Sandy Bridge"
        case 3: return "Ivy Bridge"
        case 4: return "Haswell"
        case 5: return "Broadwell"
        case 6: return "Skylake"
        case 7: return "Kaby Lake"
        case 8, 9: return mobile && gen == 8 && suffix.contains("u") ? "Kaby Lake R / Whiskey Lake" : "Coffee Lake"
        case 10: return mobile && suffix.contains("g") ? "Ice Lake" : "Comet Lake"
        case 11: return mobile ? "Tiger Lake" : "Rocket Lake"
        case 12: return "Alder Lake"
        case 13, 14: return "Raptor Lake"
        default: return L("Intel gen %@", "\(gen)")
        }
    }

    // MARK: - SMBIOS consigliati

    /// SMBIOS consigliati per generazione e form factor (desktop/portatile).
    static func recommendedSMBIOS(generation: Int?, vendor: CPUVendor, laptop: Bool, hasIGPU: Bool, hasDGPU: Bool) -> [String] {
        if vendor == .amd { return ["MacPro7,1", "iMacPro1,1"] }
        guard let gen = generation else { return ["MacPro7,1", "iMacPro1,1", "iMac20,1"] }
        if laptop {
            switch gen {
            case 4: return ["MacBookPro11,1", "MacBookPro11,4"]
            case 5: return ["MacBookPro12,1", "MacBookAir7,2"]
            case 6: return ["MacBookPro13,1", "MacBookPro13,3"]
            case 7: return ["MacBookPro14,1", "MacBookPro14,3"]
            case 8, 9: return ["MacBookPro15,2", "MacBookPro15,4", "MacBookPro15,1"]
            case 10: return ["MacBookPro16,3", "MacBookPro16,1", "MacBookAir9,1", "MacBookPro16,2"]
            default: return ["MacBookPro16,2", "MacBookPro16,3"]
            }
        }
        switch gen {
        case 4: return ["iMac15,1", "iMac14,4"]
        case 5: return ["iMac16,2", "iMac17,1"]
        case 6: return ["iMac17,1"]
        case 7: return hasDGPU ? ["iMac18,3"] : ["iMac18,1"]
        case 8, 9:
            if !hasIGPU { return ["iMacPro1,1", "MacPro7,1"] }
            return hasDGPU ? ["iMac19,1", "iMac19,2"] : ["Macmini8,1", "iMac19,1"]
        case 10:
            if !hasIGPU { return ["iMacPro1,1", "MacPro7,1"] }
            return ["iMac20,1", "iMac20,2"]
        default:
            // Rocket Lake e successive: iGPU non supportata, serve una dGPU AMD.
            return ["MacPro7,1", "iMacPro1,1"]
        }
    }

    /// Modelli che non hanno una iGPU su un Mac reale (l'iGPU attiva è incoerente).
    static func modelHasNoIGPU(_ model: String) -> Bool {
        model.hasPrefix("iMacPro") || model.hasPrefix("MacPro")
    }

    /// Modelli che su un Mac reale usano solo la iGPU.
    static func modelIsIGPUOnly(_ model: String) -> Bool {
        ["Macmini8,1", "iMac18,1", "MacBookAir9,1", "MacBookPro16,2", "MacBookPro16,3", "MacBookPro15,2", "MacBookPro15,4"].contains(model)
    }

    static func modelIsLaptop(_ model: String) -> Bool {
        model.hasPrefix("MacBook")
    }

    /// Identificatori che appartengono solo ad Apple Silicon (incompatibili con x86).
    static func isAppleSiliconModel(_ model: String) -> Bool {
        if model.hasPrefix("Mac1") || model.hasPrefix("Mac2") { return true } // Mac13,1, Mac14,x, Mac15,x…
        if let n = modelNumber(model, prefix: "MacBookPro"), n >= 17 { return true }
        if let n = modelNumber(model, prefix: "MacBookAir"), n >= 10 { return true }
        if let n = modelNumber(model, prefix: "iMac"), n >= 21 { return true }
        if let n = modelNumber(model, prefix: "Macmini"), n >= 9 { return true }
        return false
    }

    private static func modelNumber(_ model: String, prefix: String) -> Int? {
        guard model.hasPrefix(prefix) else { return nil }
        let rest = model.dropFirst(prefix.count)
        // Evita che "iMacPro1,1" venga letto come "iMac" + "Pro1".
        guard let first = rest.first, first.isNumber else { return nil }
        return Int(rest.split(separator: ",").first ?? "")
    }

    // MARK: - Supporto macOS per SMBIOS

    /// Numero minimo di modello supportato per famiglia, per ciascuna major di macOS (solo Intel).
    /// Un modello assente dalla tabella della propria famiglia non è supportato ufficialmente.
    private static let minimumModel: [Int: [String: Int]] = [
        13: ["iMac": 18, "iMacPro": 1, "MacPro": 7, "Macmini": 8, "MacBookPro": 14, "MacBookAir": 8, "MacBook": 10],
        14: ["iMac": 19, "iMacPro": 1, "MacPro": 7, "Macmini": 8, "MacBookPro": 15, "MacBookAir": 8],
        15: ["iMac": 19, "iMacPro": 1, "MacPro": 7, "Macmini": 8, "MacBookPro": 15, "MacBookAir": 9],
        26: ["iMac": 20, "MacPro": 7, "MacBookPro": 16]
    ]

    /// `true`/`false` se noto, `nil` se la major non è in tabella.
    static func isModelSupported(_ model: String, macOSMajor: Int) -> Bool? {
        let table: [String: Int]?
        if let exact = minimumModel[macOSMajor] {
            table = exact
        } else if macOSMajor > 26 {
            // macOS 26 Tahoe è l'ultima versione per Mac Intel.
            return false
        } else {
            table = nil
        }
        guard let table else { return nil }
        // Ordine importante: prefissi più lunghi prima.
        for family in ["iMacPro", "iMac", "MacPro", "Macmini", "MacBookPro", "MacBookAir", "MacBook"] {
            guard let n = modelNumber(model, prefix: family) else { continue }
            guard let min = table[family] else { return false }
            if macOSMajor == 26 && family == "MacBookPro" {
                return ["MacBookPro16,1", "MacBookPro16,2", "MacBookPro16,4"].contains(model)
            }
            return n >= min
        }
        return nil
    }

    // MARK: - GPU

    /// GPU AMD note per non avere driver in macOS (Navi 24, RDNA 3 e successive).
    static let unsupportedAMDDeviceIDs: [Int: String] = [
        0x743F: "Navi 24 (RX 6400/6500 XT)",
        0x744C: "Navi 31 (RX 7900)",
        0x7448: "Navi 31 (Radeon Pro W7900)",
        0x7480: "Navi 33 (RX 7600)",
        0x747E: "Navi 32 (RX 7700/7800)",
        0x7550: "Navi 48 (RX 9070)"
    ]

    /// Framebuffer Intel "headless" (iGPU usata solo per calcolo, senza uscite video).
    static let headlessPlatformIDs: Set<Int> = [
        0x19120001, // Skylake
        0x59120003, // Kaby Lake
        0x3E920003, 0x3E980003, 0x3E910003, // Coffee Lake
        0x9BC80003, 0x9BC50003 // Comet Lake
    ]

    // MARK: - Kext noti

    struct KextDescriptor: Sendable {
        let name: String
        let role: String
        /// Versione minima ragionevolmente recente (sotto: suggerito aggiornamento).
        let minimumVersion: String?
        let matches: @Sendable (String) -> Bool
    }

    static let knownKexts: [KextDescriptor] = [
        .init(name: "Lilu", role: L("Piattaforma di patching per i plugin acidanthera"), minimumVersion: "1.6.0") { $0 == "as.vit9696.Lilu" },
        .init(name: "VirtualSMC", role: L("Emulazione dell'Apple SMC"), minimumVersion: "1.3.0") { $0 == "as.vit9696.VirtualSMC" },
        .init(name: "WhateverGreen", role: L("Patch grafiche (iGPU/AMD, DRM, framebuffer)"), minimumVersion: "1.6.0") { $0 == "as.vit9696.WhateverGreen" },
        .init(name: "AppleALC", role: L("Audio nativo tramite AppleHDA"), minimumVersion: "1.8.0") { $0 == "as.vit9696.AppleALC" },
        .init(name: "SMCProcessor", role: L("Sensori CPU per VirtualSMC"), minimumVersion: nil) { $0 == "as.vit9696.SMCProcessor" },
        .init(name: "SMCSuperIO", role: L("Sensori ventole per VirtualSMC"), minimumVersion: nil) { $0 == "ru.joedm.SMCSuperIO" },
        .init(name: "RestrictEvents", role: L("Correzioni di eventi/servizi di sistema"), minimumVersion: nil) { $0 == "as.vit9696.RestrictEvents" },
        .init(name: "CPUFriend", role: L("Profili energetici CPU personalizzati"), minimumVersion: nil) { $0.lowercased().contains("cpufriend") && !$0.lowercased().contains("dataprovider") },
        .init(name: "NVMeFix", role: L("Power management e compatibilità NVMe"), minimumVersion: nil) { $0.lowercased().contains("nvmefix") },
        .init(name: "AirportItlwm", role: L("Wi-Fi Intel come AirPort nativo"), minimumVersion: nil) { $0 == "com.zxystd.AirportItlwm" },
        .init(name: "itlwm", role: L("Wi-Fi Intel come Ethernet (richiede HeliPort)"), minimumVersion: nil) { $0 == "com.zxystd.itlwm" },
        .init(name: "IntelBluetoothFirmware", role: L("Firmware Bluetooth Intel"), minimumVersion: nil) { $0.lowercased().contains("intelbluetoothfirmware") },
        .init(name: "BlueToolFixup", role: L("Bluetooth di terze parti su macOS 12+"), minimumVersion: nil) { $0.lowercased().contains("bluetoolfixup") },
        .init(name: "IntelMausi", role: L("Ethernet Intel"), minimumVersion: nil) { $0.lowercased().contains("intelmausi") },
        .init(name: "RealtekRTL8111", role: L("Ethernet Realtek 1 GbE"), minimumVersion: nil) { $0.lowercased().contains("rtl8111") },
        .init(name: "LucyRTL8125", role: L("Ethernet Realtek 2.5 GbE"), minimumVersion: nil) { $0.lowercased().contains("rtl8125") },
        .init(name: "USBToolBox", role: L("Mappatura USB"), minimumVersion: nil) { $0.lowercased().contains("usbtoolbox") },
        .init(name: "USBInjectAll", role: L("Iniezione porte USB (obsoleto)"), minimumVersion: nil) { $0.lowercased().contains("usbinjectall") },
        .init(name: "FakeSMC", role: L("Emulazione SMC legacy"), minimumVersion: nil) { $0.lowercased().contains("fakesmc") },
        .init(name: "VoodooHDA", role: L("Audio non nativo (alternativo ad AppleALC)"), minimumVersion: nil) { $0.lowercased().contains("voodoohda") },
        .init(name: "AMDRyzenCPUPowerManagement", role: L("Power management CPU AMD"), minimumVersion: nil) { $0.lowercased().contains("amdryzencpupowermanagement") },
        .init(name: "FeatureUnlock", role: L("Sblocco funzioni (Sidecar, AirPlay to Mac…)"), minimumVersion: nil) { $0.lowercased().contains("featureunlock") },
        .init(name: "CryptexFixup", role: L("Supporto cryptex su CPU senza AVX2"), minimumVersion: nil) { $0.lowercased().contains("cryptexfixup") }
    ]

    static func descriptor(for bundleID: String) -> KextDescriptor? {
        knownKexts.first { $0.matches(bundleID) }
    }

    // MARK: - GUID NVRAM

    static let openCoreGUID = "4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14"
    static let appleBootGUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    static let appleVendorGUID = "94B73556-2197-4702-82A8-3E1337DAFBFB"

    /// GUID di vendor noti: non sono dati sensibili e non vanno mascherati.
    static let publicGUIDs: Set<String> = [openCoreGUID, appleBootGUID, appleVendorGUID,
                                           "8BE4DF61-93CA-11D2-AA0D-00E098032B8C"]

    /// Seriali e UUID segnaposto tipici di BIOS non configurati o guide copiate.
    static let placeholderSerials: Set<String> = ["", "W00000000001", "0123456789", "DEFAULT STRING", "TO BE FILLED BY O.E.M.", "SYSTEM SERIAL NUMBER"]
    static let placeholderUUIDs: Set<String> = ["00000000-0000-0000-0000-000000000000",
                                                "03000200-0400-0500-0006-000700080009",
                                                "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"]
}
