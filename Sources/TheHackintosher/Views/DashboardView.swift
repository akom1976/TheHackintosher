import SwiftUI

/// Dashboard: Apple Parity Index, sintesi dei problemi, dimensioni, fasi di scansione e sistema.
struct DashboardView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 20) {
                if let scenario = model.scenario {
                    // Avviso sempre visibile: i dati non provengono da questo computer.
                    HStack(spacing: 10) {
                        Image(systemName: "flask.fill").foregroundStyle(.purple)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Modalità demo: %@", "\(scenario.title)")).font(.headline)
                            Text(scenario.summary + L(" I risultati sono simulati e non riguardano questo computer."))
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(L("Torna al sistema reale")) { model.useScenario(nil) }
                            .disabled(model.isScanning)
                    }
                    .card(padding: 12)
                }
                if let report = model.report {
                    scoreHeader(report)
                    dimensions(report)
                } else {
                    welcome
                }
                phases
                if let report = model.report, !report.findings.isEmpty {
                    topFindings(report)
                }
                if let p = model.profile {
                    systemSummary(p)
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Dashboard")
    }

    // MARK: - Benvenuto

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                // Icona dell'app (dal bundle .app; con `swift run` macOS mostra l'icona generica).
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("The Hackintosher")).font(.largeTitle.weight(.bold))
                    Text(L("Misura quanto il tuo sistema si comporta come un vero Mac."))
                        .font(.title3).foregroundStyle(.secondary)
                }
            }
            Text(L("La scansione legge SMBIOS, power management, GPU, kext, ACPI, USB, rete, audio, sleep e storage. È in sola lettura: nessuna modifica viene applicata al sistema o alla partizione EFI."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                scanButton
                if model.scenario == nil {
                    Toggle(L("Includi benchmark disco (256 MB)"), isOn: $model.includeDiskBenchmark)
                        .toggleStyle(.checkbox)
                        .disabled(model.isScanning)
                        .padding(.leading, 12)
                }
            }
        }
        .card(padding: 24)
    }

    private var scanButton: some View {
        Button {
            model.runFullScan()
        } label: {
            Label(model.isScanning ? L("Scansione in corso…") : L("Esegui scansione completa"), systemImage: "play.fill")
                .padding(.horizontal, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(model.isScanning)
    }

    // MARK: - Punteggio

    private func scoreHeader(_ report: DiagnosticReport) -> some View {
        HStack(alignment: .center, spacing: 28) {
            ParityGauge(score: model.isScanning || !report.score.available ? nil : report.score.overall)
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Apple Parity Index")).font(.title2.weight(.semibold))
                Text(report.score.grade).font(.title3).foregroundStyle(.secondary)
                ForEach(report.score.caps, id: \.self) { cap in
                    Label(cap, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                HStack(spacing: 8) {
                    ForEach(FindingSeverity.allCases) { sev in
                        Button {
                            model.severityFilter = [sev]
                            model.selection = .findings
                        } label: {
                            Badge(text: "\(sev.label) · \(model.count(sev))", color: sev.color, symbol: sev.symbol)
                        }
                        .buttonStyle(.plain)
                        .help(L("Mostra solo: %@", "\(sev.label)"))
                    }
                }
                HStack {
                    scanButton
                    Text(L("Ultima scansione: %@", "\(report.generatedAt.formatted(date: .abbreviated, time: .shortened))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .card(padding: 24)
    }

    private func dimensions(_ report: DiagnosticReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: L("Dimensioni del punteggio"),
                          subtitle: L("Media pesata dei controlli di ciascuna area (OK = 100, Attenzione = 50, Critico = 0)."))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                ForEach(report.score.dimensions) { d in
                    DimensionBar(score: d).card(padding: 14)
                }
            }
        }
    }

    // MARK: - Fasi

    private var phases: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: L("Fasi di scansione"),
                          subtitle: model.isScanning ? (model.currentPhase ?? L("Raccolta del profilo hardware…")) : L("Ogni modulo può essere rieseguito singolarmente."))
            if model.isScanning {
                ProgressView(value: model.progress).progressViewStyle(.linear)
            }
            VStack(spacing: 0) {
                ForEach(DiagnosticCategory.allCases) { c in
                    PhaseRow(category: c)
                    if c != DiagnosticCategory.allCases.last { Divider() }
                }
            }
            .card(padding: 4)
        }
    }

    // MARK: - Problemi principali

    private func topFindings(_ report: DiagnosticReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: L("Priorità principali"))
                Spacer()
                Button(L("Vedi tutti (%@)", "\(report.findings.count)")) {
                    model.severityFilter = Set(FindingSeverity.allCases)
                    model.selection = .findings
                }
            }
            ForEach(report.findings.prefix(3)) { f in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: f.severity.symbol).foregroundStyle(f.severity.color).font(.title3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.title).font(.headline)
                        Text(inlineCode: f.problem).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                    }
                    Spacer()
                    Badge(text: f.category.title, color: .secondary)
                }
                .card(padding: 14)
            }
        }
    }

    // MARK: - Sistema

    private func systemSummary(_ p: HardwareProfile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: L("Sistema rilevato"))
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                row(L("Modello SMBIOS"), "\(p.modelIdentifier)\(p.modelName.isEmpty ? "" : " — \(p.modelName)")")
                row("macOS", "\(p.macOSVersion) (\(p.macOSBuild))")
                row("CPU", L("%@ · %@ core / %@ thread%@", "\(p.cpuBrand)", "\(p.physicalCores)", "\(p.logicalCores)", "\(p.cpuCodename.map { " · \($0)" } ?? "")"))
                row(L("Memoria"), p.memoryDescription)
                row("GPU", p.gpus.map(\.name).joined(separator: ", ").ifEmpty("—"))
                row(L("Bootloader"), p.bootloader ?? (p.isHackintosh ? L("Non identificato") : L("Firmware Apple")))
                row(L("Form factor"), p.isLaptop ? L("Portatile") : L("Desktop"))
            }
            .card()
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }
}

/// Riga di una fase di scansione con stato e pulsante "Riesegui".
struct PhaseRow: View {
    @EnvironmentObject private var model: ScanViewModel
    let category: DiagnosticCategory

    var body: some View {
        let module = model.report?.module(category)
        HStack(spacing: 12) {
            Image(systemName: category.symbol)
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title).font(.body.weight(.medium))
                Text(category.phaseDescription).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let module {
                HStack(spacing: 6) {
                    if module.criticalCount > 0 { Badge(text: "\(module.criticalCount)", color: .red, symbol: CheckStatus.critical.symbol) }
                    if module.warningCount > 0 { Badge(text: "\(module.warningCount)", color: .orange, symbol: CheckStatus.warning.symbol) }
                    Badge(text: "\(module.okCount)", color: .green, symbol: CheckStatus.ok.symbol)
                    Text(String(format: "%.1f s", module.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            ModuleStateIndicator(state: model.moduleStates[category] ?? .idle)
                .frame(width: 18)
            Button {
                model.rescan(category)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(model.isScanning)
            .help(L("Riesegui solo questo modulo"))
            Button {
                model.selection = .category(category)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(module == nil)
            .help(L("Apri dettagli"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
