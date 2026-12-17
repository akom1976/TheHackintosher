import AppKit
import SwiftUI

/// Verifica visiva dell'interfaccia.
///
/// Con la variabile d'ambiente `HACKINTOSHER_SNAPSHOT_DIR=<cartella>` l'app, all'avvio:
/// 1. renderizza la schermata iniziale;
/// 2. esegue una scansione (consigliato insieme a `HACKINTOSHER_DEMO=<scenario>` per non
///    includere dati personali nelle immagini);
/// 3. renderizza dashboard, problemi e ogni modulo in aspetto chiaro e scuro, poi esce.
///
/// Le pagine sono disegnate fuori schermo con `ImageRenderer` (pagina intera, senza scroll):
/// non serve il permesso di Registrazione schermo. Nota: `ImageRenderer` non disegna i
/// controlli basati su AppKit (Toggle, Picker, alcuni pulsanti), che possono apparire
/// come segnaposto; il resto del layout è fedele.
@MainActor
enum UISnapshotter {

    static var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["HACKINTOSHER_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func runIfRequested(model: ScanViewModel) async {
        guard let dir = outputDirectory else { return }
        guard model.lastError == nil else {
            NSLog("Scenario non valido. Nessuna schermata generata.")
            NSApp.terminate(nil)
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await pause(0.5)

        render(AnyView(DashboardView()), model: model, scheme: .light,
               to: dir.appendingPathComponent("00-chiaro-benvenuto.png"))

        model.runFullScan()
        var waited = 0.0
        while (model.isScanning || model.report == nil) && waited < 180 {
            await pause(0.25)
            waited += 0.25
        }

        guard !Task.isCancelled, !model.isScanning, model.report != nil else {
            model.cancel()
            NSLog("Scansione interrotta o scaduta. Schermate incomplete.")
            NSApp.terminate(nil)
            return
        }

        let pages: [(String, AnyView)] =
            [("dashboard", AnyView(DashboardView())), ("findings", AnyView(FindingsView()))]
            + DiagnosticCategory.allCases.map { ($0.rawValue, AnyView(CategoryDetailView(category: $0))) }
        let schemes: [(ColorScheme, String)] = [(.light, "chiaro"), (.dark, "scuro")]
        for (index, scheme) in schemes.enumerated() {
            for (n, page) in pages.enumerated() {
                let name = String(format: "%d%02d-%@-%@.png", index + 1, n, scheme.1, page.0)
                render(page.1, model: model, scheme: scheme.0, to: dir.appendingPathComponent(name))
                await pause(0.05)
            }
        }
        NSApp.terminate(nil)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Disegna una pagina a larghezza fissa (altezza libera) e la salva in PNG.
    private static func render(_ page: AnyView, model: ScanViewModel, scheme: ColorScheme, to url: URL) {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance
        appearance.performAsCurrentDrawingAppearance {
            // Gli ambienti vanno applicati DOPO lo sfondo: altrimenti il colore dinamico
            // dello sfondo resta in aspetto chiaro (testo bianco su bianco in scuro).
            let content = page
                .frame(width: 1000)
                .background(Color(nsColor: .windowBackgroundColor))
                .environmentObject(model)
                .environment(\.isSnapshotRendering, true)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let cgImage = renderer.cgImage else { return }
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: url)
            }
        }
    }
}
