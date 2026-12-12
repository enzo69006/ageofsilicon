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
        panel.message = "Choisissez le dossier d'installation de \(game.name) (celui qui contient \(game.executable))"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        defaults.set(url.path, forKey: "folder.\(game.id)")
        folderPaths[game.id] = url.path
        selection = game.id
    }


    var isBusy: Bool { running != nil }

    func installEngine() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Choisissez l'archive du moteur (ageofsilicon-engine-<version>.tar.xz), ou Annuler pour la télécharger"
        let args: [String] = panel.runModal() == .OK ? [panel.url!.path] : []
        run("install-engine.sh", args, title: "Installation du moteur") { [weak self] _ in
            self?.engineInstalled = EngineBridge.engineInstalled
        }
    }

    func play(_ game: Game) {
        guard let folder = folder(for: game) else { chooseFolder(for: game); return }
        run("launch.sh", ["play", game.id, folder.path], title: "Lancement de \(game.name)")
    }

    func stop() {
        running?.terminate()
        run("launch.sh", ["stop"], title: "Arrêt")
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
            if status != 0 && self.error == nil { self.error = "\(script) s'est arrêté (code \(status))" }
            done?(status)
        })
        if script != "launch.sh" || args.first == "play" { running = p }
    }
}
