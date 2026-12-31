import AppKit
import Foundation

/// The pictures in texts from GitHub. GitHub hands out every one itself, the ones from elsewhere as well (through its own
/// proxy), and Kaern asks nobody else: reading a comment tells no other server that you did.
@MainActor @Observable
final class HostingImages {
    static let shared = HostingImages()

    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var order: [String] = []
    /// The ones that were asked for, whether they came or not.
    @ObservationIgnored private var asked: Set<URL> = []
    /// Those of them that didn't come because of the connection, or trouble at the server.
    @ObservationIgnored private var missed: Set<URL> = []
    /// Counts the times those got another try, for the views that still wait for one.
    private var tries = 0

    private static let most = 200
    /// GitHub's own servers, and what's under them.
    private static let hosts = ["github.com", "githubusercontent.com", "githubassets.com"]

    /// The picture at `url`, when it's here. Asking for one that isn't loads it, and the view that asked is made again then.
    func image(at url: URL) -> NSImage? {
        let key = Self.key(url)
        if let image = images[key] { return image }
        _ = tries
        load(url, key: key)
        return nil
    }

    /// Gives the ones that didn't come one more try, when there's a reason to: the Mac is online again, or a page was opened or
    /// read. (A picture that isn't there at all gets none.)
    func tryAgain() {
        guard !missed.isEmpty else { return }
        asked.subtract(missed)
        missed = []
        tries += 1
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
            let image: NSImage?
            do { image = try await Self.read(url) } catch {
                missed.insert(url)
                return
            }
            guard let image else { return }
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

    /// `nil`: there's none, or it isn't a picture. It throws when it may be there another time.
    nonisolated private static func read(_ url: URL) async throws -> NSImage? {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 || status >= 500 { throw URLError(.badServerResponse) }
        guard status == 200, data.count < largest else { return nil }
        return await decoded(data)
    }

    #if DEBUG
    /// The names of the ones that are here, and with a "!" of the ones that didn't come.
    var debugNames: [String] { (images.keys.map { ($0 as NSString).lastPathComponent } + missed.map { "! " + $0.lastPathComponent }).sorted() }
    #endif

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
