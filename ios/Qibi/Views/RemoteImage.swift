import SwiftUI
import UIKit

@MainActor
struct RemoteImage: View {
    let url: URL
    let maxPixel: CGFloat
    let contentMode: ContentMode
    @Environment(\.qibiImageRetryEpoch) private var imageRetryEpoch

    @State private var image: UIImage?
    @State private var loadedResource: String?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var retry = 0
    @State private var activeRequest = UUID()

    init(url: URL, maxPixel: CGFloat = 900, contentMode: ContentMode = .fill) {
        self.url = url
        self.maxPixel = maxPixel
        self.contentMode = contentMode
    }

    private var resourceKey: String { "\(url.absoluteString)|\(maxPixel)" }
    private var requestKey: String { "\(resourceKey)|\(retry)" }
    private var displayedImage: UIImage? {
        if loadedResource == resourceKey, let image { return image }
        return ImagePipeline.shared.cachedImage(for: url, maxPixel: maxPixel)
    }
    private let accent = Color(red: 0.38, green: 0.72, blue: 0.60)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.secondary.opacity(0.10)
                if let image = displayedImage {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityLabel("壁纸缩略图")
                } else if isLoading {
                    ProgressView()
                        .tint(accent)
                        .accessibilityLabel("正在加载壁纸")
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.title2)
                            .accessibilityHidden(true)
                        Text(errorMessage ?? "图片暂未加载")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                        Button { retry += 1 } label: {
                            Label("重试", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 32)
                                .padding(.horizontal, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .accessibilityLabel("重新加载壁纸缩略图")
                    }
                    .foregroundStyle(.secondary)
                    .padding(12)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: requestKey) { await load() }
        .onChange(of: imageRetryEpoch) { _, _ in
            guard displayedImage == nil, !isLoading else { return }
            retry += 1
        }
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        let resource = resourceKey
        if loadedResource == resource, image != nil { return }
        let token = UUID()
        activeRequest = token
        errorMessage = nil
        if let cached = displayedImage {
            image = cached
            loadedResource = resource
            isLoading = false
            return
        }
        image = nil
        loadedResource = nil
        isLoading = true
        do {
            let result = try await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
            try Task.checkCancellation()
            guard activeRequest == token else { return }
            image = result
            loadedResource = resource
            isLoading = false
        } catch {
            guard !Task.isCancelled, activeRequest == token else { return }
            isLoading = false
            errorMessage = (error as? ImagePipelineError)?.errorDescription ?? "图片暂未加载，请重试。"
        }
    }
}
