import SwiftUI

/// Foglio di esportazione: formato, mascheramento dei dati sensibili, anteprima.
struct ExportSheet: View {
    @EnvironmentObject private var model: ScanViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var format: ReportFormat = .markdown
    @State private var maskSensitive = true
    @State private var includeEvidence = true
    @State private var includeRawLogs = false

    private var options: ExportOptions {
        ExportOptions(maskSensitiveData: maskSensitive, includeRawLogs: includeRawLogs, includeEvidence: includeEvidence)
    }

    private var preview: String {
        guard let report = model.report else { return "" }
        let text = ReportExporter.export(report, format: format, options: options)
        return text.count > 6000 ? String(text.prefix(6000)) + "\n…" : text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Esporta report diagnostico")).font(.title2.weight(.semibold))

            Form {
                Picker("Formato", selection: $format) {
                    ForEach(ReportFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(L("Maschera dati sensibili (seriale, MLB, ROM, UUID, MAC)"), isOn: $maskSensitive)
                Toggle(L("Includi prove tecniche dei controlli"), isOn: $includeEvidence)
                if maskSensitive {
                    Text(L("Log grezzi esclusi. Le prove possono contenere nomi e reti Wi-Fi.")).font(.caption)
                } else {
                    Toggle(L("Includi log grezzi dei comandi"), isOn: $includeRawLogs)
                }
            }
            .formStyle(.grouped)
            .frame(height: 200)

            if !maskSensitive {
                Label(L("Il report conterrà identificativi univoci della macchina: non condividerlo pubblicamente."),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }

            Text("Anteprima").font(.headline)
            CodeBlock(text: preview, maxHeight: 260)

            HStack {
                Spacer()
                Button("Annulla") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Esporta…") {
                    let opts = options
                    let fmt = format
                    dismiss()
                    // Il pannello di salvataggio si apre dopo la chiusura del foglio.
                    DispatchQueue.main.async { model.export(format: fmt, options: opts) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.report == nil)
            }
        }
        .padding(24)
        .frame(width: 680)
    }
}
