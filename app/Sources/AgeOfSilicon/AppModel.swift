import AppKit
import Foundation
import Observation

/// Un jeu du catalogue du moteur (`games.sh list` : id|nom|exécutable|état).
struct Game: Identifiable, Hashable {
    let id: String
    let name: String
    let executable: String
    let status: String

    init?(line: String) {
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 4, !f[0].isEmpty else { return nil }
        id = f[0]; name = f[1]; executable = f[2]; status = f[3]
    }
}

@MainActor
@Observable
final class AppModel {
    var games: [Game] = []
    var selection: Game.ID?
    var engineInstalled = EngineBridge.engineInstalled
    var progress: String?
    var error: String?
    var log: [String] = []
    var running: Process?

    private let defaults = UserDefaults.standard

    /// Son du jeu coupé (réglage MUTE du moteur, lu et écrit par settings.sh).
    var muted = false {
        didSet {
            guard muted != oldValue else { return }
            _ = EngineBridge.output("settings.sh", ["set", "MUTE", muted ? "1" : "0"])
        }
    }

    /// Compteur FPS de macOS dans le jeu (réglage SHOW_FPS du moteur).
    var showFPS = false {
        didSet {
            guard showFPS != oldValue else { return }
            _ = EngineBridge.output("settings.sh", ["set", "SHOW_FPS", showFPS ? "1" : "0"])
        }
    }

    /// Rendu de cnc-ddraw (réglage RENDERER du moteur) : "opengl" ou "d3d9".
    var renderer = "opengl" {
        didSet {
            guard renderer != oldValue else { return }
            _ = EngineBridge.output("settings.sh", ["set", "RENDERER", renderer])
        }
    }

    /// Modes d'affichage proposés par le moteur (`launch.sh display-modes` : id|libellé).
    var displayModes: [(id: String, label: String)] = []

    /// Mode d'affichage choisi (réglage DISPLAY_MODE du moteur).
    var displayMode = "window" {
        didSet {
            guard displayMode != oldValue else { return }
            _ = EngineBridge.output("settings.sh", ["set", "DISPLAY_MODE", displayMode])
        }
    }

    init() {
        reloadGames()
        muted = EngineBridge.output("settings.sh", ["get", "MUTE"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        let r = EngineBridge.output("settings.sh", ["get", "RENDERER"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        renderer = r.isEmpty ? "opengl" : r
        showFPS = EngineBridge.output("settings.sh", ["get", "SHOW_FPS"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        displayModes = (EngineBridge.output("launch.sh", ["display-modes"]) ?? "")
            .split(separator: "\n")
            .compactMap { line in
                let f = line.split(separator: "|", maxSplits: 1).map(String.init)
                return f.count == 2 ? (id: f[0], label: f[1]) : nil
            }
        let saved = EngineBridge.output("settings.sh", ["get", "DISPLAY_MODE"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if displayModes.contains(where: { $0.id == saved }) { displayMode = saved }
    }

    func reloadGames() {
        let out = EngineBridge.output("games.sh", ["list"]) ?? ""
        games = out.split(separator: "\n").compactMap { Game(line: String($0)) }
        for g in games {
            if let p = defaults.string(forKey: "folder.\(g.id)") { folderPaths[g.id] = p }
        }
        if selection == nil { selection = games.first?.id }
        engineInstalled = EngineBridge.engineInstalled
        for g in games { loadCover(for: g) }
    }

    // MARK: couvertures (extraites par le moteur des fichiers du jeu : covers.sh)

    var covers: [String: NSImage] = [:]

    func loadCover(for game: Game) {
        guard let folder = folderPaths[game.id] else { return }
        let id = game.id
        Task.detached {
            guard let path = EngineBridge.output("covers.sh", [id, folder])?
                .trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty,
                  let image = NSImage(contentsOfFile: path) else { return }
            await MainActor.run { self.covers[id] = image }
        }
    }


    /// Dossiers des jeux choisis par le joueur (id du jeu → chemin), gardés dans les préférences.
    var folderPaths: [String: String] = [:]

    func folder(for game: Game) -> URL? {
        folderPaths[game.id].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func chooseFolder(for game: Game) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the install folder of \(game.name) (the one containing \(game.executable))"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        defaults.set(url.path, forKey: "folder.\(game.id)")
        folderPaths[game.id] = url.path
        loadCover(for: game)
        selection = game.id
    }


    var isBusy: Bool { running != nil }

    func installEngine() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Choose the engine archive (ageofsilicon-engine-<version>.tar.xz), or Cancel to download it"
        let args: [String] = panel.runModal() == .OK ? [panel.url!.path] : []
        run("install-engine.sh", args, title: "Installing the engine") { [weak self] _ in
            self?.engineInstalled = EngineBridge.engineInstalled
        }
    }

    func play(_ game: Game) {
        guard let folder = folder(for: game) else { chooseFolder(for: game); return }
        run("launch.sh", ["play", game.id, folder.path], title: "Starting \(game.name)")
    }

    /// Lance le jeu directement dans une partie multijoueur TCP/IP (soloQ) :
    /// `launch.sh lobby`, qui passe par le lobby DirectPlay.
    /// Avec `relay` (« hôte:port »), le trafic du jeu passe par le relais du
    /// serveur soloQ (aucun port à ouvrir) ; sinon connexion directe à hostIP.
    func playLobby(_ game: Game, host: Bool, session: String, player: String, hostIP: String,
                   relay: String? = nil, peer: Int = 1) {
        guard let folder = folder(for: game) else { chooseFolder(for: game); return }
        var args = ["lobby", game.id, folder.path, host ? "host" : "join", session, player,
                    host || hostIP.isEmpty ? "-" : hostIP]
        if let relay { args += [relay, String(peer)] }
        run("launch.sh", args, title: host ? "Creating the match in \(game.name)" : "Joining the match in \(game.name)")
    }

    func stop() {
        running?.terminate()
        run("launch.sh", ["stop"], title: "Stopping")
    }

    private func run(_ script: String, _ args: [String], title: String,
                     done: ((Int32) -> Void)? = nil) {
        error = nil
        progress = title
        log.append("— \(title)")
        let p = EngineBridge.run(script, args, onEvent: { [weak self] event in
            guard let self else { return }
            switch event {
            case .step(let s): self.progress = s; self.log.append("==> \(s)")
            case .error(let e): self.error = e; self.log.append("ERROR: \(e)")
            case .line(let l): self.log.append(l)
            }
            if self.log.count > 2000 { self.log.removeFirst(self.log.count - 2000) }
        }, done: { [weak self] status in
            guard let self else { return }
            if self.running?.isRunning == false { self.running = nil }
            self.progress = nil
            if status != 0 && self.error == nil { self.error = "\(script) stopped (code \(status))" }
            done?(status)
        })
        if script != "launch.sh" || args.first == "play" || args.first == "lobby" { running = p }
    }
}
