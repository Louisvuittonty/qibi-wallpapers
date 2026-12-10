import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Decoded previews are bounded and cached; original files are never decoded at full size.
actor ImagePipeline {
    static let shared = ImagePipeline()
    static let maximumDownloadBytes: Int64 = 50 * 1024 * 1024

    private nonisolated let cache = PreviewCache()

    private init() { }

    private nonisolated static func cacheRequest(_ url: URL, maxPixel: CGFloat) -> (Int, NSString) {
        let requested = maxPixel.isFinite ? maxPixel : 900
        let pixels = Int(min(max(requested, 128), 4096).rounded(.up))
        return (pixels, "\(pixels)|\(url.absoluteString)" as NSString)
    }

    /// Thread-safe RAM lookup: already-decoded pictures need no placeholder while a view remounts.
    nonisolated func cachedImage(for url: URL, maxPixel: CGFloat) -> UIImage? {
        cache.image(for: Self.cacheRequest(url, maxPixel: maxPixel).1)
    }

    /// Reports increasing integer transfer percentages on the download delegate queue, if known.
    /// Cached previews and downloads without a trustworthy length do not report progress.
    func image(for url: URL, maxPixel: CGFloat = 900,
               onProgress: (@Sendable (Int) -> Void)? = nil) async throws -> UIImage {
        try Task.checkCancellation()
        let (pixels, key) = Self.cacheRequest(url, maxPixel: maxPixel)
        if let image = cache.image(for: key) { return image }
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.enabled, url.host == PresentationFixture.host {
            let isOriginal = url.path.hasPrefix("/original/")
            let image: UIImage
            if isOriginal, PresentationFixture.exercisesPreviewProgress {
                image = try await PresentationFixture.progressPreview(for: url, onProgress: onProgress)
            } else {
                if isOriginal,
                   PresentationFixture.holdsOriginal || (PresentationFixture.authorizedPreview && url.lastPathComponent == "qa0000.jpg") {
                    // Long enough to swipe, inspect and return while it is still loading.
                    try await Task.sleep(for: .seconds(300))
                }
                image = await PresentationFixture.image(for: url)
            }
            try Task.checkCancellation()
            cache.insert(image, for: key)
            return image
        }
        #endif

        let file = try await Self.downloadOriginal(from: url, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, sourceOptions) else {
            throw ImagePipelineError.invalidImage
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary
        guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw ImagePipelineError.invalidImage
        }
        try Task.checkCancellation()
        let image = UIImage(cgImage: bitmap)
        cache.insert(image, for: key)
        return image
    }

    /// Ownership of this temporary file passes to the caller, who must remove it.
    static func downloadOriginal(from url: URL,
                                 onProgress: (@Sendable (Int) -> Void)? = nil) async throws -> URL {
        guard isSecureImageURL(url) else { throw ImagePipelineError.insecureURL }
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.exercisesFavoritesBatch, url.host == PresentationFixture.host {
            try Task.checkCancellation()
            return try await PresentationFixture.favoriteBatchOriginal(for: url)
        }
        #endif
        let file = try await BoundedImageDownload(url: url, onProgress: onProgress).start()
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: file)
            throw CancellationError()
        }
        return file
    }

    fileprivate static func isSecureImageURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
            && !(url.host ?? "").isEmpty
            && url.user == nil && url.password == nil
    }
}

/// NSCache supports concurrent lookup and insert. No code outside this wrapper
/// changes its limits or mutates a cached, immutable UIImage.
private final class PreviewCache: @unchecked Sendable {
    private let storage = NSCache<NSString, UIImage>()

    init() {
        storage.totalCostLimit = 72 * 1024 * 1024
        storage.countLimit = 100
    }

    func image(for key: NSString) -> UIImage? { storage.object(forKey: key) }

    func insert(_ image: UIImage, for key: NSString) {
        guard let bitmap = image.cgImage else { return }
        storage.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
    }
}

enum ImagePipelineError: LocalizedError {
    case insecureURL, invalidResponse, unsupportedType, tooLarge
    case emptyFile, invalidImage, timedOut, network, localFile
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .insecureURL: return "图片链接不安全，仅支持有效的 HTTPS 图片链接。"
        case .invalidResponse: return "图片服务器返回了无效响应，请稍后重试。"
        case .unsupportedType: return "服务器返回的文件不是受支持的图片格式。"
        case .tooLarge: return "图片超过 50 MiB 安全上限，无法加载或保存。"
        case .emptyFile: return "服务器返回了空文件，请稍后重试。"
        case .invalidImage: return "图片文件损坏或格式不匹配，请尝试其他壁纸。"
        case .timedOut: return "图片下载超时，请检查网络后重试。"
        case .network: return "图片下载失败，请检查网络连接后重试。"
        case .localFile: return "无法创建图片临时文件，请检查设备可用空间。"
        case .httpStatus(let code):
            return "图片服务器暂时无法提供文件（状态码 \(code)），请稍后重试。"
        }
    }
}

/// Filters byte counts for display only. Unknown or inconsistent lengths must not
/// prevent the downloader from accepting an otherwise valid, bounded image.
struct ImageDownloadProgress {
    private var reportedLength: Int64?
    private var reportedPercent = -1

    static func contentLength(for response: HTTPURLResponse) -> Int64? {
        // Only compare like-for-like byte counts. Transformed or ambiguously framed
        // bodies can have a header length that doesn't describe bytes written to disk.
        let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? "identity"
        guard encoding == "identity",
              response.value(forHTTPHeaderField: "Transfer-Encoding") == nil,
              response.value(forHTTPHeaderField: "Content-Range") == nil,
              let header = response.value(forHTTPHeaderField: "Content-Length")?.trimmingCharacters(in: .whitespaces),
              header.utf8.allSatisfy({ (48...57).contains($0) }),
              let length = Int64(header), length > 0, length == response.expectedContentLength else { return nil }
        return length
    }

    mutating func advance(written: Int64, expected: Int64, contentLength: Int64?) -> Int? {
        guard contentLength == expected, expected > 0,
              expected <= ImagePipeline.maximumDownloadBytes,
              written >= 0, written <= expected,
              reportedLength == nil || reportedLength == expected else { return nil }
        // The byte cap above guarantees multiplication fits in Int64. Floor so
        // 100% means all declared bytes have been written, not just rounded up.
        let percent = Int(written * 100 / expected)
        guard percent > reportedPercent else { return nil }
        reportedLength = expected
        reportedPercent = percent
        return percent
    }
}

/// A disk-backed URLSession download, with cancellation and a hard byte/time budget.
/// The lock protects the continuation against races between URLSession and Task cancellation.
private final class BoundedImageDownload: NSObject, URLSessionDownloadDelegate {
    private let url: URL
    private let onProgress: (@Sendable (Int) -> Void)?
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var finished = false
    // Delegate callbacks use URLSession's serial delegate queue.
    private var redirects = 0
    private var progress = ImageDownloadProgress()
    private static let supportedMIMEs: Set<String> = [
        "image/jpeg", "image/png", "image/webp", "image/gif", "image/heic", "image/heif"
    ]

    init(url: URL, onProgress: (@Sendable (Int) -> Void)?) {
        self.url = url
        self.onProgress = onProgress
    }

    func start() async throws -> URL {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let configuration = URLSessionConfiguration.ephemeral
                configuration.urlCache = nil
                configuration.httpCookieStorage = nil
                configuration.httpShouldSetCookies = false
                configuration.urlCredentialStorage = nil
                configuration.timeoutIntervalForRequest = 30
                configuration.timeoutIntervalForResource = 120
                configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                var request = URLRequest(url: url)
                request.setValue("image/jpeg,image/png,image/webp,image/gif,image/heic,image/heif", forHTTPHeaderField: "Accept")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                let task = session.downloadTask(with: request)
                self.continuation = continuation
                self.session = session
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.finish(.failure(CancellationError()))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            // Cancellation may win immediately before a file is moved into our directory.
            if case .success(let file) = result { try? FileManager.default.removeItem(at: file) }
            return
        }
        finished = true
        let continuation = self.continuation
        let session = self.session
        self.continuation = nil
        self.session = nil
        self.task = nil
        lock.unlock()
        switch result {
        case .success: session?.finishTasksAndInvalidate()
        case .failure: session?.invalidateAndCancel()
        }
        continuation?.resume(with: result)
    }

    private func validate(_ response: URLResponse?) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse,
              let finalURL = response.url,
              ImagePipeline.isSecureImageURL(finalURL) else {
            throw ImagePipelineError.invalidResponse
        }
        guard response.statusCode == 200 else {
            throw ImagePipelineError.httpStatus(response.statusCode)
        }
        guard let mime = response.mimeType?.lowercased(), Self.supportedMIMEs.contains(mime) else {
            throw ImagePipelineError.unsupportedType
        }
        guard response.expectedContentLength <= ImagePipeline.maximumDownloadBytes else {
            throw ImagePipelineError.tooLarge
        }
        return response
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 5, let destination = request.url,
              ImagePipeline.isSecureImageURL(destination) else {
            completionHandler(nil)
            finish(.failure(ImagePipelineError.insecureURL))
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        do {
            let response = try validate(downloadTask.response)
            // Enforced even for chunked bodies, absent/incorrect Content-Length, or endless streams.
            guard totalBytesWritten <= ImagePipeline.maximumDownloadBytes,
                  totalBytesExpectedToWrite <= ImagePipeline.maximumDownloadBytes else {
                throw ImagePipelineError.tooLarge
            }
            guard let onProgress,
                  let percent = progress.advance(written: totalBytesWritten, expected: totalBytesExpectedToWrite,
                                                 contentLength: ImageDownloadProgress.contentLength(for: response)),
                  lock.withLock({ !finished && task === downloadTask }) else { return }
            // Do not run caller code under the cancellation lock. A callback already
            // in flight can race cancellation; view callers must use their request token.
            onProgress(percent)
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            let response = try validate(downloadTask.response)
            let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
            let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard bytes > 0 else { throw ImagePipelineError.emptyFile }
            guard bytes <= ImagePipeline.maximumDownloadBytes else { throw ImagePipelineError.tooLarge }
            // Read container metadata only; saving does not allocate a full-resolution bitmap.
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(location as CFURL, options),
                  CGImageSourceGetCount(source) > 0,
                  let identifier = CGImageSourceGetType(source) as String?,
                  let actualType = UTType(identifier),
                  let mime = response.mimeType?.lowercased(),
                  let declaredType = UTType(mimeType: mime),
                  actualType.conforms(to: .image),
                  actualType.conforms(to: declaredType) || declaredType.conforms(to: actualType),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.int64Value > 0, height.int64Value > 0,
                  width.int64Value <= 100_000, height.int64Value <= 100_000 else {
                throw ImagePipelineError.invalidImage
            }
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("qibi-image-\(UUID().uuidString)")
                .appendingPathExtension(actualType.preferredFilenameExtension ?? "img")
            do { try FileManager.default.moveItem(at: location, to: file) }
            catch { throw ImagePipelineError.localFile }
            finish(.success(file))
        } catch let error as ImagePipelineError {
            finish(.failure(error))
        } catch {
            finish(.failure(ImagePipelineError.localFile))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        let code = (error as NSError).code
        if (error as NSError).domain == NSURLErrorDomain, code == NSURLErrorCancelled {
            finish(.failure(CancellationError()))
        } else if (error as NSError).domain == NSURLErrorDomain, code == NSURLErrorTimedOut {
            finish(.failure(ImagePipelineError.timedOut))
        } else {
            finish(.failure(ImagePipelineError.network))
        }
    }
}
