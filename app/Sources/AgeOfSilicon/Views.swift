import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(model.games, selection: $model.selection) { game in
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.name)
                    Text(game.status).font(.caption).foregroundStyle(.secondary)
                }
                .tag(game.id)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            VStack(alignment: .leading, spacing: 16) {
                EngineStatusView()
                if let game = model.games.first(where: { $0.id == model.selection }) {
                    GameDetailView(game: game)
                } else {
                    ContentUnavailableView("Aucun jeu", systemImage: "gamecontroller",
                                           description: Text("Le catalogue du moteur est vide ou introuvable."))
                }
                Spacer(minLength: 0)
                LogView()
            }
            .padding(20)
        }
        .alert("Erreur", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }
}

struct EngineStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            Image(systemName: model.engineInstalled ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(model.engineInstalled ? .green : .orange)
            Text(model.engineInstalled ? "Moteur installé" : "Moteur non installé")
            Spacer()
            if let p = model.progress {
                ProgressView().controlSize(.small)
                Text(p).lineLimit(1).foregroundStyle(.secondary)
            }
            Button(model.engineInstalled ? "Réinstaller le moteur…" : "Installer le moteur…") {
                model.installEngine()
            }
            .disabled(model.isBusy)
        }
    }
}

struct GameDetailView: View {
    @Environment(AppModel.self) private var model
    let game: Game

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(game.name).font(.largeTitle.bold())
            LabeledContent("Exécutable", value: game.executable)
            LabeledContent("Dossier") {
                Text(model.folder(for: game)?.path ?? "non choisi")
                    .textSelection(.enabled)
                    .foregroundStyle(model.folder(for: game) == nil ? .secondary : .primary)
            }
            Picker("Affichage", selection: Binding(get: { model.displayMode }, set: { model.displayMode = $0 })) {
                ForEach(model.displayModes, id: \.id) { mode in
                    Text(mode.label).tag(mode.id)
                }
            }
            .frame(maxWidth: 420)
            .help("Pris en compte au prochain lancement du jeu")
            Toggle("Couper le son du jeu", isOn: Binding(get: { model.muted }, set: { model.muted = $0 }))
                .help("Pris en compte au prochain lancement du jeu")
            HStack {
                Button("Choisir le dossier…") { model.chooseFolder(for: game) }
                Button("Jouer") { model.play(game) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.engineInstalled || model.isBusy)
                if model.isBusy {
                    Button("Arrêter", role: .destructive) { model.stop() }
                }
            }
        }
    }
}

struct LogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { i, line in
                        Text(line).font(.system(.caption, design: .monospaced)).id(i)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(height: 160)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            .onChange(of: model.log.count) { _, n in if n > 0 { proxy.scrollTo(n - 1) } }
        }
    }
}
