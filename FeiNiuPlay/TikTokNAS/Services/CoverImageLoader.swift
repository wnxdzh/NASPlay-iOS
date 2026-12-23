import SwiftUI
import UIKit

actor ImageMemoryCache {
    static let shared = ImageMemoryCache()
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 240
        c.totalCostLimit = 96 * 1024 * 1024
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

struct NASCoverImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    @State private var uiImage: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if didFail {
                ZStack {
                    LinearGradient(
                        colors: [Color(white: 0.12), Color(white: 0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "film.stack")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.28))
                }
            } else {
                Color(white: 0.08)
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
        if let cached = await ImageMemoryCache.shared.image(for: url) {
            self.uiImage = cached
            return
        }
        do {
            var req = URLRequest(url: url)
            req.cachePolicy = .returnCacheDataElseLoad
            req.timeoutInterval = 12
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                didFail = true
                return
            }
            if let decoded = UIImage(data: data) {
                await ImageMemoryCache.shared.insert(decoded, for: url)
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
