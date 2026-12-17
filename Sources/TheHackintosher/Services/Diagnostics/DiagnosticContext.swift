import Foundation

/// Variabili NVRAM lette con `nvram -xp`.
struct NVRAMStore: Sendable {
    let values: [String: PValue]
    let available: Bool

    /// Valore testuale (i dati vengono decodificati come stringa C se stampabili).
    func string(_ key: String) -> String? { values[key]?.string }
    func data(_ key: String) -> Data? { values[key]?.data }

    func openCore(_ name: String) -> PValue? { values["\(KnowledgeBase.openCoreGUID):\(name)"] }

    var bootArgs: String {
        string("boot-args") ?? string("\(KnowledgeBase.appleBootGUID):boot-args") ?? ""
    }
}

/// Contesto condiviso di una scansione.
///
/// Esegue i comandi tramite `CommandRunner` e ne mette in cache i risultati: più collector
/// possono chiedere lo stesso dato (es. elenco kext) senza rieseguire il comando.
/// Le richieste concorrenti dello stesso comando vengono unite in un'unica esecuzione.
actor DiagnosticContext {
    private let runner: any CommandRunning
    private var cache: [SystemCommand: CommandResult] = [:]
    private var inflight: [SystemCommand: Task<CommandResult, Never>] = [:]

    /// Opzioni della scansione.
    nonisolated let simulated: Bool
    var hasOutput: Bool { cache.values.contains { $0.hasOutput } }
    nonisolated let includeDiskBenchmark: Bool
    /// API native (SMC, Metal, VideoToolbox), sostituibili nei test e in modalità demo.
    nonisolated let native: any NativeProbes

    init(runner: any CommandRunning = CommandRunner(),
         native: any NativeProbes = SystemNativeProbes(),
         includeDiskBenchmark: Bool = false) {
        self.runner = runner
        let simulated = runner is FixtureRunner
        self.simulated = simulated
        self.native = simulated && native is SystemNativeProbes ? FixedNativeProbes() : native
        self.includeDiskBenchmark = includeDiskBenchmark && !simulated
    }

    func run(_ command: SystemCommand) async -> CommandResult {
        guard !Task.isCancelled else {
            return CommandResult(command: command, exitCode: -1, stdout: "", stderr: "",
                                 duration: 0, timedOut: false, launchError: L("Scansione annullata"))
        }
        if let cached = cache[command] { return cached }
        if let task = inflight[command] { return await task.value }
        let runner = self.runner
        let task = Task<CommandResult, Never> { await runner.run(command) }
        inflight[command] = task
        let result = await task.value
        cache[command] = result
        inflight[command] = nil
        return result
    }

    // MARK: Accessori tipizzati

    /// Elementi di un data type di system_profiler (array sotto la chiave del tipo).
    func systemProfiler(_ dataType: String) async -> (items: [PValue], result: CommandResult) {
        let result = await run(.systemProfiler(dataType))
        let items = PValue.fromJSON(result.stdout)?[dataType]?.array ?? []
        return (items, result)
    }

    func ioreg(_ args: [String]) async -> (nodes: [IORegNode], result: CommandResult) {
        let result = await run(.ioregArchive(args))
        return (IORegNode.parseArchive(result.stdout), result)
    }

    func nvram() async -> (store: NVRAMStore, result: CommandResult) {
        let result = await run(.nvramXML)
        let dict = PValue.fromPlist(result.stdout)?.dict ?? [:]
        return (NVRAMStore(values: dict, available: result.succeeded && !dict.isEmpty), result)
    }

    /// Kext caricati: prima `kmutil`, poi `kextstat` come ripiego su sistemi più vecchi.
    func loadedKexts() async -> (kexts: [LoadedKext], result: CommandResult) {
        let primary = await run(.kmutilLoaded)
        let parsed = TextParsers.parseLoadedKexts(primary.stdout)
        if !parsed.isEmpty { return (parsed, primary) }
        let fallback = await run(.kextstat)
        return (TextParsers.parseLoadedKexts(fallback.stdout), fallback)
    }

    /// Tutti i dispositivi PCI con le loro proprietà.
    func pciDevices() async -> (devices: [PCIDeviceInfo], result: CommandResult) {
        let (nodes, result) = await ioreg(["-l", "-r", "-c", "IOPCIDevice", "-d", "1"])
        return (nodes.map { PCIDeviceInfo(node: $0) }, result)
    }

    func sysctl(_ names: [String]) async -> (values: [String: String], result: CommandResult) {
        let result = await run(.sysctl(names))
        return (TextParsers.parseKeyValueLines(result.stdout), result)
    }
}

/// Accumula controlli e log di un modulo; produce il `ModuleResult` finale.
final class ModuleBuilder {
    let category: DiagnosticCategory
    private let start = Date()
    private(set) var checks: [DiagnosticCheck] = []
    private(set) var logs: [Evidence] = []

    init(_ category: DiagnosticCategory) { self.category = category }

    func add(_ check: DiagnosticCheck) { checks.append(check) }

    /// Registra l'output grezzo di un comando nei log del modulo (una sola volta per comando).
    func log(_ result: CommandResult, label: String? = nil) {
        let ev = result.evidence(label: label, maxLength: 60_000)
        if !logs.contains(where: { $0.label == ev.label }) { logs.append(ev) }
    }

    func note(_ text: String) {
        logs.append(Evidence(kind: .note, label: L("Nota"), content: text))
    }

    /// Scorciatoia per creare un controllo della categoria del modulo.
    func check(
        _ id: String,
        _ dimension: ParityDimension,
        available: Bool = true,
        title: String,
        status: CheckStatus,
        detected: String,
        expected: String,
        impact: Impact = .medium,
        summary: String,
        weight: Double = 1,
        evidence: [Evidence] = [],
        fix: Remediation? = nil
    ) {
        guard available else {
            add(DiagnosticCheck(id: id, category: category, dimension: dimension, title: title,
                                status: .notApplicable, detected: L("Dati non disponibili"), expected: expected,
                                impact: impact, summary: L("Misura non disponibile per questo controllo."),
                                weight: weight, evidence: evidence))
            return
        }
        add(DiagnosticCheck(id: id, category: category, dimension: dimension, title: title,
                            status: status, detected: detected, expected: expected, impact: impact,
                            summary: summary, weight: weight, evidence: evidence,
                            remediation: status == .ok || status == .notApplicable ? nil : fix))
    }

    func result() -> ModuleResult {
        ModuleResult(category: category, checks: checks, rawLogs: logs,
                     startedAt: start, duration: Date().timeIntervalSince(start))
    }
}

/// Protocollo comune a tutti i moduli di scansione.
protocol DiagnosticCollector: Sendable {
    var category: DiagnosticCategory { get }
    func collect(context: DiagnosticContext, profile: HardwareProfile) async -> ModuleResult
}
