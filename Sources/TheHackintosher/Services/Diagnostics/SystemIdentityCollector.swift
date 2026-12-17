import Foundation

/// Identità di sistema: SMBIOS, seriali, SIP, AMFI, Secure Boot, FileVault e NVRAM.
struct SystemIdentityCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .system

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        let (hwItems, hwResult) = await context.systemProfiler("SPHardwareDataType")
        let (nvram, nvramResult) = await context.nvram()
        let csr = await context.run(.csrutil)
        let fde = await context.run(.fdesetup)
        [hwResult, nvramResult, csr, fde].forEach { m.log($0) }

        let modelEvidence = Evidence(kind: .sysctl, label: "sysctl hw.model / machdep.cpu.brand_string",
                                     content: "hw.model: \(p.modelIdentifier)\nCPU: \(p.cpuBrand)\nGPU: \(p.gpus.map(\.name).joined(separator: ", "))")

        // 1. Modello SMBIOS coerente con CPU/GPU.
        checkSMBIOSModel(m, p, modelEvidence)
        // 2. Supporto ufficiale del modello per la versione di macOS.
        checkOSSupport(m, p, modelEvidence)
        // 3. Coerenza SMBIOS ↔ configurazione GPU.
        checkGPUCoherence(m, p, modelEvidence)
        // 4. Seriale, MLB, ROM, UUID.
        checkSerials(m, p, hwItems.first, hwResult, nvramAvailable: nvram.available)
        // 5. Sicurezza: SIP, AMFI, Secure Boot, FileVault.
        checkSecurity(m, p, nvram: nvram, csr: csr, fde: fde)
        // 6. NVRAM.
        checkNVRAM(m, p, nvram: nvram, result: nvramResult)

        return m.result()
    }

    // MARK: - SMBIOS

    private func checkSMBIOSModel(_ m: ModuleBuilder, _ p: HardwareProfile, _ ev: Evidence) {
        let recommended = KnowledgeBase.recommendedSMBIOS(generation: p.cpuGeneration, vendor: p.cpuVendor,
                                                          laptop: p.isLaptop, hasIGPU: p.hasIntelIGPU,
                                                          hasDGPU: p.hasDiscreteGPU)
        let model = p.modelIdentifier
        let fix = Remediation(
            whyItMatters: L("Lo SMBIOS determina il profilo di power management (frequenze, C-state), i driver grafici caricati, la gestione USB e la compatibilità con gli aggiornamenti. Un modello incoerente con l'hardware causa consumi più alti, problemi di sleep e DRM."),
            steps: [
                L("Esegui un backup della partizione EFI su una chiavetta prima di modificare il config.plist."),
                L("In config.plist ▸ PlatformInfo ▸ Generic imposta SystemProductName su uno dei modelli consigliati: %@.", "\(recommended.joined(separator: ", "))"),
                L("Genera nuovi SystemSerialNumber, MLB e SystemUUID coerenti con il nuovo modello (es. con GenSMBIOS) e verifica che il seriale NON risulti valido su checkcoverage.apple.com."),
                L("Se cambi modello dopo aver configurato i servizi Apple, esci da iCloud/iMessage prima del riavvio.")
            ],
            example: "<key>SystemProductName</key>\n<string>\(recommended.first ?? "iMac20,1")</string>",
            risk: L("Cambiare SMBIOS modifica l'identità della macchina per i servizi Apple: tieni a portata di mano una EFI di backup funzionante.")
        )

        guard model != L("Sconosciuto"), !model.isEmpty, p.cpuVendor != .unknown else {
            m.check("smbios.model", .smbios, available: false, title: L("Modello SMBIOS"),
                    status: .notApplicable, detected: model, expected: "—", summary: "", evidence: [ev])
            return
        }
        if p.cpuVendor != .apple && KnowledgeBase.isAppleSiliconModel(model) {
            m.check("smbios.model", .smbios, title: L("Modello SMBIOS"), status: .critical,
                    detected: model, expected: recommended.joined(separator: " / "), impact: .high,
                    summary: L("Il modello dichiarato appartiene ad Apple Silicon ma la CPU è x86: aggiornamenti, driver e power management non possono funzionare correttamente."),
                    weight: 2, evidence: [ev], fix: fix)
            return
        }
        guard p.isHackintosh else {
            m.check("smbios.model", .smbios, title: L("Modello SMBIOS"), status: .ok,
                    detected: model, expected: model, impact: .low,
                    summary: L("Il sistema non mostra indizi di Hackintosh: lo SMBIOS è quello originale del Mac."), evidence: [ev])
            return
        }
        if recommended.contains(model) {
            m.check("smbios.model", .smbios, title: L("Modello SMBIOS"), status: .ok,
                    detected: model, expected: recommended.joined(separator: " / "), impact: .high,
                    summary: L("Il modello SMBIOS è tra quelli consigliati per %@ %@.", "\(p.cpuCodename ?? L("questa CPU"))", "\(p.isLaptop ? L("(portatile)") : L("(desktop)"))"),
                    weight: 2, evidence: [ev])
        } else {
            let laptopMismatch = KnowledgeBase.modelIsLaptop(model) != p.isLaptop
            m.check("smbios.model", .smbios, title: L("Modello SMBIOS"), status: laptopMismatch ? .critical : .warning,
                    detected: model, expected: recommended.joined(separator: " / "), impact: .high,
                    summary: laptopMismatch
                        ? L("Lo SMBIOS è di un %@ ma l'hardware è un %@: batteria, backlight e power management non saranno gestiti come su un Mac.", "\(KnowledgeBase.modelIsLaptop(model) ? L("portatile") : L("desktop"))", "\(p.isLaptop ? L("portatile") : L("desktop"))")
                        : L("Il modello non è tra quelli più fedeli all'hardware rilevato (%@). Funziona, ma il profilo energetico e grafico non è quello ideale.", "\(p.cpuCodename ?? p.cpuBrand)"),
                    weight: 2, evidence: [ev], fix: fix)
        }
    }

    private func checkOSSupport(_ m: ModuleBuilder, _ p: HardwareProfile, _ ev: Evidence) {
        guard let supported = KnowledgeBase.isModelSupported(p.modelIdentifier, macOSMajor: p.macOSMajor) else {
            m.check("smbios.osSupport", .smbios, title: L("Supporto ufficiale macOS per il modello"), status: .notApplicable,
                    detected: L("%@ su macOS %@", "\(p.modelIdentifier)", "\(p.macOSVersion)"), expected: L("Modello supportato ufficialmente"),
                    impact: .medium, summary: L("Tabella di compatibilità non disponibile per questa versione di macOS."), evidence: [ev])
            return
        }
        m.check("smbios.osSupport", .smbios, title: L("Supporto ufficiale macOS per il modello"),
                status: supported ? .ok : .warning,
                detected: L("%@ su macOS %@", "\(p.modelIdentifier)", "\(p.macOSVersion)"),
                expected: L("Modello supportato ufficialmente da macOS %@", "\(p.macOSMajor)"),
                impact: .medium,
                summary: supported
                    ? L("Apple supporta ufficialmente questo modello sulla versione installata: aggiornamenti OTA regolari.")
                    : L("Questo modello non è supportato ufficialmente da macOS %@: servono workaround (RestrictEvents, -no_compat_check) e gli aggiornamenti possono non comparire o richiedere un installer completo.", "\(p.macOSMajor)"),
                evidence: [ev],
                fix: Remediation(
                    whyItMatters: L("Un Mac reale riceve aggiornamenti delta da Aggiornamento Software. Con un modello non supportato gli aggiornamenti possono fallire o arrivare come installer completi."),
                    steps: [
                        L("Valuta uno SMBIOS supportato e coerente con la tua CPU (vedi controllo «Modello SMBIOS»)."),
                        L("In alternativa usa RestrictEvents con revpatch=sbvm per ricevere gli aggiornamenti mantenendo il modello attuale.")
                    ],
                    example: "boot-args: revpatch=sbvm"
                ))
    }

    private func checkGPUCoherence(_ m: ModuleBuilder, _ p: HardwareProfile, _ ev: Evidence) {
        guard p.isHackintosh, p.cpuVendor == .intel else {
            m.check("smbios.gpuCoherence", .smbios, title: L("Coerenza SMBIOS ↔ GPU"), status: .notApplicable,
                    detected: p.gpus.map(\.name).joined(separator: ", "), expected: "—",
                    impact: .medium, summary: L("Controllo pensato per Hackintosh con CPU Intel."), evidence: [ev])
            return
        }
        let model = p.modelIdentifier
        let igpuActive = p.gpus.contains { $0.vendor == .intel && $0.metalSupport != nil }
        var status: CheckStatus = .ok
        var summary = L("La combinazione di GPU attive è coerente con il modello %@.", "\(model)")
        var expected = L("GPU attive coerenti con il Mac reale")

        if KnowledgeBase.modelHasNoIGPU(model) {
            expected = L("Solo GPU dedicata AMD (il %@ reale non ha iGPU)", "\(model)")
            if !p.hasDiscreteGPU {
                status = .critical
                summary = L("%@ richiede una GPU dedicata AMD funzionante: senza, l'accelerazione grafica non è disponibile.", "\(model)")
            } else if igpuActive {
                status = .warning
                summary = L("Con %@ l'iGPU Intel non dovrebbe essere attiva: il Mac reale non la possiede e può causare conflitti di DRM e di sleep.", "\(model)")
            }
        } else if KnowledgeBase.modelIsIGPUOnly(model) {
            expected = L("iGPU Intel come GPU principale")
            if p.hasDiscreteGPU {
                status = .warning
                summary = L("%@ è un modello solo-iGPU ma è presente una GPU dedicata: il power management della dGPU e la decodifica video non sono ottimali.", "\(model)")
            }
        } else if model.hasPrefix("iMac") {
            expected = L("dGPU AMD per i display + iGPU Intel headless (Quick Sync)")
            let unusableDGPUs = p.gpus.filter { !$0.isIntegrated && $0.vendor != .intel && $0.metalSupport == nil }
            if !unusableDGPUs.isEmpty {
                status = .warning
                summary = L("%@ non ha driver né Metal in questa versione di macOS: il %@ reale usa una dGPU AMD. La scheda resta accesa senza essere usata e i display devono passare dall'iGPU.", "\(unusableDGPUs.map(\.name).joined(separator: ", "))", "\(model)")
            } else if !p.hasIntelIGPU {
                status = .warning
                summary = L("%@ su un Mac reale usa l'iGPU per Quick Sync/DRM. Senza iGPU (CPU serie F o iGPU disabilitata) considera iMacPro1,1 o MacPro7,1.", "\(model)")
            }
        }

        m.check("smbios.gpuCoherence", .smbios, title: L("Coerenza SMBIOS ↔ GPU"), status: status,
                detected: p.gpus.isEmpty ? L("Nessuna GPU rilevata") : p.gpus.map { "\($0.name)\($0.metalSupport == nil ? L(" (senza Metal)") : "")" }.joined(separator: ", "),
                expected: expected, impact: .high, summary: summary, weight: 1.5, evidence: [ev],
                fix: Remediation(
                    whyItMatters: L("macOS sceglie driver, decodifica video (VideoToolbox), DRM e gestione energetica in base al modello. Una combinazione GPU/SMBIOS incoerente produce video che non partono (Netflix/Apple TV+), consumi alti e sleep instabile."),
                    steps: [
                        L("Allinea lo SMBIOS alla configurazione reale delle GPU (vedi SMBIOS consigliati nel controllo «Modello SMBIOS»)."),
                        L("Con dGPU AMD + iMac19,1/20,x usa un ig-platform-id headless per l'iGPU (es. 0x3E980003 per Coffee Lake)."),
                        L("Con iMacPro1,1/MacPro7,1 disabilita l'iGPU nel BIOS o non iniettare un framebuffer."),
                        L("GPU NVIDIA Pascal o più recenti non hanno driver: sostituiscila con una AMD supportata oppure disattivala (boot-arg -wegnoegpu o disable-gpu in DeviceProperties) e usa l'iGPU con un framebuffer con connettori.")
                    ],
                    example: "DeviceProperties ▸ PciRoot(0x0)/Pci(0x2,0x0)\n  AAPL,ig-platform-id = <0300983E>  // headless Coffee Lake",
                    risk: L("Un ig-platform-id errato può lasciare lo schermo nero: tieni una EFI di backup.")
                ))
    }

    // MARK: - Seriali

    private func checkSerials(_ m: ModuleBuilder, _ p: HardwareProfile, _ hw: PValue?, _ hwResult: CommandResult, nvramAvailable: Bool) {
        let serial = (p.serialNumber ?? "").trimmingCharacters(in: .whitespaces)
        let serialEvidence = Evidence(kind: .systemProfiler, label: "system_profiler SPHardwareDataType",
                                      content: "serial_number: \(serial)\nplatform_UUID: \(p.hardwareUUID ?? "—")")
        let upper = serial.uppercased()
        let formatOK = (serial.count == 12 || serial.count == 11 || serial.count == 10)
            && upper.allSatisfy { $0.isLetter || $0.isNumber } && upper == serial
        let placeholder = KnowledgeBase.placeholderSerials.contains(upper) || upper.contains("0000000")

        m.check("smbios.serial", .services, available: hw != nil, title: L("Numero di serie"), status: placeholder ? .critical : (formatOK ? .ok : .warning),
                detected: serial.isEmpty ? L("Assente") : serial, expected: L("12 caratteri alfanumerici maiuscoli, coerenti con il modello"),
                impact: .high,
                summary: placeholder
                    ? L("Il seriale è vuoto o un valore segnaposto: iCloud, iMessage, FaceTime e App Store non funzioneranno in modo affidabile.")
                    : (formatOK ? L("Il formato del seriale è valido (controllo formale, non verifica presso Apple).") : L("Il formato del seriale non corrisponde a quello di un Mac reale.")),
                weight: 1.5, evidence: [serialEvidence],
                fix: Remediation(
                    whyItMatters: L("I servizi Apple (iCloud, iMessage, FaceTime, App Store) identificano la macchina tramite seriale, MLB, ROM e UUID."),
                    steps: [
                        L("Genera un set completo SMBIOS con GenSMBIOS per il modello in uso."),
                        L("Inserisci SystemSerialNumber, MLB e SystemUUID in PlatformInfo ▸ Generic."),
                        L("Verifica su checkcoverage.apple.com che il seriale risulti NON valido (per non usare il seriale di un Mac reale).")
                    ],
                    risk: L("Non usare mai il seriale di un Mac esistente: può causare blocchi dell'Apple ID.")
                ))

        // MLB
        let mlb = p.mlb ?? ""
        let mlbOK = mlb.count == 13 || mlb.count == 17
        m.check("smbios.mlb", .services, available: nvramAvailable, title: L("MLB (Main Logic Board)"),
                status: mlb.isEmpty ? (p.isHackintosh ? .warning : .notApplicable) : (mlbOK ? .ok : .warning),
                detected: mlb.isEmpty ? L("Non esposto in NVRAM") : mlb, expected: L("13 o 17 caratteri, coerente con il seriale"),
                impact: .medium,
                summary: mlb.isEmpty
                    ? L("La variabile MLB non è leggibile in NVRAM: iMessage/FaceTime potrebbero non attivarsi.")
                    : (mlbOK ? L("La MLB ha una lunghezza valida.") : L("La MLB ha una lunghezza anomala.")),
                evidence: [Evidence(kind: .nvram, label: "nvram \(KnowledgeBase.appleVendorGUID):MLB", content: mlb.isEmpty ? L("(assente)") : mlb)],
                fix: Remediation(
                    whyItMatters: L("La MLB è uno degli identificativi usati da Apple per l'attivazione di iMessage e FaceTime."),
                    steps: [L("Imposta PlatformInfo ▸ Generic ▸ MLB con il valore generato insieme al seriale (GenSMBIOS)."),
                            L("Assicurati che PlatformInfo ▸ UpdateNVRAM sia attivo.")]
                ))

        // ROM ↔ MAC en0
        let rom = (p.romHex ?? "").lowercased()
        let mac = (p.primaryMAC ?? "").replacingOccurrences(of: ":", with: "").lowercased()
        let romStatus: CheckStatus
        let romSummary: String
        if rom.isEmpty {
            romStatus = p.isHackintosh ? .warning : .notApplicable
            romSummary = L("La ROM non è leggibile in NVRAM.")
        } else if rom == "000000000000" || rom.count != 12 {
            romStatus = .warning
            romSummary = L("La ROM è nulla o di lunghezza anomala (attesi 6 byte).")
        } else if !mac.isEmpty && rom != mac {
            romStatus = .warning
            romSummary = L("La ROM è valida ma non coincide con il MAC di en0, come avviene su un Mac reale.")
        } else {
            romStatus = .ok
            romSummary = L("La ROM corrisponde al MAC dell'interfaccia en0, come su un Mac reale.")
        }
        m.check("smbios.rom", .services, available: nvramAvailable, title: L("ROM ↔ indirizzo MAC en0"), status: romStatus,
                detected: rom.isEmpty ? "—" : rom, expected: mac.isEmpty ? L("6 byte, uguale al MAC di en0") : mac,
                impact: .medium, summary: romSummary,
                evidence: [Evidence(kind: .nvram, label: L("ROM (NVRAM) e ifconfig en0"), content: "ROM: \(rom)\nen0: \(p.primaryMAC ?? "—")")],
                fix: Remediation(
                    whyItMatters: L("Apple usa la ROM per identificare il Mac. Una ROM coerente con il MAC della scheda di rete integrata riduce i problemi di attivazione dei servizi."),
                    steps: [L("Imposta PlatformInfo ▸ Generic ▸ ROM con i 6 byte del MAC di en0 (senza i due punti).")],
                    example: "<key>ROM</key>\n<data>\(Data(hexString: mac)?.base64EncodedString() ?? "ESIzRFVm")</data>"
                ))

        // UUID
        let uuid = (p.hardwareUUID ?? "").uppercased()
        let uuidPlaceholder = KnowledgeBase.placeholderUUIDs.contains(uuid)
        m.check("smbios.uuid", .services, available: hw != nil, title: L("UUID di sistema"), status: uuid.isEmpty || uuidPlaceholder ? .warning : .ok,
                detected: uuid.isEmpty ? L("Assente") : uuid, expected: L("UUID univoco generato"),
                impact: .medium,
                summary: uuidPlaceholder ? L("L'UUID è un valore predefinito del firmware: più macchine potrebbero condividerlo.") : L("UUID univoco presente."),
                evidence: [hwResult.evidence(label: "system_profiler SPHardwareDataType", kind: .systemProfiler, maxLength: 4000)],
                fix: Remediation(
                    whyItMatters: L("Un UUID duplicato o segnaposto può confondere iCloud e i servizi di sincronizzazione."),
                    steps: [L("Genera un SystemUUID con `uuidgen` e inseriscilo in PlatformInfo ▸ Generic ▸ SystemUUID.")],
                    example: "$ uuidgen"
                ))
    }

    // MARK: - Sicurezza

    private func checkSecurity(_ m: ModuleBuilder, _ p: HardwareProfile, nvram: NVRAMStore, csr: CommandResult, fde: CommandResult) {
        let sip = TextParsers.parseCsrutil(csr.stdout)
        let csrConfig = nvram.data("csr-active-config")?.hexString ?? nvram.string("csr-active-config") ?? "—"
        let sipStatus: CheckStatus
        switch sip {
        case .enabled: sipStatus = .ok
        case .custom, .disabled: sipStatus = .warning
        case .unknown: sipStatus = .notApplicable
        }
        let sipLabel: String
        switch sip {
        case .enabled: sipLabel = L("attivo")
        case .disabled: sipLabel = L("non attivo")
        case .custom: sipLabel = L("personalizzato")
        case .unknown: sipLabel = L("Sconosciuto")
        }
        m.check("security.sip", .stability, available: sipStatus != .notApplicable, title: L("System Integrity Protection (SIP)"), status: sipStatus,
                detected: L("%@ (csr-active-config: %@)", "\(sipLabel)", "\(csrConfig)"), expected: L("attivo (csr-active-config 00000000)"),
                impact: .medium,
                summary: sip == .enabled
                    ? L("SIP è attivo come su un Mac originale.")
                    : L("SIP è disattivato o parziale: il sistema è più esposto e alcuni aggiornamenti possono fallire o essere offerti come installer completi."),
                evidence: [csr.evidence(), Evidence(kind: .nvram, label: "csr-active-config", content: csrConfig)],
                fix: Remediation(
                    whyItMatters: L("Su un Mac reale SIP protegge file di sistema e kext. Disattivarlo è necessario solo per patch specifiche (es. OCLP per GPU legacy)."),
                    steps: [L("Se non usi patch root (OCLP), imposta csr-active-config a 00000000 in NVRAM ▸ Add ▸ 7C436110-…"),
                            L("Aggiungi csr-active-config anche in NVRAM ▸ Delete per forzare il nuovo valore e riavvia.")],
                    example: "<key>csr-active-config</key>\n<data>AAAAAA==</data>",
                    risk: L("Se usi patch root di OpenCore Legacy Patcher, riattivare SIP può disabilitarle.")
                ))

        let bootArgs = p.bootArgs
        let amfiOff = bootArgs.contains("amfi_get_out_of_my_way") || bootArgs.contains("amfi=0x80") || bootArgs.contains("-amfipassbeta")
        m.check("security.amfi", .stability, available: nvram.available, title: L("AppleMobileFileIntegrity (AMFI)"), status: amfiOff ? .warning : .ok,
                detected: amfiOff ? L("Disattivata/aggirata tramite boot-args") : L("Attiva"), expected: L("Attiva"),
                impact: .medium,
                summary: amfiOff ? L("AMFI è disattivata: alcune app (es. con entitlement, Camera/Microfono) possono comportarsi in modo anomalo.") : L("AMFI attiva come su un Mac reale."),
                evidence: [Evidence(kind: .nvram, label: "boot-args", content: bootArgs.isEmpty ? L("(vuoto)") : bootArgs)],
                fix: Remediation(
                    whyItMatters: L("AMFI verifica le firme del codice; disattivarla riduce la sicurezza e rompe i permessi di alcune app."),
                    steps: [L("Rimuovi amfi_get_out_of_my_way / amfi=0x80 dai boot-args, salvo necessità di patch root (OCLP).")]
                ))

        // Secure Boot: OpenCore pubblica il modello in uso nella variabile OC; macOS non espone lo stato in modo diretto.
        let secureBootModel = nvram.openCore("SecureBootModel")?.string
            ?? nvram.string("\(KnowledgeBase.appleVendorGUID):AppleSecureBootPolicy")
        m.check("security.secureboot", .stability, title: L("Apple Secure Boot (indicativo)"),
                status: secureBootModel == nil ? .notApplicable : .ok,
                detected: secureBootModel ?? L("Non esposto in NVRAM"), expected: L("SecureBootModel Default o modello coerente"),
                impact: .low,
                summary: L("Lo stato di Apple Secure Boot non è esposto in modo affidabile su Hackintosh: verifica in config.plist ▸ Misc ▸ Security ▸ SecureBootModel (Default consigliato)."),
                evidence: [Evidence(kind: .nvram, label: L("Variabili Secure Boot"), content: secureBootModel ?? L("(nessuna variabile pubblicata)"))])

        let fv = TextParsers.parseFileVault(fde.stdout)
        m.check("security.filevault", .services, available: fv != nil, title: "FileVault", status: fv == nil ? .notApplicable : (fv == true ? .ok : .warning),
                detected: fv == nil ? L("Sconosciuto") : (fv == true ? L("Attivo") : L("Disattivo")), expected: L("Attivo"),
                impact: .low,
                summary: fv == true ? L("Il disco di sistema è cifrato come su un Mac moderno.") : L("FileVault non è attivo: i dati non sono cifrati a riposo."),
                weight: 0.5, evidence: [fde.evidence()],
                fix: Remediation(
                    whyItMatters: L("Su un Mac reale FileVault è consigliato e supportato pienamente. Su Hackintosh richiede alcuni driver/quirk in OpenCore."),
                    steps: [L("Verifica in OpenCore: UEFI ▸ ProtocolOverrides ▸ FirmwareVolume = true, UEFI ▸ Output ▸ ProvideConsoleGop = true."),
                            L("Attiva FileVault da Impostazioni di Sistema ▸ Privacy e sicurezza.")],
                    risk: L("Prima di attivare FileVault assicurati di poter avviare con una EFI di backup e conserva la chiave di recupero.")
                ))
    }

    // MARK: - NVRAM

    private func checkNVRAM(_ m: ModuleBuilder, _ p: HardwareProfile, nvram: NVRAMStore, result: CommandResult) {
        let persistentHints = ["SystemAudioVolume", "prev-lang:kbd", "bluetoothActiveControllerInfo", "LocationServicesEnabled"]
        let found = persistentHints.filter { nvram.values[$0] != nil }
        let status: CheckStatus = found.isEmpty ? .warning : .ok
        m.check("system.nvram", .stability, available: nvram.available, title: "NVRAM", status: status,
                detected: nvram.available ? L("%@ variabili; persistenti tipiche: %@", "\(nvram.values.count)", "\(found.isEmpty ? L("nessuna") : found.joined(separator: ", "))") : L("Non leggibile"),
                expected: L("NVRAM nativa con variabili di sistema persistenti"),
                impact: .medium,
                summary: status == .ok
                    ? L("La NVRAM è leggibile e contiene variabili che macOS scrive durante l'uso: indice di NVRAM funzionante.")
                    : L("La NVRAM non contiene le variabili che macOS normalmente salva: potrebbe essere emulata o non persistente (volume audio, disco di avvio e lingua non vengono ricordati)."),
                evidence: [Evidence(kind: .nvram, label: "nvram -xp", content: nvram.available ? L("Chiavi tipiche presenti: ") + found.joined(separator: ", ") : (result.succeeded ? L("Non leggibile") : result.failureDescription))],
                fix: Remediation(
                    whyItMatters: L("Su un Mac la NVRAM conserva disco di avvio, volume, lingua e impostazioni di sicurezza. Senza NVRAM persistente il comportamento all'avvio diventa imprevedibile."),
                    steps: [L("Verifica il test NVRAM della guida Dortania: imposta `sudo nvram myvar=test`, riavvia e controlla con `nvram myvar`."),
                            L("Su chipset 300 serie serve spesso SSDT-PMC; in alternativa valuta la NVRAM emulata.")],
                    example: "$ sudo nvram myvar=test\n# riavvio\n$ nvram myvar"
                ))
    }
}

extension Data {
    /// Crea `Data` da una stringa esadecimale (es. "a1b2c3"). `nil` se non valida.
    init?(hexString: String) {
        let clean = hexString.filter(\.isHexDigit)
        guard clean.count % 2 == 0, !clean.isEmpty else { return nil }
        var bytes = [UInt8]()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let b = UInt8(clean[index..<next], radix: 16) else { return nil }
            bytes.append(b)
            index = next
        }
        self.init(bytes)
    }
}
