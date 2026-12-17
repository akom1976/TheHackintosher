import Foundation

/// Input delle regole: controlli indicizzati per id + profilo hardware.
struct RuleInput {
    let checks: [String: DiagnosticCheck]
    let profile: HardwareProfile

    func status(_ id: String) -> CheckStatus? { checks[id]?.status }
    func isBad(_ id: String) -> Bool {
        guard let s = checks[id]?.status else { return false }
        return s == .warning || s == .critical
    }
    func isCritical(_ id: String) -> Bool { checks[id]?.status == .critical }
}

/// Regola che correla più segnali in un unico problema più comprensibile.
struct CorrelationRule: Sendable {
    let id: String
    /// Controlli i cui problemi singoli vengono assorbiti da questa regola.
    let supersedes: [String]
    let evaluate: @Sendable (RuleInput) -> Finding?
}

/// Motore di analisi: trasforma i controlli in problemi e ottimizzazioni ordinati per priorità.
enum RuleEngine {

    static func evaluate(modules: [ModuleResult], profile: HardwareProfile) -> [Finding] {
        let all = modules.flatMap(\.checks)
        let input = RuleInput(checks: Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), profile: profile)

        // 1. Regole di correlazione.
        var findings: [Finding] = []
        var superseded = Set<String>()
        for rule in correlationRules {
            if let f = rule.evaluate(input) {
                findings.append(f)
                superseded.formUnion(rule.supersedes)
            }
        }

        // 2. Un problema per ogni controllo non OK non già coperto da una correlazione.
        for c in all where !superseded.contains(c.id) {
            guard let severity = FindingSeverity(status: c.status, impact: c.impact), let fix = c.remediation else { continue }
            findings.append(Finding(
                id: "check.\(c.id)", severity: severity, category: c.category, title: c.title,
                problem: c.summary, whyItMatters: fix.whyItMatters, steps: fix.steps,
                example: fix.example, risk: fix.risk, relatedCheckIDs: [c.id], isCorrelated: false,
                priority: priority(severity: severity, impact: c.impact, weight: c.weight)))
        }

        return findings.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.title < $1.title
        }
    }

    /// Priorità: prima la gravità (fasce da 1000), poi impatto × peso, con bonus per i problemi correlati.
    /// Un problema Critico precede sempre qualsiasi Attenzione, anche a impatto basso.
    static func priority(severity: FindingSeverity, impact: Impact, weight: Double, correlated: Bool = false) -> Int {
        let tier: Int
        switch severity {
        case .critical: tier = 2000
        case .warning: tier = 1000
        case .suggestion: tier = 0
        }
        let score = Int(100 * Double(impact.multiplier) * min(max(weight, 0.5), 3)) + (correlated ? 40 : 0)
        return tier + min(score, 999)
    }

    // MARK: - Regole di correlazione

    static let correlationRules: [CorrelationRule] = [

        // SMBIOS incompatibile con la GPU + accelerazione video assente.
        CorrelationRule(id: "corr.smbiosGPU", supersedes: ["smbios.gpuCoherence", "gpu.videoDecode"]) { i in
            guard i.isBad("smbios.gpuCoherence"), i.isBad("gpu.videoDecode") else { return nil }
            return Finding(
                id: "corr.smbiosGPU", severity: .critical, category: .graphics,
                title: L("SMBIOS incompatibile con la configurazione GPU"),
                problem: L("Il modello %@ non corrisponde alle GPU attive e la decodifica video hardware non funziona: i due problemi hanno la stessa causa.", "\(i.profile.modelIdentifier)"),
                whyItMatters: L("macOS sceglie il motore video (Quick Sync della iGPU o UVD/VCN della GPU AMD) in base allo SMBIOS. Con una combinazione sbagliata i video usano la CPU, i consumi salgono e i contenuti protetti (Apple TV+, Netflix in Safari) non si riproducono."),
                steps: [
                    L("Scegli lo SMBIOS in base alle GPU: iMac19,1/20,x con iGPU headless + dGPU AMD; iMacPro1,1/MacPro7,1 se la iGPU non c'è."),
                    L("Imposta il framebuffer headless per la iGPU se i display sono collegati alla dGPU."),
                    L("Riavvia e verifica la decodifica con la sezione Grafica di questa app.")
                ],
                example: i.checks["smbios.gpuCoherence"]?.remediation?.example,
                risk: L("Cambiare SMBIOS cambia l'identità della macchina per iCloud: tieni una EFI di backup."),
                relatedCheckIDs: ["smbios.gpuCoherence", "gpu.videoDecode", "smbios.model"], isCorrelated: true,
                priority: priority(severity: .critical, impact: .high, weight: 2, correlated: true))
        },

        // Niente Metal → UI scattosa e consumi alti.
        CorrelationRule(id: "corr.noMetal", supersedes: ["gpu.metal", "gpu.vram"]) { i in
            guard i.isCritical("gpu.metal") else { return nil }
            let cpuNote = i.isBad("cpu.xcpm") ? L(" In più il power management della CPU non è nativo, quindi la CPU lavora a frequenze alte per disegnare l'interfaccia.") : ""
            return Finding(
                id: "corr.noMetal", severity: .critical, category: .graphics,
                title: L("Nessuna accelerazione Metal: interfaccia scattosa e consumi alti"),
                problem: L("La GPU non fornisce accelerazione Metal, quindi WindowServer disegna tutto con la CPU.") + cpuNote,
                whyItMatters: L("Su un Mac ogni animazione, video e finestra passa da Metal. Senza, l'interfaccia è lenta, le ventole girano di più e molte app (Final Cut, Logic, Safari con WebGL) non funzionano o crashano."),
                steps: [
                    L("Verifica nella sezione Grafica quale GPU è in uso e se è supportata."),
                    L("iGPU Intel: imposta AAPL,ig-platform-id corretto in DeviceProperties e verifica che WhateverGreen sia caricato."),
                    L("GPU AMD: controlla che non sia disattivata da -wegnoegpu e che il BIOS abbia Above 4G Decoding e CSM impostati come da guida."),
                    L("GPU NVIDIA recenti: non hanno driver, serve una GPU AMD supportata.")
                ],
                example: "DeviceProperties ▸ PciRoot(0x0)/Pci(0x2,0x0)\n  AAPL,ig-platform-id = <07009B3E>",
                risk: L("Un framebuffer errato può causare schermo nero: prova da chiavetta USB."),
                relatedCheckIDs: ["gpu.metal", "gpu.vram", "gpu.support", "cpu.xcpm"], isCorrelated: true,
                priority: priority(severity: .critical, impact: .high, weight: 3, correlated: true))
        },

        // Asserzioni attive + risvegli anomali o sleep non affidabile.
        CorrelationRule(id: "corr.sleepBlocked", supersedes: ["sleep.assertions"]) { i in
            guard i.isBad("sleep.assertions"), i.isBad("sleep.wakeReasons") || i.isBad("sleep.settings") else { return nil }
            return Finding(
                id: "corr.sleepBlocked", severity: .warning, category: .connectivity,
                title: L("Lo sleep è bloccato o instabile"),
                problem: L("Ci sono processi che impediscono lo stop e il registro mostra risvegli o impostazioni anomale: il sistema difficilmente si comporta come un Mac durante lo sleep."),
                whyItMatters: L("Uno sleep affidabile riduce consumi e usura; asserzioni persistenti e risvegli spontanei tengono il sistema sempre acceso."),
                steps: [
                    L("Esamina le asserzioni elencate nel controllo «Asserzioni che bloccano lo sleep» e chiudi le app responsabili."),
                    L("Controlla le cause di risveglio e la mappa USB."),
                    L("Applica le impostazioni pmset consigliate per un desktop.")
                ],
                example: "pmset -g assertions\npmset -g log | grep -E \"Wake from|DarkWake\"",
                risk: nil,
                relatedCheckIDs: ["sleep.assertions", "sleep.wakeReasons", "sleep.settings"], isCorrelated: true,
                priority: priority(severity: .warning, impact: .high, weight: 1.5, correlated: true))
        },

        // Porte USB non mappate + wake da XHC.
        CorrelationRule(id: "corr.usbWake", supersedes: ["usb.mapping", "usb.portLimit", "sleep.wakeReasons"]) { i in
            let usbBad = i.isBad("usb.mapping") || i.isBad("usb.portLimit")
            let wakeDetected = i.checks["sleep.wakeReasons"]?.detected.uppercased().contains("XHC") ?? false
            guard usbBad, i.isBad("sleep.wakeReasons") || wakeDetected else { return nil }
            return Finding(
                id: "corr.usbWake", severity: .critical, category: .usb,
                title: L("Porte USB non mappate causano risvegli immediati"),
                problem: L("La mappa USB è incompleta o supera il limite di 15 porte e il registro mostra risvegli causati dal controller USB (XHC)."),
                whyItMatters: L("Su un Mac il controller USB conosce solo le porte reali. Porte fantasma o non dichiarate generano eventi che svegliano il sistema subito dopo lo stop."),
                steps: [
                    L("Crea una mappa USB con USBToolBox (max 15 porte per controller, tipi corretti, Bluetooth come Interna)."),
                    L("Disattiva XhciPortLimit e rimuovi USBInjectAll."),
                    L("Dopo il riavvio metti in stop il sistema e verifica con `pmset -g log` che non compaia più «due to XHC».")
                ],
                example: "Kernel ▸ Quirks ▸ XhciPortLimit = false\nKernel ▸ Add: USBToolBox.kext, UTBMap.kext",
                risk: L("Escludere per errore la porta di tastiera/mouse può impedire di usare il sistema: tieni una EFI di backup."),
                relatedCheckIDs: ["usb.mapping", "usb.portLimit", "sleep.wakeReasons"], isCorrelated: true,
                priority: priority(severity: .critical, impact: .high, weight: 2, correlated: true))
        },

        // Power management CPU non nativo + SMBIOS non adatto.
        CorrelationRule(id: "corr.powerSMBIOS", supersedes: ["cpu.xcpm"]) { i in
            guard i.isCritical("cpu.xcpm"), i.isBad("smbios.model") else { return nil }
            return Finding(
                id: "corr.powerSMBIOS", severity: .critical, category: .cpuPower,
                title: L("Power management CPU non nativo e SMBIOS non adatto"),
                problem: L("XCPM non è attivo e lo SMBIOS non corrisponde alla CPU: macOS non ha un profilo energetico corretto per il processore."),
                whyItMatters: L("XCPM usa i profili di frequenza del modello SMBIOS. Con entrambi i problemi la CPU resta a frequenze alte o non sale in boost: consumi, temperature e prestazioni peggiorano."),
                steps: [
                    L("Imposta uno SMBIOS consigliato per la tua generazione (vedi «Modello SMBIOS»)."),
                    L("Abilita XCPM: SSDT-PLUG se necessario, CFG Lock disattivato nel BIOS o AppleXcpmCfgLock."),
                    L("Riesegui la scansione e verifica che machdep.xcpm.mode sia 1.")
                ],
                example: i.checks["cpu.xcpm"]?.remediation?.example,
                risk: L("Modificare lo SMBIOS cambia l'identità della macchina per iCloud."),
                relatedCheckIDs: ["cpu.xcpm", "smbios.model"], isCorrelated: true,
                priority: priority(severity: .critical, impact: .high, weight: 2.5, correlated: true))
        },

        // Identità per i servizi Apple incompleta.
        CorrelationRule(id: "corr.iServices", supersedes: ["smbios.rom", "smbios.mlb"]) { i in
            let bad = ["net.en0Builtin", "smbios.serial", "smbios.mlb", "smbios.rom", "smbios.uuid"].filter { i.isBad($0) }
            guard bad.count >= 2 else { return nil }
            let severity: FindingSeverity = i.isCritical("net.en0Builtin") || i.isCritical("smbios.serial") ? .critical : .warning
            return Finding(
                id: "corr.iServices", severity: severity,
                category: .system,
                title: L("Identità per iCloud, iMessage e FaceTime incompleta"),
                problem: L("Più identificativi usati dai servizi Apple sono assenti o incoerenti: %@.", "\(bad.compactMap { i.checks[$0]?.title }.joined(separator: ", "))"),
                whyItMatters: L("Apple verifica insieme seriale, MLB, ROM, UUID ed en0 integrata. Valori incoerenti portano a errori di attivazione o al blocco di iMessage."),
                steps: [
                    L("Genera un set SMBIOS completo (seriale, MLB, UUID) per il modello in uso."),
                    L("Imposta ROM = MAC di en0 e verifica che en0 sia integrata."),
                    L("Esegui l'accesso a iCloud prima di iMessage/FaceTime e, se compare un codice cliente, contatta il supporto Apple.")
                ],
                example: nil,
                risk: L("Non usare seriali di Mac reali."),
                relatedCheckIDs: bad, isCorrelated: true,
                priority: priority(severity: severity, impact: .high, weight: 2, correlated: true))
        },

        // Temperatura alta + power management non nativo o throttling.
        CorrelationRule(id: "corr.thermalNoXCPM", supersedes: ["cpu.temperature"]) { i in
            guard i.isBad("cpu.temperature"), i.isBad("cpu.xcpm") || i.isBad("cpu.throttling") else { return nil }
            return Finding(
                id: "corr.thermalNoXCPM", severity: .warning, category: .cpuPower,
                title: L("Temperature alte legate al power management"),
                problem: L("La CPU è calda e il power management non è nativo o c'è throttling: la CPU probabilmente non scende negli stati di risparmio energetico."),
                whyItMatters: L("Su un Mac la CPU a riposo resta fresca grazie a P-state e C-state gestiti da XCPM."),
                steps: [L("Risolvi prima il controllo XCPM."), L("Abilita i C-state nel BIOS."), L("Verifica dissipatore e curve ventole.")],
                example: nil, risk: nil,
                relatedCheckIDs: ["cpu.temperature", "cpu.xcpm", "cpu.throttling"], isCorrelated: true,
                priority: priority(severity: .warning, impact: .high, weight: 1.5, correlated: true))
        }
    ]
}
