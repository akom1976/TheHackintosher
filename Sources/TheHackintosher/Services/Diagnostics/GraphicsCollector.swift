import Foundation

/// Grafica: GPU, Metal, VideoToolbox (decode/encode), VRAM, framebuffer e display.
struct GraphicsCollector: DiagnosticCollector {
    let category: DiagnosticCategory = .graphics

    func collect(context: DiagnosticContext, profile p: HardwareProfile) async -> ModuleResult {
        let m = ModuleBuilder(category)
        let (_, spResult) = await context.systemProfiler("SPDisplaysDataType")
        let (pci, pciResult) = await context.pciDevices()
        let (kexts, _) = await context.loadedKexts()
        m.log(spResult)
        m.log(pciResult, label: L("ioreg -l -r -c IOPCIDevice (dispositivi PCI)"))

        // API native, eseguite fuori dal main thread.
        let native = context.native
        let metal = await Task.detached(priority: .userInitiated) { native.metalDevices() }.value
        let video = await Task.detached(priority: .userInitiated) { native.videoAcceleration() }.value

        let gpuEvidence = spResult.evidence(label: "system_profiler SPDisplaysDataType", kind: .systemProfiler, maxLength: 8000)
        let metalEvidence = Evidence(kind: .api, label: "MTLCopyAllDevices()",
                                     content: metal.all.isEmpty ? L("(nessun dispositivo Metal)") :
                                        metal.all.map { "\($0.name) · lowPower=\($0.isLowPower) headless=\($0.isHeadless) removable=\($0.isRemovable) workingSet=\($0.recommendedWorkingSetMB) MB mac2=\($0.supportsMac2)" }.joined(separator: "\n"))

        // 1. Metal.
        let metalOK = metal.defaultDevice != nil
        m.check("gpu.metal", .graphics, title: L("Accelerazione Metal"), status: metalOK ? .ok : .critical,
                detected: metal.defaultDevice.map { L("Dispositivo predefinito: %@", "\($0)") } ?? L("Nessun dispositivo Metal"),
                expected: L("GPU con supporto Metal"), impact: .high,
                summary: metalOK
                    ? L("La GPU fornisce accelerazione Metal: interfaccia fluida, effetti e app professionali accelerate.")
                    : L("Nessuna accelerazione grafica: l'interfaccia è disegnata dalla CPU, risulta scattosa e i consumi aumentano. Molte app non si avviano."),
                weight: 3, evidence: [metalEvidence, gpuEvidence],
                fix: Remediation(
                    whyItMatters: L("Ogni Mac moderno dipende da Metal per WindowServer, Safari, video e app creative. Senza Metal l'esperienza è lontanissima da quella di un Mac reale."),
                    steps: [L("Verifica che la GPU sia supportata dalla tua versione di macOS (vedi controllo «GPU rilevate»)."),
                            L("Per iGPU Intel imposta un AAPL,ig-platform-id corretto in DeviceProperties e carica WhateverGreen."),
                            L("Per GPU AMD verifica che non sia disattivata da -wegnoegpu o da una SSDT e che il BIOS non forzi la iGPU come primaria in modo errato."),
                            L("Le GPU NVIDIA moderne non hanno driver: serve una GPU AMD supportata.")],
                    risk: L("Un framebuffer errato può portare a schermo nero: prova le modifiche da una chiavetta con EFI di test.")
                ))

        // 2. Elenco GPU e supporto.
        checkGPUSupport(m, p, gpuEvidence: gpuEvidence, dataAvailable: spResult.hasOutput || pciResult.hasOutput)

        // 3. VRAM sospetta (sintomo classico di mancata accelerazione).
        let lowVRAM = p.gpus.filter { gpu in
            guard let v = gpu.vram else { return false }
            let mb = Int(v.split(separator: " ").first ?? "") ?? 0
            return v.contains("MB") && mb > 0 && mb <= 16
        }
        if !p.gpus.isEmpty {
            m.check("gpu.vram", .graphics, title: L("Memoria video (VRAM)"), status: lowVRAM.isEmpty ? .ok : .critical,
                    detected: p.gpus.map { "\($0.name): \($0.vram ?? L("condivisa/n.d."))" }.joined(separator: "\n"),
                    expected: L("≥ 1536 MB (iGPU) o VRAM reale della scheda"), impact: .high,
                    summary: lowVRAM.isEmpty ? L("Quantità di VRAM plausibile.") : L("VRAM di pochi MB: tipico di un framebuffer non inizializzato (nessuna accelerazione)."),
                    weight: 1.5, evidence: [gpuEvidence],
                    fix: Remediation(whyItMatters: L("Una VRAM di 3–7 MB indica che macOS usa un driver di ripiego senza accelerazione."),
                                     steps: [L("Configura il framebuffer (ig-platform-id) o i parametri della dGPU come indicato nel controllo Metal."),
                                             L("Per iGPU con poca DVMT nel BIOS usa framebuffer-stolenmem/fbmem o imposta DVMT Pre-Allocated a 64 MB.")]))
        }

        // 4–5. VideoToolbox decode/encode.
        let videoEvidence = Evidence(kind: .api, label: "VideoToolbox",
                                     content: "VTIsHardwareDecodeSupported(H.264) = \(video.h264Decode)\nVTIsHardwareDecodeSupported(HEVC) = \(video.hevcDecode)\nEncoder HW H.264: \(video.h264HardwareEncoders.joined(separator: ", ").ifEmpty(L("nessuno")))\nEncoder HW HEVC: \(video.hevcHardwareEncoders.joined(separator: ", ").ifEmpty(L("nessuno")))")
        let decodeStatus: CheckStatus = video.h264Decode && video.hevcDecode ? .ok : (video.h264Decode ? .warning : .critical)
        m.check("gpu.videoDecode", .graphics, title: L("Decodifica video hardware (H.264 / HEVC)"), status: decodeStatus,
                detected: "H.264: \(video.h264Decode ? L("Sì") : L("No")) · HEVC: \(video.hevcDecode ? L("Sì") : L("No"))",
                expected: L("H.264 e HEVC accelerati"), impact: .high,
                summary: decodeStatus == .ok ? L("La riproduzione video è accelerata in hardware, come su un Mac reale.")
                    : L("La decodifica video non è (completamente) accelerata: riproduzione a scatti, CPU alta, DRM (Apple TV+, Netflix in Safari) non disponibile."),
                weight: 1.5, evidence: [videoEvidence],
                fix: Remediation(
                    whyItMatters: L("Su un Mac la decodifica video avviene in hardware: consumi bassi e riproduzione fluida anche in 4K HDR."),
                    steps: [L("Con iMac19,1/20,x mantieni attiva l'iGPU in modalità headless (Quick Sync)."),
                            L("Con iMacPro1,1/MacPro7,1 la decodifica è affidata alla GPU AMD: verifica che sia attiva e supportata."),
                            L("Controlla con VideoProc o `VDADecoderChecker` dopo le modifiche.")],
                    example: "AAPL,ig-platform-id = <0300983E>  // Coffee Lake headless"
                ))
        let encodeStatus: CheckStatus = video.h264Encode && video.hevcEncode ? .ok : (video.h264Encode ? .warning : .warning)
        m.check("gpu.videoEncode", .graphics, title: L("Codifica video hardware"), status: encodeStatus,
                detected: "H.264: \(video.h264Encode ? L("Sì") : L("No")) · HEVC: \(video.hevcEncode ? L("Sì") : L("No"))",
                expected: L("Encoder hardware H.264 e HEVC"), impact: .medium,
                summary: encodeStatus == .ok ? L("Encoder hardware disponibili (export video, AirPlay, Sidecar, FaceTime).")
                    : L("Encoder hardware mancanti: export video lenti e funzioni come Sidecar/AirPlay to Mac possono non funzionare."),
                evidence: [videoEvidence],
                fix: Remediation(whyItMatters: L("Sidecar, AirPlay e l'export in Final Cut/iMovie usano l'encoder hardware della GPU."),
                                 steps: [L("Assicurati che l'iGPU (Quick Sync) o la GPU AMD siano attive con lo SMBIOS corretto."),
                                         L("Verifica che lo SMBIOS non sia un modello senza iGPU se ti affidi a Quick Sync.")]))

        // 6. Framebuffer Intel.
        checkFramebuffer(m, p, pci: pci, kexts: kexts, pciResult: pciResult)

        // 7. Display e connettori.
        checkDisplays(m, p, gpuEvidence: gpuEvidence)

        // 8. WhateverGreen.
        if p.isHackintosh && (p.hasIntelIGPU || p.gpus.contains(where: { $0.vendor == .amd })) {
            let weg = kexts.first { $0.bundleID == "as.vit9696.WhateverGreen" }
            m.check("gpu.whatevergreen", .graphics, title: "WhateverGreen", status: weg == nil ? .warning : .ok,
                    detected: weg.map { L("Caricato (%@)", "\($0.version)") } ?? L("Non caricato"), expected: L("Caricato"), impact: .medium,
                    summary: weg == nil ? L("WhateverGreen non è caricato: patch di framebuffer, DRM e connettori non vengono applicate.") : L("WhateverGreen gestisce framebuffer, connettori e DRM."),
                    evidence: [Evidence(kind: .kext, label: "kmutil showloaded", content: weg.map { "\($0.bundleID) (\($0.version))" } ?? L("(assente)"))],
                    fix: Remediation(whyItMatters: L("WhateverGreen corregge black screen, connettori, DRM e boot con GPU Intel/AMD."),
                                     steps: [L("Aggiungi WhateverGreen.kext (dopo Lilu) in EFI/OC/Kexts e in config.plist ▸ Kernel ▸ Add.")]))
        }
        return m.result()
    }

    // MARK: - Supporto GPU

    private func checkGPUSupport(_ m: ModuleBuilder, _ p: HardwareProfile, gpuEvidence: Evidence, dataAvailable: Bool) {
        guard !p.gpus.isEmpty else {
            // Senza dati (comandi non disponibili) non si può concludere che manchi una GPU.
            m.check("gpu.support", .graphics, title: L("GPU rilevate"), status: dataAvailable ? .critical : .notApplicable,
                    detected: dataAvailable ? L("Nessuna GPU") : L("Dati GPU non disponibili"),
                    expected: L("Almeno una GPU supportata"), impact: .high,
                    summary: L("Nessuna GPU rilevata da system_profiler o IORegistry."), weight: 2, evidence: [gpuEvidence])
            return
        }
        var problems: [String] = []
        var worst: CheckStatus = .ok
        for gpu in p.gpus {
            switch gpu.vendor {
            case .nvidia:
                problems.append(L("%@: nessun driver NVIDIA per macOS %@ (supporto terminato con High Sierra/Big Sur).", "\(gpu.name)", "\(p.macOSMajor)"))
                worst = .critical
            case .amd:
                if let id = gpu.deviceID, let family = KnowledgeBase.unsupportedAMDDeviceIDs[id] {
                    problems.append(L("%@: %@ non ha driver in macOS.", "\(gpu.name)", "\(family)"))
                    worst = .critical
                } else if gpu.metalSupport == nil {
                    problems.append(L("%@: nessun supporto Metal riportato.", "\(gpu.name)"))
                    worst = .critical
                }
            case .intel:
                let gen = p.cpuGeneration ?? 0
                if gen >= 11 {
                    problems.append(L("%@: le iGPU dalla 11ª generazione in poi non sono supportate (va disattivata o ignorata).", "\(gpu.name)"))
                    if worst == .ok { worst = .warning }
                } else if gen == 6 && p.macOSMajor >= 13 {
                    problems.append(L("%@: Skylake non è supportata da macOS 13+; serve spoof come Kaby Lake (device-id 0x591B).", "\(gpu.name)"))
                    if worst == .ok { worst = .warning }
                } else if gpu.metalSupport == nil {
                    problems.append(L("%@: nessun supporto Metal (framebuffer non configurato?).", "\(gpu.name)"))
                    if worst == .ok { worst = .warning }
                }
            default:
                break
            }
        }
        m.check("gpu.support", .graphics, title: L("GPU rilevate e supporto macOS"), status: worst,
                detected: p.gpus.map { "\($0.name) [\($0.vendor.label)\($0.deviceID.map { String(format: " 0x%04X", $0) } ?? "")] Metal: \($0.metalSupport ?? "no")" }.joined(separator: "\n"),
                expected: L("GPU Intel/AMD supportate nativamente da macOS %@", "\(p.macOSMajor)"), impact: .high,
                summary: problems.isEmpty ? L("Tutte le GPU rilevate hanno driver nativi e supporto Metal.") : problems.joined(separator: " "),
                weight: 2, evidence: [gpuEvidence],
                fix: Remediation(
                    whyItMatters: L("Una GPU senza driver non accelera nulla e può impedire lo sleep o causare kernel panic se non viene disattivata."),
                    steps: [L("Disattiva le GPU non supportate: boot-arg -wegnoegpu (tutte le dGPU) o SSDT/DeviceProperties disable-gpu-control per una specifica."),
                            L("Per Skylake su macOS 13+: DeviceProperties ▸ IGPU ▸ device-id = <1B590000> e AAPL,ig-platform-id di Kaby Lake."),
                            L("Valuta una GPU AMD Polaris, Vega, Navi 10 o Navi 21/22/23 per la piena compatibilità.")],
                    example: "boot-args: -wegnoegpu"
                ))
    }

    private func checkFramebuffer(_ m: ModuleBuilder, _ p: HardwareProfile, pci: [PCIDeviceInfo], kexts: [LoadedKext], pciResult: CommandResult) {
        guard let igpu = pci.first(where: { $0.isDisplayController && ($0.vendorID ?? 0) & 0xFFFF == 0x8086 }) else {
            m.check("gpu.framebuffer", .graphics, title: L("Framebuffer iGPU Intel"), status: .notApplicable,
                    detected: L("Nessuna iGPU Intel"), expected: "—", impact: .low, summary: L("Nessuna iGPU Intel attiva sul bus PCI."))
            return
        }
        let platformID = igpu.properties["AAPL,ig-platform-id"]?.int ?? igpu.properties["AAPL,snb-platform-id"]?.int
        let fbKext = kexts.first { $0.bundleID.hasPrefix("com.apple.driver.AppleIntel") && $0.bundleID.contains("Framebuffer") }
        let headless = platformID.map { KnowledgeBase.headlessPlatformIDs.contains($0) } ?? false
        let igpuHasDisplays = p.gpus.contains { $0.vendor == .intel && !$0.displays.isEmpty }
        let pidString = platformID.map { String(format: "0x%08X", $0) } ?? L("non impostato")

        var status: CheckStatus = .ok
        let usableDGPU = p.gpus.contains { !$0.isIntegrated && $0.vendor != .intel && $0.metalSupport != nil }
        var summary = L("Framebuffer Intel caricato con ig-platform-id %@%@.", "\(pidString)", "\(headless ? L(" (headless: iGPU usata per calcolo e Quick Sync)") : L(" (con connettori)"))")
        if !headless && igpuHasDisplays {
            summary += L(" I display sono collegati all'iGPU, quindi un framebuffer con connettori è la scelta corretta.")
        }
        if (p.cpuGeneration ?? 0) >= 11 {
            status = .notApplicable
            summary = L("iGPU non supportata da macOS su questa generazione.")
        } else if fbKext == nil {
            status = .critical
            summary = L("Nessun kext framebuffer Intel caricato: la iGPU non è accelerata.")
        } else if platformID == nil && p.isHackintosh {
            status = .warning
            summary = L("ig-platform-id non impostato: macOS usa il framebuffer predefinito, spesso non ottimale per connettori e VRAM.")
        } else if headless && igpuHasDisplays {
            status = .warning
            summary = L("Framebuffer headless ma ci sono display collegati alla iGPU: le uscite video della scheda madre non funzioneranno correttamente.")
        } else if !headless && usableDGPU && p.modelIdentifier.hasPrefix("iMac") && !igpuHasDisplays {
            status = .warning
            summary = L("Con una dGPU che pilota i display, su un iMac la iGPU dovrebbe usare un framebuffer headless (connector-less) per evitare conflitti e consumi inutili.")
        }
        m.check("gpu.framebuffer", .graphics, title: L("Framebuffer iGPU Intel"), status: status,
                detected: L("ig-platform-id %@ · kext %@", "\(pidString)", "\(fbKext?.bundleID ?? L("assente"))"),
                expected: usableDGPU && !igpuHasDisplays ? L("Framebuffer headless (dGPU per i display)") : L("Framebuffer con connettori (display sulla iGPU)"),
                impact: .medium, summary: summary,
                evidence: [Evidence(kind: .ioreg, label: "IOPCIDevice \(igpu.name) \(igpu.idDescription)",
                                    content: "AAPL,ig-platform-id = \(pidString)\ndevice-id = \(igpu.deviceID.map { String(format: "0x%04X", $0 & 0xFFFF) } ?? "?")")],
                fix: Remediation(
                    whyItMatters: L("Il framebuffer definisce connettori, VRAM e ruolo della iGPU. Su un iMac reale la iGPU è attiva ma senza display (headless) e fornisce Quick Sync."),
                    steps: [L("Scegli l'ig-platform-id dalla guida Dortania per la tua generazione: headless se i display sono sulla dGPU, con connettori se usi le uscite della scheda madre."),
                            L("Imposta il valore in DeviceProperties ▸ Add ▸ PciRoot(0x0)/Pci(0x2,0x0)."),
                            L("Se un connettore non funziona, usa il patching dei connettori di WhateverGreen (framebuffer-conX-*).")],
                    example: "PciRoot(0x0)/Pci(0x2,0x0)\n  AAPL,ig-platform-id   <0300923E>   // Coffee Lake headless\n  // oppure <07009B3E> per UHD 630 con display",
                    risk: L("Un ig-platform-id errato può causare schermo nero: tieni una EFI di backup.")
                ))
    }

    private func checkDisplays(_ m: ModuleBuilder, _ p: HardwareProfile, gpuEvidence: Evidence) {
        let displays = p.gpus.flatMap { gpu in gpu.displays.map { (gpu, $0) } }
        guard !displays.isEmpty else {
            m.check("gpu.displays", .graphics, title: L("Display e connettori"), status: .notApplicable,
                    detected: L("Nessun display riportato"), expected: "—", impact: .low,
                    summary: L("Nessun display associato alle GPU (sistema headless o accesso remoto)."), evidence: [gpuEvidence])
            return
        }
        let lowRefresh = displays.filter { pair in
            guard let r = pair.1.resolution else { return false }
            return (r.contains("3840") || r.contains("4096") || r.contains("5120")) && (r.contains("@ 30") || r.contains("30.00Hz"))
        }
        m.check("gpu.displays", .graphics, title: L("Display e connettori"),
                status: lowRefresh.isEmpty ? .ok : .warning,
                detected: displays.map { "\($0.1.name) → \($0.0.name) · \($0.1.resolution ?? "?") · \($0.1.connection ?? L("connessione n.d."))" }.joined(separator: "\n"),
                expected: L("Risoluzione nativa e refresh ≥ 60 Hz"), impact: .medium,
                summary: lowRefresh.isEmpty ? L("I display funzionano alla risoluzione e frequenza attese.")
                    : L("Un display 4K/5K funziona a 30 Hz: tipico di connettore HDMI 1.4 non patchato o di un cavo/porta non adeguati."),
                evidence: [gpuEvidence],
                fix: Remediation(whyItMatters: L("Un Mac reale pilota display 4K/5K a 60 Hz; 30 Hz rende l'interfaccia poco fluida."),
                                 steps: [L("Usa DisplayPort quando possibile."),
                                         L("Per HDMI 2.0 su iGPU: enable-hdmi20 = <01000000> e connettore di tipo HDMI (00080000)."),
                                         L("Verifica cavo e porta (alcune uscite della scheda madre sono HDMI 1.4).")],
                                 example: "PciRoot(0x0)/Pci(0x2,0x0)\n  enable-hdmi20  <01000000>"))
    }
}
