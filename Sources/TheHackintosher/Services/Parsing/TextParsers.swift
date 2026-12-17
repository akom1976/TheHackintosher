import Foundation

// MARK: - Regex helper

enum Regex {
    /// Gruppi catturati del primo match (indice 0 = match intero), o `nil`.
    static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: text) else { return "" }
            return String(text[r])
        }
    }

    /// Tutti i match, ciascuno con i propri gruppi.
    static func allMatches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).map { m in
            (0..<m.numberOfRanges).map { i in
                guard let r = Range(m.range(at: i), in: text) else { return "" }
                return String(text[r])
            }
        }
    }
}

// MARK: - Kext

/// Un kext caricato, come riportato da `kmutil showloaded` / `kextstat`.
struct LoadedKext: Codable, Hashable, Sendable {
    /// Indice di caricamento: un valore più basso indica un caricamento precedente.
    let index: Int
    let bundleID: String
    let version: String

    var isApple: Bool { bundleID.hasPrefix("com.apple.") }
}

enum TextParsers {

    /// Analizza l'output di `kmutil showloaded --list-only` o `kextstat`
    /// (stesso formato: `Index Refs Address Size Wired Name (Version) UUID <Linked Against>`).
    static func parseLoadedKexts(_ text: String) -> [LoadedKext] {
        var result: [LoadedKext] = []
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard let g = Regex.firstMatch(#"^\s*(\d+)\s+\d+\s+.*?\s([A-Za-z0-9][A-Za-z0-9.\-_]+)\s+\(([^)]*)\)"#, in: s),
                  let idx = Int(g[1]) else { continue }
            result.append(LoadedKext(index: idx, bundleID: g[2], version: g[3]))
        }
        return result
    }

    // MARK: sysctl / sw_vers

    /// Analizza righe `chiave: valore` (sysctl, sw_vers, csrutil…).
    static func parseKeyValueLines(_ text: String, separator: Character = ":") -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let idx = line.firstIndex(of: separator) else { continue }
            let key = line[..<idx].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    // MARK: SIP / FileVault

    enum SIPState: String, Codable, Sendable {
        case enabled, disabled, custom, unknown
    }

    static func parseCsrutil(_ text: String) -> SIPState {
        let l = text.lowercased()
        if l.contains("custom configuration") || l.contains("unknown (") { return .custom }
        if l.contains("status: enabled") { return .enabled }
        if l.contains("status: disabled") { return .disabled }
        return .unknown
    }

    /// `true` = FileVault attivo, `false` = disattivo, `nil` = sconosciuto.
    static func parseFileVault(_ text: String) -> Bool? {
        let l = text.lowercased()
        if l.contains("filevault is on") { return true }
        if l.contains("filevault is off") { return false }
        return nil
    }

    // MARK: pmset

    /// Impostazioni di `pmset -g` (righe `nome   valore …`).
    static func parsePmsetSettings(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2 else { continue }
            out[String(parts[0])] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    struct PowerAssertions: Sendable {
        /// Contatori system-wide (es. PreventUserIdleSystemSleep → 1).
        var systemWide: [String: Int] = [:]
        /// Righe "pid …" che detengono asserzioni che impediscono lo sleep.
        var sleepBlockers: [String] = []

        var blocksSleep: Bool {
            (systemWide["PreventUserIdleSystemSleep"] ?? 0) > 0 || (systemWide["PreventSystemSleep"] ?? 0) > 0
        }
    }

    static func parseAssertions(_ text: String) -> PowerAssertions {
        var result = PowerAssertions()
        var inSystemWide = false
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Assertion status system-wide") { inSystemWide = true; continue }
            if line.hasPrefix("Listed by owning process") { inSystemWide = false; continue }
            if inSystemWide {
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                if parts.count == 2, let n = Int(parts[1]) { result.systemWide[String(parts[0])] = n }
            } else if line.hasPrefix("pid "),
                      line.contains("PreventUserIdleSystemSleep") || line.contains("PreventSystemSleep") {
                result.sleepBlockers.append(line)
            }
        }
        return result
    }

    /// Motivi di risveglio estratti da `pmset -g log`.
    struct WakeEvent: Hashable, Sendable {
        let isDarkWake: Bool
        /// Es. "XHC1/UserActivity Assertion", "RTC/Maintenance", "EC.LidOpen".
        let reason: String
    }

    static func parseWakeReasons(_ text: String, lastLines: Int = 6000) -> [WakeEvent] {
        let lines = text.split(separator: "\n").suffix(lastLines)
        var events: [WakeEvent] = []
        for line in lines where line.contains("Wake from") || line.contains("DarkWake from") {
            let s = String(line)
            guard let g = Regex.firstMatch(#"due to\s+(.+?)(?:\s+Using\s|\s*$)"#, in: s) else { continue }
            let reason = g[1].trimmingCharacters(in: .whitespaces)
            events.append(WakeEvent(isDarkWake: s.contains("DarkWake"), reason: reason))
        }
        return events
    }

    /// Righe di `pmset -g therm` (es. CPU_Speed_Limit = 100).
    static func parseThermalLimits(_ text: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for m in Regex.allMatches(#"(CPU_\w+_Limit)\s*=\s*(\d+)"#, in: text) {
            if let v = Int(m[2]) { out[m[1]] = v }
        }
        return out
    }

    /// Indirizzo MAC da `ifconfig en0` (riga `ether aa:bb:cc:dd:ee:ff`).
    static func parseMAC(_ ifconfigOutput: String) -> String? {
        Regex.firstMatch(#"ether\s+([0-9a-fA-F:]{17})"#, in: ifconfigOutput)?[1].lowercased()
    }

    /// Nomi dei dispositivi nel piano IOACPIPlane (output testuale di ioreg).
    static func parseACPIDeviceNames(_ text: String) -> Set<String> {
        var names = Set<String>()
        for m in Regex.allMatches(#"\+-o\s+([A-Za-z0-9_]{2,4})(?:@[0-9a-fA-F,]+)?\s+<"#, in: text) {
            names.insert(m[1])
        }
        return names
    }
}

// MARK: - Versioni

/// Versione semantica semplice (es. "1.6.7") per confronti.
struct SimpleVersion: Comparable, Sendable, CustomStringConvertible {
    let components: [Int]

    init?(_ text: String) {
        let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        components = parts
    }

    static func < (lhs: SimpleVersion, rhs: SimpleVersion) -> Bool {
        let n = max(lhs.components.count, rhs.components.count)
        for i in 0..<n {
            let a = i < lhs.components.count ? lhs.components[i] : 0
            let b = i < rhs.components.count ? rhs.components[i] : 0
            if a != b { return a < b }
        }
        return false
    }

    var description: String { components.map(String.init).joined(separator: ".") }
}
