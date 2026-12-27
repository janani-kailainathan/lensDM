import SwiftUI

enum RemoteImagePhase { case loading, loaded(Image), failed }

/// A picture from the internet. Unlike AsyncImage, it starts again after
/// being cancelled off screen, retries when the connection drops, and shows
/// at once if it was loaded before.
struct RemoteImage<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (RemoteImagePhase) -> Content
    @State private var loaded: (url: URL, image: UIImage)?
    @State private var failed: URL?

    var body: some View {
        content(phase).task(id: url) { await load() }
    }

    private var phase: RemoteImagePhase {
        if let image = loaded?.url == url ? loaded?.image : RemoteImages.cache.object(forKey: url as NSURL) {
            return .loaded(Image(uiImage: image))
        }
        return failed == url ? .failed : .loading
    }

    private func load() async {
        if case .loaded = phase { return }
        for wait in [0, 2, 5] {
            try? await Task.sleep(for: .seconds(wait))
            if Task.isCancelled { return }
            if let image = await RemoteImages.load(url) {
                withAnimation(.easeOut(duration: 0.2)) { loaded = (url, image) }
                return
            }
            if Task.isCancelled { return } // off screen, not a failure
            failed = url // keeps trying meanwhile
        }
    }
}

private enum RemoteImages {
    static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 150 << 20
        return c
    }()

    static func load(_ url: URL) async -> UIImage? {
        var answer = try? await URLSession.shared.data(from: url)
        if answer == nil, !Task.isCancelled { // no connection: maybe iOS still has it
            answer = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .returnCacheDataDontLoad))
        }
        guard let (data, response) = answer,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4)
        return image
    }
}
