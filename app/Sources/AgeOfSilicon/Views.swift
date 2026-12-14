import SwiftUI

// MARK: - Thème (sombre, accent doré)

enum Theme {
    static let background = Color(red: 0.067, green: 0.067, blue: 0.071)
    static let sidebar = Color(red: 0.047, green: 0.047, blue: 0.051)
    static let panel = Color(red: 0.106, green: 0.106, blue: 0.114)
    static let panelHover = Color(red: 0.137, green: 0.137, blue: 0.145)
    static let stroke = Color.white.opacity(0.07)
    static let accent = Color(red: 0.96, green: 0.71, blue: 0.20)
    static let textSecondary = Color.white.opacity(0.55)
    static let textTertiary = Color.white.opacity(0.35)
    static let online = Color(red: 0.30, green: 0.85, blue: 0.45)
}

/// Présentation d'un jeu (purement visuelle, côté app) : année, code, couleurs, symbole
/// (repli quand le moteur ne trouve pas d'écran-titre dans les fichiers du jeu).
/// Le catalogue lui-même vient du moteur (`games.sh list`).
struct GameArt {
    let year: String
    let code: String
    let symbol: String
    let colors: [Color]

    static func of(_ id: String) -> GameArt {
        switch id {
        case "aoe1":
            return GameArt(year: "1997", code: "AOE", symbol: "triangle.fill",
                           colors: [Color(red: 0.55, green: 0.38, blue: 0.16), Color(red: 0.20, green: 0.12, blue: 0.05)])
        case "aoe1-ror":
            return GameArt(year: "1998", code: "ROR", symbol: "building.columns.fill",
                           colors: [Color(red: 0.62, green: 0.15, blue: 0.12), Color(red: 0.18, green: 0.04, blue: 0.04)])
        case "aoe2":
            return GameArt(year: "1999", code: "AOK", symbol: "shield.lefthalf.filled",
                           colors: [Color(red: 0.18, green: 0.30, blue: 0.55), Color(red: 0.05, green: 0.08, blue: 0.18)])
        case "aoe2-tc":
            return GameArt(year: "2000", code: "AOC", symbol: "flag.fill",
                           colors: [Color(red: 0.10, green: 0.45, blue: 0.40), Color(red: 0.03, green: 0.13, blue: 0.12)])
        default:
            return GameArt(year: "", code: id.uppercased(), symbol: "gamecontroller.fill",
                           colors: [Color.gray, Color.black])
        }
    }
}

// MARK: - Fenêtre

/// Page affichée dans la fenêtre.
enum Page {
    case games
    case soloQ
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(SoloQModel.self) private var soloQ
    @State private var page = Page.games
    @State private var showLog = false

    var body: some View {
        HStack(spacing: 0) {
            SideBar(page: $page, showLog: $showLog)
            VStack(spacing: 0) {
                TopBar()
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        switch page {
                        case .games:
                            Header()
                            GamesSection()
                            if let game = model.games.first(where: { $0.id == model.selection }) {
                                GamePanel(game: game)
                            }
                        case .soloQ:
                            SoloQView()
                        }
                        if showLog { LogView() }
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 28)
                    .frame(maxWidth: 1100, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Theme.background)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onChange(of: soloQ.phase) { _, phase in
            if phase == .found { page = .soloQ }   // partie trouvée : on l'affiche
        }
        .onChange(of: soloQ.match?.id) { _, id in
            // partie acceptée par les deux : le jeu s'ouvre directement dans la partie
            guard id != nil, let m = soloQ.match, !m.session.isEmpty,
                  let game = model.games.first(where: { $0.id == m.game }),
                  model.engineInstalled, !model.isBusy, model.folder(for: game) != nil else { return }
            model.playLobby(game, host: m.isHost, session: m.session, player: soloQ.playerName,
                            hostIP: m.hostIP, relay: m.relay, peer: m.peer)
        }
        .alert("Error", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }
}

struct SideBar: View {
    @Environment(SoloQModel.self) private var soloQ
    @Binding var page: Page
    @Binding var showLog: Bool

    var body: some View {
        VStack(spacing: 22) {
            ZStack(alignment: .bottomTrailing) {
                Circle().stroke(Theme.accent, lineWidth: 2.5).frame(width: 34, height: 34)
                Circle().fill(Theme.online).frame(width: 8, height: 8).offset(x: 2, y: 2)
            }
            .padding(.top, 44)
            SideIcon(symbol: "house", active: page == .games) { page = .games }
                .help("Games")
            SideIcon(symbol: "person.2", active: page == .soloQ) { page = .soloQ }
                .help("SoloQ: ranked 1v1")
                .overlay(alignment: .topTrailing) {
                    // en file ou partie trouvée : visible depuis les autres pages
                    if soloQ.phase == .searching || soloQ.phase == .found || soloQ.phase == .inMatch {
                        Circle().fill(soloQ.phase == .searching ? Theme.accent : Theme.online)
                            .frame(width: 7, height: 7).offset(x: -6, y: 6)
                    }
                }
            SideIcon(symbol: "list.bullet.rectangle", active: showLog) { showLog.toggle() }
                .help("Engine log")
            Spacer()
        }
        .frame(width: 64)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.stroke).frame(width: 1) }
    }
}

struct SideIcon: View {
    let symbol: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Theme.textTertiary)
                .frame(width: 40, height: 36)
                .overlay(alignment: .leading) {
                    if active {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.accent)
                            .frame(width: 3, height: 18).offset(x: -12)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Text("AGE OF SILICON")
                .font(.system(size: 12, weight: .bold))
                .tracking(2.5)
                .foregroundStyle(Theme.accent)
            Tag(text: "APPLE SILICON", filled: false)
            Spacer()
            if let p = model.progress {
                ProgressView().controlSize(.small).tint(Theme.accent)
                Text(p).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Button {
                model.installEngine()
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.engineInstalled ? Theme.online : .orange).frame(width: 7, height: 7)
                    Text(model.engineInstalled ? "Engine installed" : "Install engine")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().stroke(Theme.stroke))
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .help(model.engineInstalled ? "Reinstall the engine from an archive" : "Install the engine")
        }
        .padding(.horizontal, 32)
        .frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

struct Tag: View {
    let text: String
    let filled: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.8)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(filled ? Color.black : Theme.textTertiary)
            .background(filled ? Theme.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct Header: View {
    @Environment(AppModel.self) private var model

    private var configured: Int { model.games.filter { model.folder(for: $0) != nil }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome back").font(.system(size: 30, weight: .bold))
                    Text("Choose a game and start playing")
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                HStack(spacing: 0) {
                    Stat(value: "\(configured)/\(model.games.count)", label: "GAMES READY")
                    Divider().frame(height: 34).overlay(Theme.stroke)
                    Stat(value: model.engineInstalled ? "OK" : "—", label: "ENGINE")
                    Divider().frame(height: 34).overlay(Theme.stroke)
                    Stat(value: model.muted ? "Off" : "On", label: "SOUND")
                }
            }
            Rectangle().fill(Theme.stroke).frame(height: 1)
        }
    }
}

struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit()
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.textTertiary)
        }
        .frame(minWidth: 96)
    }
}

// MARK: - Jeux

struct GamesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Games").font(.system(size: 19, weight: .semibold))
                Spacer()
                Text("\(model.games.count) available").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            if model.games.isEmpty {
                Text("The engine's game catalog is empty or missing.")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 16)], spacing: 16) {
                    ForEach(model.games) { game in
                        GameCard(game: game, selected: model.selection == game.id,
                                 ready: model.folder(for: game) != nil) {
                            model.selection = game.id
                        }
                    }
                }
            }
        }
    }
}

struct GameCard: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let selected: Bool
    let ready: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let art = GameArt.of(game.id)
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                if let cover = model.covers[game.id] {
                    // écran-titre du jeu installé (moteur : covers.sh)
                    // (en overlay : l'image remplit la carte sans changer sa taille)
                    Color.black
                        .overlay(Image(nsImage: cover).resizable().scaledToFill())
                        .clipped()
                } else {
                    LinearGradient(colors: art.colors, startPoint: .topTrailing, endPoint: .bottomLeading)
                    Image(systemName: art.symbol)
                        .font(.system(size: 120, weight: .bold))
                        .foregroundStyle(.white.opacity(0.10))
                        .rotationEffect(.degrees(-8))
                        .offset(x: 70, y: -70)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                LinearGradient(colors: [.clear, .black.opacity(0.92)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(art.year).font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(.white.opacity(0.5))
                    Text(game.name.replacingOccurrences(of: "Age of Empires II: ", with: "")
                                  .replacingOccurrences(of: "Age of Empires: ", with: ""))
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(art.code).font(.system(size: 11, weight: .semibold)).tracking(2.5).foregroundStyle(.white.opacity(0.5))
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.vertical, 8)
                    HStack {
                        Circle().fill(ready ? Theme.online : Theme.textTertiary).frame(width: 7, height: 7)
                        Text(ready ? "Ready" : "Choose folder").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(16)
            }
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2 : 1))
            .scaleEffect(hover ? 1.02 : 1)
            .shadow(color: .black.opacity(hover ? 0.5 : 0), radius: 12, y: 6)
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Fiche du jeu sélectionné

struct GamePanel: View {
    @Environment(AppModel.self) private var model
    let game: Game

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(game.name).font(.system(size: 19, weight: .semibold))
                Tag(text: GameArt.of(game.id).code, filled: true)
                Spacer()
                Text(game.status).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            VStack(spacing: 8) {
                Row(label: "FOLDER") {
                    Text(model.folder(for: game)?.path ?? "No folder chosen (\(game.executable))")
                        .font(.system(size: 13))
                        .foregroundStyle(model.folder(for: game) == nil ? Theme.textTertiary : .white)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Choose…") { model.chooseFolder(for: game) }
                        .buttonStyle(GhostButton())
                }
                Row(label: "DISPLAY") {
                    Menu {
                        ForEach(model.displayModes, id: \.id) { mode in
                            Button(mode.label) { model.displayMode = mode.id }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(model.displayModes.first(where: { $0.id == model.displayMode })?.label ?? model.displayMode)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10))
                        }
                        .font(.system(size: 13))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    Spacer()
                }
                Row(label: "SOUND") {
                    Text(model.muted ? "Muted" : "On").font(.system(size: 13))
                    Spacer()
                    Toggle("", isOn: Binding(get: { !model.muted }, set: { model.muted = !$0 }))
                        .toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
                Row(label: "RENDERER") {
                    Picker("", selection: Binding(get: { model.renderer }, set: { model.renderer = $0 })) {
                        Text("OpenGL").tag("opengl")
                        Text("Vulkan (DXVK)").tag("d3d9")
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                }
                Row(label: "FPS") {
                    Text(model.showFPS ? (model.renderer == "d3d9" ? "Counter shown in game (top right)"
                                                                 : "Counter only works with Vulkan")
                                       : "Hidden")
                        .font(.system(size: 13))
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.showFPS }, set: { model.showFPS = $0 }))
                        .toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
            }
            HStack(spacing: 12) {
                Button {
                    model.play(game)
                } label: {
                    Label("PLAY", systemImage: "play.fill")
                }
                .buttonStyle(PlayButton())
                .keyboardShortcut(.defaultAction)
                .disabled(!model.engineInstalled || model.isBusy)
                if model.isBusy {
                    Button("Stop") { model.stop() }.buttonStyle(GhostButton())
                }
                Spacer()
                Text("Settings apply the next time the game starts")
                    .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

struct Row<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 16) {
            Text(label).font(.system(size: 10, weight: .bold)).tracking(1.2)
                .foregroundStyle(Theme.textTertiary).frame(width: 80, alignment: .leading)
            content
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct PlayButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold))
            .tracking(1.5)
            .foregroundStyle(.black)
            .padding(.horizontal, 28).padding(.vertical, 12)
            .background(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35),
                        in: RoundedRectangle(cornerRadius: 6))
    }
}

struct GhostButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Journal

struct LogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log").font(.system(size: 19, weight: .semibold))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { i, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("ERROR") ? .red : line.hasPrefix("==>") ? .white : Theme.textSecondary)
                                .id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .textSelection(.enabled)
                }
                .frame(height: 220)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: model.log.count) { _, n in if n > 0 { proxy.scrollTo(n - 1) } }
            }
        }
    }
}
