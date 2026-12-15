import AppKit
import Foundation
import Observation

/// État de la file classée (soloQ). Le serveur (dossier server/ du dépôt) fait
/// l'appariement et le classement Elo ; la partie elle-même se joue dans le jeu,
/// en multijoueur TCP/IP, l'un hébergeant et l'autre rejoignant.
@MainActor
@Observable
final class SoloQModel {
    enum Phase: Equatable {
        case offline
        case connecting
        case lobby       // connecté, pas en file
        case searching   // en file
        case found       // partie trouvée, à accepter
        case inMatch     // partie acceptée : jouer puis déclarer le résultat
    }

    struct FoundMatch: Equatable {
        let id: String
        let game: String
        let opponent: SoloQOpponent
        let deadline: Date
        let timeout: Double
        var accepted = false
    }

    struct CurrentMatch: Equatable {
        let id: String
        let game: String
        let opponent: SoloQOpponent
        let isHost: Bool
        let hostIP: String
        let session: String     // GUID de la partie DirectPlay (lancement par le lobby)
        let relay: String?      // « hôte:port » du relais du jeu (nil : connexion directe)
        let peer: Int
        var reported: String?   // "win" / "loss" une fois déclaré
    }

    static let defaultServer = "87.106.7.52:8443"   // VPS du projet (file + relais, même port)
    static let protocolVersion = 1

    private let defaults = UserDefaults.standard

    var phase: Phase = .offline
    var playerName: String { didSet { defaults.set(playerName, forKey: "soloq.name") } }
    var serverAddress: String { didSet { defaults.set(serverAddress, forKey: "soloq.server") } }
    var gameID: String { didSet { defaults.set(gameID, forKey: "soloq.game") } }

    var ratings: [String: SoloQRecord] = [:]
    var online = 0
    var inQueue = 0
    var queuedSince: Date?
    var found: FoundMatch?
    var match: CurrentMatch?
    /// Dernier résultat classé, affiché dans le salon (« Victory · +16 »).
    var lastResult: String?
    var error: String?

    @ObservationIgnored private var connection: SoloQConnection?
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init() {
        playerName = defaults.string(forKey: "soloq.name") ?? ""
        serverAddress = defaults.string(forKey: "soloq.server") ?? Self.defaultServer
        gameID = defaults.string(forKey: "soloq.game") ?? "aoe1-ror"
    }

    var record: SoloQRecord {
        ratings[gameID] ?? SoloQRecord(rating: 1000, wins: 0, losses: 0)
    }

    var nameIsValid: Bool {
        playerName.range(of: "^[A-Za-z0-9_-]{2,16}$", options: .regularExpression) != nil
    }

    // MARK: connexion

    func connect() {
        guard phase == .offline, nameIsValid else { return }
        let (host, port) = Self.parse(serverAddress)
        error = nil
        lastResult = nil
        phase = .connecting
        generation += 1
        let gen = generation
        // les rappels d'une ancienne connexion (après Disconnect) sont ignorés
        let c = SoloQConnection(host: host, port: port,
            onMessage: { [weak self] m in
                guard let self, self.generation == gen else { return }
                self.handle(m)
            },
            onState: { [weak self] s in
                guard let self, self.generation == gen else { return }
                self.connectionChanged(s)
            })
        connection = c
        c.start()
    }

    func disconnect() {
        generation += 1
        connection?.cancel()
        reset()
    }

    private func reset() {
        connection = nil
        pingTask?.cancel()
        pingTask = nil
        phase = .offline
        found = nil
        queuedSince = nil
        online = 0
    }

    private func connectionChanged(_ state: SoloQConnection.State) {
        switch state {
        case .ready:
            var hello = SoloQMessage(type: "hello")
            hello.v = Self.protocolVersion
            hello.name = playerName
            hello.lanIp = SoloQConnection.localIPv4()
            connection?.send(hello)
            pingTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    self?.connection?.send(SoloQMessage(type: "ping"))
                }
            }
        case .failed(let reason):
            if phase != .offline, error == nil {
                error = "Could not reach the SoloQ server at \(serverAddress) (\(reason))"
            }
            reset()
        case .closed:
            if phase != .offline, error == nil { error = "Disconnected from the SoloQ server" }
            reset()
        }
    }

    /// "hôte:port" (port 7480 par défaut ; IPv6 entre crochets).
    static func parse(_ address: String) -> (String, UInt16) {
        let a = address.trimmingCharacters(in: .whitespaces)
        if a.hasPrefix("["), let end = a.firstIndex(of: "]") {
            let host = String(a[a.index(after: a.startIndex)..<end])
            let rest = a[a.index(after: end)...]
            return (host, rest.hasPrefix(":") ? UInt16(rest.dropFirst()) ?? 7480 : 7480)
        }
        let parts = a.split(separator: ":")
        if parts.count == 2, let port = UInt16(parts[1]) { return (String(parts[0]), port) }
        return (a.isEmpty ? "127.0.0.1" : a, 7480)
    }

    // MARK: actions du joueur

    func findMatch() {
        guard phase == .lobby else { return }
        var m = SoloQMessage(type: "queue")
        m.game = gameID
        m.hostOk = false  // le relais rend l'hôte indifférent
        connection?.send(m)
        lastResult = nil
    }

    func leaveQueue() {
        guard phase == .searching else { return }
        connection?.send(SoloQMessage(type: "leave"))
    }

    func accept() {
        guard var f = found, !f.accepted else { return }
        var m = SoloQMessage(type: "accept")
        m.match = f.id
        connection?.send(m)
        f.accepted = true
        found = f
    }

    func decline() {
        guard let f = found else { return }
        var m = SoloQMessage(type: "decline")
        m.match = f.id
        connection?.send(m)
    }

    func report(win: Bool) {
        guard var cur = match, cur.reported == nil else { return }
        var m = SoloQMessage(type: "result")
        m.match = cur.id
        m.outcome = win ? "win" : "loss"
        connection?.send(m)
        cur.reported = m.outcome
        match = cur
    }

    /// Quitte la partie sans déclarer de résultat (elle ne compte pas).
    func abandonMatch() {
        match = nil
        if phase == .inMatch { phase = .lobby }
    }

    // MARK: messages du serveur

    private func handle(_ m: SoloQMessage) {
        if let o = m.online { online = o }
        switch m.type {
        case "welcome":
            ratings = m.ratings ?? [:]
            phase = match == nil ? .lobby : .inMatch
        case "queued":
            phase = .searching
            found = nil
            inQueue = m.inQueue ?? 1
            queuedSince = Date().addingTimeInterval(-Double(m.waited ?? 0))
        case "status":
            inQueue = m.inQueue ?? inQueue
        case "left":
            phase = .lobby
            queuedSince = nil
        case "match_found":
            guard let id = m.match, let opp = m.opponent else { return }
            let timeout = Double(m.timeout ?? 20)
            found = FoundMatch(id: id, game: m.game ?? gameID, opponent: opp,
                               deadline: Date().addingTimeInterval(timeout), timeout: timeout)
            phase = .found
            NSSound(named: "Glass")?.play()
            NSApp.requestUserAttention(.criticalRequest)
        case "match_cancelled":
            found = nil
            switch m.reason ?? "" {
            case "declined": phase = .lobby; queuedSince = nil
            case "timeout": phase = .lobby; queuedSince = nil; error = "You did not accept the match in time"
            default: phase = .searching   // l'adversaire a refusé : retour en file (« queued » suit)
            }
        case "match_ready":
            guard let id = m.match, let opp = m.opponent else { return }
            match = CurrentMatch(id: id, game: m.game ?? gameID, opponent: opp,
                                 isHost: m.role == "host", hostIP: m.hostIp ?? "",
                                 session: m.session ?? "",
                                 relay: (m.relay ?? 0) > 0 ? "\(Self.parse(serverAddress).0):\(m.relay!)" : nil,
                                 peer: m.peer ?? (m.role == "host" ? 1 : 2))
            found = nil
            queuedSince = nil
            phase = .inMatch
        case "result_pending":
            break
        case "rated":
            ratings = m.ratings ?? ratings
            let d = m.delta ?? 0
            lastResult = "\(d >= 0 ? "Victory" : "Defeat") · \(d >= 0 ? "+" : "")\(d) → \(m.rating ?? record.rating)"
                + (m.auto == true ? " · read from the game" : "")
            match = nil
            phase = .lobby
        case "disputed":
            lastResult = "Results did not match: the game was not rated"
            match = nil
            phase = .lobby
        case "error":
            error = m.message ?? "SoloQ server error"
            if m.reason != nil { disconnect() }
        default:
            break
        }
    }
}
