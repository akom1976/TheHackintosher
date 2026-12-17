import Foundation

/// Controller e porte USB dall'IORegistry: limite di 15 porte, tipi di connettore, mappatura.
struct USBCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .usb

    /// Porta USB ricavata dall'IORegistry.
    struct Port: Hashable {
        let name: String
        let className: String
        /// Valore UsbConnector (0 = USB2 tipo A, 3 = USB3 tipo A, 9/10 = Type-C, 255 = interna). `nil` se assente.
        let connector: Int?
        let devices: [String]

        var connectorLabel: String {
            switch connector {
            case 0: return L("USB 2 (tipo A)")
            case 3: return L("USB 3 (tipo A)")
            case 8: return L("Type-C solo USB2")
            case 9: return L("Type-C con switch")
            case 10: return L("Type-C senza switch")
            case 255: return L("Interna")
            case .some(let v): return L("Tipo %@", "\(v)")
            case .none: return L("Non dichiarato")
            }
        }
    }

    struct Controller: Hashable {
        let name: String
        let className: String
        let ports: [Port]
    }

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        let (nodes, result) = await context.ioreg(["-l", "-r", "-c", "AppleUSBXHCI", "-d", "3"])
        let (kexts, _) = await context.loadedKexts()
        let acpiPlane = await context.run(.ioregText(["-p", "IOACPIPlane", "-w0"], timeout: 30))
        m.log(result, label: "ioreg -a -l -r -c AppleUSBXHCI -d 3")

        let controllers: [Controller] = nodes.map { node in
            let ports = node.children
                .filter { $0.className.contains("Port") || $0["UsbConnector"] != nil || $0["port"] != nil }
                .map { portNode in
                    Port(name: portNode.name, className: portNode.className,
                         connector: portNode["UsbConnector"]?.int,
                         devices: portNode.children.map { $0["USB Product Name"]?.string ?? $0.name })
                }
            return Controller(name: node.name, className: node.className, ports: ports)
        }

        let tableText = controllers.map { c in
            "\(c.name) <\(c.className)> — \(c.ports.count) porte\n" + c.ports.map { port in
                "  \(port.name.padding(toLength: 6, withPad: " ", startingAt: 0)) \(port.connectorLabel.padding(toLength: 22, withPad: " ", startingAt: 0)) \(port.devices.isEmpty ? "" : "← " + port.devices.joined(separator: ", "))"
            }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let portEvidence = Evidence(kind: .ioreg, label: L("Controller XHCI e porte"), content: tableText.ifEmpty(L("(nessun controller XHCI)")))

        guard !controllers.isEmpty else {
            m.check("usb.controllers", .usb, title: L("Controller USB"), status: .notApplicable,
                    detected: L("Nessun controller XHCI rilevato"), expected: L("Almeno un controller XHCI"), impact: .low,
                    summary: L("Impossibile leggere i controller USB dall'IORegistry."), evidence: [result.evidence(kind: .ioreg)])
            return m.result()
        }

        // 1. Panoramica.
        let totalPorts = controllers.reduce(0) { $0 + $1.ports.count }
        let usedPorts = controllers.flatMap(\.ports).filter { !$0.devices.isEmpty }.count
        m.check("usb.controllers", .usb, title: L("Controller e porte USB"), status: .ok,
                detected: L("%@ controller, %@ porte esposte, %@ in uso", "\(controllers.count)", "\(totalPorts)", "\(usedPorts)"),
                expected: L("Solo le porte fisicamente presenti"), impact: .low,
                summary: L("Inventario delle porte esposte a macOS per ciascun controller."), weight: 0.5, evidence: [portEvidence])

        // 2. Limite di 15 porte per controller.
        let overLimit = controllers.filter { $0.ports.count > 15 }
        m.check("usb.portLimit", .usb, title: L("Limite di 15 porte per controller"), status: overLimit.isEmpty ? .ok : .critical,
                detected: controllers.map { "\($0.name): \($0.ports.count)" }.joined(separator: ", "),
                expected: L("≤ 15 porte per controller"), impact: .high,
                summary: overLimit.isEmpty
                    ? L("Nessun controller supera il limite di 15 porte imposto da macOS.")
                    : L("Uno o più controller espongono più di 15 porte: è attivo un port-limit patch (XhciPortLimit) che su macOS 11.3+ è instabile e causa perdita di porte, sleep e wake anomali."),
                weight: 2, evidence: [portEvidence],
                fix: usbMapFix)

        // 3. Mappatura.
        let injectAll = kexts.contains { $0.bundleID.lowercased().contains("usbinjectall") }
        let mapKext = kexts.first { kext in
            let id = kext.bundleID.lowercased()
            return ["usbtoolbox", "utbmap", "usbmap", "usbports"].contains { id.contains($0) }
        }
        let undeclared = controllers.flatMap(\.ports).filter { $0.connector == nil }
        let mappingStatus: CheckStatus
        let mappingSummary: String
        if injectAll {
            mappingStatus = .warning
            mappingSummary = L("USBInjectAll inietta tutte le porte possibili invece di quelle reali: nessuna mappa dedicata.")
        } else if !undeclared.isEmpty {
            mappingStatus = .warning
            mappingSummary = L("%@ porte senza UsbConnector dichiarato: probabile assenza di mappa USB (o mappa ACPI incompleta).", "\(undeclared.count)")
        } else {
            mappingStatus = .ok
            mappingSummary = L("Tutte le porte hanno un tipo di connettore dichiarato") + (mapKext != nil ? L(" (mappa %@).", "\(mapKext!.bundleID)") : L(" (mappa codeless o ACPI: i kext di sola injection non compaiono nell'elenco dei kext caricati)."))
        }
        if p.isHackintosh {
            m.check("usb.mapping", .usb, title: L("Mappatura USB"), status: mappingStatus,
                    detected: injectAll ? L("USBInjectAll caricato") : (undeclared.isEmpty ? L("Porte dichiarate") : L("Porte non dichiarate: ") + undeclared.map(\.name).joined(separator: ", ")),
                    expected: L("Mappa USB dedicata (USBToolBox + UTBMap o USBMap)"), impact: .high,
                    summary: mappingSummary, weight: 2, evidence: [portEvidence], fix: usbMapFix)
        }

        // 4. Tipi di connettore incoerenti.
        let wrong = controllers.flatMap(\.ports).filter { port in
            // Porta SuperSpeed (SSxx) dichiarata come USB2 tipo A.
            port.name.hasPrefix("SS") && port.connector == 0
        }
        m.check("usb.connectorTypes", .usb, title: L("Tipi di connettore"), status: wrong.isEmpty ? .ok : .warning,
                detected: wrong.isEmpty ? L("Coerenti") : L("Porte SuperSpeed marcate come USB2: ") + wrong.map(\.name).joined(separator: ", "),
                expected: L("SSxx = USB3 (3) o Type-C (9/10); HSxx companion = stesso tipo della SS"), impact: .medium,
                summary: wrong.isEmpty ? L("Il tipo di connettore dichiarato è coerente con la velocità delle porte.") : L("Alcune porte USB3 sono dichiarate come USB2: velocità ridotte e alimentazione errata."),
                evidence: [portEvidence],
                fix: Remediation(whyItMatters: L("macOS usa il tipo di connettore per velocità, alimentazione e gestione dello sleep delle porte."),
                                 steps: [L("Rigenera la mappa con USBToolBox assegnando il tipo corretto a ciascuna porta."),
                                         L("Le porte HSxx e SSxx dello stesso connettore fisico devono avere lo stesso tipo.")]))

        // 5. USBX (proprietà di alimentazione).
        let hasUSBX = TextParsers.parseACPIDeviceNames(acpiPlane.stdout).contains("USBX")
        if p.isHackintosh {
            m.check("usb.power", .usb, title: L("Alimentazione USB (USBX)"), status: hasUSBX ? .ok : .warning,
                    detected: hasUSBX ? L("USBX presente") : L("USBX assente"), expected: L("Dispositivo USBX con limiti di corrente"), impact: .low,
                    summary: hasUSBX ? L("Le proprietà di alimentazione USB sono definite come su un Mac.") : L("Senza USBX la ricarica rapida di iPhone/iPad e alcuni dispositivi ad alto assorbimento possono non funzionare."),
                    weight: 0.75,
                    evidence: [Evidence(kind: .ioreg, label: "IOACPIPlane", content: hasUSBX ? L("USBX trovato") : L("USBX non trovato"))],
                    fix: Remediation(whyItMatters: L("USBX fornisce a macOS i limiti di corrente per porta usati da ricarica e sleep."),
                                     steps: [L("Genera SSDT-EC-USBX con SSDTTime e aggiungila in ACPI ▸ Add.")]))
        }
        return m.result()
    }

    private var usbMapFix: Remediation {
        Remediation(
            whyItMatters: L("Un Mac reale espone solo le porte fisiche con il tipo corretto. Porte non mappate o oltre il limite causano wake immediato dopo lo sleep, porte che smettono di funzionare e problemi con Bluetooth interno."),
            steps: [L("Avvia Windows o macOS con USBToolBox.kext e l'utility USBToolBox per individuare le porte fisiche."),
                    L("Seleziona solo le porte usate (max 15 per controller) e assegna il tipo corretto, segnando come Interna la porta del Bluetooth."),
                    L("Genera UTBMap.kext, aggiungilo con USBToolBox.kext in EFI/OC/Kexts."),
                    L("Disattiva Kernel ▸ Quirks ▸ XhciPortLimit e rimuovi USBInjectAll.")],
            example: "Kernel ▸ Quirks ▸ XhciPortLimit = false\nKernel ▸ Add: USBToolBox.kext, UTBMap.kext",
            risk: L("Se escludi per errore la porta di tastiera/mouse potresti non poter interagire con il sistema: tieni una EFI di backup.")
        )
    }
}
