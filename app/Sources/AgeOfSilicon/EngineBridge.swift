import Foundation

/// Le seul point de contact entre l'app et le moteur (docs/INTERFACE.md) :
/// l'app lance les scripts du kit embarqué (`Contents/Resources/kit`) avec
/// `/bin/bash` et lit leur sortie ligne par ligne.
///   - `==> texte`   : étape de progression
///   - `ERROR: texte` : erreur à montrer au joueur
/// L'app ne connaît ni Wine ni le préfixe : tout passe par ces scripts.
enum EngineBridge {
    /// Le kit : celui de l'app, ou `AOS_KIT` (développement : `engine/kit`).
    static var kit: URL {
        if let dev = ProcessInfo.processInfo.environment["AOS_KIT"], !dev.isEmpty {
            return URL(fileURLWithPath: dev, isDirectory: true)
        }
        return Bundle.main.resourceURL!.appendingPathComponent("kit", isDirectory: true)
    }

    /// Le dossier de données du moteur (même règle que engine/kit/lib/common.sh).
    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["AOS_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: h, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Age of Silicon", isDirectory: true)
    }

    static var engineInstalled: Bool {
        FileManager.default.isExecutableFile(
            atPath: home.appendingPathComponent("engine/lib/wine/x86_64-unix/wine").path)
    }

    enum Event {
        case step(String)
        case error(String)
        case line(String)
    }

    /// Lance `<kit>/<script> args…` ; `onEvent` est appelé sur le fil principal
    /// pour chaque ligne, `done` avec le code de sortie.
    @discardableResult
    static func run(_ script: String, _ args: [String],
                    onEvent: @escaping @MainActor (Event) -> Void,
                    done: @escaping @MainActor (Int32) -> Void) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [kit.appendingPathComponent(script).path] + args
        var env = ProcessInfo.processInfo.environment
        env["AOS_HOME"] = home.path
        p.environment = env
        p.qualityOfService = script == "launch.sh" ? .userInteractive : .userInitiated
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let buffer = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let lines = buffer.append(data)
            guard !lines.isEmpty else { return }
            Task { @MainActor in
                for l in lines {
                    if l.hasPrefix("==> ") { onEvent(.step(String(l.dropFirst(4)))) }
                    else if l.hasPrefix("ERROR: ") { onEvent(.error(String(l.dropFirst(7)))) }
                    else { onEvent(.line(l)) }
                }
            }
        }
        p.terminationHandler = { proc in
            let rest = buffer.flush()
            Task { @MainActor in
                pipe.fileHandleForReading.readabilityHandler = nil
                for l in rest {
                    if l.hasPrefix("ERROR: ") { onEvent(.error(String(l.dropFirst(7)))) }
                    else { onEvent(.line(l)) }
                }
                done(proc.terminationStatus)
            }
        }
        do {
            try p.run()
        } catch {
            Task { @MainActor in
                onEvent(.error("impossible de lancer \(script) : \(error.localizedDescription)"))
                done(-1)
            }
        }
        return p
    }

    /// Lance un script et rend toute sa sortie (pour `games.sh list`).
    static func output(_ script: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [kit.appendingPathComponent(script).path] + args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Découpe un flux d'octets en lignes complètes (une ligne peut arriver en deux morceaux).
private final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    private let lock = NSLock()

    func append(_ data: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        pending.append(data)
        var lines: [String] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let chunk = pending[pending.startIndex..<nl]
            lines.append(String(decoding: chunk, as: UTF8.self))
            pending.removeSubrange(pending.startIndex...nl)
        }
        return lines
    }

    func flush() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard !pending.isEmpty else { return [] }
        let s = String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        return [s]
    }
}
