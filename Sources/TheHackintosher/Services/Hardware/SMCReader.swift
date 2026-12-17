import Foundation
import IOKit

/// Lettore minimale (sola lettura) delle chiavi SMC tramite il servizio `AppleSMC`.
///
/// Su un Hackintosh le chiavi sono fornite da VirtualSMC e dai suoi plugin
/// (SMCProcessor per le temperature CPU, SMCSuperIO per le ventole).
/// Il layout delle strutture replica quello del driver Apple (80 byte).
final class SMCReader {

    // MARK: Strutture compatibili con il kernel

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct Version {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct PLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct KeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    /// `padding` compensa il fatto che Swift non arrotonda la size di `KeyInfo` (9 → 12 byte in C).
    private struct ParamStruct {
        var key: UInt32 = 0
        var vers = Version()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                               0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private enum Selector: UInt8 {
        case kernelIndex = 2   // kSMCHandleYPCEvent
        case readBytes = 5     // kSMCReadKey
        case readKeyInfo = 9   // kSMCGetKeyInfo
    }

    private var connection: io_connect_t = 0

    /// Restituisce `nil` se il servizio AppleSMC non è disponibile.
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    /// Converte "TC0P" nel codice a 32 bit usato dall'SMC.
    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func string(fromFourCC code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func call(_ input: inout ParamStruct) -> ParamStruct? {
        var output = ParamStruct()
        var outputSize = MemoryLayout<ParamStruct>.stride
        let result = IOConnectCallStructMethod(connection,
                                               UInt32(Selector.kernelIndex.rawValue),
                                               &input, MemoryLayout<ParamStruct>.stride,
                                               &output, &outputSize)
        guard result == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }

    /// Legge una chiave e restituisce tipo e byte grezzi.
    func readKey(_ key: String) -> (type: String, bytes: [UInt8])? {
        var input = ParamStruct()
        input.key = Self.fourCC(key)
        input.data8 = Selector.readKeyInfo.rawValue
        guard let info = call(&input) else { return nil }

        var readInput = ParamStruct()
        readInput.key = Self.fourCC(key)
        readInput.keyInfo.dataSize = info.keyInfo.dataSize
        readInput.data8 = Selector.readBytes.rawValue
        guard let out = call(&readInput) else { return nil }

        let size = Int(min(info.keyInfo.dataSize, 32))
        let all = withUnsafeBytes(of: out.bytes) { Array($0) }
        return (Self.string(fromFourCC: info.keyInfo.dataType), Array(all.prefix(size)))
    }

    /// Legge un valore numerico (temperature, potenze, giri ventola) decodificando i tipi più comuni.
    func readNumber(_ key: String) -> Double? {
        guard let reading = readKey(key), !reading.bytes.isEmpty else { return nil }
        let b = reading.bytes
        switch reading.type {
        case "sp78" where b.count >= 2:
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256.0
        case "fpe2" where b.count >= 2:
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4.0
        case "flt " where b.count >= 4:
            let raw = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            return Double(Float(bitPattern: raw))
        case "ui8 ":
            return Double(b[0])
        case "ui16" where b.count >= 2:
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32" where b.count >= 4:
            return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        default:
            return nil
        }
    }

    /// Prima chiave leggibile e plausibile tra quelle indicate.
    func firstReading(_ keys: [String], plausible: ClosedRange<Double>) -> (key: String, value: Double)? {
        for k in keys {
            if let v = readNumber(k), plausible.contains(v) { return (k, v) }
        }
        return nil
    }
}

/// Istantanea dei sensori SMC interessanti per la diagnostica.
struct SMCSnapshot: Codable, Sendable {
    var cpuTemperature: Double?
    var cpuTemperatureKey: String?
    var cpuPackagePower: Double?
    var cpuPowerKey: String?
    var fanRPM: [Double] = []
    var available: Bool = false

    static func capture() -> SMCSnapshot {
        guard let smc = SMCReader() else { return SMCSnapshot(available: false) }
        var snap = SMCSnapshot(available: true)
        // Chiavi di temperatura CPU (VirtualSMC/SMCProcessor e Mac reali).
        if let t = smc.firstReading(["TC0P", "TC0D", "TC0E", "TC0F", "TCXC", "TC0H"], plausible: 5...125) {
            snap.cpuTemperature = t.value
            snap.cpuTemperatureKey = t.key
        }
        // Potenza package CPU in watt (SMCProcessor espone PCPC/PCPT su molti sistemi).
        if let p = smc.firstReading(["PCPC", "PCPT", "PC0C", "PCTR"], plausible: 0.1...400) {
            snap.cpuPackagePower = p.value
            snap.cpuPowerKey = p.key
        }
        for i in 0..<4 {
            if let rpm = smc.readNumber("F\(i)Ac"), (1...10_000).contains(rpm) { snap.fanRPM.append(rpm) }
        }
        return snap
    }
}
