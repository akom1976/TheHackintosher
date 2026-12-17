import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Stato di un modulo durante la scansione.
enum ModuleState: Equatable {
    case idle
    case running
    case done(CheckStatus)
}

/// Voci della sidebar.
enum SidebarItem: Hashable, Identifiable {
    case dashboard
    case findings
    case category(DiagnosticCategory)

    var id: String {
        switch self {
        case .dashboard: return "dashboard"
        case .findings: return "findings"
        case .category(let c): return c.rawValue
        }
    }
}

/// ViewModel principale: avvia le scansioni, espone report, stato dei moduli, filtri ed esportazione.
@MainActor
final class ScanViewModel: ObservableObject {
    @Published private(set) var report: DiagnosticReport?
    @Published private(set) var profile: HardwareProfile?
    @Published private(set) var moduleStates: [DiagnosticCategory: ModuleState] = [:]
    @Published private(set) var isScanning = false
    @Published private(set) var lastError: String?
    @Published var selection: SidebarItem? = .dashboard

    // Filtri della vista "Problemi e Ottimizzazioni".
    @Published var severityFilter: Set<FindingSeverity> = Set(FindingSeverity.allCases)
    @Published var searchText = ""

    // Opzioni.
    @Published var includeDiskBenchmark = false

    /// Scenario hardware simulato (modalità demo). `nil` = scansione del sistema reale.
    /// Si attiva dal menu Diagnostica oppure con la variabile d'ambiente `HACKINTOSHER_DEMO=<id>`.
    @Published private(set) var scenario: HardwareScenario?

    private var scanTask: Task<Void, Never>?

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        resetStates()
        if let id = environment["HACKINTOSHER_DEMO"] {
            scenario = HardwareScenario.named(id) ?? .noData
            if HardwareScenario.named(id) == nil {
                lastError = L("Scenario demo sconosciuto. Seleziona uno scenario dal menu Diagnostica.")
            }
        }
    }

    /// Passa a uno scenario simulato (o al sistema reale con `nil`) e azzera i risultati.
    func useScenario(_ newScenario: HardwareScenario?) {
        guard !isScanning else { return }
        lastError = nil
        searchText = ""
        severityFilter = Set(FindingSeverity.allCases)
        scenario = newScenario
        report = nil
        profile = nil
        resetStates()
        selection = .dashboard
    }

    var progress: Double {
        let total = Double(DiagnosticCategory.allCases.count)
        let done = moduleStates.values.filter { if case .done = $0 { return true }; return false }.count
        return total > 0 ? Double(done) / total : 0
    }

    var currentPhase: String? {
        DiagnosticCategory.allCases.first { moduleStates[$0] == .running }?.phaseDescription
    }

    var filteredFindings: [Finding] {
        guard let report else { return [] }
        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return report.findings.filter { f in
            severityFilter.contains(f.severity) &&
            (q.isEmpty || f.title.lowercased().contains(q) || f.problem.lowercased().contains(q))
        }
    }

    func count(_ severity: FindingSeverity) -> Int {
        report?.findings.filter { $0.severity == severity }.count ?? 0
    }

    // MARK: - Scansioni

    func runFullScan() {
        start(categories: DiagnosticCategory.allCases, keepPrevious: false)
    }

    func rescan(_ category: DiagnosticCategory) {
        start(categories: [category], keepPrevious: true)
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        profile = report?.profile
        resetStates()
        for module in report?.modules ?? [] { moduleStates[module.category] = .done(module.worstStatus) }
    }

    private func resetStates() {
        moduleStates = Dictionary(uniqueKeysWithValues: DiagnosticCategory.allCases.map { ($0, .idle) })
    }

    private func start(categories: [DiagnosticCategory], keepPrevious: Bool) {
        guard !isScanning else { return }
        isScanning = true
        lastError = nil
        if !keepPrevious { resetStates() }
        for c in categories { moduleStates[c] = .idle }

        let previous = keepPrevious ? report : nil
        let benchmark = includeDiskBenchmark
        let scenario = self.scenario
        scanTask = Task { [weak self] in
            let onEvent: @Sendable (ScanEvent) async -> Void = { [weak self] event in
                await self?.handle(event)
            }
            let result: DiagnosticReport
            if let scenario {
                // Dati simulati: nessun comando viene eseguito sul sistema reale.
                result = await DiagnosticEngine.run(categories: categories, previous: previous,
                                                    includeDiskBenchmark: false,
                                                    runner: scenario.runner, native: scenario.native,
                                                    onEvent: onEvent)
            } else {
                result = await DiagnosticEngine.run(categories: categories, previous: previous,
                                                    includeDiskBenchmark: benchmark, onEvent: onEvent)
            }
            guard let self, !Task.isCancelled else { return }
            for module in result.modules { self.moduleStates[module.category] = .done(module.worstStatus) }
            self.report = result
            self.profile = result.profile
            self.isScanning = false
        }
    }

    private func handle(_ event: ScanEvent) {
        guard !Task.isCancelled, isScanning else { return }
        switch event {
        case .profileReady(let p):
            profile = p
        case .moduleStarted(let c):
            moduleStates[c] = .running
        case .moduleFinished(let r):
            moduleStates[r.category] = .done(r.worstStatus)
        }
    }

    // MARK: - Esportazione

    func export(format: ReportFormat, options: ExportOptions) {
        guard let report else { return }
        let content = ReportExporter.export(report, format: format, options: options)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ReportExporter.suggestedFileName(for: report, format: format)
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            lastError = L("Esportazione non riuscita: %@", "\(error.localizedDescription)")
        }
    }

    func clearError() { lastError = nil }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
