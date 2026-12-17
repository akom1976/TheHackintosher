import Foundation

/// Kext caricati, bootloader, boot-args e analisi di base delle tabelle ACPI.
struct KextBootCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .kextsBoot

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        let (kexts, kextResult) = await context.loadedKexts()
        let (nvram, _) = await context.nvram()
        let (acpiExpert, acpiResult) = await context.ioreg(["-l", "-r", "-c", "AppleACPIPlatformExpert", "-d", "1"])
        let acpiPlane = await context.run(.ioregText(["-p", "IOACPIPlane", "-w0"], timeout: 30))
        m.log(kextResult)
        m.log(acpiPlane, label: "ioreg -p IOACPIPlane")

        let thirdParty = kexts.filter { !$0.isApple }
        let kextEvidence = Evidence(kind: .kext, label: L("Kext di terze parti (indice · bundle id · versione)"),
                                    content: thirdParty.isEmpty ? L("(nessuno)") : thirdParty.map { "\($0.index)\t\($0.bundleID)\t\($0.version)" }.joined(separator: "\n"))

        checkBootloader(m, p, nvram: nvram)
        checkBootArgs(m, p, available: nvram.available)
        checkKextInventory(m, p, kexts: kexts, thirdParty: thirdParty, ev: kextEvidence)
        checkConflicts(m, p, kexts: kexts, ev: kextEvidence)
        checkLoadOrder(m, p, kexts: kexts, ev: kextEvidence)
        checkACPI(m, p, expert: acpiExpert, expertResult: acpiResult, plane: acpiPlane)

        return m.result()
    }

    // MARK: - Bootloader

    private func checkBootloader(_ m: ModuleBuilder, _ p: HardwareProfile, nvram: NVRAMStore) {
        guard p.isHackintosh else {
            m.check("boot.bootloader", .stability, title: L("Bootloader"), status: .notApplicable,
                    detected: L("Firmware Apple"), expected: "—", impact: .low, summary: L("Nessun bootloader di terze parti rilevato."))
            return
        }
        guard let bl = p.bootloader else {
            m.check("boot.bootloader", .stability, title: L("Bootloader"), status: .notApplicable,
                    detected: L("Non identificato"), expected: L("OpenCore recente"), impact: .low,
                    summary: L("Il bootloader non pubblica la propria versione in NVRAM (in OpenCore abilita Misc ▸ Boot ▸ ExposeSensitiveData con bit 0x2)."))
            return
        }
        if bl.hasPrefix("Clover") {
            m.check("boot.bootloader", .stability, title: L("Bootloader"), status: .warning, detected: bl,
                    expected: L("OpenCore recente"), impact: .medium,
                    summary: L("Clover è ancora utilizzabile ma OpenCore è lo standard attuale: injection più pulita, Secure Boot Apple e supporto alle nuove versioni di macOS."),
                    evidence: [Evidence(kind: .ioreg, label: "IODeviceTree /efi", content: L("Firma Clover rilevata"))],
                    fix: Remediation(whyItMatters: L("Le nuove versioni di macOS sono testate e documentate quasi esclusivamente con OpenCore."),
                                     steps: [L("Pianifica la migrazione a OpenCore seguendo la guida Dortania, partendo da una chiavetta USB di test.")],
                                     risk: L("La migrazione richiede di ricreare la configurazione: non sovrascrivere la EFI funzionante finché la nuova non è collaudata.")))
            return
        }
        // Formato: "OpenCore REL-101-2024-08-05"
        let raw = bl.replacingOccurrences(of: "OpenCore ", with: "")
        var status: CheckStatus = .ok
        var summary = L("OpenCore espone la versione in NVRAM.")
        var detected = bl
        if let g = Regex.firstMatch(#"(REL|DBG|NPT)-(\d)(\d)(\d)-(\d{4})-(\d{2})-(\d{2})"#, in: raw) {
            let version = "\(g[2]).\(g[3]).\(g[4])"
            detected = "OpenCore \(version) \(g[1] == "REL" ? "release" : g[1].lowercased()) (\(g[5])-\(g[6])-\(g[7]))"
            var comps = DateComponents()
            comps.year = Int(g[5]); comps.month = Int(g[6]); comps.day = Int(g[7])
            if let date = Calendar.current.date(from: comps) {
                let months = Calendar.current.dateComponents([.month], from: date, to: Date()).month ?? 0
                if months >= 12 {
                    status = .warning
                    summary = L("La build di OpenCore ha %@ mesi: le versioni recenti di macOS possono richiedere aggiornamenti di OpenCore e dei kext.", "\(months)")
                } else {
                    summary = L("Build di OpenCore relativamente recente (%@ mesi).", "\(months)")
                }
            }
            if g[1] == "DBG" {
                status = .warning
                summary += L(" Stai usando una build DEBUG: utile per diagnosi, ma più lenta e verbosa per l'uso quotidiano.")
            }
        }
        m.check("boot.bootloader", .stability, title: L("Bootloader"), status: status, detected: detected,
                expected: L("OpenCore RELEASE aggiornato"), impact: .medium, summary: summary,
                evidence: [Evidence(kind: .nvram, label: "\(KnowledgeBase.openCoreGUID):opencore-version", content: raw)],
                fix: Remediation(whyItMatters: L("OpenCore e i kext acidanthera vengono aggiornati mensilmente per supportare nuove versioni di macOS e correggere bug."),
                                 steps: [L("Scarica l'ultima release di OpenCore e dei kext (Lilu, VirtualSMC, WhateverGreen, AppleALC)."),
                                         L("Sostituisci BOOTx64.efi, OpenCore.efi, i driver e i kext; poi esegui `ocvalidate` sul config.plist."),
                                         L("Prova prima la nuova EFI da chiavetta USB.")],
                                 risk: L("Aggiornare OpenCore può richiedere nuove chiavi nel config.plist: usa sempre ocvalidate e conserva la EFI precedente.")))
    }

    private func checkBootArgs(_ m: ModuleBuilder, _ p: HardwareProfile, available: Bool) {
        let args = p.bootArgs.split(separator: " ").map(String.init)
        guard p.isHackintosh || !args.isEmpty else {
            m.check("boot.bootargs", .stability, available: available, title: "Boot-args", status: .ok, detected: L("(vuoti)"), expected: L("(vuoti)"),
                    impact: .low, summary: L("Nessun boot-arg impostato, come su un Mac standard."))
            return
        }
        var notes: [String] = []
        var status: CheckStatus = .ok
        let risky: [String: String] = [
            "-no_compat_check": L("aggira il controllo di compatibilità: gli aggiornamenti OTA possono non comparire"),
            "-lilubetaall": L("forza i plugin Lilu su versioni di macOS non ancora supportate"),
            "-lilubeta": L("forza Lilu su versioni non supportate"),
            "-wegbeta": L("forza WhateverGreen su versioni non supportate"),
            "-alcbeta": L("forza AppleALC su versioni non supportate"),
            "-disablegfxfirmware": L("disattiva il firmware GuC della iGPU (workaround)"),
            "nv_disable=1": L("disattiva i driver NVIDIA"),
            "-wegnoegpu": L("disattiva le GPU dedicate")
        ]
        for a in args {
            if let note = risky[a] {
                notes.append("\(a): \(note)")
                status = .warning
            }
        }
        if args.contains("-v") { notes.append(L("-v: avvio verboso (utile solo per diagnosi)")) }
        if args.contains(where: { $0.hasPrefix("debug=") }) { notes.append(L("debug=…: opzioni di debug kernel attive")) }
        m.check("boot.bootargs", .stability, available: available, title: "Boot-args", status: status,
                detected: p.bootArgs.isEmpty ? L("(vuoti)") : p.bootArgs,
                expected: L("Solo argomenti necessari all'hardware (es. alcid=, agdpmod=)"), impact: .low,
                summary: notes.isEmpty ? L("Nessun boot-arg rischioso o di debug.") : notes.joined(separator: "; "),
                weight: 0.75,
                evidence: [Evidence(kind: .nvram, label: "nvram boot-args", content: p.bootArgs.ifEmpty(L("(vuoti)")))],
                fix: Remediation(whyItMatters: L("I flag beta e di compatibilità mascherano incompatibilità reali e possono causare kernel panic dopo un aggiornamento."),
                                 steps: [L("Aggiorna Lilu e i plugin invece di usare -lilubetaall."),
                                         L("Rimuovi -v e debug= quando il sistema è stabile."),
                                         L("Modifica i boot-args in NVRAM ▸ Add ▸ 7C436110-AB2A-4BBB-A880-FE41995C9F82 ▸ boot-args.")]))
    }

    // MARK: - Kext

    private func checkKextInventory(_ m: ModuleBuilder, _ p: HardwareProfile, kexts: [LoadedKext], thirdParty: [LoadedKext], ev: Evidence) {
        guard !kexts.isEmpty else {
            m.check("kext.inventory", .stability, title: L("Kext caricati"), status: .notApplicable,
                    detected: L("Elenco non disponibile"), expected: "—", impact: .low,
                    summary: L("Impossibile leggere l'elenco dei kext (kmutil/kextstat non disponibili)."), evidence: [ev])
            return
        }
        var outdated: [String] = []
        var known: [String] = []
        for k in thirdParty {
            guard let d = KnowledgeBase.descriptor(for: k.bundleID) else { continue }
            known.append("\(d.name) \(k.version) — \(d.role)")
            if let minV = d.minimumVersion, let min = SimpleVersion(minV), let cur = SimpleVersion(k.version), cur < min {
                outdated.append(L("%@ %@ (consigliata ≥ %@)", "\(d.name)", "\(k.version)", "\(minV)"))
            }
        }
        m.check("kext.inventory", .stability, title: L("Kext di terze parti"), status: outdated.isEmpty ? .ok : .warning,
                detected: L("%@ kext caricati, %@ di terze parti", "\(kexts.count)", "\(thirdParty.count)"),
                expected: L("Kext essenziali e aggiornati"), impact: .medium,
                summary: outdated.isEmpty
                    ? (known.isEmpty ? L("Nessun kext di terze parti noto.") : L("Kext noti: ") + known.joined(separator: "; "))
                    : L("Kext datati: ") + outdated.joined(separator: ", ") + ".",
                evidence: [ev],
                fix: Remediation(whyItMatters: L("Kext vecchi sono la causa più comune di kernel panic dopo un aggiornamento di macOS."),
                                 steps: [L("Aggiorna i kext dalle release ufficiali acidanthera su GitHub."),
                                         L("Mantieni Lilu sempre aggiornato insieme ai suoi plugin.")]))

        if p.isHackintosh {
            let has: (String) -> Bool = { id in kexts.contains { $0.bundleID == id } }
            var missing: [String] = []
            if !has("as.vit9696.Lilu") { missing.append("Lilu") }
            if !has("as.vit9696.VirtualSMC") && !kexts.contains(where: { $0.bundleID.lowercased().contains("fakesmc") }) { missing.append("VirtualSMC") }
            m.check("kext.essentials", .stability, title: L("Kext essenziali"), status: missing.isEmpty ? .ok : .critical,
                    detected: missing.isEmpty ? L("Lilu e VirtualSMC presenti") : L("Mancano: %@", "\(missing.joined(separator: ", "))"),
                    expected: L("Lilu + VirtualSMC"), impact: .high,
                    summary: missing.isEmpty ? L("La base acidanthera (Lilu + VirtualSMC) è caricata.") : L("Mancano kext fondamentali per un Hackintosh moderno."),
                    weight: 1.5, evidence: [ev],
                    fix: Remediation(whyItMatters: L("VirtualSMC emula il controller SMC di Apple (sensori, power management, chiavi di sistema); Lilu è la base dei plugin di patching."),
                                     steps: [L("Aggiungi Lilu.kext e VirtualSMC.kext come primi kext in config.plist ▸ Kernel ▸ Add.")]))
        }
    }

    private func checkConflicts(_ m: ModuleBuilder, _ p: HardwareProfile, kexts: [LoadedKext], ev: Evidence) {
        let ids = Set(kexts.map { $0.bundleID.lowercased() })
        let containsAny: (String) -> Bool = { needle in ids.contains { $0.contains(needle) } }
        var conflicts: [(String, CheckStatus)] = []
        if containsAny("fakesmc") && ids.contains("as.vit9696.virtualsmc") {
            conflicts.append((L("FakeSMC e VirtualSMC caricati insieme: due emulatori SMC in conflitto."), .critical))
        }
        if ids.contains("com.zxystd.airportitlwm") && ids.contains("com.zxystd.itlwm") {
            conflicts.append((L("AirportItlwm e itlwm caricati insieme: usane solo uno."), .critical))
        }
        if containsAny("voodoohda") && ids.contains("as.vit9696.applealc") {
            conflicts.append((L("VoodooHDA e AppleALC caricati insieme: conflitto sul controller audio."), .warning))
        }
        if containsAny("usbinjectall") {
            conflicts.append((L("USBInjectAll è obsoleto: sostituiscilo con una mappa USB dedicata (USBToolBox/USBMap)."), .warning))
        }
        if containsAny("nullcpupowermanagement") {
            conflicts.append((L("NullCPUPowerManagement disattiva il power management della CPU."), .critical))
        }
        // Lo stesso bundle id caricato più volte indica kext duplicati in EFI o in /Library/Extensions.
        let counts = Dictionary(grouping: kexts, by: \.bundleID).filter { $0.value.count > 1 }
        for (id, _) in counts { conflicts.append((L("%@ risulta caricato più volte.", "\(id)"), .warning)) }

        let worst: CheckStatus = conflicts.contains { $0.1 == .critical } ? .critical : (conflicts.isEmpty ? .ok : .warning)
        m.check("kext.conflicts", .stability, title: L("Conflitti e duplicati"), status: worst,
                detected: conflicts.isEmpty ? L("Nessun conflitto noto") : conflicts.map(\.0).joined(separator: "\n"),
                expected: L("Nessun conflitto"), impact: .high,
                summary: conflicts.isEmpty ? L("Non sono stati trovati kext in conflitto tra loro.") : L("Sono presenti kext in conflitto: rischio di kernel panic o funzioni non operative."),
                weight: 1.5, evidence: [ev],
                fix: Remediation(whyItMatters: L("Due driver per lo stesso hardware si contendono le risorse: kernel panic, audio assente, Wi-Fi instabile."),
                                 steps: [L("Rimuovi il kext ridondante da EFI/OC/Kexts e dalla sezione Kernel ▸ Add del config.plist."),
                                         L("Controlla che non ci siano copie in /Library/Extensions."),
                                         L("Esegui ocvalidate dopo la modifica.")],
                                 risk: L("Rimuovere il kext sbagliato può impedire l'avvio: fai un backup della EFI.")))
    }

    private func checkLoadOrder(_ m: ModuleBuilder, _ p: HardwareProfile, kexts: [LoadedKext], ev: Evidence) {
        guard let lilu = kexts.first(where: { $0.bundleID == "as.vit9696.Lilu" }) else {
            m.check("kext.order", .stability, title: L("Ordine di caricamento (Lilu)"), status: .notApplicable,
                    detected: L("Lilu non caricato"), expected: "—", impact: .low, summary: L("Controllo applicabile solo con Lilu."))
            return
        }
        let plugins = ["as.vit9696.VirtualSMC", "as.vit9696.WhateverGreen", "as.vit9696.AppleALC", "as.vit9696.RestrictEvents"]
        let before = kexts.filter { plugins.contains($0.bundleID) && $0.index < lilu.index }
        m.check("kext.order", .stability, title: L("Ordine di caricamento (Lilu)"), status: before.isEmpty ? .ok : .warning,
                detected: L("Lilu indice %@", "\(lilu.index)") + (before.isEmpty ? "" : L("; prima di Lilu: ") + before.map { "\($0.bundleID) (\($0.index))" }.joined(separator: ", ")),
                expected: L("Lilu caricato prima dei suoi plugin"), impact: .medium,
                summary: before.isEmpty ? L("Lilu è caricato prima dei plugin, come richiesto.") : L("Alcuni plugin risultano caricati prima di Lilu: le patch potrebbero non essere applicate."),
                evidence: [ev],
                fix: Remediation(whyItMatters: L("I plugin di Lilu registrano le patch al suo avvio: se caricati prima possono non funzionare."),
                                 steps: [L("In config.plist ▸ Kernel ▸ Add metti Lilu.kext come prima voce, poi VirtualSMC e gli altri plugin.")]))
    }

    // MARK: - ACPI

    private func checkACPI(_ m: ModuleBuilder, _ p: HardwareProfile, expert: [IORegNode], expertResult: CommandResult, plane: CommandResult) {
        // Le tabelle sono nella proprietà "ACPI Tables" (nome → dati). L'OEM Table ID è ai byte 16..<24.
        let tables = expert.first?["ACPI Tables"]?.dict ?? [:]
        var ssdtIDs: [String] = []
        for (name, value) in tables.sorted(by: { $0.key < $1.key }) where name.hasPrefix("SSDT") {
            if let d = value.data, d.count >= 24 {
                let oem = String(decoding: d[16..<24], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                ssdtIDs.append(oem.isEmpty ? name : oem)
            } else {
                ssdtIDs.append(name)
            }
        }
        let duplicates = Dictionary(grouping: ssdtIDs, by: { $0 }).filter { $0.value.count > 1 && !$0.key.hasPrefix("SSDT") }.map(\.key)
        let tableEvidence = Evidence(kind: .ioreg, label: "AppleACPIPlatformExpert ▸ ACPI Tables",
                                     content: tables.isEmpty ? L("(tabelle non esposte)") : L("Tabelle: %@\nOEM Table ID delle SSDT: %@", "\(tables.keys.sorted().joined(separator: ", "))", "\(ssdtIDs.joined(separator: ", "))"))
        m.check("acpi.tables", .stability, title: L("Tabelle ACPI caricate"),
                status: tables.isEmpty ? .notApplicable : (duplicates.isEmpty ? .ok : .warning),
                detected: tables.isEmpty ? L("Non disponibili") : L("%@ tabelle, %@ SSDT", "\(tables.count)", "\(ssdtIDs.count)"),
                expected: L("SSDT necessarie, senza duplicati"), impact: .medium,
                summary: duplicates.isEmpty ? L("Nessuna SSDT duplicata (analisi di base sugli OEM Table ID).") : L("SSDT con lo stesso OEM Table ID caricate più volte: %@.", "\(duplicates.joined(separator: ", "))"),
                evidence: [tableEvidence],
                fix: Remediation(whyItMatters: L("Una SSDT iniettata due volte definisce gli stessi oggetti ACPI: può causare errori ACPI, kernel panic o sleep instabile."),
                                 steps: [L("Controlla config.plist ▸ ACPI ▸ Add: ogni SSDT deve comparire una sola volta."),
                                         L("Rimuovi le SSDT generiche (es. di altre guide) non pensate per la tua scheda madre.")]))

        let names = TextParsers.parseACPIDeviceNames(plane.stdout)
        guard !names.isEmpty, p.isHackintosh, p.cpuVendor == .intel || p.cpuVendor == .amd else {
            m.check("acpi.devices", .stability, title: L("Dispositivi ACPI chiave"), status: .notApplicable,
                    detected: names.isEmpty ? L("Piano IOACPIPlane non leggibile") : L("Sistema non Hackintosh"),
                    expected: "—", impact: .low, summary: L("Analisi dei dispositivi ACPI non applicabile."))
            return
        }
        var missing: [String] = []
        let hasEC = names.contains("EC") || names.contains("EC0") || names.contains("H_EC") || names.contains("ECDV")
        if !names.contains("EC") && !p.isLaptop { missing.append(L("EC (embedded controller fittizio richiesto da macOS 10.15+ su desktop)")) }
        if !hasEC && p.isLaptop { missing.append(L("EC/EC0 (embedded controller)")) }
        if !names.contains("USBX") { missing.append(L("USBX (proprietà di alimentazione USB)")) }
        let gen = p.cpuGeneration ?? 0
        if gen >= 8 && gen <= 10 && !p.isLaptop && !names.contains("PMCR") && !names.contains("PPMC") {
            missing.append(L("PMCR (NVRAM su chipset 300 serie; ignorabile su Z390/400 serie)"))
        }
        if gen >= 8 && !names.contains("RTC") && !names.contains("RTC0") && names.contains("AWAC") {
            missing.append(L("RTC (presente solo AWAC: serve SSDT-AWAC/RTC0)"))
        }
        if p.isLaptop && !names.contains("PNLF") { missing.append(L("PNLF (controllo luminosità)")) }

        m.check("acpi.devices", .stability, title: L("Dispositivi ACPI chiave"), status: missing.isEmpty ? .ok : .warning,
                detected: missing.isEmpty ? L("EC, USBX e dispositivi richiesti presenti") : L("Mancanti: ") + missing.joined(separator: "; "),
                expected: "EC, USBX" + (p.isLaptop ? ", PNLF" : "") + (gen >= 8 ? ", RTC" : ""), impact: .medium,
                summary: missing.isEmpty ? L("I dispositivi ACPI che macOS si aspetta sono presenti.") : L("Alcuni dispositivi ACPI tipici di un Mac non sono presenti: possibili problemi di USB, sleep, orologio o NVRAM."),
                evidence: [Evidence(kind: .ioreg, label: L("ioreg -p IOACPIPlane (nomi dispositivi)"), content: names.sorted().joined(separator: " "))],
                fix: Remediation(whyItMatters: L("macOS si aspetta alcuni dispositivi ACPI presenti sui Mac: senza di essi USB, sleep o l'orologio di sistema possono non funzionare."),
                                 steps: [L("Genera le SSDT con SSDTTime (SSDT-EC-USBX, SSDT-AWAC, SSDT-PMC, SSDT-PNLF)."),
                                         L("Copiale in EFI/OC/ACPI e aggiungile in config.plist ▸ ACPI ▸ Add.")],
                                 example: "ACPI ▸ Add:\n  SSDT-PLUG.aml\n  SSDT-EC-USBX.aml\n  SSDT-AWAC.aml",
                                 risk: L("Le SSDT devono essere generate per la tua DSDT: SSDT copiate da altri sistemi possono causare errori ACPI.")))
    }
}
