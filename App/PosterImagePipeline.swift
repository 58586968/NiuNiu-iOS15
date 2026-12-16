import Foundation
import UIKit
import SwiftUI
import ImageIO
import Combine
import CommonCrypto

/// Cover rules served by /images/poster-rules for version 1.7.0+. Adult
/// categories hand out dead cover hosts; the server publishes a per-host
/// origin/mode/key/iv rule (mirrors the 1.7 APK's Ln4/h + Ln4/e classes).
struct PosterRule: Sendable {
    let marker: String
    let origin: String
    let mode: String
    let key: String
    let iv: String
    let userAgent: String

    init?(_ row: [String: Any]) {
        let marker = (row["marker"] as? String ?? "").lowercased()
        let origin = (row["origin"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !marker.isEmpty, let url = URL(string: origin), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        self.marker = marker
        self.origin = origin
        self.mode = row["mode"] as? String ?? ""
        self.key = row["key"] as? String ?? ""
        self.iv = row["iv"] as? String ?? ""
        self.userAgent = row["user_agent"] as? String ?? ""
    }
}

struct PreparedPoster: Sendable {
    let url: URL
    let userAgent: String?
    let rule: PosterRule?
    let encodedPath: String
}

/// Fetches and caches poster image rules through the app's encrypted API client.
actor PosterRuleStore {
    static let shared = PosterRuleStore()
    private static let snapshotKey = "poster.rules.snapshot"
    // Mirrors the host set hardcoded in the 1.7 APK (Ln4/h.<clinit>).
    private static let knownHosts: Set<String> = [
        "www.ppcg.com", "www.91gc.com", "www.dle.com", "www.mgsp.com",
        "www.hgai.com", "www.hsck.com", "www.xjimg.com"
    ]
    private struct Snapshot: Sendable {
        let rules: [String: PosterRule]
        let version: String
    }
    private var rules: [String: PosterRule] = [:]
    private var version = ""
    private var loading: Task<Snapshot, Error>?
    private var lastAttempt = Date.distantPast

    init() {
        if let text = UserDefaults.standard.string(forKey: Self.snapshotKey),
           let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rows = object["rules"] as? [[String: Any]] {
            for row in rows {
                if let rule = PosterRule(row) { rules[rule.marker] = rule }
            }
            version = object["version"] as? String ?? ""
        }
    }

    func prefetch() async {
        _ = try? await refresh(force: false)
    }

    private func refresh(force: Bool) async throws -> Snapshot {
        if !force, Date().timeIntervalSince(lastAttempt) < 5 {
            return Snapshot(rules: rules, version: version)
        }
        if let loading = loading { return try await loading.value }
        lastAttempt = Date()
        let currentVersion = version
        let task = Task<Snapshot, Error> {
            var params: [String: String] = [:]
            if !currentVersion.isEmpty { params["version"] = currentVersion }
            let payload = try await APIClient.shared.request(path: "images/poster-rules", params: params)
            guard let dict = payload as? [String: Any], let rows = dict["rules"] as? [[String: Any]] else {
                throw APIError.invalidResponse
            }
            var fetched: [String: PosterRule] = [:]
            for row in rows {
                if let rule = PosterRule(row) { fetched[rule.marker] = rule }
            }
            let snapshotVersion = dict["version"] as? String ?? ""
            if !rows.isEmpty, let data = try? JSONSerialization.data(withJSONObject: ["version": snapshotVersion, "rules": rows]),
               let text = String(data: data, encoding: .utf8) {
                UserDefaults.standard.set(text, forKey: Self.snapshotKey)
            }
            return Snapshot(rules: fetched, version: snapshotVersion)
        }
        loading = task
        defer { loading = nil }
        let snapshot = try await task.value
        if !snapshot.rules.isEmpty {
            rules = snapshot.rules
            if !snapshot.version.isEmpty { version = snapshot.version }
        }
        return Snapshot(rules: rules, version: version)
    }

    func prepare(_ url: URL) async throws -> PreparedPoster {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let encodedPath = components?.percentEncodedPath ?? url.path
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return PreparedPoster(url: url, userAgent: nil, rule: nil, encodedPath: encodedPath)
        }
        let gated = Self.knownHosts.contains(host) || host.hasSuffix(".poster.invalid") || rules[host] != nil
        guard gated else {
            return PreparedPoster(url: url, userAgent: nil, rule: nil, encodedPath: encodedPath)
        }
        var rule = rules[host]
        if rule == nil {
            _ = try? await refresh(force: true)
            rule = rules[host]
        }
        guard let rule = rule else { throw URLError(.badServerResponse) }
        var target = rule.origin + encodedPath
        if let query = components?.percentEncodedQuery, !query.isEmpty { target += "?" + query }
        guard let fetchURL = URL(string: target),
              let scheme = fetchURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              fetchURL.host != nil else { throw URLError(.badURL) }
        return PreparedPoster(url: fetchURL,
                              userAgent: rule.userAgent.isEmpty ? nil : rule.userAgent,
                              rule: rule,
                              encodedPath: encodedPath)
    }
}

/// Mirrors the 1.7 APK poster transform (Ln4/e.h): rewrite_only serves the
/// response as-is; other modes undo obfuscation before ImageIO sees the bytes.
enum PosterCodec {
    static func decode(_ data: Data, encodedPath: String, rule: PosterRule) throws -> Data {
        if rule.mode == "rewrite_only" { return data }
        if isImage(data) { return data }
        let result: Data
        switch rule.mode {
        case "xor_100":
            let key = Array(rule.key.utf8)
            guard !key.isEmpty else { throw URLError(.cannotDecodeContentData) }
            var bytes = [UInt8](data)
            let count = min(100, bytes.count)
            for index in 0..<count { bytes[index] ^= key[index % key.count] }
            result = Data(bytes)
        case "aes_filename_md5":
            var filename = encodedPath
            if let slash = filename.lastIndex(of: "/") { filename = String(filename[filename.index(after: slash)...]) }
            if let dot = filename.lastIndex(of: ".") { filename = String(filename[..<dot]) }
            let filenameData = Data(filename.utf8)
            guard !filenameData.isEmpty else { throw URLError(.cannotDecodeContentData) }
            var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
            filenameData.withUnsafeBytes { _ = CC_MD5($0.baseAddress, CC_LONG(filenameData.count), &digest) }
            // The APK uses the MD5 filename digest as both AES key and IV.
            let derived = Data(digest)
            result = try Crypto.aesCBCDecrypt(data, key: derived, iv: derived)
        case "aes_raw", "aes_base64":
            var plain = try Crypto.aesCBCDecrypt(data, key: Data(rule.key.utf8), iv: Data(rule.iv.utf8))
            if rule.mode == "aes_base64" {
                let compact = String(decoding: plain, as: UTF8.self).filter { !$0.isWhitespace }
                guard let decoded = Data(base64Encoded: compact) else { throw URLError(.cannotDecodeContentData) }
                plain = decoded
            }
            result = plain
        default:
            throw URLError(.cannotDecodeContentData)
        }
        guard isImage(result) else { throw URLError(.cannotDecodeContentData) }
        return result
    }

    static func isImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        func matches(_ text: String, at offset: Int) -> Bool {
            let needle = Array(text.utf8)
            guard offset >= 0, bytes.count >= offset + needle.count else { return false }
            return Array(bytes[offset..<(offset + needle.count)]) == needle
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return true }
        if bytes.count >= 8, bytes[0] == 0x89, matches("PNG\r\n\u{1a}\n", at: 1) { return true }
        if matches("GIF87a", at: 0) || matches("GIF89a", at: 0) || matches("BM", at: 0) { return true }
        if matches("RIFF", at: 0), matches("WEBP", at: 8) { return true }
        if matches("ftyp", at: 4) { return true }
        if matches("avif", at: 8) || matches("avis", at: 8) { return true }
        return false
    }
}

/// All mutable transfer state and delegate callbacks use one serial queue.
/// URLSession offers cacheable responses through willCacheResponse; storing them
/// ourselves at completion makes clearing atomic with respect to old transfers.
private final class PosterTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let limit = 8 * 1024 * 1024
    private final class Request: @unchecked Sendable {
        var cancelled = false
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<Data, Error>?
        var data = Data()
        var cacheResponse: CachedURLResponse?
    }
    private let queue = DispatchQueue(label: "poster.transport", qos: .userInitiated)
    private let responseCache = URLCache(memoryCapacity: 16 * 1024 * 1024,
                                         diskCapacity: 128 * 1024 * 1024,
                                         diskPath: "poster-http-v1")
    private var requests: [Int: Request] = [:]
    private var session: URLSession!

    override init() {
        super.init()
        // Covers may be swapped on the CDN with a long max-age; never let a
        // previously cached placeholder ("封面暂时失效") survive an app update.
        URLCache(memoryCapacity: 0, diskCapacity: 0, diskPath: "poster-http-v1").removeAllCachedResponses()
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        let delegates = OperationQueue()
        delegates.maxConcurrentOperationCount = 1
        delegates.underlyingQueue = queue
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegates)
    }

    func download(_ url: URL, visible: Bool, userAgent: String? = nil) async throws -> Data {
        let request = Request()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard !request.cancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let task: URLSessionDataTask
                    if let userAgent = userAgent, !userAgent.isEmpty {
                        var urlRequest = URLRequest(url: url)
                        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                        task = self.session.dataTask(with: urlRequest)
                    } else {
                        task = self.session.dataTask(with: url)
                    }
                    task.priority = visible ? URLSessionTask.highPriority : URLSessionTask.lowPriority
                    request.task = task
                    request.continuation = continuation
                    self.requests[task.taskIdentifier] = request
                    task.resume()
                }
            }
        }, onCancel: {
            self.queue.async {
                request.cancelled = true
                if let task = request.task {
                    task.cancel()
                    self.complete(task, error: CancellationError())
                }
            }
        })
    }

    func clearCache() async {
        await withCheckedContinuation { continuation in
            queue.async {
                for request in Array(self.requests.values) {
                    request.cancelled = true
                    if let task = request.task {
                        task.cancel()
                        self.complete(task, error: CancellationError())
                    }
                }
                self.responseCache.removeAllCachedResponses()
                continuation.resume()
            }
        }
    }

    func cacheUsage() async -> Int64 {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Int64(self.responseCache.currentMemoryUsage + self.responseCache.currentDiskUsage))
            }
        }
    }

    private func complete(_ task: URLSessionTask, error: Error?) {
        guard let request = requests.removeValue(forKey: task.taskIdentifier) else { return }
        let continuation = request.continuation
        request.continuation = nil
        request.task = nil
        if let error = error {
            continuation?.resume(throwing: error)
        } else {
            if let cached = request.cacheResponse, let original = task.currentRequest {
                responseCache.storeCachedResponse(cached, for: original)
            }
            continuation?.resume(returning: request.data)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard requests[dataTask.taskIdentifier] != nil else { completionHandler(.cancel); return }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            completionHandler(.cancel)
            complete(dataTask, error: URLError(.badServerResponse))
            return
        }
        guard response.expectedContentLength <= Int64(Self.limit) else {
            completionHandler(.cancel)
            complete(dataTask, error: URLError(.dataLengthExceedsMaximum))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let request = requests[dataTask.taskIdentifier] else { return }
        guard data.count <= Self.limit - request.data.count else {
            dataTask.cancel()
            complete(dataTask, error: URLError(.dataLengthExceedsMaximum))
            return
        }
        request.data.append(data)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    willCacheResponse proposedResponse: CachedURLResponse,
                    completionHandler: @escaping (CachedURLResponse?) -> Void) {
        if proposedResponse.data.count <= Self.limit {
            requests[dataTask.taskIdentifier]?.cacheResponse = proposedResponse
        }
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        complete(task, error: error)
    }

    // Poster proxy nodes sometimes present a certificate for a different host
    // name. This transport only downloads public cover images, so trust the
    // node rather than failing every cover behind that proxy.
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

/// Lightweight poster view for screens that previously used AsyncImage, now
/// routed through PosterImagePipeline so rewritten cover URLs decode too.
struct PosterThumbnail: View {
    let url: String
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geometry in
            let extent = max(geometry.size.width, geometry.size.height) * displayScale
            let pixels = PosterImagePipeline.pixelBucket(extent.isFinite ? Int(min(2048, max(1, ceil(extent)))) : 1)
            Group {
                if let image = image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color(uiColor: .secondarySystemBackground)
                        Image(systemName: "film").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .task(id: "\(url)|\(pixels)") {
                image = nil
                guard let source = URL(string: url), ["http", "https"].contains(source.scheme?.lowercased() ?? "") else { return }
                let loaded = await PosterImagePipeline.shared.image(url: source, pixels: pixels, visible: true)
                guard !Task.isCancelled else { return }
                image = loaded
            }
        }
    }
}

/// Main-actor invalidation only; transfers and decode remain off the UI actor.
@MainActor
final class PosterCacheState: ObservableObject {
    static let shared = PosterCacheState()
    @Published private(set) var revision: UInt64 = 0
    func invalidate() { revision &+= 1 }
}

/// Shared URL + output-pixel requests. Slots cover both transfer and ImageIO decode.
actor PosterImagePipeline {
    static let shared = PosterImagePipeline()
    private let cache = NSCache<NSString, UIImage>()
    private let transport = PosterTransport()
    private struct Job {
        let url: URL
        let pixels: Int
        var visible: Bool
        var waiters: [UUID: CheckedContinuation<UIImage?, Never>]
        var task: Task<Void, Never>?
        var cancelling = false
    }
    private var jobs: [String: Job] = [:]
    private var pending: [String] = []
    private var active = 0
    private var activePrefetch = 0
    private var clearing = false
    private var clearTask: Task<Void, Never>?
    private let pendingLimit = 128
    private let waiterLimit = 256
    private let perJobWaiterLimit = 16
    private var consumers = 0
    private let consumerLimit = 384 // Includes admission sleepers and registered waiters.
    private var cacheRevision: UInt64 = 0

    func httpCacheUsage() async -> Int64 { await transport.cacheUsage() }

    func clearCache() async {
        // Coalesce reentrant clears. Otherwise the first transport await can
        // reopen admission while a second clear is still removing responses.
        if let task = clearTask {
            await task.value
            return
        }
        let task = Task { await self.performClearCache() }
        clearTask = task
        await task.value
        clearTask = nil
    }

    private func performClearCache() async {
        cacheRevision &+= 1
        clearing = true
        cache.removeAllObjects()
        for key in Array(jobs.keys) {
            guard var job = jobs[key] else { continue }
            for waiter in job.waiters.values { waiter.resume(returning: nil) }
            job.waiters.removeAll()
            if let task = job.task {
                job.cancelling = true
                jobs[key] = job
                task.cancel()
            } else { jobs.removeValue(forKey: key) }
        }
        pending.removeAll()
        await transport.clearCache()
        clearing = false
        startPending()
        await PosterCacheState.shared.invalidate()
    }

    private func canAdmit(_ key: String) -> Bool {
        let count = jobs.values.reduce(0) { $0 + $1.waiters.count }
        guard count < waiterLimit else { return false }
        if let job = jobs[key] { return job.waiters.count < perJobWaiterLimit }
        // Reserve capacity for cancelling active jobs that may need requeueing.
        return pending.count + active < pendingLimit
    }

    init() {
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 160
    }

    nonisolated static func pixelBucket(_ pixels: Int) -> Int {
        ((min(2048, max(1, pixels)) + 63) / 64) * 64
    }

    func promote(url: URL, pixels: Int) {
        let key = "\(url.absoluteString)|\(Self.pixelBucket(pixels))"
        // Running work keeps its slot; only pending work changes ordering.
        if jobs[key]?.task == nil { jobs[key]?.visible = true }
        startPending()
    }

    func image(url: URL, pixels: Int, visible: Bool = true) async -> UIImage? {
        let pixels = Self.pixelBucket(pixels)
        let key = "\(url.absoluteString)|\(pixels)"
        guard !Task.isCancelled, !clearing else { return nil }
        if let image = cache.object(forKey: key as NSString) { return image }
        guard consumers < consumerLimit else { return nil }
        consumers += 1
        defer { consumers -= 1 }
        let revision = cacheRevision
        // Bounded, cancellation-aware admission delay. Never store capacity waiters
        // in an unbounded continuation queue; overload expires after two seconds.
        var attempts = 0
        while !canAdmit(key) {
            guard attempts < 40 else { return nil }
            attempts += 1
            do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return nil }
            guard !Task.isCancelled, !clearing, revision == cacheRevision else { return nil }
            if let image = cache.object(forKey: key as NSString) { return image }
        }
        let waiter = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !clearing, revision == cacheRevision else { continuation.resume(returning: nil); return }
                // A shared job may finish while this caller awaits registration.
                // Always consult the decoded cache again before starting a transfer.
                if let image = cache.object(forKey: key as NSString) {
                    continuation.resume(returning: image)
                    return
                }
                guard canAdmit(key) else { continuation.resume(returning: nil); return }
                if jobs[key] != nil {
                    jobs[key]?.waiters[waiter] = continuation
                    if visible, jobs[key]?.task == nil { jobs[key]?.visible = true }
                } else {
                    jobs[key] = Job(url: url, pixels: pixels, visible: visible, waiters: [waiter: continuation])
                    pending.append(key)
                }
                startPending()
            }
        }, onCancel: {
            Task { await self.cancel(key: key, waiter: waiter) }
        })
    }

    private func cancel(key: String, waiter: UUID) {
        // A late cancellation belongs only to its registered waiter, never a
        // subsequent same-key request (or an already completed continuation).
        guard var job = jobs[key], let continuation = job.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(returning: nil)
        jobs[key] = job
        if job.waiters.isEmpty {
            if let task = job.task {
                // Keep the slot until URLSession/decode actually exits.
                task.cancel()
                jobs[key]?.cancelling = true
            } else {
                jobs.removeValue(forKey: key)
                pending.removeAll { $0 == key }
            }
        }
    }

    private func startPending() {
        guard !clearing else { return }
        while active < 6, !pending.isEmpty {
            let visibleIndex = pending.firstIndex { jobs[$0]?.visible == true }
            // Reserve two slots for visible cards even during sustained prefetch.
            guard visibleIndex != nil || activePrefetch < 4 else { return }
            let key = pending.remove(at: visibleIndex ?? 0)
            guard let job = jobs[key], !job.waiters.isEmpty else { continue }
            active += 1
            if !job.visible { activePrefetch += 1 }
            let url = job.url
            let pixels = job.pixels
            let visible = job.visible
            let transport = self.transport
            jobs[key]?.task = Task.detached(priority: visible ? .userInitiated : .utility) { [self] in
                var image: UIImage?
                do {
                    try Task.checkCancellation()
                    let prepared = try await PosterRuleStore.shared.prepare(url)
                    let raw = try await transport.download(prepared.url, visible: visible, userAgent: prepared.userAgent)
                    try Task.checkCancellation()
                    let data: Data
                    if let rule = prepared.rule {
                        data = try PosterCodec.decode(raw, encodedPath: prepared.encodedPath, rule: rule)
                    } else {
                        data = raw
                    }
                    try Task.checkCancellation()
                    image = Self.downsample(data, pixels: pixels)
                    try Task.checkCancellation()
                } catch { image = nil }
                await finish(key: key, image: image)
            }
        }
    }

    private func finish(key: String, image: UIImage?) {
        guard var job = jobs.removeValue(forKey: key) else { return }
        active -= 1
        if !job.visible { activePrefetch -= 1 }
        // A card may re-enter while the last consumer's cancelled transfer exits.
        // New consumers get a fresh transfer instead of inheriting that cancellation.
        if job.cancelling, !job.waiters.isEmpty {
            job.task = nil
            job.cancelling = false
            jobs[key] = job
            pending.append(key)
            startPending()
            return
        }
        if let image = image, !job.waiters.isEmpty, let cgImage = image.cgImage {
            cache.setObject(image, forKey: key as NSString, cost: cgImage.bytesPerRow * cgImage.height)
        }
        for continuation in job.waiters.values { continuation.resume(returning: image) }
        startPending()
    }

    private nonisolated static func downsample(_ data: Data, pixels: Int) -> UIImage? {
        autoreleasepool {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
            ] as CFDictionary
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                return UIImage(cgImage: image)
            }
            // The cover CDN now serves many posters as WebP. iOS 15's ImageIO
            // can decode WebP but fails to build a thumbnail for it, which used
            // to drop every such cover. Decode the primary image and downscale.
            let fullOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let full = CGImageSourceCreateImageAtIndex(source, 0, fullOptions) else { return nil }
            let maxSide = max(full.width, full.height)
            guard pixels > 0, maxSide > pixels else { return UIImage(cgImage: full) }
            let ratio = CGFloat(pixels) / CGFloat(maxSide)
            let width = max(1, Int((CGFloat(full.width) * ratio).rounded()))
            let height = max(1, Int((CGFloat(full.height) * ratio).rounded()))
            guard let context = CGContext(data: nil,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                return UIImage(cgImage: full)
            }
            context.interpolationQuality = .high
            context.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = context.makeImage() else { return UIImage(cgImage: full) }
            return UIImage(cgImage: scaled)
        }
    }
}
