import Foundation

/// CPU e power management: modello, frequenze, XCPM, temperature, throttling, CPUFriend, consumo.
struct CPUPowerCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .cpuPower

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)

        let (sys, sysResult) = await context.sysctl([
            "machdep.cpu.brand_string", "machdep.cpu.core_count", "machdep.cpu.thread_count",
            "hw.cpufrequency", "hw.cpufrequency_max", "machdep.xcpm.mode", "machdep.cpu.features"
        ])
        let therm = await context.run(.pmsetTherm)
        let (x86Plugin, x86Result) = await context.ioreg(["-r", "-c", "X86PlatformPlugin", "-d", "1"])
        let (legacyPlugin, _) = await context.ioreg(["-r", "-c", "ACPI_SMC_PlatformPlugin", "-d", "1"])
        let (kexts, _) = await context.loadedKexts()
        let native = context.native
        let smc = await Task.detached(priority: .utility) { native.smcSnapshot() }.value
        [sysResult, therm, x86Result].forEach { m.log($0) }

        // 1. Modello CPU.
        checkModel(m, p)

        // 2. Frequenze base/boost.
        checkFrequency(m, p, sys: sys, sysResult: sysResult)

        // 3. XCPM / power management nativo.
        checkXCPM(m, p, sys: sys, x86: !x86Plugin.isEmpty, legacy: !legacyPlugin.isEmpty, kexts: kexts, x86Result: x86Result)

        // 4. Temperature e 5. throttling.
        checkThermals(m, p, smc: smc, therm: therm)

        // 6. CPUFriend / profilo energetico.
        let cpuFriend = kexts.first { $0.bundleID.lowercased().contains("cpufriend") && !$0.bundleID.lowercased().contains("dataprovider") }
        let dataProvider = kexts.first { $0.bundleID.lowercased().contains("cpufrienddataprovider") }
        let friendStatus: CheckStatus = p.cpuVendor != .intel ? .notApplicable : (cpuFriend != nil && dataProvider == nil ? .warning : .ok)
        m.check("cpu.cpufriend", .power, title: L("Profilo energetico (CPUFriend)"), status: friendStatus,
                detected: cpuFriend == nil ? L("Non in uso: profilo dello SMBIOS %@", "\(p.modelIdentifier)") : "CPUFriend \(cpuFriend!.version)" + (dataProvider == nil ? L(" senza CPUFriendDataProvider") : " + DataProvider"),
                expected: L("Profilo dello SMBIOS o CPUFriend con DataProvider generato per la propria CPU"),
                impact: .low,
                summary: friendStatus == .warning
                    ? L("CPUFriend è caricato ma senza un DataProvider: il kext non applica alcun profilo e può essere rimosso o completato.")
                    : L("Il profilo energetico deriva %@.", "\(cpuFriend == nil ? L("dallo SMBIOS (comportamento standard di un Mac)") : L("da CPUFriend con un DataProvider dedicato"))"),
                weight: 0.5,
                evidence: [Evidence(kind: .kext, label: "Kext CPUFriend", content: [cpuFriend, dataProvider].compactMap { $0 }.map { "\($0.bundleID) (\($0.version))" }.joined(separator: "\n").ifEmpty(L("(nessuno)")))],
                fix: Remediation(
                    whyItMatters: L("CPUFriend permette di regolare frequenza minima ed Energy Performance Preference: un profilo errato aumenta i consumi a riposo o riduce le prestazioni."),
                    steps: [L("Genera CPUFriendDataProvider.kext con il tool one-key-cpufriend o CPUFriendFriend."),
                            L("Aggiungilo a EFI/OC/Kexts dopo CPUFriend e abilitalo in config.plist ▸ Kernel ▸ Add.")]
                ))

        // 7. Consumo a riposo (se SMCProcessor espone la potenza package).
        if let watts = smc.cpuPackagePower {
            let idleLimit = p.isLaptop ? 6.0 : 15.0
            m.check("cpu.idlePower", .power, title: L("Consumo CPU (istantaneo)"), status: watts <= idleLimit ? .ok : .warning,
                    detected: String(format: L("%.1f W (chiave SMC %@)"), watts, smc.cpuPowerKey ?? "?"),
                    expected: p.isLaptop ? L("≤ 6 W a riposo") : L("≤ 15 W a riposo"),
                    impact: .medium,
                    summary: watts <= idleLimit
                        ? L("Il consumo del package CPU è compatibile con il raggiungimento dei C-state profondi.")
                        : L("Il consumo è elevato per un sistema a riposo. Se il Mac era inattivo durante la scansione, i C-state profondi potrebbero non essere raggiunti."),
                    weight: 0.75,
                    evidence: [Evidence(kind: .smc, label: "SMC \(smc.cpuPowerKey ?? "")", content: String(format: "%.2f W", watts))],
                    fix: Remediation(
                        whyItMatters: L("Un Mac reale a riposo porta il package nei C-state profondi (C8/C10): consumi bassi, temperature e rumore ridotti."),
                        steps: [L("Ripeti la scansione con il sistema inattivo per qualche minuto."),
                                L("Verifica XCPM e lo SMBIOS (vedi controlli correlati)."),
                                L("Abilita i C-state nel BIOS (C-States, Package C-State Limit su Auto/C10) e disattiva le opzioni di overclock automatico."),
                                L("Per una misura precisa: `sudo powermetrics --samplers cpu_power -i 1000 -n 5`.")]
                    ))
        } else {
            m.check("cpu.idlePower", .power, title: L("Consumo CPU a riposo"), status: .notApplicable,
                    detected: L("Non misurabile senza privilegi"), expected: L("Package CPU in C-state profondi a riposo"),
                    impact: .low,
                    summary: L("La potenza del package non è esposta via SMC (serve SMCProcessor) e powermetrics richiede privilegi di amministratore. Puoi misurarla manualmente con il comando indicato."),
                    evidence: [Evidence(kind: .note, label: L("Misura manuale"), content: "sudo powermetrics --samplers cpu_power -i 1000 -n 5")])
        }

        return m.result()
    }

    // MARK: - Controlli

    private func checkModel(_ m: ModuleBuilder, _ p: HardwareProfile) {
        let ev = Evidence(kind: .sysctl, label: "sysctl machdep.cpu.brand_string",
                          content: "\(p.cpuBrand)\nCore fisici: \(p.physicalCores) · Thread: \(p.logicalCores)\nCodename: \(p.cpuCodename ?? "—")")
        let detected = "\(p.cpuBrand) · \(p.physicalCores)C/\(p.logicalCores)T"
        switch p.cpuVendor {
        case .amd:
            m.check("cpu.model", .stability, title: L("Processore"), status: .warning,
                    detected: detected, expected: L("CPU Intel (come sui Mac x86 reali)"), impact: .medium,
                    summary: L("Le CPU AMD funzionano tramite patch del kernel (AMD Vanilla): niente power management nativo, Hypervisor.framework e alcune app (es. Adobe, Docker) richiedono workaround."),
                    evidence: [ev],
                    fix: Remediation(whyItMatters: L("Nessun Mac x86 ha usato CPU AMD: alcune funzioni dipendono da istruzioni o driver specifici Intel."),
                                     steps: [L("Mantieni aggiornate le patch AMD Vanilla per il numero di core corretto."),
                                             L("Usa AMDRyzenCPUPowerManagement per sensori e gestione energetica.")]))
        case .intel:
            let gen = p.cpuGeneration ?? 0
            let hybrid = gen >= 12
            let unsupported = gen >= 15
            m.check("cpu.model", .stability, title: L("Processore"), status: unsupported ? .critical : (hybrid ? .warning : .ok),
                    detected: detected, expected: L("Intel Core di generazione usata nei Mac (4ª–10ª)"), impact: hybrid ? .medium : .low,
                    summary: unsupported
                        ? L("I processori Core Ultra non sono supportati da macOS.")
                        : (hybrid
                            ? L("Architettura ibrida (P-core + E-core): macOS non la conosce, servono quirk come ProvideCurrentCpuInfo e lo scheduling può essere meno efficiente.")
                            : L("CPU della stessa famiglia usata nei Mac Intel.")),
                    evidence: [ev],
                    fix: Remediation(whyItMatters: L("Lo scheduler di macOS è ottimizzato per CPU omogenee: con core ibridi le prestazioni per watt possono essere inferiori."),
                                     steps: [L("Verifica che Kernel ▸ Quirks ▸ ProvideCurrentCpuInfo sia attivo."),
                                             L("Valuta di disattivare gli E-core nel BIOS se riscontri instabilità.")]))
        case .apple:
            m.check("cpu.model", .stability, title: L("Processore"), status: .ok, detected: detected, expected: detected,
                    impact: .low, summary: L("Apple Silicon: sistema Apple originale."), evidence: [ev])
        case .unknown:
            m.check("cpu.model", .stability, title: L("Processore"), status: .notApplicable, detected: detected,
                    expected: "—", impact: .low, summary: L("Produttore CPU non riconosciuto."), evidence: [ev])
        }
    }

    private func checkFrequency(_ m: ModuleBuilder, _ p: HardwareProfile, sys: [String: String], sysResult: CommandResult) {
        let reported = Double(sys["hw.cpufrequency"] ?? "").map { $0 / 1e9 }
        let maxReported = Double(sys["hw.cpufrequency_max"] ?? "").map { $0 / 1e9 }
        let brandGHz = Regex.firstMatch(#"@\s*([\d.]+)\s*GHz"#, in: p.cpuBrand).flatMap { Double($0[1]) }
        var status: CheckStatus = .ok
        var summary = L("La frequenza base riportata dal kernel è coerente con le specifiche del processore.")
        if let r = reported, let b = brandGHz, abs(r - b) / b > 0.1 {
            status = .warning
            summary = String(format: L("Il kernel riporta %.2f GHz ma la specifica è %.2f GHz: possibile TSC/FSB non sincronizzato o SMBIOS errato."), r, b)
        } else if reported == nil {
            status = .notApplicable
            summary = L("hw.cpufrequency non è esposto (normale su alcune CPU recenti e AMD).")
        }
        let fmt: (Double?) -> String = { value in value.map { String(format: "%.2f GHz", $0) } ?? "—" }
        m.check("cpu.frequency", .power, title: L("Frequenza base e boost"), status: status,
                detected: L("Base %@ · Max %@", "\(fmt(reported))", "\(fmt(maxReported))"),
                expected: L("Base %@ (da specifica)", "\(fmt(brandGHz))"),
                impact: .low,
                summary: summary + L(" La frequenza istantanea richiede `sudo powermetrics` e non viene letta automaticamente."),
                weight: 0.5,
                evidence: [sysResult.evidence(kind: .sysctl)],
                fix: Remediation(whyItMatters: L("Un TSC non sincronizzato causa rallentamenti, audio gracchiante e blocchi al risveglio."),
                                 steps: [L("Se usi CPU HEDT/X99/X299 aggiungi CpuTscSync o TSCAdjustReset."),
                                         L("Verifica che lo SMBIOS sia coerente con la CPU.")]))
    }

    private func checkXCPM(_ m: ModuleBuilder, _ p: HardwareProfile, sys: [String: String], x86: Bool, legacy: Bool, kexts: [LoadedKext], x86Result: CommandResult) {
        if p.cpuVendor == .amd {
            let amdPM = kexts.first { $0.bundleID.lowercased().contains("amdryzencpupowermanagement") }
            m.check("cpu.xcpm", .power, title: L("Power management CPU"), status: amdPM == nil ? .warning : .ok,
                    detected: amdPM.map { "AMDRyzenCPUPowerManagement \($0.version)" } ?? L("Nessun driver di power management AMD"),
                    expected: L("AMDRyzenCPUPowerManagement caricato"), impact: .high,
                    summary: amdPM == nil ? L("Senza un driver di PM la CPU AMD resta a frequenze fisse o gestite solo dal firmware.") : L("Power management AMD tramite kext di terze parti."),
                    weight: 2,
                    evidence: [Evidence(kind: .kext, label: "Kext PM AMD", content: amdPM?.bundleID ?? L("(assente)"))],
                    fix: Remediation(whyItMatters: L("Il power management determina consumi, temperature e boost."),
                                     steps: [L("Aggiungi AMDRyzenCPUPowerManagement.kext e SMCAMDProcessor.kext in EFI/OC/Kexts.")]))
            return
        }
        guard p.cpuVendor == .intel else {
            m.check("cpu.xcpm", .power, title: L("XCPM (power management nativo)"), status: .notApplicable,
                    detected: "—", expected: "—", impact: .low, summary: L("Non applicabile a questa CPU."))
            return
        }
        let xcpmMode = Int(sys["machdep.xcpm.mode"] ?? "")
        let pluginReadable = x86Result.succeeded && PValue.fromPlist(x86Result.stdout) != nil
        let measurable = xcpmMode == 0 || (xcpmMode == 1 && pluginReadable)
        let active = xcpmMode == 1 && x86
        let detected: String
        if active { detected = L("XCPM attivo (machdep.xcpm.mode=1, X86PlatformPlugin caricato)") }
        else if legacy { detected = L("Power management legacy (ACPI_SMC_PlatformPlugin)") }
        else { detected = L("XCPM non attivo (mode=%@, X86PlatformPlugin %@)", "\(xcpmMode.map(String.init) ?? L("n/d"))", "\(x86 ? L("presente") : L("assente"))") }

        m.check("cpu.xcpm", .power, available: measurable, title: L("XCPM (power management nativo)"), status: active ? .ok : .critical,
                detected: detected, expected: L("XCPM attivo con X86PlatformPlugin"), impact: .high,
                summary: active
                    ? L("La CPU è gestita da XCPM come su un Mac Intel reale: P-state e C-state nativi.")
                    : L("La CPU non usa il power management nativo di Apple: frequenze poco reattive, consumi e temperature più alti, sleep meno affidabile."),
                weight: 2.5,
                evidence: [x86Result.evidence(label: "ioreg -r -c X86PlatformPlugin", kind: .ioreg, maxLength: 3000),
                           Evidence(kind: .sysctl, label: "sysctl machdep.xcpm.mode", content: sys["machdep.xcpm.mode"] ?? L("(non esposto)"))],
                fix: Remediation(
                    whyItMatters: L("XCPM regola dinamicamente frequenza e stati di risparmio in base al profilo dello SMBIOS: è la base di consumi e prestazioni da vero Mac."),
                    steps: [L("Aggiungi SSDT-PLUG (plugin-type = 1 sul primo oggetto CPU) se usi macOS 11 o precedenti o una CPU senza X86PlatformPlugin automatico."),
                            L("Per Haswell-E/Broadwell-E/Ivy Bridge-E abilita le patch XCPM della guida Dortania."),
                            L("Nel BIOS disattiva CFG Lock oppure abilita Kernel ▸ Quirks ▸ AppleXcpmCfgLock."),
                            L("Verifica che lo SMBIOS corrisponda alla generazione della CPU.")],
                    example: "DefinitionBlock (\"\", \"SSDT\", 2, \"ACDT\", \"CpuPlug\", 0x00003000)\n{\n    External (_SB_.PR00, ProcessorObj)\n    Scope (\\_SB.PR00) {\n        Method (_DSM, 4, NotSerialized) {\n            If (!Arg2) { Return (Buffer (One) { 0x03 }) }\n            Return (Package (0x02) { \"plugin-type\", One })\n        }\n    }\n}",
                    risk: L("Il percorso del processore (PR00, CPU0, SCK0…) dipende dalla scheda madre: verificalo nella DSDT.")
                ))
    }

    private func checkThermals(_ m: ModuleBuilder, _ p: HardwareProfile, smc: SMCSnapshot, therm: CommandResult) {
        if let t = smc.cpuTemperature {
            let status: CheckStatus = t >= 95 ? .critical : (t >= 85 ? .warning : .ok)
            m.check("cpu.temperature", .stability, title: L("Temperatura CPU"), status: status,
                    detected: String(format: L("%.0f °C (chiave %@)"), t, smc.cpuTemperatureKey ?? "?") + (smc.fanRPM.isEmpty ? "" : L(" · ventole: ") + smc.fanRPM.map { String(format: "%.0f RPM", $0) }.joined(separator: ", ")),
                    expected: L("< 85 °C (a riposo idealmente < 50 °C)"), impact: status == .ok ? .low : .high,
                    summary: status == .ok ? L("Temperatura nella norma.") : L("Temperatura elevata: rischio di throttling termico e instabilità."),
                    evidence: [Evidence(kind: .smc, label: "SMC \(smc.cpuTemperatureKey ?? "")", content: String(format: "%.1f °C", t))],
                    fix: Remediation(whyItMatters: L("Su un Mac le temperature restano basse grazie al power management e alle curve ventole; temperature alte riducono le prestazioni e la vita dei componenti."),
                                     steps: [L("Verifica XCPM e i C-state (vedi controlli correlati)."),
                                             L("Controlla dissipatore, pasta termica e curve ventole nel BIOS."),
                                             L("Disattiva overclock/undervolt instabili.")]))
        } else {
            m.check("cpu.temperature", .stability, title: L("Temperatura CPU"), status: .notApplicable,
                    detected: smc.available ? L("Nessun sensore CPU esposto via SMC") : L("Servizio AppleSMC non disponibile"),
                    expected: L("Sensori CPU leggibili (SMCProcessor)"), impact: .low,
                    summary: L("Per leggere le temperature aggiungi SMCProcessor.kext (plugin di VirtualSMC)."),
                    evidence: [Evidence(kind: .smc, label: "AppleSMC", content: smc.available ? L("Chiavi TC0P/TC0D/TC0E/TC0F/TCXC non leggibili") : L("IOServiceOpen(AppleSMC) fallito"))])
        }

        let limits = TextParsers.parseThermalLimits(therm.stdout)
        let speed = limits["CPU_Speed_Limit"]
        let status: CheckStatus
        if !therm.succeeded || !therm.hasOutput { status = .notApplicable }
        else if let s = speed { status = s >= 100 ? .ok : (s >= 80 ? .warning : .critical) }
        else { status = therm.stdout.contains("No thermal warning level has been recorded") ? .ok : .notApplicable }
        m.check("cpu.throttling", .power, available: status != .notApplicable, title: L("Throttling termico"), status: status,
                detected: speed.map { "CPU_Speed_Limit = \($0)%" } ?? L("Nessuna limitazione registrata"),
                expected: L("Nessun limite (100%)"), impact: .high,
                summary: status == .ok ? L("macOS non sta limitando la velocità della CPU.") : L("macOS sta limitando la velocità della CPU per motivi termici o di alimentazione."),
                evidence: [therm.evidence()],
                fix: Remediation(whyItMatters: L("Il throttling riduce le prestazioni e indica temperature o limiti di potenza fuori controllo."),
                                 steps: [L("Controlla temperature e raffreddamento."),
                                         L("Verifica che i limiti di potenza (PL1/PL2) nel BIOS siano coerenti con il dissipatore.")]))
    }
}

extension String {
    /// Restituisce `fallback` se la stringa è vuota.
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
