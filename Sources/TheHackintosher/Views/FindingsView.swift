import SwiftUI

/// Vista unificata "Problemi e Ottimizzazioni", ordinata per priorità.
struct FindingsView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(title: L("Problemi e Ottimizzazioni"),
                                  subtitle: L("Ordinati per gravità (prima i Critici), poi per impatto, con precedenza ai problemi che correlano più segnali."))
                    Spacer()
                }
                filterBar
                if model.report == nil {
                    Text(L("Esegui una scansione per vedere i problemi rilevati."))
                        .foregroundStyle(.secondary)
                        .card()
                } else if model.report?.score.available == false {
                    Label(L("Dati insufficienti per la diagnosi."), systemImage: "questionmark.circle").card()
                } else if model.report?.findings.isEmpty == true {
                    Label(L("Nessun problema rilevato: il sistema si comporta come un Mac."), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .card()
                } else if model.filteredFindings.isEmpty {
                    Label(L("Nessun problema con i filtri attuali."), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .card()
                } else {
                    ForEach(model.filteredFindings) { FindingCard(finding: $0) }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(L("Problemi e Ottimizzazioni"))
        .searchable(text: $model.searchText, placement: .toolbar, prompt: L("Cerca problemi"))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            // «Suggerimento» compare solo se qualche regola ne produce.
            ForEach(FindingSeverity.allCases.filter { $0 != .suggestion || model.count($0) > 0 }) { sev in
                let active = model.severityFilter.contains(sev)
                Button {
                    if active { model.severityFilter.remove(sev) } else { model.severityFilter.insert(sev) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: sev.symbol)
                        Text("\(sev.label) (\(model.count(sev)))")
                    }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(active ? sev.color : .secondary)
                    .background((active ? sev.color : Color.secondary).opacity(active ? 0.15 : 0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button(L("Mostra tutti")) { model.severityFilter = Set(FindingSeverity.allCases) }
                .buttonStyle(.link)
        }
    }
}

/// Card di un problema con spiegazione completa.
struct FindingCard: View {
    @EnvironmentObject private var model: ScanViewModel
    let finding: Finding
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: finding.severity.symbol).foregroundStyle(finding.severity.color)
                    .frame(width: 18)
                Text(finding.title).font(.headline)
                if finding.isCorrelated {
                    Badge(text: L("Correlazione di più segnali"), color: .purple, symbol: "point.3.connected.trianglepath.dotted")
                }
                Spacer()
                Button {
                    model.selection = .category(finding.category)
                } label: {
                    Badge(text: finding.category.title, color: .secondary, symbol: finding.category.symbol)
                }
                .buttonStyle(.plain)
                .help(L("Apri il modulo"))
                SeverityBadge(severity: finding.severity)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("Cosa non va")).font(.subheadline.weight(.semibold))
                Text(inlineCode: finding.problem).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .font(.callout)

            DisclosureGroup(isExpanded: $expanded) {
                RemediationView(whyItMatters: finding.whyItMatters, steps: finding.steps,
                                example: finding.example, risk: finding.risk)
                    .padding(.top, 8)
            } label: {
                Text(expanded ? L("Nascondi spiegazione") : L("Perché conta e come risolverlo"))
                    .font(.callout.weight(.medium))
            }
        }
        .card()
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(finding.severity.color)
                .frame(width: 4)
                .padding(.vertical, 12)
        }
    }
}
