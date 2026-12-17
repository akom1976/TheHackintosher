import SwiftUI

/// Dettaglio di un modulo: elenco dei controlli con valori, rimedi e prove tecniche.
struct CategoryDetailView: View {
    @EnvironmentObject private var model: ScanViewModel
    let category: DiagnosticCategory
    @State private var onlyProblems = false

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let module = model.report?.module(category) {
                    let checks = module.checks
                        .filter { !onlyProblems || $0.status == .warning || $0.status == .critical }
                        .sorted { $0.status.severityRank < $1.status.severityRank }
                    if checks.isEmpty {
                        Text(onlyProblems ? L("Nessun problema in questo modulo.") : L("Nessun controllo eseguito."))
                            .foregroundStyle(.secondary)
                            .card()
                    }
                    ForEach(checks) { CheckCard(check: $0) }
                    if !module.rawLogs.isEmpty {
                        RawLogsSection(logs: module.rawLogs)
                    }
                } else if model.moduleStates[category] == .running {
                    HStack { ProgressView().controlSize(.small); Text(category.phaseDescription + "…") }
                        .card()
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Questo modulo non è ancora stato eseguito.")).font(.headline)
                        Button(L("Esegui questo modulo")) { model.rescan(category) }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isScanning)
                    }
                    .card()
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(category.title)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: category.symbol)
                .font(.system(size: 30))
                .foregroundStyle(.tint)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title).font(.title.weight(.bold))
                Text(category.phaseDescription).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(L("Solo problemi"), isOn: $onlyProblems).toggleStyle(.switch).controlSize(.small)
            Button {
                model.rescan(category)
            } label: {
                Label(L("Riesegui modulo"), systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning)
        }
    }
}

/// Card di un singolo controllo.
struct CheckCard: View {
    let check: DiagnosticCheck
    @State private var showFix = false
    @State private var showEvidence = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: check.status.symbol).foregroundStyle(check.status.color)
                    .frame(width: 18)
                Text(check.title).font(.headline)
                Spacer()
                Badge(text: L("Impatto %@", "\(check.impact.label.lowercased())"), color: .secondary)
                Badge(text: check.dimension.title, color: .accentColor)
                StatusBadge(status: check.status)
            }
            Text(inlineCode: check.summary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Rilevato").foregroundStyle(.secondary)
                    Text(check.detected).font(.callout.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                GridRow {
                    Text(L("Atteso su un Mac")).foregroundStyle(.secondary)
                    Text(check.expected).font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)

            if let fix = check.remediation {
                DisclosureGroup(isExpanded: $showFix) {
                    RemediationView(whyItMatters: fix.whyItMatters, steps: fix.steps, example: fix.example, risk: fix.risk)
                        .padding(.top, 8)
                } label: {
                    Label(L("Come risolvere"), systemImage: "wrench.and.screwdriver")
                        .font(.callout.weight(.medium))
                }
            }
            if !check.evidence.isEmpty {
                DisclosureGroup(isExpanded: $showEvidence) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(check.evidence) { ev in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(ev.kind.label) · \(ev.label)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                CodeBlock(text: ev.content, maxHeight: 220)
                            }
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Label(L("Dettagli tecnici"), systemImage: "terminal")
                        .font(.callout.weight(.medium))
                }
            }
        }
        .card()
        .overlay(alignment: .leading) {
            // Barra laterale colorata per lo stato.
            RoundedRectangle(cornerRadius: 2)
                .fill(check.status.color)
                .frame(width: 4)
                .padding(.vertical, 12)
        }
    }
}

/// Sezione "perché conta / come risolverlo / esempio / rischio", condivisa da controlli e problemi.
struct RemediationView: View {
    let whyItMatters: String
    let steps: [String]
    let example: String?
    let risk: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Perché conta su un Mac")).font(.subheadline.weight(.semibold))
                Text(inlineCode: whyItMatters).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Come risolverlo")).font(.subheadline.weight(.semibold))
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(.tint)
                        Text(inlineCode: step).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let example {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Esempio").font(.subheadline.weight(.semibold))
                    CodeBlock(text: example, maxHeight: 200)
                }
            }
            if let risk {
                Label {
                    Text(inlineCode: risk).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .font(.callout)
    }
}

/// Log grezzi del modulo (output completi dei comandi), per utenti avanzati.
struct RawLogsSection: View {
    let logs: [Evidence]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(logs) { log in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(log.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        CodeBlock(text: log.content, maxHeight: 300)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Label(L("Log grezzi del modulo (%@)", "\(logs.count)"), systemImage: "doc.text.magnifyingglass")
                .font(.headline)
        }
        .card()
    }
}
