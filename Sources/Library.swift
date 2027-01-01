import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct Track: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var artist: String
    var duration: Double
    /// Name of the copy inside the app's own audio folder.
    var storedName: String
    /// Used to recognise a file that was already imported.
    var originalName: String
    var fileSize: Int

    var url: URL { Library.audioFolder.appendingPathComponent(storedName) }
}

struct Playlist: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var trackIDs: [UUID] = []
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    /// Non-nil while an import is running, e.g. "Importing 12 of 80".
    @Published private(set) var importStatus: String?
    @Published var message: String?

    private struct Saved: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
    }

    nonisolated static let baseFolder: URL =
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    nonisolated static let audioFolder: URL =
        baseFolder.appendingPathComponent("Audio", isDirectory: true)
    nonisolated static let indexFile: URL =
        baseFolder.appendingPathComponent("library.json")

    init() {
        try? FileManager.default.createDirectory(at: Self.audioFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.indexFile),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            tracks = saved.tracks
            playlists = saved.playlists
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Saved(tracks: tracks, playlists: playlists))
            try data.write(to: Self.indexFile, options: .atomic)
        } catch {
            message = "Your library couldn't be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Playlists

    func playlist(_ id: UUID?) -> Playlist? {
        playlists.first { $0.id == id }
    }

    /// Tracks of a playlist in order, or the whole library when id is nil.
    func tracks(in id: UUID?) -> [Track] {
        guard let id else { return tracks }
        guard let list = playlist(id) else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return list.trackIDs.compactMap { byID[$0] }
    }

    func addPlaylist(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists.append(Playlist(name: clean.isEmpty ? "New playlist" : clean))
        save()
    }

    func deletePlaylists(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) { playlists.remove(at: index) }
        save()
    }

    func add(_ ids: [UUID], to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let existing = Set(playlists[index].trackIDs)
        playlists[index].trackIDs += ids.filter { !existing.contains($0) }
        save()
    }

    /// Moves tracks inside a playlist.
    func move(in playlistID: UUID, from offsets: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var ids = playlists[index].trackIDs
        let moving = offsets.sorted().map { ids[$0] }
        let target = destination - offsets.filter { $0 < destination }.count
        for offset in offsets.sorted(by: >) { ids.remove(at: offset) }
        ids.insert(contentsOf: moving, at: target)
        playlists[index].trackIDs = ids
        save()
    }

    /// In a playlist this only takes the track off the list.
    /// In All Tracks it deletes the app's copy too.
    func remove(_ ids: Set<UUID>, from playlistID: UUID?) {
        if let playlistID {
            guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
            playlists[index].trackIDs.removeAll { ids.contains($0) }
        } else {
            for track in tracks where ids.contains(track.id) {
                try? FileManager.default.removeItem(at: track.url)
            }
            tracks.removeAll { ids.contains($0.id) }
            for index in playlists.indices {
                playlists[index].trackIDs.removeAll { ids.contains($0) }
            }
        }
        save()
    }

    // MARK: Bulk import

    /// Imports any mix of files and folders, and adds them all to the playlist.
    func importItems(_ urls: [URL], into playlistID: UUID?) async {
        guard importStatus == nil else {
            message = "An import is already running. Try again when it finishes."
            return
        }
        importStatus = "Looking for audio…"
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            scoped.forEach { $0.stopAccessingSecurityScopedResource() }
            importStatus = nil
        }

        let files = await Task.detached { Library.audioFiles(in: urls) }.value
        var added: [UUID] = []
        var failed: [String] = []

        for (number, file) in files.enumerated() {
            importStatus = "Importing \(number + 1) of \(files.count)"
            let known = tracks
            let result = await Task.detached { await Library.importFile(file, known: known) }.value
            guard let track = result else {
                failed.append(file.lastPathComponent)
                continue
            }
            if !tracks.contains(where: { $0.id == track.id }) { tracks.append(track) }
            added.append(track.id)
        }

        if let playlistID { add(added, to: playlistID) } else { save() }

        if files.isEmpty {
            message = "No audio files were found there."
        } else if !failed.isEmpty {
            let names = failed.prefix(5).joined(separator: "\n")
            let more = failed.count > 5 ? "\n…and \(failed.count - 5) more" : ""
            message = "Imported \(added.count) of \(files.count). These couldn't be opened "
                + "(they may be protected or in an unsupported format):\n\(names)\(more)"
        }
    }

    nonisolated private static func audioFiles(in urls: [URL]) -> [URL] {
        var found: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isFolder else {
                found.append(url)
                continue
            }
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let item = walker?.nextObject() as? URL {
                let file = realURL(for: item)
                if let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .audio) {
                    found.append(file)
                }
            }
        }
        return found.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    /// iCloud files that aren't downloaded can appear as ".Song.mp3.icloud".
    nonisolated private static func realURL(for url: URL) -> URL {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return url }
        let real = String(name.dropFirst().dropLast(".icloud".count))
        return url.deletingLastPathComponent().appendingPathComponent(real)
    }

    nonisolated private static func importFile(_ source: URL, known: [Track]) async -> Track? {
        let id = UUID()
        let storedName = id.uuidString + "." + source.pathExtension
        let destination = audioFolder.appendingPathComponent(storedName)

        // A coordinated read makes iCloud download the file first if needed.
        var coordinationError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            copied = (try? FileManager.default.copyItem(at: url, to: destination)) != nil
        }
        guard copied else { return nil }

        let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        if let match = known.first(where: {
            $0.originalName == source.lastPathComponent && $0.fileSize == size
        }) {
            try? FileManager.default.removeItem(at: destination)
            return match
        }

        guard let audio = try? AVAudioFile(forReading: destination),
              audio.length > 0,
              audio.processingFormat.channelCount <= 2 else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }

        var title = source.deletingPathExtension().lastPathComponent
        var artist = ""
        let asset = AVURLAsset(url: destination)
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey,
                      key == .commonKeyTitle || key == .commonKeyArtist,
                      let loaded = try? await item.load(.stringValue),
                      !loaded.isEmpty else { continue }
                if key == .commonKeyTitle { title = loaded } else { artist = loaded }
            }
        }

        return Track(
            id: id,
            title: title,
            artist: artist,
            duration: Double(audio.length) / audio.processingFormat.sampleRate,
            storedName: storedName,
            originalName: source.lastPathComponent,
            fileSize: size
        )
    }
}
