import SwiftUI
import UIKit

actor TriPickImageCache {
    static let shared = TriPickImageCache()
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 320
        c.totalCostLimit = 120 * 1024 * 1024
        return c
    }()

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func insert(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }
}

struct TriPickCoverImage: View {
    let url: URL?
    var fallbackLabel: String = "TriPick"
    var contentMode: ContentMode = .fill

    @State private var uiImage: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.22)))
            } else if didFail {
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 0.12, green: 0.14, blue: 0.22), Color(red: 0.07, green: 0.08, blue: 0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 6) {
                        Image(systemName: "play.rectangle.on.rectangle")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white.opacity(0.32))
                        Text(fallbackLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
            } else {
                Rectangle()
                    .fill(Color(red: 0.10, green: 0.12, blue: 0.17))
            }
        }
        .task(id: url) {
            await load()
        }
    }

    private func load() async {
        guard let url else {
            didFail = true
            return
        }
        didFail = false
        if let cached = await TriPickImageCache.shared.image(for: url) {
            self.uiImage = cached
            return
        }
        do {
            var req = URLRequest(url: url)
            req.cachePolicy = .returnCacheDataElseLoad
            req.timeoutInterval = 18
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                didFail = true
                return
            }
            if let decoded = UIImage(data: data) {
                await TriPickImageCache.shared.insert(decoded, for: url)
                self.uiImage = decoded
            } else {
                didFail = true
            }
        } catch {
            if !Task.isCancelled {
                didFail = true
            }
        }
    }
}
