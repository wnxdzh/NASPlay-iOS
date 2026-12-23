import Foundation
import SwiftUI

@MainActor
final class GalleryLibraryStore: ObservableObject {
    @Published var sources: [GalleryPluginSource] = []
    @Published var activeSource: GalleryPluginSource? = nil // nil on launch -> lazy connection
    @Published var authors: [GalleryAuthor] = []
    @Published var isLoading = false
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var progressMap: [String: GalleryReadingProgress] = [:]

    let client = GallerySourceClient()

    private let sourcesKey = "feiniu_gallery_sources_v2"
    private let progressKey = "feiniu_gallery_progress_v2"
    private var progressDebounceTask: Task<Void, Never>?
    private var pendingProgress: GalleryReadingProgress?

    init() {
        loadSources()
        loadProgress()
    }

    func loadSources() {
        if let data = UserDefaults.standard.data(forKey: sourcesKey),
           var decoded = try? JSONDecoder().decode([GalleryPluginSource].self, from: data),
           !decoded.isEmpty {
            for def in GalleryPluginSource.defaults where !decoded.contains(where: { $0.id == def.id }) {
                decoded.append(def)
            }
            sources = decoded
        } else {
            sources = GalleryPluginSource.defaults
        }
    }

    func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: sourcesKey)
        }
    }

    func loadProgress() {
        if let data = UserDefaults.standard.data(forKey: progressKey),
           let decoded = try? JSONDecoder().decode([String: GalleryReadingProgress].self, from: data) {
            progressMap = decoded
        }
    }

    func saveProgress(_ progress: GalleryReadingProgress) {
        pendingProgress = progress
        progressDebounceTask?.cancel()
        progressDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            self?.commitPendingProgress()
        }
    }

    func flushPendingProgress() {
        progressDebounceTask?.cancel()
        commitPendingProgress()
    }

    private func commitPendingProgress() {
        guard let progress = pendingProgress else { return }
        pendingProgress = nil
        progressMap[progress.id] = progress
        let snapshot = progressMap
        Task.detached(priority: .utility) { [progressKey = self.progressKey] in
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: progressKey)
            }
        }
        if let src = sources.first(where: { $0.id == progress.sourceId }) {
            Task.detached(priority: .utility) { [client = self.client] in
                await client.syncProgress(
                    source: src,
                    authorId: progress.authorId,
                    volumeId: progress.volumeId,
                    imageIndex: progress.imageIndex
                )
            }
        }
    }

    func progressFor(sourceId: String, authorId: String) -> GalleryReadingProgress? {
        progressMap["\(sourceId)::\(authorId)"]
    }

    var sortedRecentProgress: [GalleryReadingProgress] {
        progressMap.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func selectSource(_ source: GalleryPluginSource) async {
        activeSource = source
        authors = []
        errorMessage = nil
        isLoading = true
        defer { isLoading = false }
        do {
            authors = try await client.fetchAuthors(source: source)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func rescanActiveSource() async {
        guard let src = activeSource else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let msg = try await client.rescan(source: src)
            authors = try await client.fetchAuthors(source: src)
            showToast(msg)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func upsertSource(_ source: GalleryPluginSource) {
        if let idx = sources.firstIndex(where: { $0.id == source.id }) {
            sources[idx] = source
            if activeSource?.id == source.id {
                activeSource = source
            }
        } else {
            sources.append(source)
        }
        saveSources()
    }

    func deleteSource(_ source: GalleryPluginSource) {
        sources.removeAll { $0.id == source.id }
        if activeSource?.id == source.id {
            activeSource = nil
            authors = []
        }
        saveSources()
    }

    func updateAuthorCoverLocal(authorId: String, newCoverURL: URL?) {
        if let idx = authors.firstIndex(where: { $0.id == authorId }) {
            authors[idx].coverURL = newCoverURL
        }
    }

    func decrementAuthorCountLocal(authorId: String) {
        if let idx = authors.firstIndex(where: { $0.id == authorId }) {
            authors[idx].imageCount = max(0, authors[idx].imageCount - 1)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }
}
