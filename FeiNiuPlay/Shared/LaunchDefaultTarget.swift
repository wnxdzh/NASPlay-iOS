import SwiftUI

enum LaunchDefaultTarget: Equatable {
    case mode(FeiNiuAppMode)
    case gallery(GalleryPluginSource)

    static let storageKey = "feiniu_cold_launch_target_v1"
    static let defaultRawValue = "tripick"

    static func rawValue(for mode: FeiNiuAppMode) -> String {
        mode.rawValue
    }

    static func rawValue(for source: GalleryPluginSource) -> String {
        "gallery:\(source.id)"
    }

    static func resolve(_ raw: String, gallerySources: [GalleryPluginSource]) -> LaunchDefaultTarget {
        if raw.hasPrefix("gallery:") {
            let sourceID = String(raw.dropFirst("gallery:".count))
            if let matched = gallerySources.first(where: { $0.id == sourceID }) {
                return .gallery(matched)
            }
        }
        if let m = FeiNiuAppMode(rawValue: raw), m != .gallery {
            return .mode(m)
        }
        return .mode(.tripick)
    }

    static func displayTitle(for raw: String, gallerySources: [GalleryPluginSource]) -> String {
        switch resolve(raw, gallerySources: gallerySources) {
        case .mode(let m):
            return m.title
        case .gallery(let src):
            return src.name
        }
    }
}

struct LaunchDefaultPickerMenu: View {
    @AppStorage(LaunchDefaultTarget.storageKey) private var targetRaw: String = LaunchDefaultTarget.defaultRawValue
    @ObservedObject var galleryStore: GalleryLibraryStore

    var body: some View {
        Menu {
            Section("重开 App 时默认进入") {
                ForEach([FeiNiuAppMode.tripick, .tiktoknas, .reeldeck]) { m in
                    let raw = LaunchDefaultTarget.rawValue(for: m)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        targetRaw = raw
                    } label: {
                        HStack {
                            Label(m.title, systemImage: m.icon)
                            if case .mode(let active) = LaunchDefaultTarget.resolve(targetRaw, gallerySources: galleryStore.sources),
                               active == m {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            if !galleryStore.sources.isEmpty {
                Section("本地图库 / 漫画") {
                    ForEach(galleryStore.sources) { src in
                        let raw = LaunchDefaultTarget.rawValue(for: src)
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            targetRaw = raw
                        } label: {
                            HStack {
                                Label(src.name, systemImage: src.kind == .komga ? "books.vertical.fill" : "photo.stack.fill")
                                if case .gallery(let active) = LaunchDefaultTarget.resolve(targetRaw, gallerySources: galleryStore.sources),
                                   active.id == src.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            Label(
                "启动进: \(LaunchDefaultTarget.displayTitle(for: targetRaw, gallerySources: galleryStore.sources))",
                systemImage: "house.fill"
            )
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.primary.opacity(0.08), in: Capsule())
        }
    }
}
