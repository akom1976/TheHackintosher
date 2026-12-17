import Foundation

/// Eventi di avanzamento inviati alla UI durante una scansione.
enum ScanEvent: Sendable {
    case profileReady(HardwareProfile)
    case moduleStarted(DiagnosticCategory)
    case moduleFinished(ModuleResult)
}

/// Orchestratore: raccoglie il profilo, esegue i moduli in parallelo,
/// poi applica motore di regole e calcolo del punteggio.
struct DiagnosticEngine: Sendable {
    static let appVersion = "0.1.0"

    /// Tutti i moduli disponibili, nell'ordine di presentazione.
    static let collectors: [any DiagnosticCollector] = [
        SystemIdentityCollector(),
        CPUPowerCollector(),
        GraphicsCollector(),
        KextBootCollector(),
        USBCollector(),
        ConnectivityCollector(),
        StorageCollector()
    ]

    static func collector(for category: DiagnosticCategory) -> (any DiagnosticCollector)? {
        collectors.first { $0.category == category }
    }

    /// Esegue i moduli indicati (tutti per una scansione completa).
    /// `previous` permette di rieseguire un singolo modulo mantenendo gli altri risultati.
    static func run(
        categories: [DiagnosticCategory] = DiagnosticCategory.allCases,
        previous: DiagnosticReport? = nil,
        includeDiskBenchmark: Bool = false,
        runner: any CommandRunning = CommandRunner(),
        native: any NativeProbes = SystemNativeProbes(),
        onEvent: @escaping @Sendable (ScanEvent) async -> Void
    ) async -> DiagnosticReport {
        let context = DiagnosticContext(runner: runner, native: native, includeDiskBenchmark: includeDiskBenchmark)
        let profile = await HardwareProbe.collect(context: context)
        await onEvent(.profileReady(profile))

        let simulationID = (runner as? FixtureRunner)?.scenarioID
        // Se cambia il profilo, le prove precedenti possono contenere identificativi
        // che il nuovo profilo non saprebbe più mascherare.
        let refreshAll = previous.map {
            $0.simulationID == simulationID && $0.profile.sensitiveValues != profile.sensitiveValues
        } ?? false
        let selected = collectors.filter { refreshAll || categories.contains($0.category) }
        var results: [DiagnosticCategory: ModuleResult] = [:]

        await withTaskGroup(of: ModuleResult.self) { group in
            for collector in selected {
                _ = group.addTaskUnlessCancelled {
                    await onEvent(.moduleStarted(collector.category))
                    return await collector.collect(context: context, profile: profile)
                }
            }
            for await result in group {
                results[result.category] = result
                await onEvent(.moduleFinished(result))
            }
        }

        // Mantiene i moduli non rieseguiti dal report precedente.
        var modules: [ModuleResult] = []
        for category in DiagnosticCategory.allCases {
            if let fresh = results[category] {
                modules.append(fresh)
            } else if previous?.simulationID == simulationID, let old = previous?.module(category) {
                modules.append(old)
            }
        }
        // Se nessun comando risponde e mancano anche le sonde, non dedurre guasti dal silenzio.
        if await !context.hasOutput, let probes = context.native as? FixedNativeProbes,
           !probes.smc.available, probes.metal.isEmpty, probes.defaultMetalDevice == nil,
           !probes.video.h264Decode, !probes.video.hevcDecode, !probes.video.h264Encode, !probes.video.hevcEncode {
            modules = modules.map { module in
                let builder = ModuleBuilder(module.category)
                builder.check("unavailable." + module.category.rawValue, .stability, title: L("Dati non disponibili"),
                              status: .notApplicable, detected: L("Nessuna risposta"), expected: L("Dati diagnostici"),
                              summary: L("Impossibile valutare il modulo senza misure."))
                return ModuleResult(category: module.category, checks: builder.checks, rawLogs: module.rawLogs,
                                    startedAt: module.startedAt, duration: module.duration)
            }
        }
        var report = buildReport(profile: profile, modules: modules)
        report.simulationID = simulationID
        return report
    }

    /// Applica regole e punteggio a un insieme di moduli.
    static func buildReport(profile: HardwareProfile, modules: [ModuleResult], date: Date = Date()) -> DiagnosticReport {
        let checks = modules.flatMap(\.checks)
        return DiagnosticReport(
            generatedAt: date,
            appVersion: appVersion,
            profile: profile,
            modules: modules,
            findings: RuleEngine.evaluate(modules: modules, profile: profile),
            score: ParityScoreCalculator.compute(checks: checks))
    }
}
