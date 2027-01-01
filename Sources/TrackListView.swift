import SwiftUI
import UniformTypeIdentifiers

struct TrackListView: View {
    /// nil shows the whole library.
    let playlistID: UUID?

    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @State private var picking = false
    @State private var pickTypes: [UTType] = [.audio]
    @State private var addingFromLibrary = false

    private var tracks: [Track] { library.tracks(in: playlistID) }

    var body: some View {
        List {
            if tracks.isEmpty {
                Text("Nothing here yet. Tap the import button to add many files at once.")
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    player.playShuffled(tracks)
                } label: {
                    Label("Shuffle all", systemImage: "shuffle")
                }
            }
            ForEach(tracks) { track in
                Button {
                    player.play(tracks, startingAt: track)
                } label: {
                    TrackRow(track: track, isCurrent: player.current?.id == track.id)
                }
                .buttonStyle(.plain)
            }
            .onDelete(perform: delete)
            .onMove(perform: moveAction)
        }
        .navigationTitle(library.playlist(playlistID)?.name ?? "All tracks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                EditButton()
                Menu {
                    Button {
                        pick([.audio])
                    } label: {
                        Label("Import files", systemImage: "doc.on.doc")
                    }
                    Button {
                        pick([.folder])
                    } label: {
                        Label("Import whole folder", systemImage: "folder")
                    }
                    if playlistID != nil {
                        Button {
                            addingFromLibrary = true
                        } label: {
                            Label("Add from All tracks", systemImage: "music.note.list")
                        }
                    }
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .disabled(library.importStatus != nil)
            }
        }
        .fileImporter(
            isPresented: $picking,
            allowedContentTypes: pickTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await library.importItems(urls, into: playlistID) }
            case .failure(let error):
                library.message = error.localizedDescription
            }
        }
        .sheet(isPresented: $addingFromLibrary) {
            if let playlistID { LibraryPicker(playlistID: playlistID) }
        }
    }

    private func pick(_ types: [UTType]) {
        pickTypes = types
        picking = true
    }

    private func delete(at offsets: IndexSet) {
        let shown = tracks
        let ids = Set(offsets.map { shown[$0].id })
        if playlistID == nil { player.forget(ids) }
        library.remove(ids, from: playlistID)
    }

    /// Only playlists have their own order.
    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard let playlistID else { return nil }
        return { library.move(in: playlistID, from: $0, to: $1) }
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .lineLimit(2)
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                if !track.artist.isEmpty {
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Text(timeText(track.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// Ticks off many library tracks and adds them to a playlist together.
struct LibraryPicker: View {
    let playlistID: UUID

    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []

    private var available: [Track] {
        let existing = Set(library.playlist(playlistID)?.trackIDs ?? [])
        return library.tracks.filter { !existing.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if available.isEmpty {
                    Text("Every track is already in this playlist.")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Select all") { chosen = Set(available.map(\.id)) }
                }
                ForEach(available) { track in
                    Button {
                        if chosen.contains(track.id) {
                            chosen.remove(track.id)
                        } else {
                            chosen.insert(track.id)
                        }
                    } label: {
                        HStack {
                            Image(systemName: chosen.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(Color.accentColor)
                            TrackRow(track: track, isCurrent: false)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Add tracks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(chosen.count)") {
                        let ids = available.map(\.id).filter { chosen.contains($0) }
                        library.add(ids, to: playlistID)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
    }
}
