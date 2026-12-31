import SwiftUI

struct VideoThumbnail: View {
    let video: FeedVideo
    @State private var thumbnail: UIImage?
    private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func clearCache() { images.removeAllObjects() }

    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if video.id.hasPrefix("demo") && video.thumbnailURL == nil { SampleArtwork(video: video, time: 0) }
                else if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else { Image(systemName: "play.rectangle").foregroundStyle(.secondary) }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if !video.durationLabel.isEmpty {
                    Text(video.durationLabel).font(.caption2.bold().monospacedDigit())
                        .padding(4).foregroundStyle(.white).background(.black.opacity(0.8), in: .rect(cornerRadius: 4)).padding(5)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .task(id: video.thumbnailURL) {
                thumbnail = nil
                guard let path = video.thumbnailURL, let url = URL(string: path), url.scheme == "https" else { return }
                if let cached = Self.images.object(forKey: url as NSURL) { thumbnail = cached; return }
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      !Task.isCancelled, let image = UIImage(data: data) else { return }
                let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 640, height: 360)) ?? image
                guard !Task.isCancelled else { return }
                let cost = small.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
                Self.images.setObject(small, forKey: url as NSURL, cost: cost)
                thumbnail = small
            }
    }
}

struct VideoRow: View {
    let video: FeedVideo
    let grid: Bool
    let watched: Bool

    var body: some View {
        let layout = grid ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VideoThumbnail(video: video).frame(width: grid ? nil : 128)
            VStack(alignment: .leading, spacing: 5) {
                Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack(spacing: 5) {
                    AsyncImage(url: video.channelImage.flatMap(URL.init(string:))) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Text(String(video.channelTitle.prefix(1))).font(.caption2.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.tint.opacity(0.15))
                    }.frame(width: 21, height: 21).clipShape(Circle())
                    Text(video.channelTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if watched { Image(systemName: "checkmark.circle.fill").font(.caption).accessibilityLabel("Watched") }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.contentShape(Rectangle())
    }
}
