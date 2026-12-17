import Foundation

/// Descrizione compatta di una configurazione hardware simulata.
/// I valori di default descrivono un Hackintosh Coffee Lake ben configurato.
struct ScenarioSpec {
    struct GPU {
        var name: String
        var vendorID: UInt32
        var deviceID: UInt32
        var metal: Bool = true
        var vram: String
        var displays: [(name: String, resolution: String, connection: String)] = []
        var igPlatformID: UInt32? = nil
    }

    struct USBPort {
        var name: String
        var connector: Int?
        var device: String? = nil
    }

    struct USBController {
        var name = "XHC"
        var className = "AppleUSBXHCISPT"
        var ports: [USBPort]
    }

    struct Drive {
        var bus: String          // "NVMe" o "SATA"
        var name: String
        var trim: Bool?
        var smart: String?
        var solidState = true
    }

    // Identità e sistema
    var model = "iMac19,1"
    var modelName = "iMac"
    var cpuBrand = "Intel(R) Core(TM) i9-9900K CPU @ 3.60GHz"
    var physicalCores = 8
    var logicalCores = 16
    var memoryGB = 32
    var productVersion = "15.2"
    var build = "24C101"
    var serial = "C02ZK1ABJV40"
    var uuid = "5B3E1C2A-8F7D-4E6B-9A0C-1D2E3F4A5B6C"
    var mlb = "C02912300GUKXPHAD"
    var romHex: String? = "a1b2c3d4e5f6"
    var mac = "a1:b2:c3:d4:e5:f6"
    var laptop = false
    var hackintosh = true
    var openCore: String? = FixtureFormat.openCoreVersion("106", monthsAgo: 2)
    var bootArgs = "alcid=1"
    var sip = "System Integrity Protection status: enabled."
    var csrActiveConfig: [UInt8] = [0, 0, 0, 0]
    var fileVault = true
    var persistentNVRAM = true

    // CPU
    var xcpmMode: Int? = 1
    var cpuFrequencyHz: Int? = 3_600_000_000
    var x86PlatformPlugin = true

    // Kext (bundle id, versione), in ordine di caricamento
    var kexts: [(id: String, version: String)] = ScenarioSpec.baseKexts

    // Grafica
    var gpus: [GPU] = [
        GPU(name: "Intel UHD Graphics 630", vendorID: 0x8086, deviceID: 0x3E98, vram: "1536 MB", igPlatformID: 0x3E98_0003),
        GPU(name: "AMD Radeon RX 580", vendorID: 0x1002, deviceID: 0x67DF, vram: "8 GB",
            displays: [("LG UltraFine", "3840 x 2160 @ 60.00Hz", "spdisplays_displayport")])
    ]

    // ACPI e USB
    var acpiDevices = ["PCI0", "PR00", "EC", "USBX", "PMCR", "RTC", "HDEF", "XHC", "AWAC"]
    var ssdts = ["CpuPlug", "SsdtEC", "AWAC", "PMCR"]
    var usb: [USBController] = [ScenarioSpec.mappedController]

    // Rete e audio
    var ethernet: [(bsd: String, builtin: Bool)] = [("en0", true), ("en1", true)]
    var wifi: (card: String, firmware: String)? = ("Wi-Fi  (0x14E4, 0x7BF)", "Broadcom BCM43xx 1.0 (7.77.111.1 AirPortDriverBrcmNIC-1772.1)")
    var bluetooth: (chipset: String, vendor: String)? = ("BCM_4350C2", "0x004C (Apple)")
    var audioOutputs = 2
    var layoutID: UInt32? = 1

    // Sleep e power
    var assertions = """
    Assertion status system-wide:
       BackgroundTask                 0
       PreventUserIdleDisplaySleep    0
       PreventSystemSleep             0
       PreventUserIdleSystemSleep     0
    Listed by owning process:
    """
    var pmset: [String: String] = ["sleep": "10", "hibernatemode": "0", "standby": "0", "powernap": "0",
                                   "proximitywake": "0", "tcpkeepalive": "0", "womp": "0"]
    var wakeReasons = Array(repeating: "EC.PowerButton/UserActivity", count: 6)
    var thermalLimit: Int? = nil

    // Storage
    var drives: [Drive] = [Drive(bus: "NVMe", name: "Samsung SSD 980 PRO 1TB", trim: true, smart: "Verified")]

    // API native simulate
    var native = FixedNativeProbes(
        smc: SMCSnapshot(cpuTemperature: 38, cpuTemperatureKey: "TC0P", cpuPackagePower: 9.5, cpuPowerKey: "PCPC", fanRPM: [820], available: true),
        defaultMetalDevice: "AMD Radeon RX 580",
        metal: [MetalDeviceInfo(name: "AMD Radeon RX 580", isLowPower: false, isHeadless: false, isRemovable: false, recommendedWorkingSetMB: 8192, supportsMac2: true),
                MetalDeviceInfo(name: "Intel(R) UHD Graphics 630", isLowPower: true, isHeadless: true, isRemovable: false, recommendedWorkingSetMB: 1536, supportsMac2: true)],
        video: VideoAccelerationInfo(h264Decode: true, hevcDecode: true,
                                     h264HardwareEncoders: ["Apple H.264 (HW)"], hevcHardwareEncoders: ["Apple HEVC (HW)"]))

    static let baseKexts: [(id: String, version: String)] = [
        ("com.apple.kpi.bsd", "24.2.0"),
        ("com.apple.driver.AppleACPIPlatform", "6.1"),
        ("as.vit9696.Lilu", "1.7.0"),
        ("as.vit9696.VirtualSMC", "1.3.4"),
        ("as.vit9696.SMCProcessor", "1.3.4"),
        ("as.vit9696.WhateverGreen", "1.6.9"),
        ("as.vit9696.AppleALC", "1.9.2"),
        ("as.vit9696.RestrictEvents", "1.1.5"),
        ("org.acidanthera.NVMeFix", "1.1.2"),
        ("as.acidanthera.mieze.IntelMausi", "1.0.8"),
        ("com.apple.driver.AppleIntelCFLGraphicsFramebuffer", "20.0.0"),
        ("com.apple.driver.AppleHDA", "500.7")
    ]

    static let mappedController = USBController(ports: [
        USBPort(name: "HS01", connector: 3, device: "USB Receiver"),
        USBPort(name: "HS02", connector: 3), USBPort(name: "HS03", connector: 3), USBPort(name: "HS04", connector: 3),
        USBPort(name: "HS05", connector: 0), USBPort(name: "HS06", connector: 0),
        USBPort(name: "HS14", connector: 255, device: "Bluetooth USB Host Controller"),
        USBPort(name: "SS01", connector: 3), USBPort(name: "SS02", connector: 3),
        USBPort(name: "SS03", connector: 3), USBPort(name: "SS04", connector: 3, device: "Samsung T7")
    ])

    // MARK: - Generazione degli output

    func outputs() -> [String: String] {
        typealias F = FixtureFormat
        var o: [String: String] = [:]

        var sysctl = [
            "hw.model: \(model)",
            "machdep.cpu.brand_string: \(cpuBrand)",
            "hw.physicalcpu: \(physicalCores)",
            "hw.logicalcpu: \(logicalCores)",
            "hw.memsize: \(memoryGB * 1_073_741_824)",
            "machdep.cpu.core_count: \(physicalCores)",
            "machdep.cpu.thread_count: \(logicalCores)"
        ]
        if let f = cpuFrequencyHz { sysctl += ["hw.cpufrequency: \(f)", "hw.cpufrequency_max: \(f)"] }
        if let x = xcpmMode { sysctl.append("machdep.xcpm.mode: \(x)") }
        o["sysctl"] = sysctl.joined(separator: "\n") + "\n"
        o["sw_vers"] = "ProductName:\t\tmacOS\nProductVersion:\t\t\(productVersion)\nBuildVersion:\t\t\(build)\n"

        o["system_profiler SPHardwareDataType"] = F.json(["SPHardwareDataType": [[
            "_name": "hardware_overview", "machine_name": modelName, "machine_model": model,
            "serial_number": serial, "platform_UUID": uuid, "physical_memory": "\(memoryGB) GB"
        ]]])
        o["pmset -g batt"] = laptop
            ? "Now drawing from 'AC Power'\n -InternalBattery-0 (id=4653155)\t100%; charged; 0:00 remaining present: true\n"
            : "Now drawing from 'AC Power'\n"
        o["ifconfig en0"] = "en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500\n\tether \(mac)\n\tstatus: active\n"

        // NVRAM
        var nvram: [String: Any] = [
            "boot-args": Data(bootArgs.utf8),
            "csr-active-config": Data(csrActiveConfig),
            "\(KnowledgeBase.appleVendorGUID):MLB": Data(mlb.utf8)
        ]
        if let romHex, let rom = Data(hexString: romHex) { nvram["\(KnowledgeBase.appleVendorGUID):ROM"] = rom }
        if let openCore { nvram["\(KnowledgeBase.openCoreGUID):opencore-version"] = Data(openCore.utf8) }
        if persistentNVRAM {
            nvram["SystemAudioVolume"] = Data([0x30])
            nvram["prev-lang:kbd"] = Data("it:223".utf8)
        }
        o["nvram"] = F.plist(nvram)
        o["csrutil"] = sip + "\n"
        o["fdesetup"] = fileVault ? "FileVault is On.\n" : "FileVault is Off.\n"
        o["kmutil"] = F.kmutil(kexts)

        // CPU
        let x86Nodes: [[String: Any]] = x86PlatformPlugin ? [F.node("X86PlatformPlugin", "X86PlatformPlugin")] : []
        o["ioreg X86PlatformPlugin"] = F.plist(x86Nodes)
        o["ioreg ACPI_SMC_PlatformPlugin"] = F.plist([[String: Any]]())
        o["pmset -g therm"] = thermalLimit.map { "CPU Power notify\n\tCPU_Scheduler_Limit \t= 100\n\tCPU_Available_CPUs \t= \(logicalCores)\n\tCPU_Speed_Limit \t= \($0)\n" }
            ?? "Note: No thermal warning level has been recorded\nNote: No performance warning level has been recorded\n"

        // Grafica: system_profiler + dispositivi PCI
        let displayItems: [[String: Any]] = gpus.map { g in
            var item: [String: Any] = [
                "_name": g.name, "sppci_model": g.name,
                "spdisplays_device-id": String(format: "0x%04x", g.deviceID),
                "sppci_bus": g.vendorID == 0x8086 ? "spdisplays_builtin" : "spdisplays_pcie_device"
            ]
            let vramKey = g.vendorID == 0x8086 ? "spdisplays_vram_shared" : "spdisplays_vram"
            item[vramKey] = g.vram
            if g.metal { item["spdisplays_mtlgpufamilysupport"] = "spdisplays_metal3" }
            if !g.displays.isEmpty {
                item["spdisplays_ndrvs"] = g.displays.enumerated().map { i, d in
                    ["_name": d.name, "_spdisplays_resolution": d.resolution,
                     "spdisplays_connection_type": d.connection,
                     "spdisplays_main": i == 0 ? "spdisplays_yes" : "spdisplays_no"]
                }
            }
            return item
        }
        o["system_profiler SPDisplaysDataType"] = F.json(["SPDisplaysDataType": displayItems])

        var pci: [[String: Any]] = gpus.map { g in
            var props: [String: Any] = ["vendor-id": F.le32(g.vendorID), "device-id": F.le32(g.deviceID),
                                        "class-code": F.le32(0x030000)]
            if let id = g.igPlatformID { props["AAPL,ig-platform-id"] = F.le32(id) }
            return F.node(g.vendorID == 0x8086 ? "IGPU" : "GFX0", "IOPCIDevice", props)
        }
        var hdef: [String: Any] = ["vendor-id": F.le32(0x8086), "device-id": F.le32(0xA348), "class-code": F.le32(0x040300)]
        if let layoutID { hdef["layout-id"] = F.le32(layoutID) }
        pci.append(F.node("HDEF", "IOPCIDevice", hdef))
        o["ioreg IOPCIDevice"] = F.plist(pci)

        // ACPI
        var tables: [String: Any] = ["DSDT": F.acpiTable(signature: "DSDT", oemTableID: "CFL")]
        for (i, id) in ssdts.enumerated() { tables["SSDT-\(i + 1)"] = F.acpiTable(signature: "SSDT", oemTableID: id) }
        o["ioreg AppleACPIPlatformExpert"] = F.plist([F.node("AppleACPIPlatformExpert", "AppleACPIPlatformExpert", ["ACPI Tables": tables])])
        o["ioreg IOACPIPlane"] = F.acpiPlane(acpiDevices)

        // USB
        o["ioreg AppleUSBXHCI"] = F.plist(usb.map { c in
            F.node(c.name, c.className, [:], children: c.ports.map { p in
                var props: [String: Any] = ["port": F.le32(1)]
                if let conn = p.connector { props["UsbConnector"] = conn }
                let devices: [[String: Any]] = p.device.map { [F.node($0, "IOUSBHostDevice", ["USB Product Name": $0])] } ?? []
                return F.node(p.name, p.name.hasPrefix("SS") ? "AppleUSB30XHCIPort" : "AppleUSB20XHCIPort", props, children: devices)
            })
        })

        // Rete
        o["ioreg IOEthernetInterface"] = F.plist(ethernet.map { e in
            F.node(e.bsd, "IOEthernetInterface", ["BSD Name": e.bsd, "IOBuiltin": e.builtin, "IOPrimaryInterface": e.bsd == "en0"])
        })
        if let wifi {
            o["system_profiler SPAirPortDataType"] = F.json(["SPAirPortDataType": [[
                "spairport_airport_interfaces": [[
                    "_name": "en1", "spairport_wireless_card_type": wifi.card,
                    "spairport_wireless_firmware_version": wifi.firmware,
                    "spairport_status_information": "spairport_status_connected"
                ]]
            ]]])
        } else {
            let emptyAirport: [String: Any] = ["spairport_airport_interfaces": [[String: Any]]()]
            o["system_profiler SPAirPortDataType"] = F.json(["SPAirPortDataType": [emptyAirport]])
        }
        var btItems: [[String: Any]] = []
        if let bt = bluetooth {
            let props: [String: String] = ["controller_chipset": bt.chipset, "controller_vendorID": bt.vendor,
                                           "controller_state": "attrib_on", "controller_transport": "USB"]
            btItems.append(["controller_properties": props])
        }
        o["system_profiler SPBluetoothDataType"] = F.json(["SPBluetoothDataType": btItems])

        // Audio
        var audioItems: [[String: Any]] = []
        if audioOutputs > 0 {
            audioItems.append(["_name": "Altoparlanti esterni", "coreaudio_device_transport": "coreaudio_device_type_builtin",
                               "coreaudio_device_output": audioOutputs, "coreaudio_default_audio_output_device": "spaudio_yes"])
            audioItems.append(["_name": "Ingresso linea", "coreaudio_device_transport": "coreaudio_device_type_builtin",
                               "coreaudio_device_input": 2])
        }
        let audioRoot: [String: Any] = ["_name": "coreaudio_device", "_items": audioItems]
        o["system_profiler SPAudioDataType"] = F.json(["SPAudioDataType": [audioRoot]])

        // Sleep
        o["pmset -g assertions"] = assertions + "\n"
        o["pmset -g"] = "System-wide power settings:\nCurrently in use:\n" +
            pmset.sorted { $0.key < $1.key }.map { " \($0.key.padding(toLength: 21, withPad: " ", startingAt: 0))\($0.value)" }.joined(separator: "\n") + "\n"
        o["pmset -g log"] = wakeReasons.enumerated().map { i, reason in
            let dark = reason.hasPrefix("RTC") || reason.hasPrefix("Maintenance")
            return "2026-12-0\(i % 9 + 1) 08:0\(i % 10):00 +0100 \(dark ? "DarkWake" : "Wake    ")            \t\(dark ? "DarkWake" : "Wake") from Deep Idle [CDNVA] : due to \(reason) Using AC (Charge:100%)"
        }.joined(separator: "\n") + "\n"

        // Storage
        let nvme = drives.filter { $0.bus == "NVMe" }.map { d -> [String: Any] in
            var item: [String: Any] = ["_name": d.name, "device_model": d.name, "spnvme_linkwidth": "x4", "spnvme_linkspeed": "8.0 GT/s"]
            if let t = d.trim { item["spnvme_trim_support"] = t ? "Yes" : "No" }
            if let s = d.smart { item["smart_status"] = s }
            return item
        }
        let sata = drives.filter { $0.bus == "SATA" }.map { d -> [String: Any] in
            var item: [String: Any] = ["_name": d.name, "device_model": d.name,
                                       "spsata_medium_type": d.solidState ? "Solid State" : "Rotational",
                                       "spsata_negotiated_link_speed": "6 Gigabit"]
            if let t = d.trim { item["spsata_trim_support"] = t ? "Yes" : "No" }
            if let s = d.smart { item["smart_status"] = s }
            return item
        }
        let nvmeRoot: [[String: Any]] = nvme.isEmpty ? [] : [["_name": "Generic SSD Controller", "_items": nvme]]
        let sataRoot: [[String: Any]] = sata.isEmpty ? [] : [["_name": "AHCI Controller", "_items": sata]]
        o["system_profiler SPNVMeDataType"] = F.json(["SPNVMeDataType": nvmeRoot])
        o["system_profiler SPSerialATADataType"] = F.json(["SPSerialATADataType": sataRoot])
        return o
    }
}

/// Uno scenario hardware completo, eseguibile con il vero motore di diagnostica.
struct HardwareScenario: Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let outputs: [String: String]
    let native: FixedNativeProbes

    init(id: String, title: String, summary: String, spec: ScenarioSpec) {
        self.id = id
        self.title = title
        self.summary = summary
        self.outputs = spec.outputs()
        self.native = spec.native
    }

    init(id: String, title: String, summary: String, outputs: [String: String], native: FixedNativeProbes) {
        self.id = id
        self.title = title
        self.summary = summary
        self.outputs = outputs
        self.native = native
    }

    var runner: FixtureRunner { FixtureRunner(outputs: outputs, scenarioID: id) }

    func run(onEvent: @escaping @Sendable (ScanEvent) async -> Void = { _ in }) async -> DiagnosticReport {
        await DiagnosticEngine.run(runner: runner, native: native, onEvent: onEvent)
    }
}

// MARK: - Catalogo degli scenari

extension HardwareScenario {

    static let all: [HardwareScenario] = [idealCoffeeLake, amdRyzen, problematic, laptop, realMac, noData]

    static func named(_ id: String) -> HardwareScenario? { all.first { $0.id == id } }

    /// Desktop i9-9900K + RX 580, iMac19,1, OpenCore aggiornato, mappa USB, Broadcom.
    static let idealCoffeeLake = HardwareScenario(
        id: "ideale", title: L("Coffee Lake ben configurato"),
        summary: L("i9-9900K, RX 580 + UHD 630 headless, iMac19,1, OpenCore recente, USB mappate, Wi-Fi Broadcom."),
        spec: ScenarioSpec())

    /// Ryzen 9 + RX 6800 XT con SMBIOS MacPro7,1.
    static let amdRyzen: HardwareScenario = {
        var s = ScenarioSpec()
        s.model = "MacPro7,1"
        s.modelName = "Mac Pro"
        s.cpuBrand = "AMD Ryzen 9 5900X 12-Core Processor"
        s.physicalCores = 12
        s.logicalCores = 24
        s.xcpmMode = nil
        s.cpuFrequencyHz = nil
        s.x86PlatformPlugin = false
        s.kexts = ScenarioSpec.baseKexts.filter { !$0.id.contains("AppleIntelCFL") && $0.id != "as.vit9696.SMCProcessor" && !$0.id.contains("IntelMausi") }
            + [("com.trulyspinach.AMDRyzenCPUPowerManagement", "0.7.1"), ("com.insanelymac.RealtekRTL8111", "2.4.2")]
        s.gpus = [ScenarioSpec.GPU(name: "AMD Radeon RX 6800 XT", vendorID: 0x1002, deviceID: 0x73BF, vram: "16 GB",
                                    displays: [("Studio Display", "5120 x 2880 @ 60.00Hz", "spdisplays_displayport")])]
        s.acpiDevices = ["PCI0", "C000", "EC", "USBX", "HDEF"]
        s.ssdts = ["SsdtEC", "CPUR"]
        s.native.smc = SMCSnapshot(cpuTemperature: 46, cpuTemperatureKey: "TC0P", cpuPackagePower: nil, cpuPowerKey: nil, fanRPM: [], available: true)
        s.native.defaultMetalDevice = "AMD Radeon RX 6800 XT"
        s.native.metal = [MetalDeviceInfo(name: "AMD Radeon RX 6800 XT", isLowPower: false, isHeadless: false, isRemovable: false, recommendedWorkingSetMB: 16_384, supportsMac2: true)]
        return HardwareScenario(id: "amd", title: L("AMD Ryzen + Radeon RX 6800 XT"),
                                summary: L("Ryzen 9 5900X con patch AMD Vanilla, SMBIOS MacPro7,1, nessuna iGPU."), spec: s)
    }()

    /// Configurazione con molti problemi: NVIDIA, conflitti di kext, USB non mappate, identità incompleta.
    static let problematic: HardwareScenario = {
        var s = ScenarioSpec()
        s.cpuBrand = "Intel(R) Core(TM) i7-9700K CPU @ 3.60GHz"
        s.physicalCores = 8
        s.logicalCores = 8
        s.serial = "W00000000001"
        s.uuid = "03000200-0400-0500-0006-000700080009"
        s.romHex = nil
        s.openCore = FixtureFormat.openCoreVersion("090", monthsAgo: 30)
        s.bootArgs = "-v -lilubetaall -no_compat_check"
        s.sip = "System Integrity Protection status: disabled."
        s.csrActiveConfig = [0x67, 0x0F, 0, 0]
        s.fileVault = false
        s.persistentNVRAM = false
        s.kexts = [("as.vit9696.Lilu", "1.5.9"), ("org.netkas.driver.FakeSMC", "6.26"),
                   ("as.vit9696.VirtualSMC", "1.2.0"), ("as.vit9696.WhateverGreen", "1.5.5"),
                   ("com.rehabman.driver.USBInjectAll", "0.7.6"), ("com.zxystd.itlwm", "2.2.0"),
                   ("com.apple.driver.AppleIntelCFLGraphicsFramebuffer", "20.0.0")]
        s.gpus = [ScenarioSpec.GPU(name: "Intel UHD Graphics 630", vendorID: 0x8086, deviceID: 0x3E98, vram: "1536 MB",
                                    displays: [("DELL U2720Q", "3840 x 2160 @ 30.00Hz", "spdisplays_hdmi")], igPlatformID: 0x3E9B_0007),
                  ScenarioSpec.GPU(name: "NVIDIA GeForce GTX 1080", vendorID: 0x10DE, deviceID: 0x1B80, metal: false, vram: "8 GB")]
        s.acpiDevices = ["PCI0", "PR00", "AWAC", "HDEF", "XHC"]
        s.ssdts = ["CpuPlug", "CpuPlug"]
        s.usb = [ScenarioSpec.USBController(ports: (1...14).map { ScenarioSpec.USBPort(name: String(format: "HS%02d", $0), connector: nil) }
                                            + (1...10).map { ScenarioSpec.USBPort(name: String(format: "SS%02d", $0), connector: 0) }
                                            + [ScenarioSpec.USBPort(name: "USR1", connector: nil), ScenarioSpec.USBPort(name: "USR2", connector: nil)])]
        s.ethernet = [("en0", false), ("en1", true)]
        s.wifi = nil
        s.bluetooth = ("THIRD_PARTY_DONGLE", "0x0A12")
        s.layoutID = nil
        s.audioOutputs = 0
        s.assertions = """
        Assertion status system-wide:
           PreventUserIdleSystemSleep     1
           PreventSystemSleep             0
        Listed by owning process:
           pid 512(sharingd): [0x0001] 12:01:23 PreventUserIdleSystemSleep named: "Handoff"
        """
        s.pmset = ["sleep": "1", "hibernatemode": "3", "standby": "1", "proximitywake": "1", "tcpkeepalive": "1"]
        s.wakeReasons = ["XHC/UserActivity", "XHC/UserActivity", "GPE.GPRW", "XHC/UserActivity", "EC.PowerButton/UserActivity", "UNKNOWN"]
        s.thermalLimit = 72
        s.drives = [ScenarioSpec.Drive(bus: "NVMe", name: "Samsung PM981 NVMe 512GB", trim: true, smart: "Verified"),
                    ScenarioSpec.Drive(bus: "SATA", name: "Crucial MX500 1TB", trim: false, smart: "Verified")]
        s.native.smc = SMCSnapshot(cpuTemperature: 92, cpuTemperatureKey: "TC0P", cpuPackagePower: 38, cpuPowerKey: "PCPC", fanRPM: [2100], available: true)
        s.native.defaultMetalDevice = "Intel(R) UHD Graphics 630"
        s.native.metal = [MetalDeviceInfo(name: "Intel(R) UHD Graphics 630", isLowPower: true, isHeadless: false, isRemovable: false, recommendedWorkingSetMB: 1536, supportsMac2: true)]
        s.native.video = VideoAccelerationInfo(h264Decode: true, hevcDecode: false, h264HardwareEncoders: ["Apple H.264 (HW)"], hevcHardwareEncoders: [])
        return HardwareScenario(id: "problemi", title: L("Configurazione problematica"),
                                summary: L("i7-9700K con GTX 1080, FakeSMC + VirtualSMC, USBInjectAll con 26 porte, en0 non integrata, seriale segnaposto."),
                                spec: s)
    }()

    /// Portatile Whiskey Lake con Wi-Fi/Bluetooth Intel.
    static let laptop: HardwareScenario = {
        var s = ScenarioSpec()
        s.model = "MacBookPro15,4"
        s.modelName = "MacBook Pro"
        s.cpuBrand = "Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz"
        s.physicalCores = 4
        s.logicalCores = 8
        s.memoryGB = 16
        s.productVersion = "14.7.2"
        s.build = "23H311"
        s.laptop = true
        s.cpuFrequencyHz = 1_800_000_000
        s.kexts = ScenarioSpec.baseKexts.filter { !$0.id.contains("IntelMausi") }
            + [("com.zxystd.AirportItlwm", "2.3.0"), ("com.zxystd.IntelBluetoothFirmware", "2.4.0"),
               ("as.acidanthera.BlueToolFixup", "2.6.9"), ("as.acidanthera.voodoo.driver.PS2Controller", "2.3.6")]
        s.gpus = [ScenarioSpec.GPU(name: "Intel UHD Graphics 620", vendorID: 0x8086, deviceID: 0x3EA0, vram: "1536 MB",
                                    displays: [("Display integrato", "1920 x 1080 @ 60.00Hz", "spdisplays_internal")], igPlatformID: 0x3EA5_0009)]
        s.acpiDevices = ["PCI0", "PR00", "EC", "USBX", "RTC", "HDEF", "XHC", "ALS0"]
        s.ssdts = ["CpuPlug", "SsdtEC", "ALS0"]
        s.ethernet = [("en0", true)]
        s.wifi = ("AirportItlwm (0x8086, 0x9DF0)", "itlwm: 2.3.0 fw: 46.fae53a8b.0")
        s.bluetooth = ("Intel Wireless Bluetooth", "0x8087")
        s.pmset = ["sleep": "10", "hibernatemode": "3", "standby": "0", "powernap": "0", "proximitywake": "0", "tcpkeepalive": "0"]
        s.drives = [ScenarioSpec.Drive(bus: "NVMe", name: "WDC PC SN730 512GB", trim: true, smart: "Verified")]
        s.native.smc = SMCSnapshot(cpuTemperature: 44, cpuTemperatureKey: "TC0P", cpuPackagePower: 2.8, cpuPowerKey: "PCPC", fanRPM: [], available: true)
        s.native.defaultMetalDevice = "Intel(R) UHD Graphics 620"
        s.native.metal = [MetalDeviceInfo(name: "Intel(R) UHD Graphics 620", isLowPower: true, isHeadless: false, isRemovable: false, recommendedWorkingSetMB: 1536, supportsMac2: true)]
        return HardwareScenario(id: "portatile", title: L("Portatile Whiskey Lake"),
                                summary: L("i7-8565U, UHD 620, MacBookPro15,4, Wi-Fi e Bluetooth Intel, macOS 14."), spec: s)
    }()

    /// Mac reale: nessun bootloader di terze parti né kext acidanthera.
    static let realMac: HardwareScenario = {
        var s = ScenarioSpec()
        s.hackintosh = false
        s.openCore = nil
        s.bootArgs = ""
        s.kexts = ScenarioSpec.baseKexts.filter { $0.id.hasPrefix("com.apple.") }
            + [("com.apple.driver.AppleIntelI210Ethernet", "2.4.0"), ("com.apple.driver.AirPort.BrcmNIC", "1772.1")]
        s.gpus = [ScenarioSpec.GPU(name: "Intel UHD Graphics 630", vendorID: 0x8086, deviceID: 0x3E98, vram: "1536 MB", igPlatformID: 0x3E98_0003),
                  ScenarioSpec.GPU(name: "Radeon Pro 580X", vendorID: 0x1002, deviceID: 0x67DF, vram: "8 GB",
                                    displays: [("iMac", "5120 x 2880 @ 60.00Hz", "spdisplays_internal")])]
        s.acpiDevices = ["PCI0", "PR00", "EC", "PMCR", "RTC", "HDEF", "XHC1", "ALS0"]
        s.ssdts = ["CpuPm", "Cpu0Ist", "SataAhci"]
        s.drives = [ScenarioSpec.Drive(bus: "NVMe", name: "APPLE SSD AP0512M", trim: true, smart: "Verified")]
        s.native.defaultMetalDevice = "Radeon Pro 580X"
        s.native.metal = [MetalDeviceInfo(name: "Radeon Pro 580X", isLowPower: false, isHeadless: false, isRemovable: false, recommendedWorkingSetMB: 8192, supportsMac2: true)]
        return HardwareScenario(id: "macreale", title: L("iMac 2019 originale"),
                                summary: L("iMac19,1 reale con Radeon Pro 580X: riferimento per verificare che un Mac vero non venga penalizzato."),
                                spec: s)
    }()

    /// Nessun comando disponibile e nessuna API nativa: verifica di resilienza.
    static let noData = HardwareScenario(
        id: "vuoto", title: L("Nessun dato disponibile"),
        summary: L("Tutti i comandi falliscono e le API native non rispondono: l'app deve restare utilizzabile."),
        outputs: [:], native: FixedNativeProbes())
}
