import SwiftUI

@main
struct BulkLoopApp: App {
    @StateObject private var library = Library()
    @StateObject private var player = Player()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @State private var namingPlaylist = false
    @State private var newName = ""
    @State private var showingPlayer = false

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                playlistList
            }
            if let status = library.importStatus {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(status).font(.subheadline)
                }
                .padding(10)
            }
            if player.current != nil {
                MiniPlayer { showingPlayer = true }
            }
        }
        .sheet(isPresented: $showingPlayer) { PlayerView() }
        .alert("Import", isPresented: present($library.message)) {
            Button("OK") {}
        } message: {
            Text(library.message ?? "")
        }
    }

    private var playlistList: some View {
        List {
            NavigationLink {
                TrackListView(playlistID: nil)
            } label: {
                Label("All tracks", systemImage: "music.note.list")
                    .badge(library.tracks.count)
            }
            Section("Playlists") {
                if library.playlists.isEmpty {
                    Text("Tap + to make a playlist, then import your files into it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(library.playlists) { list in
                    NavigationLink {
                        TrackListView(playlistID: list.id)
                    } label: {
                        Text(list.name).badge(list.trackIDs.count)
                    }
                }
                .onDelete { library.deletePlaylists(at: $0) }
            }
        }
        .navigationTitle("BulkLoop")
        .toolbar {
            Button {
                newName = ""
                namingPlaylist = true
            } label: {
                Label("New playlist", systemImage: "plus")
            }
        }
        .alert("New playlist", isPresented: $namingPlaylist) {
            TextField("Name", text: $newName)
            Button("Create") { library.addPlaylist(named: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Playback", isPresented: present($player.errorMessage)) {
            Button("OK") {}
        } message: {
            Text(player.errorMessage ?? "")
        }
    }

    /// Shows an alert while the text is set, and clears it on dismissal.
    private func present(_ text: Binding<String?>) -> Binding<Bool> {
        Binding(
            get: { text.wrappedValue != nil },
            set: { if !$0 { text.wrappedValue = nil } }
        )
    }
}

func timeText(_ seconds: Double) -> String {
    let total = Int(max(seconds, 0))
    return String(format: "%d:%02d", total / 60, total % 60)
}
