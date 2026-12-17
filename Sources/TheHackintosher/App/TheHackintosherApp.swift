import SwiftUI
import AppKit

/// Necessario quando l'app viene avviata come eseguibile SwiftPM (senza bundle):
/// la rende un'app "regolare" con icona nel Dock e finestra in primo piano.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct TheHackintosherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = ScanViewModel()

    var body: some Scene {
        WindowGroup("The Hackintosher") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1040, minHeight: 700)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandMenu("Diagnostica") {
                Button(L("Esegui scansione completa")) { model.runFullScan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isScanning)
                Button(L("Interrompi scansione")) { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isScanning)
                Divider()
                // Modalità demo: esplora l'app con configurazioni hardware simulate.
                Menu(L("Scenario simulato")) {
                    Button(L("Sistema reale (nessuna simulazione)")) { model.useScenario(nil) }
                    Divider()
                    ForEach(HardwareScenario.all) { scenario in
                        Button(scenario.title) { model.useScenario(scenario) }
                    }
                }
                .disabled(model.isScanning)
            }
        }
    }
}
