# Architettura di The Hackintosher

## Flusso di una scansione

```
ScanViewModel ──► DiagnosticEngine.run()
                    │
                    ├─ DiagnosticContext (actor: esegue e mette in cache i comandi)
                    ├─ HardwareProbe ──► HardwareProfile (modello, CPU, GPU, macOS, bootloader, ID)
                    ├─ 7 collector in parallelo (TaskGroup) ──► [ModuleResult]
                    ├─ RuleEngine ──► [Finding] ordinati per priorità
                    └─ ParityScoreCalculator ──► ParityScore
```

1. **Profilo hardware.** Prima dei moduli si raccolgono una sola volta i fatti condivisi
   (sysctl, sw_vers, system_profiler, NVRAM, kext, GPU). Ogni collector li riceve.
2. **Collector.** Ogni modulo implementa `DiagnosticCollector` e produce `DiagnosticCheck`
   con stato, valore rilevato, valore atteso su un Mac reale, impatto, prove tecniche e rimedio.
   I comandi condivisi (es. `kmutil showloaded`) vengono eseguiti una volta sola grazie alla cache del contesto.
3. **Regole.** Il `RuleEngine` applica prima le regole di correlazione (che combinano più segnali e
   assorbono i controlli singoli), poi crea un problema per ogni controllo non OK rimasto.
4. **Punteggio.** Vedi sotto.

## Moduli e fonti dati

| Modulo | Fonti principali |
|---|---|
| Identità e SMBIOS | `sysctl hw.model`, `system_profiler SPHardwareDataType`, `nvram -xp` (MLB, ROM, csr-active-config), `csrutil status`, `fdesetup status`, `ifconfig en0` |
| CPU e Power | `sysctl machdep.xcpm.mode / hw.cpufrequency`, IORegistry `X86PlatformPlugin`, SMC (VirtualSMC/SMCProcessor) via IOKit, `pmset -g therm` |
| Grafica | `system_profiler SPDisplaysDataType`, `MTLCopyAllDevices()`, `VTIsHardwareDecodeSupported`, `VTCopyVideoEncoderList`, IORegistry `IOPCIDevice` (ig-platform-id) |
| Kext, Boot, ACPI | `kmutil showloaded` (fallback `kextstat`), NVRAM `opencore-version`/`boot-args`, `AppleACPIPlatformExpert ▸ ACPI Tables` (OEM Table ID), piano `IOACPIPlane` |
| USB | `ioreg -a -r -c AppleUSBXHCI -d 3` (porte, UsbConnector, dispositivi), USBX |
| Rete, Audio, Sleep | `IOEthernetInterface` (en0/IOBuiltin), `SPAirPortDataType`, `SPBluetoothDataType`, `SPAudioDataType`, `layout-id`, `pmset -g`, `pmset -g assertions`, `pmset -g log` |
| Storage | `SPNVMeDataType`, `SPSerialATADataType` (TRIM, SMART), NVMeFix, benchmark opzionale con `F_NOCACHE` |

Tutti i comandi usano percorsi assoluti, argomenti separati (niente shell), `LANG=en_US.UTF-8`,
timeout configurabile e lettura concorrente di stdout/stderr con limite di dimensione.
Se un comando o una proprietà non è disponibile il controllo diventa **Non applicabile** con la prova del perché.

## Apple Parity Index

- Sei dimensioni con peso: SMBIOS 15%, Grafica 20%, Power 20%, USB 15%, Stabilità 15%, Servizi 15%.
- In ogni dimensione: media pesata dei controlli applicabili (OK = 1, Attenzione = 0,5, Critico = 0),
  peso = `weight` del controllo × impatto (basso 1, medio 2, alto 3).
- Le dimensioni senza controlli applicabili sono escluse e i pesi rinormalizzati.
- **Tetti**: alcuni problemi critici limitano il totale (senza Metal max 40, senza XCPM max 65,
  USB oltre 15 porte max 70, en0 non integrata max 75, SMBIOS incompatibile max 70, kext in conflitto max 70,
  SMART in errore max 60). I tetti applicati sono mostrati nella dashboard e nel report.

## Regole di correlazione

| Regola | Segnali combinati |
|---|---|
| SMBIOS incompatibile con la GPU | `smbios.gpuCoherence` + `gpu.videoDecode` |
| Nessuna accelerazione Metal | `gpu.metal` (+ `cpu.xcpm` per i consumi) |
| Sleep bloccato | `sleep.assertions` + `sleep.wakeReasons`/`sleep.settings` |
| USB non mappate → wake | `usb.mapping`/`usb.portLimit` + wake da XHC |
| Power management + SMBIOS | `cpu.xcpm` + `smbios.model` |
| Identità servizi Apple | ≥ 2 tra en0, seriale, MLB, ROM, UUID |
| Temperature + PM | `cpu.temperature` + `cpu.xcpm`/`cpu.throttling` |

## Sicurezza e privacy

- Nessuna scrittura su sistema, NVRAM o EFI: l'app è in sola lettura.
- Esportazione con mascheramento opzionale (attivo di default) di seriale, MLB, ROM, UUID e MAC;
  i GUID pubblici dei vendor NVRAM non vengono mascherati.
- App non sandboxed: è necessario per eseguire `ioreg`, `system_profiler`, `pmset` e leggere l'SMC.

## Estendere

- **Nuovo controllo:** aggiungi un `m.check(...)` nel collector appropriato con un `id` stabile.
- **Nuova regola:** aggiungi una `CorrelationRule` in `RuleEngine.correlationRules`.
- **Nuova versione di macOS:** aggiorna `KnowledgeBase.minimumModel` e le GPU non supportate.
- **Nuovo testo dell'interfaccia:** scrivilo in italiano dentro `L("...")`, poi aggiungi la chiave e le traduzioni (vedi «Localizzazione»).

## Audit del 16 dicembre 2026

La suite base passava 10 test. La suite estesa copre anche il timeout dei processi,
l'annullamento, il benchmark temporaneo da 1 MiB, SMART, TRIM e l'esportazione nei
tre formati. Per includere il test di integrazione locale, eseguire
`HACKINTOSHER_SCAN=1 swift test -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors`.
Il test usa i sette moduli, senza il benchmark da 256 MiB, e verifica anche la
decodifica del JSON mascherato. Sul sistema di prova sono passati 17 test con
53 controlli diagnostici. Questo verifica la raccolta e il formato dei risultati,
senza certificare l'accuratezza di ogni diagnosi.

- **Esportazione.** La sostituzione sul JSON serializzato invalidava gli UUID interni
  delle prove e poteva ignorare seriali contenenti caratteri di escape. Ora si
  trattano le singole stringhe. I log grezzi, inclusi i plist con dati Base64,
  sono esclusi quando il mascheramento è attivo. La prova NVRAM elenca solo le
  chiavi tipiche rilevate. Prima di pubblicare un report controllare comunque
  nomi di dispositivi, reti, argomenti di avvio e prove tecniche.
- **Dischi.** Nessuno dei cinque dischi locali esponeva smart_status nei dati
  NVMe/SATA. In assenza di dati completi SMART e TRIM sono esclusi dal punteggio
  tramite lo stato Non applicabile. Hanno precedenza i guasti riconosciuti e
  TRIM esplicitamente disattivato. Lo stato Non applicabile comprende quindi
  sia l'assenza del dispositivo sia la mancanza di misure.
- **Annullamento.** La vista recupera lo stato dell'ultimo report. I processi
  già avviati possono terminare entro il proprio timeout. Il benchmark controlla
  l'annullamento tra blocchi e scarta misure incomplete o con errori di I/O.
- **Limiti.** Gli errori fisici del disco restano da verificare su hardware reale.
  Interfaccia e configurazioni hardware alternative sono coperte dalla sezione seguente.

## Scenari simulati e verifica dell'interfaccia (16 dicembre 2026)

- **Iniezione delle dipendenze.** `DiagnosticContext` riceve un `CommandRunning`
  (comandi di sistema) e un `NativeProbes` (SMC, Metal, VideoToolbox). In produzione
  sono `CommandRunner` e `SystemNativeProbes`; nei test e in modalità demo sono
  `FixtureRunner` e `FixedNativeProbes`.
- **Scenari** (`Services/Simulation/HardwareScenarios.swift`): ideale (i9-9900K + RX 580,
  iMac19,1), AMD (Ryzen, senza XCPM nativo), problemi (SMBIOS errato, USB oltre il limite,
  NVMe PM981, sleep bloccato), portatile, Mac reale e "vuoto" (ogni comando fallisce).
  `ScenarioTests` (10 test) verifica punteggi, stati, correlazioni e massimali per ciascuno.
- **Resilienza.** Lo scenario vuoto ha rivelato tre controlli che segnalavano Critico
  in assenza di dati (seriale, en0 integrata, supporto GPU): ora danno Non applicabile.
- **Interfaccia.** Con `HACKINTOSHER_SNAPSHOT_DIR` l'app disegna con `ImageRenderer` ogni
  pagina in chiaro e scuro (`UISnapshotter`). Le pagine usano `PageScroll`, che durante la
  cattura sostituisce la ScrollView con il contenuto a tutta altezza. I controlli AppKit
  (Toggle, Picker) possono comparire come segnaposto nelle immagini.
- **Icona.** Quadrante dell'indice di parità (arco rosso→verde con lancetta) su un chip
  con la "H", sfondo blu notte con piste di circuito. Nessun marchio Apple.
- **Coerenza della logica.** Una dGPU senza driver né Metal (es. NVIDIA Pascal) su SMBIOS iMac
  rende "Coerenza SMBIOS ↔ GPU" Attenzione; il framebuffer con connettori è atteso quando i display
  sono sull'iGPU. Un controllo in Attenzione resta Attenzione anche in Problemi (l'impatto basso
  incide solo sulla priorità). La priorità ha fasce per gravità (Critico 2000+, Attenzione 1000+),
  quindi ogni Critico precede ogni avviso.
- **Esito.** Dopo il secondo audit: 27 test, 0 falliti, 1 saltato (integrazione locale),
  anche con `-strict-concurrency=complete`.

## Secondo audit del 16 dicembre 2026

Sono stati verificati i sei scenari del simulatore, i sette moduli sul sistema
locale, la ripetizione parziale della scansione e l'esportazione. Il comando
del primo audit, con controlli completi sulla concorrenza e avvisi trattati
come errori, ha eseguito 27 test senza errori. La scansione locale ha prodotto
53 controlli. La versione precedente alle correzioni passava i 24 test disponibili.

### Isolamento dei dati

- Se HACKINTOSHER_DEMO è presente ma sconosciuto, l'app seleziona la demo vuota
  e segnala l'errore. La cattura automatica in questo caso si interrompe.
  Se la variabile manca, la scansione usa il sistema reale.
- Con FixtureRunner le sonde native di sistema sono sostituite con sonde simulate.
  Il benchmark è spento e la versione del sistema operativo proviene dallo scenario.
- I report simulati includono simulationID nel JSON e un avviso in Markdown e
  testo. I report precedenti privi del campo restano decodificabili.
- La scansione parziale non importa moduli da altri scenari. Se cambiano gli
  identificativi da mascherare nello stesso scenario, riesegue tutti i moduli.
- Se tutte le risposte simulate sono vuote e non sono disponibili misure native,
  ogni modulo è non applicabile. Nel JSON il campo overall resta numerico per
  compatibilità. Se tutte le dimensioni hanno score assente, il valore non è
  interpretabile come voto. La dashboard e i report testuali indicano n/d.
- La verifica del rendering usa ImageRenderer, che non riproduce tutti i controlli
  AppKit né le interazioni con finestre, menu e pannelli di salvataggio.

## Localizzazione (16 dicembre 2026)

- Tutti i testi visibili passano da `L(_:_:)` in `App/Localization.swift`, che usa
  `Bundle.main.localizedString`. La chiave è il testo italiano del sorgente.
  Le interpolazioni diventano argomenti `%@`; i numeri formattati usano
  `String(format: L("… %.1f …"), …)`.
- Le risorse sono in `Resources/Localization/<lingua>.lproj/Localizable.strings`
  (it, en, es, fr, de, pt-BR, ja, zh-Hans). `Scripts/build-app.sh` le copia nel
  bundle e scrive `CFBundleLocalizations`. `CFBundleDevelopmentRegion` è `en`,
  quindi per una lingua non supportata macOS sceglie l'inglese.
- Senza bundle (`swift run`, test) le chiavi non trovate restano in italiano:
  i test sui testi continuano a funzionare senza modifiche.
- Restano non tradotti: comandi da terminale, chiavi di config.plist, GUID,
  identificativi di scenario e i valori grezzi riportati dagli strumenti di sistema.
- **Aggiungere o modificare una traduzione.** Le traduzioni sorgente sono in
  `Scripts/l10n/translations/<lingua>_1..3.txt`, una riga per chiave nel formato
  `indice|prefisso della chiave|testo` (`=` significa uguale alla chiave).
  L'elenco delle chiavi è `Scripts/l10n/keys.json`. `python3 Scripts/l10n/check.py <lingua>`
  controlla allineamento, segnaposto e a capo; `python3 Scripts/l10n/gen.py <lingue…>`
  rigenera i file `.strings`. Per una nuova lingua aggiungila a `NAMES` in check.py.
- I segnaposto mantengono l'ordine degli argomenti del sorgente: la frase tradotta
  va costruita in modo che gli argomenti compaiano nello stesso ordine.

## Audit del 17 dicembre 2026

La suite iniziale contava 27 test. La suite finale ne esegue 31, inclusa la
scansione locale di 53 controlli, con concorrenza completa e avvisi trattati
come errori. Le nuove prove coprono output malformati in una scansione altrimenti
valida, proprietà mancanti di en0 e XCPM, sysctl assente e tabulazioni di pmset.

Il parametro available di ModuleBuilder.check esclude dal punteggio le misure
non disponibili, conserva le prove e rimuove i rimedi non giustificati.
Lo stato resta notApplicable per compatibilità con i report precedenti.
Per esempio, una lettura fallita di IOBuiltin non impone il limite di 75 punti,
mentre un valore esplicitamente falso può ancora attivarlo. Un log privo di
risvegli interpretabili non assegna punti. Le modifiche possono cambiare il
punteggio a parità di hardware.

Il catalogo contiene 911 chiavi italiane. Ogni lingua aggiuntiva specifica
una traduzione oppure conferma il testo invariato. Eseguire
`python3 Scripts/l10n/check.py` per verificare i sorgenti e
`python3 Scripts/l10n/gen.py --check` per confrontarli con i file generati.
Per rigenerare tutte le risorse usare `python3 Scripts/l10n/gen.py`.
Lo script del bundle verifica i file prima della compilazione.
I controlli automatici non valutano la qualità linguistica delle traduzioni.
