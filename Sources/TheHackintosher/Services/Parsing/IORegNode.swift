import Foundation

/// Nodo dell'IORegistry ricostruito dall'output di `ioreg -a` (plist XML).
struct IORegNode: Sendable, Hashable {
    let name: String
    let className: String
    let properties: [String: PValue]
    let children: [IORegNode]

    init(_ value: PValue) {
        var props = value.dict ?? [:]
        name = props["IORegistryEntryName"]?.string ?? "?"
        className = props["IOObjectClass"]?.string ?? "?"
        children = (props["IORegistryEntryChildren"]?.array ?? []).map(IORegNode.init)
        props.removeValue(forKey: "IORegistryEntryChildren")
        properties = props
    }

    /// `ioreg -a -r …` restituisce un array di radici; senza `-r` un singolo dizionario.
    static func parseArchive(_ text: String) -> [IORegNode] {
        guard let root = PValue.fromPlist(text) else { return [] }
        switch root {
        case .array(let items): return items.map(IORegNode.init)
        case .dict: return [IORegNode(root)]
        default: return []
        }
    }

    subscript(key: String) -> PValue? { properties[key] }

    /// Tutti i nodi del sotto-albero (incluso questo), in profondità.
    var flattened: [IORegNode] {
        [self] + children.flatMap(\.flattened)
    }

    /// Discendenti la cui classe contiene una delle stringhe indicate.
    func descendants(classContaining needles: [String]) -> [IORegNode] {
        flattened.filter { node in needles.contains { node.className.contains($0) } }
    }

    /// Descrizione compatta delle proprietà, per le prove tecniche.
    func propertySummary(keys: [String]) -> String {
        var lines = ["\(name) <class \(className)>"]
        for k in keys {
            if let v = properties[k], let s = v.string { lines.append("  \"\(k)\" = \(s)") }
        }
        return lines.joined(separator: "\n")
    }
}

/// Un dispositivo PCI letto da `ioreg -a -l -r -c IOPCIDevice`.
struct PCIDeviceInfo: Sendable, Hashable {
    let name: String
    let vendorID: Int?
    let deviceID: Int?
    /// Codice classe PCI (es. 0x030000 = VGA, 0x040300 = audio HDA).
    let classCode: Int?
    let properties: [String: PValue]

    init(node: IORegNode) {
        name = node.name
        vendorID = node["vendor-id"]?.int
        deviceID = node["device-id"]?.int
        classCode = node["class-code"]?.int
        properties = node.properties
    }

    var isDisplayController: Bool { ((classCode ?? 0) >> 16) == 0x03 }
    var isAudioController: Bool { ((classCode ?? 0) >> 8) == 0x0403 }

    var idDescription: String {
        let v = vendorID.map { String(format: "0x%04X", $0 & 0xFFFF) } ?? "?"
        let d = deviceID.map { String(format: "0x%04X", $0 & 0xFFFF) } ?? "?"
        return "\(v):\(d)"
    }
}
