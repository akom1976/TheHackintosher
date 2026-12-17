import Foundation

/// Rete (en0, Wi-Fi, Bluetooth, Continuity), audio e sleep/wake.
struct ConnectivityCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .connectivity

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        async let ethTask = context.ioreg(["-l", "-r", "-c", "IOEthernetInterface", "-d", "1"])
        async let wifiTask = context.systemProfiler("SPAirPortDataType")
        async let btTask = context.systemProfiler("SPBluetoothDataType")
        async let audioTask = context.systemProfiler("SPAudioDataType")
        let (ethernet, ethResult) = await ethTask
        let (wifi, wifiResult) = await wifiTask
        let (bt, btResult) = await btTask
        let (audio, audioResult) = await audioTask
        let (kexts, _) = await context.loadedKexts()
        let (pci, _) = await context.pciDevices()
        let assertions = await context.run(.pmsetAssertions)
        let settings = await context.run(.pmsetSettings)
        let log = await context.run(.pmsetLog)
        [ethResult, wifiResult, btResult, audioResult, assertions, settings].forEach { m.log($0) }
        m.log(log, label: L("pmset -g log (ultime righe)"))

        checkNetwork(m, p, ethernet: ethernet, ethResult: ethResult)
        let wifiVendor = checkWiFi(m, p, items: wifi, result: wifiResult, kexts: kexts)
        let btVendor = checkBluetooth(m, p, items: bt, result: btResult)
        checkContinuity(m, p, wifiVendor: wifiVendor, btVendor: btVendor)
        checkAudio(m, p, items: audio, result: audioResult, kexts: kexts, pci: pci)
        checkSleep(m, p, assertions: assertions, settings: settings, log: log)
        return m.result()
    }

    // MARK: - Rete

    private func checkNetwork(_ m: ModuleBuilder, _ p: HardwareProfile, ethernet: [IORegNode], ethResult: CommandResult) {
        let interfaces = ethernet.map { node -> (bsd: String, builtin: Bool, primary: Bool) in
            (node["BSD Name"]?.string ?? node.name,
             node["IOBuiltin"]?.bool ?? false,
             node["IOPrimaryInterface"]?.bool ?? false)
        }.sorted { $0.bsd < $1.bsd }
        let en0 = interfaces.first { $0.bsd == "en0" }
        let ev = Evidence(kind: .ioreg, label: "IOEthernetInterface (BSD Name · IOBuiltin · IOPrimaryInterface)",
                          content: interfaces.map { "\($0.bsd)\tbuiltin=\($0.builtin)\tprimary=\($0.primary)" }.joined(separator: "\n").ifEmpty(L("(nessuna interfaccia)")))
        // Se l'IORegistry non è leggibile non si può concludere che en0 manchi.
        let readable = ethResult.succeeded && !ethernet.isEmpty &&
            (en0 == nil || ethernet.contains { ($0["BSD Name"]?.string ?? $0.name) == "en0" && $0["IOBuiltin"]?.bool != nil })
        let status: CheckStatus = en0?.builtin == true ? .ok : .critical
        m.check("net.en0Builtin", .services, available: readable, title: L("Interfaccia en0 integrata (servizi Apple)"), status: status,
                detected: en0.map { L("en0 presente, IOBuiltin = %@", "\($0.builtin ? L("Sì") : L("No"))") } ?? L("en0 assente"),
                expected: L("en0 presente e marcata come integrata (IOBuiltin = Yes)"), impact: .high,
                summary: status == .ok
                    ? L("en0 è un'interfaccia integrata: requisito per App Store, iCloud e iMessage soddisfatto.")
                    : L("en0 manca o non è marcata come integrata: App Store, iCloud, iMessage e FaceTime possono rifiutare l'accesso."),
                weight: 2, evidence: [ev],
                fix: Remediation(
                    whyItMatters: L("I servizi Apple verificano che en0 sia una scheda di rete integrata, come su ogni Mac."),
                    steps: [L("Assicurati che la scheda Ethernet o Wi-Fi principale abbia il proprio kext e sia en0."),
                            L("Se en0 non è integrata, aggiungi la proprietà built-in alla scheda in DeviceProperties o usa SSDT-RMNE come ultima risorsa."),
                            L("Se le interfacce sono numerate male: elimina /Library/Preferences/SystemConfiguration/NetworkInterfaces.plist e riavvia.")],
                    example: "DeviceProperties ▸ PciRoot(0x0)/Pci(0x1F,0x6)\n  built-in = <01>",
                    risk: L("Eliminare NetworkInterfaces.plist azzera la configurazione di rete: annota prima le impostazioni manuali.")
                ))
    }

    /// Restituisce il produttore della scheda Wi-Fi (per il controllo Continuity).
    private func checkWiFi(_ m: ModuleBuilder, _ p: HardwareProfile, items: [PValue], result: CommandResult, kexts: [LoadedKext]) -> String? {
        let interfaces = items.flatMap { $0["spairport_airport_interfaces"]?.array ?? [] }
        guard let iface = interfaces.first(where: { $0["spairport_wireless_card_type"] != nil }) ?? interfaces.first else {
            let itlwm = kexts.contains { $0.bundleID == "com.zxystd.itlwm" }
            m.check("net.wifi", .services, title: "Wi-Fi", status: itlwm ? .warning : .notApplicable,
                    detected: itlwm ? L("Wi-Fi Intel tramite itlwm (vista come Ethernet)") : L("Nessuna scheda Wi-Fi"),
                    expected: L("Scheda Wi-Fi nativa (Broadcom/Apple)"), impact: .medium,
                    summary: itlwm ? L("itlwm funziona tramite HeliPort: niente Wi-Fi di sistema, AirDrop o Handoff.") : L("Nessuna scheda Wi-Fi rilevata."),
                    evidence: [result.evidence(kind: .systemProfiler)],
                    fix: Remediation(whyItMatters: L("Le funzioni Continuity richiedono una scheda Wi-Fi gestita da macOS come AirPort."),
                                     steps: [L("Passa ad AirportItlwm (supporto nativo di base) o a una scheda Broadcom compatibile (es. BCM94360NG).")]))
            return itlwm ? "intel" : nil
        }
        let cardType = iface["spairport_wireless_card_type"]?.string ?? L("Sconosciuta")
        let firmware = iface["spairport_wireless_firmware_version"]?.string ?? "—"
        let statusInfo = iface["spairport_status_information"]?.string.map(prettySystemProfilerValue) ?? "—"
        let lower = (cardType + " " + firmware).lowercased()
        let vendor: String
        if lower.contains("0x14e4") || lower.contains("broadcom") || lower.contains("bcm") { vendor = "broadcom" }
        else if lower.contains("0x8086") || lower.contains("itlwm") || lower.contains("intel") { vendor = "intel" }
        else { vendor = "other" }

        m.check("net.wifi", .services, title: "Wi-Fi", status: vendor == "broadcom" ? .ok : .warning,
                detected: L("%@ · firmware %@ · %@", "\(cardType)", "\(firmware)", "\(statusInfo)"),
                expected: L("Scheda Broadcom/Apple nativa"), impact: .medium,
                summary: vendor == "broadcom"
                    ? L("Scheda Wi-Fi nativa: funzioni equivalenti a un Mac reale.")
                    : L("Scheda non nativa: Wi-Fi funzionante tramite kext, ma AirDrop, Handoff e Sidecar wireless sono limitati o assenti."),
                evidence: [result.evidence(kind: .systemProfiler, maxLength: 6000)],
                fix: Remediation(whyItMatters: L("Su un Mac Wi-Fi e Bluetooth Broadcom abilitano AirDrop, Handoff, Universal Clipboard, Sidecar e Apple Watch Unlock."),
                                 steps: [L("Valuta una scheda Broadcom supportata (es. BCM94360NG M.2 o BCM94360CD con adattatore PCIe)."),
                                         L("Con schede Intel usa AirportItlwm aggiornato per la tua versione di macOS.")]))
        return vendor
    }

    private func checkBluetooth(_ m: ModuleBuilder, _ p: HardwareProfile, items: [PValue], result: CommandResult) -> String? {
        guard let controller = items.first?["controller_properties"] ?? items.first?["local_device_title"] else {
            m.check("net.bluetooth", .services, title: "Bluetooth", status: .notApplicable,
                    detected: L("Nessun controller Bluetooth"), expected: L("Controller Bluetooth attivo"), impact: .low,
                    summary: L("Nessun controller Bluetooth rilevato."), evidence: [result.evidence(kind: .systemProfiler)])
            return nil
        }
        let chipset = controller.first("controller_chipset", "general_chipset")?.string ?? "—"
        let vendorID = controller.first("controller_vendorID", "general_vendorID")?.string ?? "—"
        let state = controller.first("controller_state", "general_power")?.string.map(prettySystemProfilerValue) ?? "—"
        let transport = controller.first("controller_transport", "general_transport")?.string ?? "—"
        let lower = (chipset + " " + vendorID).lowercased()
        let vendor = lower.contains("intel") || lower.contains("0x8087") ? "intel" : (lower.contains("bcm") || lower.contains("broadcom") || lower.contains("apple") || lower.contains("0x004c") ? "broadcom" : "other")
        let on = state.lowercased().contains("on")
        m.check("net.bluetooth", .services, title: "Bluetooth",
                status: !on ? .warning : (vendor == "broadcom" ? .ok : .warning),
                detected: L("%@ · vendor %@ · %@ · %@", "\(chipset)", "\(vendorID)", "\(transport)", "\(state)"),
                expected: L("Controller Broadcom/Apple attivo"), impact: .medium,
                summary: !on ? L("Il controller Bluetooth è spento o non inizializzato.")
                    : (vendor == "broadcom" ? L("Controller Bluetooth nativo attivo.") : L("Controller Bluetooth non nativo: funziona per periferiche, ma Continuity è limitata.")),
                evidence: [result.evidence(kind: .systemProfiler, maxLength: 6000)],
                fix: Remediation(whyItMatters: L("Il Bluetooth nativo è necessario per Handoff, AirDrop e Apple Watch Unlock."),
                                 steps: [L("Con Bluetooth Intel usa IntelBluetoothFirmware + BlueToolFixup aggiornati."),
                                         L("Verifica che la porta USB interna del Bluetooth sia inclusa e marcata Interna nella mappa USB.")]))
        return vendor
    }

    private func checkContinuity(_ m: ModuleBuilder, _ p: HardwareProfile, wifiVendor: String?, btVendor: String?) {
        let full = wifiVendor == "broadcom" && btVendor == "broadcom"
        let none = wifiVendor == nil && btVendor == nil
        m.check("net.continuity", .services, title: L("Continuity (AirDrop, Handoff, Universal Clipboard)"),
                status: none ? .notApplicable : (full ? .ok : .warning),
                detected: L("Wi-Fi: %@ · Bluetooth: %@", "\(wifiVendor ?? L("assente"))", "\(btVendor ?? L("assente"))"),
                expected: L("Wi-Fi e Bluetooth Broadcom/Apple"), impact: .medium,
                summary: full ? L("L'hardware supporta Continuity come un Mac reale (stima basata sui chip).") : L("Con questo hardware AirDrop, Handoff e Universal Clipboard sono limitati o non disponibili (stima basata sui chip)."),
                evidence: [Evidence(kind: .note, label: "Deduzione", content: L("Continuity richiede Wi-Fi e Bluetooth Broadcom/Apple gestiti in modo nativo."))],
                fix: Remediation(whyItMatters: L("Continuity è una delle esperienze distintive dell'ecosistema Mac."),
                                 steps: [L("Usa una scheda combo Broadcom (Wi-Fi + Bluetooth) supportata nativamente.")]))
    }

    // MARK: - Audio

    private func checkAudio(_ m: ModuleBuilder, _ p: HardwareProfile, items: [PValue], result: CommandResult, kexts: [LoadedKext], pci: [PCIDeviceInfo]) {
        let devices = items.flatMap { $0["_items"]?.array ?? [] }
        let builtin = devices.filter { ($0["coreaudio_device_transport"]?.string ?? "").contains("builtin") }
        let outputs = builtin.filter { ($0["coreaudio_device_output"]?.int ?? 0) > 0 }
        let inputs = builtin.filter { ($0["coreaudio_device_input"]?.int ?? 0) > 0 }
        let alc = kexts.first { $0.bundleID == "as.vit9696.AppleALC" }
        let voodoo = kexts.contains { $0.bundleID.lowercased().contains("voodoohda") }
        let hda = pci.first { $0.isAudioController }
        let layout = hda?.properties["layout-id"]?.int ?? hda?.properties["alc-layout-id"]?.int
        let alcidArg = Regex.firstMatch(#"alcid=(\d+)"#, in: p.bootArgs)?[1]

        let status: CheckStatus
        if outputs.isEmpty { status = hda == nil ? .notApplicable : .critical }
        else if voodoo { status = .warning }
        else { status = .ok }
        let detail = devices.map { d in
            "\(d["_name"]?.string ?? "?") · \(prettySystemProfilerValue(d["coreaudio_device_transport"]?.string ?? "?")) · out \(d["coreaudio_device_output"]?.int ?? 0) / in \(d["coreaudio_device_input"]?.int ?? 0)"
        }.joined(separator: "\n")

        m.check("audio.devices", .services, available: result.succeeded && !items.isEmpty, title: L("Audio integrato"), status: status,
                detected: L("Uscite integrate: %@ · Ingressi integrati: %@ · driver: %@", "\(outputs.count)", "\(inputs.count)", "\(alc != nil ? "AppleALC \(alc!.version)" : (voodoo ? "VoodooHDA" : L("nessun kext audio")))"),
                expected: L("Uscite e ingressi integrati tramite AppleHDA + AppleALC"), impact: .medium,
                summary: status == .ok ? L("L'audio integrato funziona tramite AppleHDA, come su un Mac reale.")
                    : (outputs.isEmpty ? L("Nessuna uscita audio integrata: AppleALC non è caricato o il layout-id non è corretto.")
                       : L("VoodooHDA è un driver non nativo: qualità e consumi inferiori ad AppleHDA.")),
                evidence: [result.evidence(kind: .systemProfiler, maxLength: 6000),
                           Evidence(kind: .note, label: L("Dispositivi audio"), content: detail.ifEmpty(L("(nessuno)")))],
                fix: Remediation(whyItMatters: L("Con AppleHDA l'audio si comporta come su un Mac: rilevamento jack, gestione energetica, latenza bassa."),
                                 steps: [L("Aggiungi AppleALC.kext (dopo Lilu)."),
                                         L("Trova i layout-id supportati dal tuo codec nella pagina Supported Codecs di AppleALC e provali uno alla volta con alcid=N."),
                                         L("Quando trovi quello giusto, imposta layout-id in DeviceProperties e rimuovi alcid dai boot-args.")],
                                 example: "DeviceProperties ▸ PciRoot(0x0)/Pci(0x1F,0x3)\n  layout-id = <01000000>   // layout 1"))

        if hda != nil {
            let layoutText = layout.map(String.init) ?? alcidArg ?? L("non impostato")
            m.check("audio.layout", .services, title: L("Layout-id audio"),
                    status: alc == nil ? .notApplicable : (layout == nil && alcidArg == nil ? .warning : .ok),
                    detected: L("layout-id: %@%@", "\(layoutText)", "\(alcidArg != nil ? L(" (da boot-arg alcid)") : "")"),
                    expected: L("layout-id impostato in DeviceProperties"), impact: .low,
                    summary: layout == nil && alcidArg == nil ? L("Nessun layout-id: AppleALC usa il valore predefinito, che spesso non corrisponde al codec.") : L("Layout-id impostato."),
                    weight: 0.5,
                    evidence: [Evidence(kind: .ioreg, label: "IOPCIDevice \(hda!.name) \(hda!.idDescription)", content: "layout-id = \(layout.map(String.init) ?? L("(assente)"))")],
                    fix: Remediation(whyItMatters: L("Il layout-id descrive come sono collegati i pin del codec (uscite, microfono, jack)."),
                                     steps: [L("Imposta layout-id in DeviceProperties per il controller HDEF.")]))
        }
    }

    // MARK: - Sleep e wake

    private func checkSleep(_ m: ModuleBuilder, _ p: HardwareProfile, assertions: CommandResult, settings: CommandResult, log: CommandResult) {
        // Asserzioni attive.
        let a = TextParsers.parseAssertions(assertions.stdout)
        let counters = ["PreventUserIdleSystemSleep", "PreventSystemSleep"]
        let assertionsKnown = assertions.succeeded && (a.blocksSleep || counters.allSatisfy { a.systemWide[$0] != nil })
        let blockers = a.sleepBlockers.filter { !$0.contains("coreaudiod") || a.sleepBlockers.count == 1 }
        m.check("sleep.assertions", .power, available: assertionsKnown, title: L("Asserzioni che bloccano lo sleep"),
                status: !assertions.hasOutput ? .notApplicable : (a.blocksSleep ? .warning : .ok),
                detected: a.blocksSleep ? (a.sleepBlockers.count == 1 ? L("1 asserzione attiva") : L("%@ asserzioni attive", "\(a.sleepBlockers.count)")) : L("Nessuna asserzione di blocco"),
                expected: L("Nessuna asserzione persistente a sistema inattivo"), impact: .medium,
                summary: a.blocksSleep
                    ? L("Al momento della scansione ci sono processi che impediscono lo sleep: ") + (blockers.isEmpty ? a.sleepBlockers : blockers).prefix(3).joined(separator: " | ")
                    : L("Nessun processo impedisce lo sleep."),
                evidence: [assertions.evidence()],
                fix: Remediation(whyItMatters: L("Un Mac va in stop dopo il tempo impostato. Asserzioni persistenti (servizi audio, condivisioni, app) tengono il sistema sveglio e aumentano i consumi."),
                                 steps: [L("Identifica il processo dal PID con `ps -p <pid>` e chiudi o configura l'app."),
                                         L("Se il blocco è di coreaudiod senza audio in riproduzione, verifica AppleALC e le uscite HDMI/DisplayPort della GPU."),
                                         L("Disattiva Condivisione schermo/file e «Riattiva per l'accesso alla rete» se non ti servono.")]))

        // Motivi di risveglio.
        let wakes = TextParsers.parseWakeReasons(log.stdout)
        let counted = Dictionary(grouping: wakes, by: { $0.reason }).mapValues(\.count).sorted { $0.value > $1.value }
        let suspicious = wakes.filter { w in
            let r = w.reason.uppercased()
            return !w.isDarkWake && (r.contains("XHC") || r.contains("GPE") || r.contains("UNKNOWN") || r.contains("RTC/ALARM") || r.contains("PCI"))
        }
        let ratio = wakes.isEmpty ? 0 : Double(suspicious.count) / Double(wakes.count)
        let wakeStatus: CheckStatus = !log.hasOutput ? .notApplicable : (wakes.isEmpty ? .ok : (ratio > 0.5 ? .critical : (ratio > 0.2 ? .warning : .ok)))
        m.check("sleep.wakeReasons", .power, available: log.succeeded && !wakes.isEmpty, title: L("Cause di risveglio"),
                status: wakeStatus,
                detected: counted.isEmpty ? L("Nessun risveglio registrato") : counted.prefix(6).map { "\($0.key) ×\($0.value)" }.joined(separator: ", "),
                expected: L("Risvegli da tastiera/mouse/tasto power (UserActivity, PWRB, EC.LidOpen)"), impact: .high,
                summary: wakeStatus == .ok
                    ? L("I risvegli registrati hanno cause normali.")
                    : L("%@ risvegli su %@ hanno cause anomale (USB/XHC, GPE, sconosciute): tipico di mappa USB incompleta o di dispositivi che generano eventi ACPI.", "\(suspicious.count)", "\(wakes.count)"),
                weight: 1.5,
                evidence: [Evidence(kind: .command, label: L("pmset -g log (righe Wake/DarkWake)"),
                                    content: wakes.suffix(40).map { "\($0.isDarkWake ? "DarkWake" : "Wake") due to \($0.reason)" }.joined(separator: "\n").ifEmpty(L("(nessuna riga)")))],
                fix: Remediation(whyItMatters: L("Un Mac resta in stop finché l'utente non lo risveglia. Risvegli spontanei consumano energia e possono causare kernel panic al resume."),
                                 steps: [L("Completa la mappa USB (vedi sezione Porte USB) e marca come Interna la porta del Bluetooth."),
                                         L("Disattiva nel BIOS Wake on LAN, Wake on USB/PS2 e ErP disabilitato → abilitato se necessario."),
                                         L("Se il motivo è GPRW/UPRW (instant wake), applica SSDT-GPRW o la patch _PRW→XPRW."),
                                         L("Esegui `pmset -g log | grep -i \"wake reason\"` dopo ogni modifica.")]))

        // Impostazioni pmset.
        let s = TextParsers.parsePmsetSettings(settings.stdout)
        let settingsKnown = settings.succeeded && ["hibernatemode", "standby", "proximitywake", "tcpkeepalive"]
            .contains { Int(s[$0] ?? "") != nil }
        var notes: [String] = []
        let hibernate = Int(s["hibernatemode"] ?? "")
        if !p.isLaptop, let h = hibernate, h != 0 {
            notes.append(L("hibernatemode %@ (su desktop Mac il valore predefinito è 0)", "\(h)"))
        }
        if s["proximitywake"] == "1" && p.isHackintosh { notes.append(L("proximitywake 1 (può causare risvegli dovuti a dispositivi Apple vicini)")) }
        if s["standby"] == "1" && p.isHackintosh && !p.isLaptop { notes.append(L("standby 1 (lo standby profondo spesso non funziona su Hackintosh)")) }
        if s["tcpkeepalive"] == "1" && p.isHackintosh { notes.append(L("tcpkeepalive 1 (DarkWake periodici)")) }
        m.check("sleep.settings", .power, available: settingsKnown, title: L("Impostazioni di sospensione (pmset)"),
                status: !settings.hasOutput ? .notApplicable : (notes.isEmpty ? .ok : .warning),
                detected: ["sleep", "hibernatemode", "standby", "powernap", "proximitywake", "tcpkeepalive", "womp"]
                    .compactMap { k in s[k].map { "\(k) \($0)" } }.joined(separator: " · "),
                expected: p.isLaptop ? L("hibernatemode 3 (portatili)") : L("hibernatemode 0, standby 0 (desktop)"), impact: .low,
                summary: notes.isEmpty ? L("Impostazioni di sospensione coerenti con un Mac %@.", "\(p.isLaptop ? L("portatile") : L("desktop"))") : notes.joined(separator: "; "),
                weight: 0.75,
                evidence: [settings.evidence()],
                fix: Remediation(whyItMatters: L("Ibernazione e standby richiedono un supporto RTC/NVRAM che su molti Hackintosh non è affidabile: possono causare riavvii al posto del risveglio."),
                                 steps: [L("Imposta valori tipici di un desktop Mac con i comandi indicati (richiedono password di amministratore)."),
                                         L("L'app non applica modifiche: copia e incolla i comandi nel Terminale solo se li ritieni adatti.")],
                                 example: "sudo pmset -a hibernatemode 0\nsudo pmset -a standby 0\nsudo pmset -a proximitywake 0\nsudo pmset -a tcpkeepalive 0",
                                 risk: L("Con tcpkeepalive 0 «Trova il mio Mac» e alcune notifiche non funzionano durante lo stop.")))
    }
}
