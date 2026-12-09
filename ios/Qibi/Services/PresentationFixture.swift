#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Opt-in, offline visual regression data. No credentials, files or production
/// responses are changed. The device archive does not contain this code.
enum PresentationFixture {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--qibi-test-presentation")
    static let holdsOriginal = ProcessInfo.processInfo.arguments.contains("--qibi-test-hold-original")
    static let host = "qibi-ui-fixture.invalid"

    static func wallpaper(_ index: Int) -> Wallpaper {
        let id = String(format: "qa%04d", index)
        let path = URL(string: "https://\(host)/original/\(id).jpg")!
        let thumb = URL(string: "https://\(host)/thumb/\(id).jpg")!
        return Wallpaper(id: id, path: path, thumbs: WallpaperThumbs(large: thumb, original: thumb, small: thumb),
                         resolution: index % 3 == 0 ? "1200x1600" : "1600x1000",
                         dimensionX: index % 3 == 0 ? 1200 : 1600,
                         dimensionY: index % 3 == 0 ? 1600 : 1000,
                         category: "general", fileSize: 1_200_000, fileType: "image/jpeg")
    }

    @MainActor static func image(for url: URL) -> UIImage {
        let index = Int(url.deletingPathExtension().lastPathComponent.dropFirst(2)) ?? 0
        let size = index % 3 == 0 ? CGSize(width: 300, height: 400) : CGSize(width: 400, height: 250)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            for band in 0..<6 {
                let hue = CGFloat((index * 37 + band * 3) % 100) / 100
                UIColor(hue: hue, saturation: 0.42, brightness: 0.35 + CGFloat(band) * 0.09, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: CGFloat(band) * size.height / 6,
                                    width: size.width, height: size.height / 6 + 1))
            }
        }
    }
}

final class PresentationFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url, url.host == "wallhaven.cc", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { return false }
        return url.path == "/api/v1/search" || url.path.hasPrefix("/api/v1/w/qa")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let encoder = JSONEncoder()
        do {
            let data: Data
            if url.path == "/api/v1/search" {
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let page = Int(items.first(where: { $0.name == "page" })?.value ?? "1") ?? 1
                let base = items.first(where: { $0.name == "q" })?.value?.hasPrefix("like:") == true ? 100 : 0
                let offset = base + max(0, min(2, page - 1)) * 24
                let wallpapers = (offset..<(offset + 24)).map(PresentationFixture.wallpaper)
                let list = try JSONSerialization.jsonObject(with: encoder.encode(wallpapers))
                data = try JSONSerialization.data(withJSONObject: [
                    "data": list, "meta": ["current_page": page, "last_page": 2, "per_page": 24, "total": 48],
                ])
            } else {
                let index = Int(url.lastPathComponent.dropFirst(2)) ?? 0
                data = try encoder.encode(["data": PresentationFixture.wallpaper(index)])
            }
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                 headerFields: ["Content-Type": "application/json"]) else {
                throw URLError(.badServerResponse)
            }
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: data)
            client.urlProtocolDidFinishLoading(self)
        } catch {
            client.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() { }
}
#endif
