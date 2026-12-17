import SwiftUI

// MARK: - Colori e simboli semantici

extension CheckStatus {
    var color: Color {
        switch self {
        case .ok: return .green
        case .warning: return .orange
        case .critical: return .red
        case .notApplicable: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        case .notApplicable: return "minus.circle"
        }
    }
}

extension FindingSeverity {
    var color: Color {
        switch self {
        case .critical: return .red
        case .warning: return .orange
        case .suggestion: return .blue
        }
    }

    var symbol: String {
        switch self {
        case .critical: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .suggestion: return "lightbulb.fill"
        }
    }
}

/// Colore del punteggio (rosso → verde).
func scoreColor(_ score: Int?) -> Color {
    guard let s = score else { return .secondary }
    switch s {
    case 85...: return .green
    case 65..<85: return .mint
    case 45..<65: return .orange
    default: return .red
    }
}

// MARK: - Badge

/// Badge a capsula con colore semantico.
struct Badge: View {
    let text: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct StatusBadge: View {
    let status: CheckStatus
    var body: some View { Badge(text: status.label, color: status.color, symbol: status.symbol) }
}

struct SeverityBadge: View {
    let severity: FindingSeverity
    var body: some View { Badge(text: severity.label, color: severity.color, symbol: severity.symbol) }
}

// MARK: - Card

/// Contenitore a card coerente con lo stile macOS (materiale, bordo sottile, angoli arrotondati).
struct CardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }
}

/// Titolo di sezione.
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Blocco di codice

/// Testo monospaziato selezionabile con pulsante "Copia".
struct CodeBlock: View {
    let text: String
    var maxHeight: CGFloat? = 260
    @State private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: maxHeight)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5)))

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                Label(copied ? L("Copiato") : L("Copia"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(L("Copia negli appunti"))
            .padding(6)
        }
    }
}

// MARK: - Pagina scorrevole

private struct SnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// `true` durante la cattura automatica delle schermate: le pagine vengono
    /// disegnate per intero, senza ScrollView (che ImageRenderer non disegna).
    var isSnapshotRendering: Bool {
        get { self[SnapshotRenderingKey.self] }
        set { self[SnapshotRenderingKey.self] = newValue }
    }
}

/// Contenitore delle pagine di dettaglio: ScrollView nell'uso normale,
/// contenuto a tutta altezza durante la cattura delle schermate.
struct PageScroll<Content: View>: View {
    @Environment(\.isSnapshotRendering) private var isSnapshot
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if isSnapshot {
            content
        } else {
            ScrollView { content }
        }
    }
}

// MARK: - Testo con codice in linea

extension Text {
    /// Testo in cui i tratti tra backtick (`comando`) sono resi in carattere monospaziato,
    /// senza mostrare i backtick. Non interpreta altro markdown (underscore e asterischi
    /// in boot-args e chiavi restano letterali).
    init(inlineCode string: String) {
        let parts = string.components(separatedBy: "`")
        guard parts.count > 2 else { self.init(verbatim: string); return }
        var result = Text(verbatim: "")
        for (i, part) in parts.enumerated() where !part.isEmpty {
            // Con un numero pari di backtick l'ultimo segmento non è chiuso: resta normale.
            let isCode = i % 2 == 1 && i < parts.count - 1
            result = result + (isCode ? Text.code(part) : Text(verbatim: part))
        }
        self = result
    }

    private static func code(_ s: String) -> Text {
        if #available(macOS 13.3, *) {
            return Text(verbatim: s).monospaced()   // mantiene la dimensione del testo circostante
        }
        return Text(verbatim: s).font(.system(.callout, design: .monospaced))
    }
}
