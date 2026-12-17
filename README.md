# The Hackintosher

Strumento nativo macOS (Swift + SwiftUI) di diagnostica, analisi e ottimizzazione per sistemi Hackintosh.
Misura quanto il PC si comporta come un vero Mac tramite l'**Apple Parity Index (0–100)** e, per ogni anomalia,
spiega cosa non va, perché conta su un Mac e come risolverla.

> **Diagnostica in sola lettura.** L'app non modifica la configurazione del sistema né la partizione EFI.
> Il benchmark opzionale scrive, legge e rimuove un file temporaneo da 256 MiB. Ogni correzione è proposta come
> passaggi, esempi di `config.plist` o comandi da copiare, sempre con l'avvertenza sui rischi.

## Requisiti

- macOS 13 Ventura o successivo (Intel/Hackintosh; funziona anche su Mac reali come riferimento)
- Xcode 15+ oppure Command Line Tools con Swift 5.9+
- Python 3 per il controllo delle traduzioni durante la creazione del bundle

## Compilazione

```bash
# Esecuzione rapida
swift run

# Bundle .app firmato ad-hoc in build/
./Scripts/build-app.sh

# Test (richiede Xcode completo per XCTest)
swift test
```

In Xcode: **File ▸ Open… ▸ Package.swift**, schema `TheHackintosher`, destinazione *My Mac*.

L'icona dell'app (`Design/AppIcon.svg`, sorgente vettoriale) è generata in `Resources/AppIcon.iconset`;
`build-app.sh` la converte in `AppIcon.icns` con `iconutil` e la registra nell'Info.plist.

## Struttura

```
Sources/TheHackintosher/
├── App/                     Entry point SwiftUI e AppDelegate
├── Models/                  Check, Finding, HardwareProfile, Report, Score
├── Services/
│   ├── Simulation/          FixtureRunner e scenari hardware simulati (modalità demo e test)
│   ├── Shell/               CommandRunner (Process + timeout + catalogo comandi)
│   ├── Parsing/             PValue (JSON/plist), IORegNode, parser testuali
│   ├── Hardware/            SMCReader (IOKit), GraphicsProbe (Metal/VideoToolbox), KnowledgeBase
│   └── Diagnostics/         DiagnosticContext + 7 collector + HardwareProbe
├── Engine/                  DiagnosticEngine, RuleEngine, ParityScoreCalculator, ReportExporter
├── ViewModels/              ScanViewModel
└── Views/                   Dashboard, moduli, problemi, esportazione, componenti
Tests/TheHackintosherTests/  Parser, punteggio, sanitizzazione, audit e scenari simulati
Design/                      Icona vettoriale e PNG 1024
Resources/                   AppIcon.iconset / AppIcon.icns, Localization/<lingua>.lproj
Scripts/l10n/                Traduzioni sorgente, verifica (check.py) e generazione (gen.py) dei .strings
docs/ARCHITECTURE.md         Dettagli su architettura, punteggio e regole
```

Vedi [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) per il funzionamento dettagliato.

## Condivisione dei report

Con il mascheramento attivo i log grezzi sono esclusi. Le prove tecniche possono
comunque contenere nomi e reti Wi-Fi. Per includere i log occorre disattivare
il mascheramento e selezionare esplicitamente i log. Conserva questi report in privato.

## Modalità demo

Dal menu Diagnostica scegli uno scenario simulato oppure avvia
`HACKINTOSHER_DEMO=problemi swift run`. Sono disponibili `ideale`, `amd`,
`problemi`, `portatile`, `macreale` e `vuoto`. Il benchmark è disattivato nelle demo.

Per salvare le schermate usa una cartella nuova e specifica sempre la demo,
ad esempio `HACKINTOSHER_DEMO=ideale HACKINTOSHER_SNAPSHOT_DIR="$PWD/build/demo-ideale" swift run`.
Senza HACKINTOSHER_DEMO le immagini possono contenere dati del computer reale.
Le schermate sono disegnate fuori schermo con `ImageRenderer`: non serve il permesso di Registrazione schermo.

## Lingue

L'interfaccia e i report sono disponibili in italiano, inglese, spagnolo,
francese, tedesco, portoghese (Brasile), giapponese e cinese semplificato.
L'app segue la lingua di macOS (Impostazioni di Sistema ▸ Generali ▸ Lingua e Zona,
oppure per la sola app). Se la lingua non è tra queste, usa l'inglese.
Comandi, chiavi di config.plist ed esempi di configurazione restano in originale.

Le traduzioni vengono caricate dal bundle creato con `Scripts/build-app.sh`.
Con `swift run` e nei test non c'è bundle, quindi i testi restano in italiano.
Per provare una lingua: `"build/The Hackintosher.app/Contents/MacOS/TheHackintosher" -AppleLanguages "(de)"`.
