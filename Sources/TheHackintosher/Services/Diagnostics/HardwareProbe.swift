import Foundation

/// Raccoglie i fatti di base (modello, CPU, GPU, macOS, bootloader…) prima dei moduli.
/// Il profilo viene poi passato a tutti i collector e al motore di regole.
enum HardwareProbe {

    static func collect(context: DiagnosticContext) async -> HardwareProfile {
        var p = HardwareProfile()

        // sysctl: modello, CPU, memoria.
        let (sys, _) = await context.sysctl([
            "hw.model", "machdep.cpu.brand_string", "hw.physicalcpu", "hw.logicalcpu", "hw.memsize"
        ])
        p.modelIdentifier = sys["hw.model"] ?? p.modelIdentifier
        p.cpuBrand = sys["machdep.cpu.brand_string"] ?? p.cpuBrand
        p.physicalCores = Int(sys["hw.physicalcpu"] ?? "") ?? 0
        p.logicalCores = Int(sys["hw.logicalcpu"] ?? "") ?? 0
        p.memoryBytes = UInt64(sys["hw.memsize"] ?? "") ?? 0

        let cpu = KnowledgeBase.identifyCPU(brand: p.cpuBrand)
        p.cpuVendor = cpu.vendor
        p.cpuGeneration = cpu.generation
        p.cpuCodename = cpu.codename
        p.cpuIsMobile = cpu.isMobile

        // Versione di macOS.
        if !context.simulated {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            p.macOSMajor = os.majorVersion
            p.macOSVersion = "\(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : "")
        }
        let swVers = await context.run(.swVers)
        let sw = TextParsers.parseKeyValueLines(swVers.stdout)
        p.macOSBuild = sw["BuildVersion"] ?? ""
        // sw_vers è la fonte più affidabile (e permette di simulare altre versioni nei test).
        if let product = sw["ProductVersion"], let major = Int(product.split(separator: ".").first ?? "") {
            p.macOSVersion = product
            p.macOSMajor = major
        }

        // Hardware overview: nome commerciale, seriale, UUID.
        let (hw, _) = await context.systemProfiler("SPHardwareDataType")
        if let h = hw.first {
            p.modelName = h["machine_name"]?.string ?? ""
            p.serialNumber = h["serial_number"]?.string
            p.hardwareUUID = h["platform_UUID"]?.string
        }

        // Portatile? Batteria interna o modello MacBook.
        let batt = await context.run(.pmsetBatt)
        p.isLaptop = batt.stdout.contains("InternalBattery") || KnowledgeBase.modelIsLaptop(p.modelIdentifier) || cpu.isMobile

        // NVRAM: bootloader, MLB, ROM, boot-args.
        let (nvram, _) = await context.nvram()
        p.bootArgs = nvram.bootArgs
        if let oc = nvram.openCore("opencore-version")?.string {
            p.bootloader = "OpenCore \(oc)"
        }
        p.mlb = nvram.string("\(KnowledgeBase.appleVendorGUID):MLB")
        if let rom = nvram.data("\(KnowledgeBase.appleVendorGUID):ROM") {
            p.romHex = rom.hexString
        }
        if p.bootloader == nil {
            let clover = await context.run(.ioregText(["-p", "IODeviceTree", "-n", "efi", "-l", "-d", "3"]))
            if clover.stdout.localizedCaseInsensitiveContains("clover") { p.bootloader = "Clover" }
        }

        // MAC di en0 (deve coincidere con la ROM su una configurazione corretta).
        let ifc = await context.run(.ifconfig("en0"))
        p.primaryMAC = TextParsers.parseMAC(ifc.stdout)

        // Indizi di Hackintosh.
        let (kexts, _) = await context.loadedKexts()
        let hackKexts = kexts.contains { ["as.vit9696.Lilu", "as.vit9696.VirtualSMC"].contains($0.bundleID) || $0.bundleID.lowercased().contains("fakesmc") }
        p.isHackintosh = hackKexts || p.bootloader != nil

        // GPU.
        p.gpus = await collectGPUs(context: context)
        return p
    }

    /// Costruisce l'elenco GPU da system_profiler, completandolo con gli ID PCI dell'IORegistry.
    static func collectGPUs(context: DiagnosticContext) async -> [GPUInfo] {
        let (items, _) = await context.systemProfiler("SPDisplaysDataType")
        let (pci, _) = await context.pciDevices()
        let pciGPUs = pci.filter(\.isDisplayController)

        var gpus: [GPUInfo] = items.map { item in
            let name = item.first("sppci_model", "_name")?.string ?? L("GPU sconosciuta")
            let deviceID = item.first("spdisplays_device-id", "sppci_device_id")?.int
            var vendor = GPUVendor(name: name)
            if vendor == .unknown, let v = item.first("spdisplays_vendor", "sppci_vendor")?.string {
                vendor = GPUVendor(name: v)
            }
            let bus = item["sppci_bus"]?.string ?? ""
            let integrated = bus.contains("builtin") || vendor == .intel
            let metal = item.first("spdisplays_mtlgpufamilysupport", "spdisplays_metal", "spdisplays_metalfamily")?.string
                .map(prettySystemProfilerValue)
            let vram = item.first("spdisplays_vram", "spdisplays_vram_shared", "_spdisplays_vram")?.string
            let displays: [DisplayInfo] = (item["spdisplays_ndrvs"]?.array ?? []).map { d in
                DisplayInfo(
                    name: d["_name"]?.string ?? "Display",
                    resolution: d.first("_spdisplays_resolution", "spdisplays_resolution", "_spdisplays_pixels")?.string,
                    connection: d["spdisplays_connection_type"]?.string.map(prettySystemProfilerValue),
                    isMain: d["spdisplays_main"]?.string == "spdisplays_yes",
                    isInternal: (d["spdisplays_connection_type"]?.string ?? "").contains("internal")
                )
            }
            return GPUInfo(name: name, vendor: vendor, deviceID: deviceID, isIntegrated: integrated,
                           metalSupport: metal, vram: vram, displays: displays)
        }

        // GPU presenti sul bus PCI ma non mostrate da system_profiler (es. senza driver).
        for dev in pciGPUs {
            let vendor = GPUVendor(pciVendorID: dev.vendorID.map { $0 & 0xFFFF })
            let devID = dev.deviceID.map { $0 & 0xFFFF }
            let alreadyListed = gpus.contains { $0.vendor == vendor && ($0.deviceID == nil || $0.deviceID == devID) }
            if !alreadyListed {
                gpus.append(GPUInfo(name: L("%@ GPU %@ (senza driver)", "\(vendor.label)", "\(dev.idDescription)"),
                                    vendor: vendor, deviceID: devID, isIntegrated: vendor == .intel,
                                    metalSupport: nil, vram: nil, displays: []))
            }
        }
        return gpus
    }
}
