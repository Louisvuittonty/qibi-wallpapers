import SwiftUI
import UIKit

/// A bounded preview, not a full-resolution decode. Saving always uses the original file.
@MainActor
struct ZoomableImageView: View {
    let url: URL
    let maxPixel: CGFloat
    @State private var image: UIImage?
    @State private var framingRequest = 0
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var retry = 0
    @State private var activeRequest = UUID()

    init(url: URL, maxPixel: CGFloat = 3200) {
        self.url = url
        self.maxPixel = maxPixel
    }

    private var requestKey: String { "\(url.absoluteString)|\(maxPixel)|\(retry)" }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    // Only the canvas extends under the status area and home indicator.
                    ZoomScrollContainer(image: image, framingRequest: framingRequest)
                        .ignoresSafeArea(.container)
                } else if isLoading {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text("正在加载高清预览…").font(.callout)
                    }
                    .foregroundStyle(.white.opacity(0.8))
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                            .accessibilityHidden(true)
                        Text(errorMessage ?? "暂时无法加载图片。")
                            .font(.callout)
                            .multilineTextAlignment(.center)
                        Button { retry += 1 } label: {
                            Label("重新加载", systemImage: "arrow.clockwise")
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(24)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if image != nil {
                    Button { framingRequest &+= 1 } label: {
                        WallpaperPreviewChrome.icon("arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.plain)
                    .wallpaperPreviewGlass(interactive: true)
                    .accessibilityLabel("切换预览构图")
                    .accessibilityHint("查看完整画面，或切换放大与还原")
                    .accessibilityIdentifier("detail.zoom")
                    .padding(.leading, WallpaperPreviewChrome.inset)
                    .padding(.bottom, WallpaperPreviewChrome.inset)
                }
            }
            .task(id: requestKey) { await load() }
    }

    private func load() async {
        let token = UUID()
        activeRequest = token
        image = nil
        errorMessage = nil
        isLoading = true
        do {
            let result = try await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
            try Task.checkCancellation()
            guard activeRequest == token else { return }
            image = result
            isLoading = false
        } catch {
            guard !Task.isCancelled, activeRequest == token else { return }
            isLoading = false
            errorMessage = (error as? ImagePipelineError)?.errorDescription ?? "图片加载失败，请检查网络后重试。"
        }
    }
}

@MainActor
private struct ZoomScrollContainer: UIViewRepresentable {
    let image: UIImage
    let framingRequest: Int

    func makeUIView(context: Context) -> WallpaperZoomScrollView {
        let view = WallpaperZoomScrollView(frame: .zero, framingRequest: framingRequest)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: WallpaperZoomScrollView, context: Context) {
        uiView.setImage(image)
        uiView.applyFramingRequest(framingRequest)
    }

    static func dismantleUIView(_ uiView: WallpaperZoomScrollView, coordinator: ()) {
        uiView.delegate = nil
    }
}

/// UIKit owns the pinch/pan gesture state, avoiding SwiftUI gesture-state jumps.
@MainActor
private final class WallpaperZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var lastLayoutSize = CGSize.zero
    private var fillScale: CGFloat = 1
    private var lastFramingRequest: Int

    init(frame: CGRect, framingRequest: Int) {
        lastFramingRequest = framingRequest
        super.init(frame: frame)
        delegate = self
        backgroundColor = .clear
        clipsToBounds = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bounces = false
        bouncesZoom = true
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "壁纸高清预览"
        imageView.accessibilityTraits = .image
        imageView.accessibilityHint = "可通过辅助操作放大、查看完整画面或切换构图。"
        imageView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "放大预览", target: self, selector: #selector(qibiAccessibilityZoomIn)),
            UIAccessibilityCustomAction(name: "查看完整画面", target: self, selector: #selector(qibiAccessibilityZoomOut)),
            UIAccessibilityCustomAction(name: "切换预览构图", target: self, selector: #selector(qibiAccessibilityToggleFraming))
        ]
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("仅支持代码创建视图") }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        minimumZoomScale = 1
        maximumZoomScale = 1
        setZoomScale(1, animated: false)
        imageView.image = image
        imageView.frame = CGRect(origin: .zero, size: image.size)
        contentSize = image.size
        lastLayoutSize = .zero
        setNeedsLayout()
    }

    func applyFramingRequest(_ request: Int) {
        guard lastFramingRequest != request else { return }
        lastFramingRequest = request
        toggleFraming()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image,
              image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        if lastLayoutSize != bounds.size {
            lastLayoutSize = bounds.size
            let widthScale = bounds.width / image.size.width
            let heightScale = bounds.height / image.size.height
            let fitScale = max(0.0001, min(widthScale, heightScale))
            fillScale = max(fitScale, widthScale, heightScale)
            let limit = max(fitScale * 6, fillScale * 2.5)
            maximumZoomScale = max(limit, minimumZoomScale)
            minimumZoomScale = fitScale
            maximumZoomScale = limit
            setZoomScale(fillScale, animated: false)
            centerImage()
            // Middle of the image at its initial cover scale, not its upper-left crop.
            setContentOffset(
                CGPoint(x: (imageView.frame.width - bounds.width) / 2,
                        y: (imageView.frame.height - bounds.height) / 2),
                animated: false
            )
        } else {
            centerImage()
        }
    }

    private func centerImage() {
        let horizontal = max(0, (bounds.width - imageView.frame.width) / 2)
        let vertical = max(0, (bounds.height - imageView.frame.height) / 2)
        let insets = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != insets { contentInset = insets }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }

    private func zoom(around point: CGPoint, to scale: CGFloat) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        let imageBounds = imageView.bounds
        let origin = CGPoint(
            x: zoomOrigin(around: point.x, viewport: size.width, image: imageBounds.width),
            y: zoomOrigin(around: point.y, viewport: size.height, image: imageBounds.height)
        )
        super.zoom(to: CGRect(origin: origin, size: size), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func zoomOrigin(around point: CGFloat, viewport: CGFloat, image: CGFloat) -> CGFloat {
        // Center letterboxed axes; keep a double tap near a cropped edge inside the image.
        if viewport >= image { return (image - viewport) / 2 }
        return min(max(0, point - viewport / 2), image - viewport)
    }

    private var imageCenter: CGPoint {
        CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY)
    }

    private func toggleFraming() {
        // Fit is still the pinch minimum even though opening the page defaults to cover.
        let fit = minimumZoomScale
        if fillScale <= fit * 1.01 {
            toggleZoom(around: imageCenter)
        } else {
            let target = zoomScale <= fit * 1.01 ? fillScale : fit
            zoom(around: imageCenter, to: target)
        }
    }

    private func toggleZoom(around point: CGPoint) {
        if zoomScale > fillScale * 1.05 {
            zoom(around: imageCenter, to: fillScale)
        } else if zoomScale < fillScale / 1.05 {
            zoom(around: point, to: fillScale)
        } else {
            zoom(around: point, to: min(maximumZoomScale, fillScale * 2.5))
        }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        toggleZoom(around: gesture.location(in: imageView))
    }

    @objc private func qibiAccessibilityZoomIn() -> Bool {
        setZoomScale(min(maximumZoomScale, zoomScale * 2), animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }

    @objc private func qibiAccessibilityZoomOut() -> Bool {
        zoom(around: imageCenter, to: minimumZoomScale)
        return true
    }

    @objc private func qibiAccessibilityToggleFraming() -> Bool {
        toggleFraming()
        return true
    }
}
