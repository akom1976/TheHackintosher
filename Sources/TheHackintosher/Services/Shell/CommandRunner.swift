import Foundation

/// Un comando di sistema da eseguire. Sempre con percorso assoluto e argomenti separati:
/// non passa mai da una shell, quindi non c'è rischio di injection.
struct SystemCommand: Hashable, Sendable {
    let executable: String
    let arguments: [String]
    /// Timeout in secondi, dopo il quale il processo viene terminato.
    var timeout: TimeInterval = 15

    /// Rappresentazione leggibile, mostrata nelle prove tecniche.
    var displayString: String {
        let name = (executable as NSString).lastPathComponent
        return ([name] + arguments).joined(separator: " ")
    }
}

/// Esito di un comando di sistema.
struct CommandResult: Sendable {
    let command: SystemCommand
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let duration: TimeInterval
    let timedOut: Bool
    /// Valorizzato se il comando non è stato avviato (eseguibile assente, permessi…).
    let launchError: String?

    var succeeded: Bool { launchError == nil && !timedOut && exitCode == 0 }
    /// `true` se c'è output utilizzabile anche con exit code non nullo.
    var hasOutput: Bool { !stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var trimmed: String { stdout.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Riassunto dell'errore, utile come prova quando un dato non è disponibile.
    var failureDescription: String {
        if let launchError { return "Impossibile avviare: \(launchError)" }
        if timedOut { return "Timeout dopo \(Int(command.timeout)) s" }
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Exit code \(exitCode)" + (err.isEmpty ? "" : ": \(err)")
    }

    /// Trasforma l'output in una prova tecnica, troncandolo se troppo lungo.
    func evidence(label: String? = nil, kind: Evidence.Kind = .command, maxLength: Int = 12_000) -> Evidence {
        var body = succeeded || hasOutput ? stdout : failureDescription
        if body.count > maxLength {
            body = String(body.prefix(maxLength)) + "\n… [output troncato: \(stdout.count) caratteri totali]"
        }
        return Evidence(kind: kind, label: label ?? "$ \(command.displayString)", content: body)
    }
}

/// Astrazione dell'esecutore di comandi: permette di sostituire il sistema reale
/// con dati simulati (test su altre configurazioni hardware, modalità demo).
protocol CommandRunning: Sendable {
    func run(_ command: SystemCommand) async -> CommandResult
}

/// Esegue comandi di sistema con timeout, lettura concorrente di stdout/stderr
/// (per evitare deadlock sui pipe pieni) e un limite alla dimensione dell'output.
struct CommandRunner: CommandRunning {
    /// Byte massimi letti da stdout (protezione da output enormi, es. `pmset -g log`).
    var maxOutputBytes: Int = 16 * 1024 * 1024

    func run(_ command: SystemCommand) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.runSync(command, maxOutputBytes: maxOutputBytes))
            }
        }
    }

    /// Contenitore thread-safe per i dati letti in background.
    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        var data: Data {
            lock.lock(); defer { lock.unlock() }
            return storage
        }
        func set(_ d: Data) {
            lock.lock(); storage = d; lock.unlock()
        }
    }

    static func runSync(_ command: SystemCommand, maxOutputBytes: Int) -> CommandResult {
        let start = Date()

        guard FileManager.default.isExecutableFile(atPath: command.executable) else {
            return CommandResult(command: command, exitCode: -1, stdout: "", stderr: "",
                                 duration: 0, timedOut: false,
                                 launchError: "eseguibile non trovato: \(command.executable)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        // Output in inglese e UTF-8: i parser non devono dipendere dalla lingua di sistema.
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        let outBox = DataBox()
        let errBox = DataBox()
        let readers = DispatchGroup()

        do {
            try process.run()
        } catch {
            return CommandResult(command: command, exitCode: -1, stdout: "", stderr: "",
                                 duration: Date().timeIntervalSince(start), timedOut: false,
                                 launchError: error.localizedDescription)
        }

        // Lettura concorrente dei due pipe: se uno si riempie il processo non si blocca.
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.set(Self.readAll(outPipe.fileHandleForReading, limit: maxOutputBytes))
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.set(Self.readAll(errPipe.fileHandleForReading, limit: 1024 * 1024))
            readers.leave()
        }

        var timedOut = false
        if finished.wait(timeout: .now() + command.timeout) == .timedOut {
            timedOut = true
            process.terminate() // SIGTERM
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 2)
            }
        }
        // Se un processo figlio tiene aperto il pipe non restiamo appesi all'infinito.
        _ = readers.wait(timeout: .now() + 3)

        let stdout = String(decoding: outBox.data, as: UTF8.self)
        let stderr = String(decoding: errBox.data, as: UTF8.self)
        return CommandResult(command: command,
                             exitCode: process.isRunning ? -1 : process.terminationStatus,
                             stdout: stdout, stderr: stderr,
                             duration: Date().timeIntervalSince(start),
                             timedOut: timedOut, launchError: nil)
    }

    /// Legge fino a EOF rispettando un limite di byte (oltre il quale scarta il resto).
    private static func readAll(_ handle: FileHandle, limit: Int) -> Data {
        var result = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if result.count < limit {
                result.append(chunk.prefix(limit - result.count))
            }
        }
        return result
    }
}

// MARK: - Comandi usati dall'app

/// Catalogo centralizzato dei comandi (tutti in sola lettura).
extension SystemCommand {
    static func sysctl(_ names: [String]) -> SystemCommand {
        SystemCommand(executable: "/usr/sbin/sysctl", arguments: names, timeout: 5)
    }
    static let swVers = SystemCommand(executable: "/usr/bin/sw_vers", arguments: [], timeout: 5)
    static func systemProfiler(_ dataType: String) -> SystemCommand {
        SystemCommand(executable: "/usr/sbin/system_profiler",
                      arguments: ["-json", "-detailLevel", "full", dataType], timeout: 60)
    }
    static let csrutil = SystemCommand(executable: "/usr/bin/csrutil", arguments: ["status"], timeout: 5)
    static let fdesetup = SystemCommand(executable: "/usr/bin/fdesetup", arguments: ["status"], timeout: 5)
    static let nvramXML = SystemCommand(executable: "/usr/sbin/nvram", arguments: ["-xp"], timeout: 10)
    static let kmutilLoaded = SystemCommand(executable: "/usr/bin/kmutil",
                                            arguments: ["showloaded", "--list-only"], timeout: 30)
    static let kextstat = SystemCommand(executable: "/usr/sbin/kextstat", arguments: ["-l"], timeout: 30)
    /// `ioreg -a` produce un plist XML, molto più affidabile da analizzare del testo.
    static func ioregArchive(_ args: [String], timeout: TimeInterval = 20) -> SystemCommand {
        SystemCommand(executable: "/usr/sbin/ioreg", arguments: ["-a"] + args, timeout: timeout)
    }
    static func ioregText(_ args: [String], timeout: TimeInterval = 20) -> SystemCommand {
        SystemCommand(executable: "/usr/sbin/ioreg", arguments: args, timeout: timeout)
    }
    static let pmsetSettings = SystemCommand(executable: "/usr/bin/pmset", arguments: ["-g"], timeout: 5)
    static let pmsetAssertions = SystemCommand(executable: "/usr/bin/pmset", arguments: ["-g", "assertions"], timeout: 5)
    static let pmsetTherm = SystemCommand(executable: "/usr/bin/pmset", arguments: ["-g", "therm"], timeout: 5)
    static let pmsetBatt = SystemCommand(executable: "/usr/bin/pmset", arguments: ["-g", "batt"], timeout: 5)
    static let pmsetLog = SystemCommand(executable: "/usr/bin/pmset", arguments: ["-g", "log"], timeout: 30)
    static func ifconfig(_ interface: String) -> SystemCommand {
        SystemCommand(executable: "/sbin/ifconfig", arguments: [interface], timeout: 5)
    }
}
