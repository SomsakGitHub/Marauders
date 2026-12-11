import Foundation

/// What the feed's playback engine is asked for on a settled page. A clip is played; a photo post is not a clip, so
/// the engine stands down for it. Either way only video posts are named as neighbours: a photo URL is never loaded
/// as a clip.
enum FeedPlaybackTarget: Equatable {
    case clip(url: URL, neighbors: [URL])
    case photos(neighbors: [URL])

    /// The target for the page at `pageIndex`, clamped into the feed; nil for an empty feed. The neighbours are the
    /// video posts on the next page, then the previous one.
    static func target(in videos: [FeedVideo], at pageIndex: Int) -> FeedPlaybackTarget? {
        guard !videos.isEmpty else { return nil }
        let index = min(max(pageIndex, 0), videos.count - 1)
        let neighbors = [index + 1, index - 1]
            .filter { videos.indices.contains($0) && !videos[$0].isPhotoPost }
            .map { videos[$0].streamURL }
        let video = videos[index]
        return video.isPhotoPost ? .photos(neighbors: neighbors) : .clip(url: video.streamURL, neighbors: neighbors)
    }

    /// The clips worth warming before the feed shows: the video posts among the first three.
    static func warmableURLs(in videos: [FeedVideo]) -> [URL] {
        videos.prefix(3).filter { !$0.isPhotoPost }.map(\.streamURL)
    }
}
