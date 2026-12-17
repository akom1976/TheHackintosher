import SwiftUI

/// Finestra principale: sidebar di navigazione + area di dettaglio.
struct ContentView: View {
    @EnvironmentObject private var model: ScanViewModel
    @State private var showingExport = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 320)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.isScanning {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .frame(width: 120)
                        .help(model.currentPhase ?? L("Scansione in corso"))
                    Button { model.cancel() } label: { Label("Interrompi", systemImage: "stop.circle") }
                } else {
                    Button { model.runFullScan() } label: { Label(L("Esegui scansione completa"), systemImage: "play.circle.fill") }
                        .help(L("Esegui scansione completa (⌘R)"))
                }
                Button { showingExport = true } label: { Label(L("Esporta report"), systemImage: "square.and.arrow.up") }
                    .disabled(model.report == nil || model.isScanning)
                    .help(L("Esporta il report diagnostico"))
            }
        }
        .task {
            // Verifica dell'interfaccia: con HACKINTOSHER_SNAPSHOT_DIR l'app cattura le schermate ed esce.
            await UISnapshotter.runIfRequested(model: model)
        }
        .sheet(isPresented: $showingExport) {
            ExportSheet().environmentObject(model)
        }
        .alert("Errore", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.clearError() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection ?? .dashboard {
        case .dashboard:
            DashboardView()
        case .findings:
            FindingsView()
        case .category(let c):
            CategoryDetailView(category: c)
        }
    }
}

/// Sidebar: panoramica + un elemento per ciascun modulo, con indicatore di stato.
struct SidebarView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        List(selection: $model.selection) {
            if let scenario = model.scenario {
                Label(L("Demo · ") + scenario.title, systemImage: "play.rectangle").font(.caption)
            }
            Section("Panoramica") {
                Label("Dashboard", systemImage: "speedometer")
                    .tag(SidebarItem.dashboard)
                Label(L("Problemi e Ottimizzazioni"), systemImage: "list.bullet.rectangle")
                    .badge(model.report?.findings.count ?? 0)
                    .tag(SidebarItem.findings)
            }
            Section("Moduli") {
                ForEach(DiagnosticCategory.allCases) { category in
                    HStack {
                        Label(category.title, systemImage: category.symbol)
                        Spacer()
                        ModuleStateIndicator(state: model.moduleStates[category] ?? .idle)
                    }
                    .tag(SidebarItem.category(category))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if let p = model.profile {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.modelIdentifier).font(.caption.weight(.semibold))
                    Text(L("macOS %@ (%@)", "\(p.macOSVersion)", "\(p.macOSBuild)")).font(.caption2).foregroundStyle(.secondary)
                    if let bl = p.bootloader { Text(bl).font(.caption2).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
    }
}

/// Piccolo indicatore dello stato di un modulo nella sidebar.
struct ModuleStateIndicator: View {
    let state: ModuleState

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .running:
            ProgressView().controlSize(.small)
        case .done(let status):
            Image(systemName: status.symbol)
                .foregroundStyle(status.color)
                .imageScale(.small)
        }
    }
}
