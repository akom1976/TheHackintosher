import SwiftUI

/// Indicatore circolare dell'Apple Parity Index.
struct ParityGauge: View {
    let score: Int?
    var size: CGFloat = 180
    var lineWidth: CGFloat = 16

    @Environment(\.isSnapshotRendering) private var isSnapshot
    @State private var animatedFraction: Double = 0

    private var fraction: Double { Double(score ?? 0) / 100 }

    var body: some View {
        ZStack {
            // Arco di sfondo (270°).
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.secondary.opacity(0.15), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))

            // Arco di valore con gradiente rosso → verde.
            Circle()
                .trim(from: 0, to: 0.75 * (isSnapshot ? fraction : animatedFraction))
                .stroke(
                    AngularGradient(colors: [.red, .orange, .yellow, .mint, .green],
                                    center: .center, startAngle: .degrees(0), endAngle: .degrees(270)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))

            VStack(spacing: 2) {
                Text(score.map(String.init) ?? "—")
                    .font(.system(size: size * 0.28, weight: .bold, design: .rounded))
                    .foregroundStyle(scoreColor(score))
                    .contentTransition(.numericText())
                Text(L("Apple Parity"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .onAppear { withAnimation(.easeOut(duration: 0.9)) { animatedFraction = fraction } }
        .onChange(of: score) { _ in withAnimation(.easeOut(duration: 0.9)) { animatedFraction = fraction } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Apple Parity Index %@ su 100", "\(score.map(String.init) ?? L("non disponibile"))"))
    }
}

/// Barra orizzontale per il punteggio di una dimensione.
struct DimensionBar: View {
    let score: DimensionScore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(score.dimension.title, systemImage: score.dimension.symbol)
                    .font(.callout.weight(.medium))
                Spacer()
                Text(score.score.map { "\($0)" } ?? L("n/d"))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(scoreColor(score.score))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(scoreColor(score.score))
                        .frame(width: geo.size.width * CGFloat(score.score ?? 0) / 100)
                }
            }
            .frame(height: 6)
            HStack(spacing: 10) {
                countLabel(score.criticalCount, .critical)
                countLabel(score.warningCount, .warning)
                countLabel(score.okCount, .ok)
            }
            .font(.caption)
        }
    }

    private func countLabel(_ n: Int, _ status: CheckStatus) -> some View {
        HStack(spacing: 3) {
            Image(systemName: status.symbol).foregroundStyle(status.color)
            Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
        }
        .opacity(n == 0 ? 0.45 : 1)
    }
}
