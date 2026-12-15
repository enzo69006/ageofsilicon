import AppKit
import SwiftUI

// MARK: - SoloQ : file classée 1v1

struct SoloQView: View {
    @Environment(SoloQModel.self) private var soloQ

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SoloQHeader()
            switch soloQ.phase {
            case .offline, .connecting: SoloQConnect()
            case .lobby: SoloQLobby()
            case .searching: SoloQSearching()
            case .found: SoloQFound()
            case .inMatch: SoloQMatch()
            }
        }
        .alert("SoloQ", isPresented: Binding(get: { soloQ.error != nil }, set: { if !$0 { soloQ.error = nil } })) {
            Button("OK", role: .cancel) { soloQ.error = nil }
        } message: {
            Text(soloQ.error ?? "")
        }
    }
}

struct SoloQHeader: View {
    @Environment(SoloQModel.self) private var soloQ
    @Environment(AppModel.self) private var model

    private var gameName: String {
        model.games.first { $0.id == soloQ.gameID }?.name ?? soloQ.gameID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("SoloQ").font(.system(size: 30, weight: .bold))
                        Tag(text: "RANKED 1V1", filled: true)
                    }
                    Text(soloQ.phase == .offline || soloQ.phase == .connecting
                         ? "Queue alone, get matched with a player of your level"
                         : "\(soloQ.playerName) · \(gameName)")
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                HStack(spacing: 0) {
                    Stat(value: soloQ.phase == .offline ? "—" : "\(soloQ.record.rating)", label: "RATING")
                    Divider().frame(height: 34).overlay(Theme.stroke)
                    Stat(value: soloQ.phase == .offline ? "—" : "\(soloQ.record.wins)–\(soloQ.record.losses)", label: "WIN–LOSS")
                    Divider().frame(height: 34).overlay(Theme.stroke)
                    Stat(value: soloQ.phase == .offline ? "—" : "\(soloQ.online)", label: "ONLINE")
                }
            }
            Rectangle().fill(Theme.stroke).frame(height: 1)
        }
    }
}

// MARK: hors ligne

struct SoloQConnect: View {
    @Environment(SoloQModel.self) private var soloQ

    var body: some View {
        @Bindable var soloQ = soloQ
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect").font(.system(size: 19, weight: .semibold))
            VStack(spacing: 8) {
                Row(label: "NAME") {
                    TextField("2 to 16 letters, digits, - or _", text: $soloQ.playerName)
                        .textFieldStyle(.plain).font(.system(size: 13))
                        .onSubmit { soloQ.connect() }
                    if !soloQ.playerName.isEmpty && !soloQ.nameIsValid {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                            .help("2 to 16 letters, digits, - or _")
                    }
                }
                Row(label: "SERVER") {
                    TextField(SoloQModel.defaultServer, text: $soloQ.serverAddress)
                        .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    Button("Default") { soloQ.serverAddress = SoloQModel.defaultServer }
                        .buttonStyle(GhostButton())
                }
            }
            HStack(spacing: 12) {
                Button {
                    soloQ.connect()
                } label: {
                    Label(soloQ.phase == .connecting ? "CONNECTING…" : "CONNECT", systemImage: "bolt.horizontal.fill")
                }
                .buttonStyle(PlayButton())
                .disabled(!soloQ.nameIsValid || soloQ.phase == .connecting)
                if soloQ.phase == .connecting {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                }
                Spacer()
                Text("No account needed for now: your name is kept on this Mac")
                    .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

// MARK: salon

struct SoloQLobby: View {
    @Environment(SoloQModel.self) private var soloQ
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var soloQ = soloQ
        VStack(alignment: .leading, spacing: 16) {
            if let r = soloQ.lastResult {
                HStack(spacing: 10) {
                    Image(systemName: r.hasPrefix("Victory") ? "trophy.fill" : r.hasPrefix("Defeat") ? "flag.fill" : "questionmark.circle")
                        .foregroundStyle(Theme.accent)
                    Text(r).font(.system(size: 14, weight: .semibold))
                    Spacer()
                }
                .padding(16)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.4)))
            }
            Text("Find a match").font(.system(size: 19, weight: .semibold))
            VStack(spacing: 8) {
                Row(label: "GAME") {
                    Picker("", selection: $soloQ.gameID) {
                        ForEach(model.games) { g in Text(g.name).tag(g.id) }
                        if !model.games.contains(where: { $0.id == soloQ.gameID }) {
                            Text(soloQ.gameID).tag(soloQ.gameID)
                        }
                    }
                    .labelsHidden().fixedSize()
                    Spacer()
                    if let g = model.games.first(where: { $0.id == soloQ.gameID }), model.folder(for: g) == nil {
                        Text("Game folder not chosen yet").font(.system(size: 12)).foregroundStyle(.orange)
                    }
                }
            }
            HStack(spacing: 12) {
                Button {
                    soloQ.findMatch()
                } label: {
                    Label("FIND MATCH", systemImage: "magnifyingglass")
                }
                .buttonStyle(PlayButton())
                .keyboardShortcut(.defaultAction)
                Button("Disconnect") { soloQ.disconnect() }.buttonStyle(GhostButton())
                Spacer()
                Text("Rating \(soloQ.record.rating) on this game")
                    .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

// MARK: en file

struct SoloQSearching: View {
    @Environment(SoloQModel.self) private var soloQ

    var body: some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large).tint(Theme.accent)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(Self.clock(ctx.date.timeIntervalSince(soloQ.queuedSince ?? ctx.date)))
                    .font(.system(size: 40, weight: .bold)).monospacedDigit()
            }
            Text("Searching for an opponent…").font(.system(size: 15, weight: .semibold))
            Text("\(soloQ.inQueue) player\(soloQ.inQueue > 1 ? "s" : "") in this queue · the rating range widens as you wait")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            Button("Cancel") { soloQ.leaveQueue() }.buttonStyle(GhostButton())
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: partie trouvée

struct SoloQFound: View {
    @Environment(SoloQModel.self) private var soloQ

    var body: some View {
        if let f = soloQ.found {
            VStack(spacing: 18) {
                Text("MATCH FOUND").font(.system(size: 12, weight: .bold)).tracking(2.5).foregroundStyle(Theme.accent)
                OpponentLine(opponent: f.opponent)
                TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                    let left = max(0, f.deadline.timeIntervalSince(ctx.date))
                    ProgressView(value: left, total: f.timeout).tint(Theme.accent).frame(width: 320)
                }
                if f.accepted {
                    Text("Accepted, waiting for \(f.opponent.name)…")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                } else {
                    HStack(spacing: 12) {
                        Button { soloQ.accept() } label: { Label("ACCEPT", systemImage: "checkmark") }
                            .buttonStyle(PlayButton())
                            .keyboardShortcut(.defaultAction)
                        Button("Decline") { soloQ.decline() }.buttonStyle(GhostButton())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: 2))
        }
    }
}

struct OpponentLine: View {
    let opponent: SoloQOpponent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.fill").foregroundStyle(Theme.textTertiary)
            Text(opponent.name).font(.system(size: 22, weight: .bold))
            Tag(text: "\(opponent.rating)", filled: false)
        }
    }
}

// MARK: partie en cours

struct SoloQMatch: View {
    @Environment(SoloQModel.self) private var soloQ
    @Environment(AppModel.self) private var model

    var body: some View {
        if let m = soloQ.match {
            let game = model.games.first { $0.id == m.game }
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Match vs").font(.system(size: 19, weight: .semibold))
                    OpponentLine(opponent: m.opponent)
                    Spacer()
                    Tag(text: m.isHost ? "YOU HOST" : "YOU JOIN", filled: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Step(n: 1, text: m.isHost
                         ? "\(game?.name ?? m.game) opens directly in the multiplayer game you host. Wait for \(m.opponent.name), then start."
                         : "\(game?.name ?? m.game) opens directly in \(m.opponent.name)'s multiplayer game.")
                    if let relay = m.relay {
                        Row(label: "NETWORK") {
                            Text("Through the SoloQ relay (\(relay)): no port to open")
                                .font(.system(size: 13))
                            Spacer()
                        }
                    } else {
                        Row(label: "HOST IP") {
                            Text(m.hostIP.isEmpty ? "unknown" : m.hostIP)
                                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            Text(m.isHost ? "ports 2300–2400 and 47624 must reach this Mac" : "if the game does not connect: Multiplayer → TCP/IP → Join")
                                .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(m.hostIP, forType: .string)
                            }
                            .buttonStyle(GhostButton())
                            .disabled(m.hostIP.isEmpty)
                        }
                    }
                    Step(n: 2, text: "The result is read from the game when it ends. Report it here only if nothing happens after the game.")
                }
                HStack(spacing: 12) {
                    Button {
                        if let game {
                            model.playLobby(game, host: m.isHost, session: m.session,
                                            player: soloQ.playerName, hostIP: m.hostIP,
                                            relay: m.relay, peer: m.peer)
                        }
                    } label: {
                        Label(model.isBusy ? "IN GAME" : "LAUNCH GAME", systemImage: "play.fill")
                    }
                    .buttonStyle(PlayButton())
                    .disabled(game == nil || m.session.isEmpty || !model.engineInstalled || model.isBusy)
                    Spacer()
                    if let r = m.reported {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Reported \(r == "win" ? "a victory" : "a defeat"), waiting for \(m.opponent.name)")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    } else {
                        Button { soloQ.report(win: true) } label: { Label("I won", systemImage: "trophy") }
                            .buttonStyle(GhostButton())
                        Button { soloQ.report(win: false) } label: { Label("I lost", systemImage: "flag") }
                            .buttonStyle(GhostButton())
                    }
                    Button("Leave") { soloQ.abandonMatch() }
                        .buttonStyle(GhostButton())
                        .help("Back to the lobby without reporting (the game is not rated)")
                }
            }
        }
    }
}

private struct Step: View {
    let n: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                .frame(width: 20, height: 20).background(Theme.accent, in: Circle())
            Text(text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}
