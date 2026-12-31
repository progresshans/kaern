import AppKit
import Foundation

/// The pictures in texts from GitHub. GitHub hands out every one itself, the ones from elsewhere as well (through its own
/// proxy), and Kaern asks nobody else: reading a comment tells no other server that you did.
@MainActor @Observable
final class HostingImages {
    static let shared = HostingImages()

    private var images: [String: NSImage] = [:]
    /// Their names, in the order they came, and where each came from.
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var origins: [String: URL] = [:]
    /// Counts the pages that were opened, and says for each picture which was the last one while a text had it.
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var lastShown: [String: Int] = [:]
    /// The ones that were asked for, whether they came or not.
    @ObservationIgnored private var asked: Set<URL> = []
    /// Those of them that didn't come because of the connection, or trouble at the server.
    @ObservationIgnored private var missed: Set<URL> = []
    /// Counts the times those got another try, for the views that still wait for one.
    private var tries = 0

    /// How many stay when another page opens.
    private static let most = 200
    /// GitHub's own servers, and what's under them.
    private static let hosts = ["github.com", "githubusercontent.com", "githubassets.com"]

    /// The picture at `url`, when it's here. Asking for one that isn't loads it, and the view that asked is made again then.
    func image(at url: URL) -> NSImage? {
        let key = Self.key(url)
        lastShown[key] = visit
        if let image = images[key] { return image }
        _ = tries
        load(url, key: key)
        return nil
    }

    /// A page opens: of many pictures the oldest go, and the ones that didn't come get another try. None goes that a text still
    /// has: it would ask for it again at once, and with more of them than stay that never ends. (The page that was open until
    /// now is still there for a moment, so its pictures stay until the next time.)
    func pageOpened() {
        let extra = order.count - Self.most
        if extra > 0 {
            for key in order.filter({ lastShown[$0, default: 0] < visit }).prefix(extra) {
                images[key] = nil
                lastShown[key] = nil
                if let url = origins.removeValue(forKey: key) { asked.remove(url) }
            }
            order.removeAll { images[$0] == nil }
        }
        visit += 1
        tryAgain()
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
            origins[key] = url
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
