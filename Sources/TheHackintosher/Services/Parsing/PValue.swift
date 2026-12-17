import Foundation

/// Valore generico, `Sendable`, che rappresenta sia JSON (system_profiler -json)
/// sia property list (ioreg -a, nvram -xp). Evita di far circolare `[String: Any]`
/// tra actor e task concorrenti.
indirect enum PValue: Sendable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case data(Data)
    case date(Date)
    case array([PValue])
    case dict([String: PValue])
    case null

    /// Converte un oggetto Foundation (da JSONSerialization o PropertyListSerialization).
    init(any value: Any?) {
        guard let value else { self = .null; return }
        switch value {
        case let v as String:
            self = .string(v)
        case let v as NSNumber:
            if CFGetTypeID(v) == CFBooleanGetTypeID() {
                self = .bool(v.boolValue)
            } else {
                self = .number(v.doubleValue)
            }
        case let v as Data:
            self = .data(v)
        case let v as Date:
            self = .date(v)
        case let v as [Any]:
            self = .array(v.map { PValue(any: $0) })
        case let v as [String: Any]:
            self = .dict(v.mapValues { PValue(any: $0) })
        case is NSNull:
            self = .null
        default:
            self = .string(String(describing: value))
        }
    }

    // MARK: Parsing

    static func fromJSON(_ text: String) -> PValue? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else { return nil }
        return PValue(any: obj)
    }

    static func fromPlist(_ text: String) -> PValue? {
        guard let data = text.data(using: .utf8),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else { return nil }
        return PValue(any: obj)
    }

    // MARK: Accesso

    subscript(key: String) -> PValue? {
        if case .dict(let d) = self { return d[key] }
        return nil
    }

    /// Primo valore non nullo tra più chiavi alternative (utile perché le chiavi
    /// di system_profiler cambiano tra versioni di macOS).
    func first(_ keys: String...) -> PValue? {
        for k in keys { if let v = self[k], v != .null { return v } }
        return nil
    }

    var dict: [String: PValue]? {
        if case .dict(let d) = self { return d }
        return nil
    }

    var array: [PValue] {
        if case .array(let a) = self { return a }
        return []
    }

    /// Rappresentazione testuale: stringhe, numeri e dati stampabili.
    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n):
            return n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "Yes" : "No"
        case .data(let d):
            // Molte proprietà IORegistry sono stringhe C terminate da NUL.
            let trimmed = d.prefix { $0 != 0 }
            if !trimmed.isEmpty, trimmed.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
                return String(decoding: trimmed, as: UTF8.self)
            }
            return d.hexString
        case .date(let date): return ISO8601DateFormatter().string(from: date)
        default: return nil
        }
    }

    var int: Int? {
        switch self {
        case .number(let n):
            guard n.isFinite, abs(n) < 9e18 else { return nil }
            return Int(n.rounded())
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("0x") || t.hasPrefix("0X") { return Int(t.dropFirst(2), radix: 16) }
            return Int(t)
        case .data(let d): return d.littleEndianInt
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            let l = s.lowercased()
            if ["yes", "true", "1", "spairport_status_connected", "attrib_on", "spaudio_yes"].contains(l) { return true }
            if ["no", "false", "0", "attrib_off"].contains(l) { return false }
            return nil
        default: return nil
        }
    }

    var data: Data? {
        if case .data(let d) = self { return d }
        return nil
    }
}

extension Data {
    /// Esadecimale minuscolo senza separatori.
    var hexString: String { map { String(format: "%02x", $0) }.joined() }

    /// Interpreta fino a 8 byte come intero little-endian (formato delle proprietà IORegistry).
    var littleEndianInt: Int? {
        guard !isEmpty, count <= 8 else { return nil }
        var value: UInt64 = 0
        for (i, byte) in enumerated() { value |= UInt64(byte) << (8 * UInt64(i)) }
        return Int(truncatingIfNeeded: value)
    }
}

/// Rende leggibili i valori "enum" di system_profiler (es. `spdisplays_displayport` → `displayport`).
func prettySystemProfilerValue(_ raw: String) -> String {
    var s = raw
    for prefix in ["spdisplays_", "sppci_", "spairport_", "spnvme_", "spsata_", "spaudio_", "coreaudio_", "attrib_", "spusb_"] {
        if s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)) }
    }
    return s.replacingOccurrences(of: "_", with: " ")
}
