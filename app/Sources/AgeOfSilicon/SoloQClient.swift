import Foundation
import Network

/// Un message du protocole soloQ (docs/SOLOQ.md) : un objet JSON par ligne.
/// Les clés JSON sont en snake_case (`lan_ip`, `host_ok`, `in_queue`, `host_ip`).
struct SoloQMessage: Codable, Sendable {
    var type: String
    var v: Int?
    var name: String?
    var lanIp: String?
    var game: String?
    var hostOk: Bool?
    var ratings: [String: SoloQRecord]?
    var inQueue: Int?
    var waited: Int?
    var online: Int?
    var match: String?
    var opponent: SoloQOpponent?
    var timeout: Int?
    var role: String?
    var hostIp: String?
    var session: String?
    var relay: Int?
    var peer: Int?
    var outcome: String?
    var rating: Int?
    var delta: Int?
    var auto: Bool?
    var reason: String?
    var message: String?

    init(type: String) { self.type = type }
}

struct SoloQRecord: Codable, Sendable, Equatable {
    var rating: Int
    var wins: Int
    var losses: Int
}

struct SoloQOpponent: Codable, Sendable, Equatable {
    var name: String
    var rating: Int
}

/// Connexion TCP au serveur soloQ. Ne sait rien de l'interface : elle remonte
/// les messages reçus et l'état de la connexion, sur le fil principal.
final class SoloQConnection: @unchecked Sendable {
    enum State: Sendable {
        case ready
        case failed(String)
        case closed
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "soloq.connection")
    private var buffer = Data()
    private var finished = false
    private let onMessage: @MainActor @Sendable (SoloQMessage) -> Void
    private let onState: @MainActor @Sendable (State) -> Void

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    init(host: String, port: UInt16,
         onMessage: @escaping @MainActor @Sendable (SoloQMessage) -> Void,
         onState: @escaping @MainActor @Sendable (State) -> Void) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        tcp.enableKeepalive = true
        connection = NWConnection(host: NWEndpoint.Host(host),
                                  port: NWEndpoint.Port(rawValue: port) ?? 7480,
                                  using: NWParameters(tls: nil, tcp: tcp))
        self.onMessage = onMessage
        self.onState = onState
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.report(.ready)
                self.receive()
            case .waiting(let error), .failed(let error):
                self.finish(.failed(error.localizedDescription))
            case .cancelled:
                self.finish(.closed)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ message: SoloQMessage) {
        guard var data = try? Self.encoder.encode(message) else { return }
        data.append(0x0A)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    func cancel() {
        connection.cancel()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                while let nl = self.buffer.firstIndex(of: 0x0A) {
                    let line = self.buffer[self.buffer.startIndex..<nl]
                    self.buffer.removeSubrange(self.buffer.startIndex...nl)
                    if let m = try? Self.decoder.decode(SoloQMessage.self, from: Data(line)) {
                        let handler = self.onMessage
                        Task { @MainActor in handler(m) }
                    }
                }
            }
            if let error {
                self.finish(.failed(error.localizedDescription))
                self.connection.cancel()
            } else if isComplete {
                self.finish(.closed)
                self.connection.cancel()
            } else {
                self.receive()
            }
        }
    }

    private func report(_ state: State) {
        let handler = onState
        Task { @MainActor in handler(state) }
    }

    /// Un seul état final (échec ou fermeture) est remonté.
    private func finish(_ state: State) {
        guard !finished else { return }
        finished = true
        report(state)
        if case .failed = state { connection.cancel() }
    }

    /// Adresse IPv4 locale de la machine (Wi-Fi ou Ethernet), annoncée au
    /// serveur pour les parties entre deux joueurs du même réseau.
    static func localIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var candidates: [(name: String, ip: String)] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            candidates.append((String(cString: ifa.ifa_name), String(cString: host)))
        }
        return (candidates.first { $0.name.hasPrefix("en") } ?? candidates.first)?.ip
    }
}
