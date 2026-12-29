import AppKit
import Foundation

/// The pictures in texts from GitHub. GitHub hands out every one itself, the ones from elsewhere as well (through its own
/// proxy), and Kaern asks nobody else: reading a comment tells no other server that you did.
@MainActor @Observable
final class HostingImages {
    static let shared = HostingImages()

    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var asked: Set<URL> = []

    private static let most = 200
    /// GitHub's own servers, and what's under them.
    private static let hosts = ["github.com", "githubusercontent.com", "githubassets.com"]

    /// The picture at `url`, when it's here. Asking for one that isn't loads it, and the view that asked is made again then.
    func image(at url: URL) -> NSImage? {
        let key = Self.key(url)
        if let image = images[key] { return image }
        load(url, key: key)
        return nil
    }

    /// GitHub gives a private picture another address every few minutes: what stays is the part before the "?".
    private static func key(_ url: URL) -> String {
        url.host()?.hasPrefix("private-user-images") == true ? (url.host() ?? "") + url.path() : url.absoluteString
    }

    private func isTrusted(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        #if DEBUG
        // The stand-in a check runs.
        if TestSession.stem != nil { return host == GitHubAccess.apiURL(for: "github.com").host()?.lowercased() }
        #endif
        guard url.scheme == "https" else { return false }
        func isOne(of hosts: [String]) -> Bool { hosts.contains { host == $0 || host.hasSuffix("." + $0) } }
        // Or a GitHub Enterprise server someone is signed in to.
        return isOne(of: Self.hosts) || isOne(of: GitHubAccess.accounts.map { $0.host.lowercased() })
    }

    private func load(_ url: URL, key: String) {
        guard isTrusted(url), asked.insert(url).inserted else { return }
        Task {
            guard let image = await Self.read(url) else { return }
            if images[key] == nil { order.append(key) }
            images[key] = image
            if order.count > Self.most {
                for old in order.prefix(Self.most / 4) { images[old] = nil }
                order.removeFirst(Self.most / 4)
                asked.removeAll()
            }
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Nothing that says who asks.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    /// More than this isn't a picture to look at in a comment.
    nonisolated private static let largest = 30_000_000

    nonisolated private static func read(_ url: URL) async -> NSImage? {
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < largest else { return nil }
        return await decoded(data)
    }

    /// Decoded here, off the main thread, and never with more pixels than fit on a screen.
    @concurrent
    nonisolated private static func decoded(_ data: Data) async -> sending NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4_000,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else {
            // An SVG (every badge is one).
            return NSImage(data: data)
        }
        // At the size GitHub's page shows it: a pixel is a point, unless the picture says it's for a Retina screen.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? Double) ?? Double(image.width)
        let height = (properties?[kCGImagePropertyPixelHeight] as? Double) ?? Double(image.height)
        let isTurned = ((properties?[kCGImagePropertyOrientation] as? Int) ?? 1) > 4
        return NSImage(cgImage: image, size: isTurned ? NSSize(width: height, height: width) : NSSize(width: width, height: height))
    }
}
