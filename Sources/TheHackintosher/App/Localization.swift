import Foundation

/// Testo localizzato dell'interfaccia, dei controlli e dei report.
///
/// La chiave è il testo italiano (lingua in cui è scritto il codice); le traduzioni stanno in
/// `Resources/Localization/<lingua>.lproj/Localizable.strings` e `Scripts/build-app.sh` le copia
/// nel bundle `.app`. macOS sceglie la lingua dalle preferenze di sistema; se non è tra quelle
/// tradotte usa l'inglese (`CFBundleDevelopmentRegion`). Senza bundle (`swift run`, test)
/// restituisce la chiave, cioè il testo italiano.
///
/// Gli argomenti sostituiscono i segnaposto `%@` nell'ordine; le traduzioni possono riordinarli
/// con `%1$@`, `%2$@`… Le chiavi con `%.1f` ecc. si usano con `String(format: L("…"), valori)`.
func L(_ key: String, _ args: String...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { $0 as NSString })
}
