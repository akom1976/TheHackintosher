import Foundation

/// Calcola l'Apple Parity Index (0–100).
///
/// Algoritmo trasparente:
/// 1. Per ogni dimensione: media pesata dei controlli applicabili
///    (OK = 1, Attenzione = 0.5, Critico = 0; peso = `weight` × moltiplicatore d'impatto).
/// 2. Punteggio complessivo: media delle dimensioni pesata con `ParityDimension.weight`
///    (le dimensioni senza controlli applicabili vengono escluse e i pesi rinormalizzati).
/// 3. Tetti massimi: alcuni problemi bloccanti limitano il punteggio indipendentemente dal resto
///    (es. senza Metal un sistema non può essere "quasi un Mac").
enum ParityScoreCalculator {

    /// Problemi che impongono un tetto al punteggio complessivo.
    static let caps: [(checkID: String, maxScore: Int, reason: String)] = [
        ("gpu.metal", 40, L("Nessuna accelerazione Metal")),
        ("cpu.xcpm", 65, L("Power management nativo non attivo")),
        ("usb.portLimit", 70, L("Controller USB oltre il limite di 15 porte")),
        ("net.en0Builtin", 75, L("en0 non integrata: servizi Apple compromessi")),
        ("smbios.model", 70, L("SMBIOS incompatibile con l'hardware")),
        ("kext.conflicts", 70, L("Kext in conflitto")),
        ("storage.smart", 60, L("Disco con errori SMART"))
    ]

    static func compute(checks: [DiagnosticCheck]) -> ParityScore {
        var dimensionScores: [DimensionScore] = []
        var weightedSum = 0.0
        var weightTotal = 0.0

        for dim in ParityDimension.allCases {
            let relevant = checks.filter { $0.dimension == dim }
            var num = 0.0
            var den = 0.0
            for c in relevant {
                guard let factor = c.status.scoreFactor else { continue }
                let w = c.weight * Double(c.impact.multiplier)
                num += factor * w
                den += w
            }
            let score: Int? = den > 0 ? Int((num / den * 100).rounded()) : nil
            dimensionScores.append(DimensionScore(
                dimension: dim, score: score,
                okCount: relevant.filter { $0.status == .ok }.count,
                warningCount: relevant.filter { $0.status == .warning }.count,
                criticalCount: relevant.filter { $0.status == .critical }.count))
            if let s = score {
                weightedSum += Double(s) * dim.weight
                weightTotal += dim.weight
            }
        }

        var overall = weightTotal > 0 ? Int((weightedSum / weightTotal).rounded()) : 0
        var appliedCaps: [String] = []
        for cap in caps {
            if checks.contains(where: { $0.id == cap.checkID && $0.status == .critical }), overall > cap.maxScore {
                overall = cap.maxScore
                appliedCaps.append(L("%@: punteggio limitato a %@", "\(cap.reason)", "\(cap.maxScore)"))
            }
        }
        return ParityScore(overall: max(0, min(100, overall)), dimensions: dimensionScores, caps: appliedCaps)
    }
}
