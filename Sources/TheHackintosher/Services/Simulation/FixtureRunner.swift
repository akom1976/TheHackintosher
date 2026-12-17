import Foundation

/// Esecutore di comandi simulato: restituisce output registrati invece di eseguire processi.
///
/// Serve a verificare il comportamento dell'app su configurazioni hardware che non si
/// hanno a disposizione (CPU AMD, GPU NVIDIA, portatili, Mac reali) e alimenta la modalità demo.
/// Un comando senza output registrato fallisce come se non fosse disponibile sul sistema,
/// così si verifica anche la resilienza ai dati mancanti.
struct FixtureRunner: CommandRunning {
    /// Chiave (vedi `key(for:)`) → stdout simulato.
    let outputs: [String: String]
    var scenarioID: String = "personalizzato"

    /// Chiave stabile e leggibile per un comando, indipendente dai flag secondari:
    /// `sysctl`, `system_profiler SPDisplaysDataType`, `ioreg AppleUSBXHCI`, `ioreg IOACPIPlane`, `pmset -g log`…
    static func key(for command: SystemCommand) -> String {
        let name = (command.executable as NSString).lastPathComponent
        let args = command.arguments
        switch name {
        case "system_profiler":
            return "system_profiler " + (args.last ?? "")
        case "ioreg":
            if let i = args.firstIndex(of: "-c"), i + 1 < args.count { return "ioreg " + args[i + 1] }
            if let i = args.firstIndex(of: "-p"), i + 1 < args.count { return "ioreg " + args[i + 1] }
            return "ioreg"
        case "pmset", "ifconfig":
            return ([name] + args).joined(separator: " ")
        default:
            return name
        }
    }

    func run(_ command: SystemCommand) async -> CommandResult {
        if let out = outputs[Self.key(for: command)] {
            return CommandResult(command: command, exitCode: 0, stdout: out, stderr: "",
                                 duration: 0.01, timedOut: false, launchError: nil)
        }
        return CommandResult(command: command, exitCode: -1, stdout: "", stderr: "",
                             duration: 0, timedOut: false,
                             launchError: "dato non presente nello scenario simulato")
    }
}

/// Utilità per costruire output realistici (JSON di system_profiler, plist di ioreg/nvram…).
enum FixtureFormat {
    static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func plist(_ object: Any) -> String {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Intero a 32 bit little-endian, come le proprietà `vendor-id`, `layout-id`, `AAPL,ig-platform-id`.
    static func le32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    /// Nodo IORegistry nel formato di `ioreg -a`.
    static func node(_ name: String, _ className: String, _ properties: [String: Any] = [:], children: [[String: Any]] = []) -> [String: Any] {
        var n = properties
        n["IORegistryEntryName"] = name
        n["IOObjectClass"] = className
        if !children.isEmpty { n["IORegistryEntryChildren"] = children }
        return n
    }

    /// Intestazione ACPI di 36 byte con firma e OEM Table ID (byte 16..<24).
    static func acpiTable(signature: String, oemTableID: String) -> Data {
        var bytes = [UInt8](repeating: 0, count: 36)
        for (i, b) in signature.utf8.prefix(4).enumerated() { bytes[i] = b }
        for (i, b) in "ACDT  ".utf8.prefix(6).enumerated() { bytes[10 + i] = b }
        let id = Array(oemTableID.utf8.prefix(8))
        for i in 0..<8 { bytes[16 + i] = i < id.count ? id[i] : 0x20 }
        return Data(bytes)
    }

    /// Output di `kmutil showloaded --list-only` per i kext indicati (in ordine di caricamento).
    static func kmutil(_ kexts: [(id: String, version: String)]) -> String {
        var lines = ["Index Refs Address            Size       Wired      Name (Version) UUID <Linked Against>"]
        for (i, k) in kexts.enumerated() {
            lines.append(String(format: "  %3d    1 0xffffff7f9a%06x 0x5000     0x5000     %@ (%@) 6A0F1C3E-1111-2222-3333-%012d <8 6 5 3 2 1>",
                                i + 1, i * 4096, k.id, k.version, i))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Output testuale del piano IOACPIPlane con i dispositivi indicati.
    static func acpiPlane(_ names: [String]) -> String {
        var lines = ["+-o / <class IORegistryEntry, id 0x100000100, retain 12>",
                     "  +-o _SB  <class IOACPIPlatformDevice, id 0x10000010a, retain 8>"]
        for (i, n) in names.enumerated() {
            lines.append("    | +-o \(n)  <class IOACPIPlatformDevice, id 0x1000001\(String(format: "%02x", i)), registered, matched, active, busy 0 (0 ms), retain 7>")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Data OpenCore "REL-XYZ-AAAA-MM-GG" di circa `monthsAgo` mesi fa (scenari che non invecchiano).
    static func openCoreVersion(_ version: String, monthsAgo: Int) -> String {
        let date = Calendar.current.date(byAdding: .month, value: -monthsAgo, to: Date()) ?? Date()
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "REL-%@-%04d-%02d-%02d", version, c.year ?? 2026, c.month ?? 1, min(c.day ?? 1, 28))
    }
}
