import SwiftUI

// MARK: - Thème (sombre façon macOS, accent doré)

enum Theme {
    static let background = Color(red: 0.110, green: 0.110, blue: 0.118)   // #1c1c1e
    static let sidebar = Color(red: 0.165, green: 0.165, blue: 0.176)      // #2a2a2d
    static let panel = Color(red: 0.165, green: 0.165, blue: 0.176)
    static let panelHover = Color(red: 0.200, green: 0.200, blue: 0.212)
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

// MARK: - Fenêtre : bibliothèque à gauche, détail à droite

/// Ce qu'affiche la partie droite de la fenêtre.
enum Page: Equatable {
    case game      // fiche du jeu sélectionné dans la bibliothèque
    case soloQ
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(SoloQModel.self) private var soloQ
    @State private var page = Page.game

    var body: some View {
        HStack(spacing: 0) {
            LibrarySidebar(page: $page)
            Group {
                switch page {
                case .game:
                    if let game = model.games.first(where: { $0.id == model.selection }) {
                        GameDetail(game: game)
                    } else {
                        EmptyLibrary()
                    }
                case .soloQ:
                    ScrollView {
                        SoloQView()
                            .padding(.horizontal, 48)
                            .padding(.vertical, 40)
                            .frame(maxWidth: 980, alignment: .leading)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// Nom court d'un jeu (sans « Age of Empires II: » devant les extensions).
func shortName(_ game: Game) -> String {
    let s = game.name.replacingOccurrences(of: "Age of Empires II: ", with: "")
                     .replacingOccurrences(of: "Age of Empires: ", with: "")
    return s.isEmpty ? game.name : s
}

// MARK: - Barre latérale

struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(SoloQModel.self) private var soloQ
    @Binding var page: Page

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(text: "Library")
            ForEach(model.games) { game in
                SidebarRow(selected: page == .game && model.selection == game.id) {
                    model.selection = game.id
                    page = .game
                } icon: {
                    GameThumb(game: game, size: 34)
                } title: {
                    Text(shortName(game))
                } subtitle: {
                    Text(model.folder(for: game) != nil ? "Ready" : "Folder needed")
                }
            }
            SectionLabel(text: "Online").padding(.top, 18)
            SidebarRow(selected: page == .soloQ) {
                page = .soloQ
            } icon: {
                Image(systemName: "trophy")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            } title: {
                Text("Ranked 1v1")
            } subtitle: {
                SoloQStatusLine()
            }
            Spacer()
            EngineFooter()
        }
        .padding(.horizontal, 12)
        .padding(.top, 44)       // place des boutons de fenêtre (barre de titre cachée)
        .padding(.bottom, 12)
        .frame(width: 260)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.stroke).frame(width: 1) }
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
    }
}

struct SidebarRow<Icon: View, Title: View, Subtitle: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let title: Title
    @ViewBuilder let subtitle: Subtitle
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    subtitle.font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 52)
            .background(selected ? Color.white.opacity(0.10) : hover ? Color.white.opacity(0.05) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Vignette d'un jeu : son écran-titre si le moteur l'a trouvé, sinon ses couleurs et son code.
struct GameThumb: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let size: CGFloat

    var body: some View {
        let art = GameArt.of(game.id)
        ZStack {
            if let cover = model.covers[game.id] {
                Color.black.overlay(Image(nsImage: cover).resizable().scaledToFill())
            } else {
                LinearGradient(colors: art.colors, startPoint: .topTrailing, endPoint: .bottomLeading)
                Text(art.code).font(.system(size: size * 0.29, weight: .bold)).tracking(0.5)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

/// État de la soloQ en une ligne, visible depuis n'importe quelle page.
struct SoloQStatusLine: View {
    @Environment(SoloQModel.self) private var soloQ

    var body: some View {
        switch soloQ.phase {
        case .offline: Text("Not connected")
        case .connecting: Text("Connecting…")
        case .lobby: Text("Rating \(soloQ.record.rating) · \(soloQ.online) online")
        case .searching:
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("In queue \(SoloQSearching.clock(ctx.date.timeIntervalSince(soloQ.queuedSince ?? ctx.date)))")
                    .foregroundStyle(Theme.accent)
            }
        case .found: Text("Match found!").foregroundStyle(Theme.online)
        case .inMatch: Text("In a match").foregroundStyle(Theme.online)
        }
    }
}

/// Bas de la barre latérale : progression du moteur, état du moteur.
struct EngineFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = model.progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text(p).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
            }
            Button {
                model.installEngine()
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(model.engineInstalled ? Theme.online : .orange).frame(width: 7, height: 7)
                    Text(model.engineInstalled ? "Engine ready · Apple Silicon" : "Install the engine…")
                        .font(.system(size: 11, weight: model.engineInstalled ? .regular : .semibold))
                        .foregroundStyle(model.engineInstalled ? Theme.textSecondary : .white)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .help(model.engineInstalled ? "Reinstall the engine from an archive" : "Install the engine")
        }
        .padding(10)
    }
}

struct EmptyLibrary: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.stack").font(.system(size: 34)).foregroundStyle(Theme.textTertiary)
            Text("No games").font(.system(size: 17, weight: .semibold))
            Text("The engine's game catalog is empty or missing. Install the engine first.")
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
        }
    }
}

// MARK: - Fiche du jeu sélectionné

struct GameDetail: View {
    @Environment(AppModel.self) private var model
    let game: Game
    @State private var showAdvanced = false

    var body: some View {
        let ready = model.folder(for: game) != nil
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                GameHero(game: game)
                HStack(alignment: .bottom, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(GameArt.of(game.id).year) · \(ready ? "Ready to play" : "Choose the game folder to play")")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        Text(game.name).font(.system(size: 34, weight: .bold)).tracking(-0.5)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if model.isBusy {
                        Button("Stop") { model.stop() }.buttonStyle(GhostButton())
                    }
                    if ready {
                        Button { model.play(game) } label: { Label("Play", systemImage: "play.fill") }
                            .buttonStyle(CapsuleButton())
                            .keyboardShortcut(.defaultAction)
                            .disabled(!model.engineInstalled || model.isBusy)
                    } else {
                        Button { model.chooseFolder(for: game) } label: { Label("Choose folder…", systemImage: "folder") }
                            .buttonStyle(CapsuleButton())
                            .keyboardShortcut(.defaultAction)
                    }
                }
                VStack(alignment: .trailing, spacing: 8) {
                    SettingsGroup(game: game, showAdvanced: $showAdvanced)
                    Text("Settings apply the next time the game starts")
                        .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                }
                if showAdvanced { LogView() }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Grande image du jeu : écran-titre extrait par le moteur (covers.sh), sinon ses couleurs.
struct GameHero: View {
    @Environment(AppModel.self) private var model
    let game: Game

    var body: some View {
        let art = GameArt.of(game.id)
        ZStack {
            if let cover = model.covers[game.id] {
                Color.black.overlay(Image(nsImage: cover).resizable().scaledToFill())
            } else {
                LinearGradient(colors: art.colors, startPoint: .topTrailing, endPoint: .bottomLeading)
                Image(systemName: art.symbol)
                    .font(.system(size: 150, weight: .bold))
                    .foregroundStyle(.white.opacity(0.12))
                    .rotationEffect(.degrees(-8))
            }
        }
        .frame(height: 340)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke))
    }
}

/// Réglages : l'affichage et le son en vue, le reste replié sous « Advanced ».
struct SettingsGroup: View {
    @Environment(AppModel.self) private var model
    let game: Game
    @Binding var showAdvanced: Bool

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(label: "Display") {
                Menu {
                    ForEach(model.displayModes, id: \.id) { mode in
                        Button(mode.label) { model.displayMode = mode.id }
                    }
                } label: {
                    Text(model.displayModes.first(where: { $0.id == model.displayMode })?.label ?? model.displayMode)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            SettingRow(label: "Sound") {
                Toggle("", isOn: Binding(get: { !model.muted }, set: { model.muted = !$0 }))
                    .toggleStyle(.switch).tint(Theme.accent).labelsHidden()
            }
            Button {
                withAnimation(.easeOut(duration: 0.15)) { showAdvanced.toggle() }
            } label: {
                HStack {
                    Text("Advanced").foregroundStyle(.white)
                    Text("renderer, FPS, game folder, log").foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(showAdvanced ? 180 : 0))
                        .foregroundStyle(Theme.textSecondary)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 18)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showAdvanced {
                SettingRow(label: "Renderer") {
                    Picker("", selection: Binding(get: { model.renderer }, set: { model.renderer = $0 })) {
                        Text("OpenGL").tag("opengl")
                        Text("Vulkan (DXVK)").tag("d3d9")
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingRow(label: "FPS counter") {
                    if model.showFPS && model.renderer != "d3d9" {
                        Text("Vulkan only").font(.system(size: 12)).foregroundStyle(.orange)
                    }
                    Toggle("", isOn: Binding(get: { model.showFPS }, set: { model.showFPS = $0 }))
                        .toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
                SettingRow(label: "Game folder") {
                    Text(model.folder(for: game)?.path ?? "None (\(game.executable))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    Button("Change…") { model.chooseFolder(for: game) }.buttonStyle(GhostButton())
                }
            }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct SettingRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label).font(.system(size: 13))
                Spacer(minLength: 16)
                content
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            Rectangle().fill(Theme.stroke).frame(height: 1)
        }
    }
}

struct CapsuleButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 32)
            .frame(height: 48)
            .background(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35), in: Capsule())
    }
}

// MARK: - Éléments communs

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
