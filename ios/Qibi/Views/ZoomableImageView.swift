import SwiftUI
import UIKit

/// Shared by image loading and the authorized detail preflight. A percentage
/// requires an actual byte total; verification and unknown lengths stay indeterminate.
struct WallpaperPreviewLoading: View {
    var percent: Int? = nil

    var body: some View {
        VStack(spacing: 7) {
            ProgressView().tint(.white)
            if let percent {
                Text(verbatim: "\(percent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
            } else {
                Text("加载中").font(.caption.weight(.medium))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .frame(minWidth: 72, minHeight: 57)
        .background(.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 12))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载高清预览…")
        .accessibilityValue(percent.map { "\($0)%" } ?? "")
        .accessibilityIdentifier("detail.previewLoading")
        .allowsHitTesting(false)
        .transition(.identity)
    }
}

/// A bounded preview, not a full-resolution decode. Saving always uses the original file.
@MainActor
struct ZoomableImageView: View {
    let url: URL
    let thumbnailURL: URL
    let fallbackThumbnailURL: URL
    let maxPixel: CGFloat
    let framingRequest: Int
    let cropRatio: CGFloat?
    let mirrored: Bool
    let givesVerticalSwipesToShelf: Bool
    let imageBlurRadius: CGFloat
    let showsStatus: Bool
    let onSingleTap: (() -> Void)?
    let onImageReady: (Bool) -> Void
    @State private var image: UIImage?
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var downloadPercent: Int?
    @State private var retry = 0
    @State private var activeRequest = UUID()

    init(url: URL, thumbnailURL: URL, fallbackThumbnailURL: URL, maxPixel: CGFloat = 3200,
         framingRequest: Int, cropRatio: CGFloat?, mirrored: Bool, givesVerticalSwipesToShelf: Bool,
         imageBlurRadius: CGFloat, showsStatus: Bool, onSingleTap: (() -> Void)? = nil,
         onImageReady: @escaping (Bool) -> Void) {
        self.url = url
        self.thumbnailURL = thumbnailURL
        self.fallbackThumbnailURL = fallbackThumbnailURL
        self.maxPixel = maxPixel
        self.framingRequest = framingRequest
        self.cropRatio = cropRatio
        self.mirrored = mirrored
        self.givesVerticalSwipesToShelf = givesVerticalSwipesToShelf
        self.imageBlurRadius = imageBlurRadius
        self.showsStatus = showsStatus
        self.onSingleTap = onSingleTap
        self.onImageReady = onImageReady
    }

    private var requestKey: String { "\(url.absoluteString)|\(maxPixel)|\(retry)" }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    ZoomScrollContainer(image: image, framingRequest: framingRequest,
                                        cropRatio: cropRatio, mirrored: mirrored,
                                        givesVerticalSwipesToShelf: givesVerticalSwipesToShelf,
                                        onSingleTap: onSingleTap)
                        .blur(radius: imageBlurRadius, opaque: false)
                } else if isLoading {
                    WallpaperPreviewThumbnail(primary: thumbnailURL, fallback: fallbackThumbnailURL,
                                              blurRadius: imageBlurRadius)
                        .id([thumbnailURL, fallbackThumbnailURL])
                        .overlay {
                            if showsStatus { WallpaperPreviewLoading(percent: downloadPercent) }
                        }
                } else if showsStatus {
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
            .task(id: requestKey) { await load() }
            .onChange(of: image != nil, initial: true) { _, ready in onImageReady(ready) }
    }

    private func load() async {
        let token = UUID()
        activeRequest = token
        image = nil
        errorMessage = nil
        isLoading = true
        downloadPercent = nil
        // A single bounded stream hops from the download delegate to SwiftUI.
        // Do not queue a main-actor task for every received network chunk.
        let (updates, continuation) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let progressTask = Task { @MainActor in
            for await percent in updates {
                guard !Task.isCancelled, activeRequest == token, isLoading else { return }
                downloadPercent = max(downloadPercent ?? 0, percent)
            }
        }
        defer {
            continuation.finish()
            progressTask.cancel()
        }
        do {
            let result = try await ImagePipeline.shared.image(for: url, maxPixel: maxPixel, onProgress: { percent in
                continuation.yield(percent)
            })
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

/// Reuse the list card's bounded image before starting another thumbnail request.
/// It never becomes a zoomable HD preview or changes availability of its controls.
@MainActor
private struct WallpaperPreviewThumbnail: View {
    let primary: URL
    let fallback: URL
    let blurRadius: CGFloat
    @State private var loaded: UIImage?

    private static let maxPixel: CGFloat = 800
    private var cached: UIImage? {
        let pipeline = ImagePipeline.shared
        return pipeline.cachedImage(for: primary, maxPixel: Self.maxPixel)
            ?? pipeline.cachedImage(for: fallback, maxPixel: Self.maxPixel)
    }

    var body: some View {
        GeometryReader { geometry in
            if let thumbnail = loaded ?? cached {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .blur(radius: blurRadius)
                    .accessibilityLabel("壁纸缩略图")
                    .accessibilityIdentifier("detail.previewThumbnail")
            }
        }
        .allowsHitTesting(false)
        .task { await load() }
    }

    private func load() async {
        if let cached { loaded = cached; return }
        // A cold entry can show the smaller preview first rather than wait for HD.
        for url in primary == fallback ? [primary] : [fallback, primary] {
            guard !Task.isCancelled else { return }
            if let image = try? await ImagePipeline.shared.image(for: url, maxPixel: Self.maxPixel),
               !Task.isCancelled {
                loaded = image
                return
            }
        }
    }
}

@MainActor
private struct ZoomScrollContainer: UIViewRepresentable {
    let image: UIImage
    let framingRequest: Int
    let cropRatio: CGFloat?
    let mirrored: Bool
    let givesVerticalSwipesToShelf: Bool
    let onSingleTap: (() -> Void)?

    func makeUIView(context: Context) -> WallpaperZoomScrollView {
        let view = WallpaperZoomScrollView(frame: .zero, framingRequest: framingRequest)
        configure(view)
        return view
    }

    func updateUIView(_ uiView: WallpaperZoomScrollView, context: Context) {
        configure(uiView)
        uiView.applyFramingRequest(framingRequest)
    }

    private func configure(_ view: WallpaperZoomScrollView) {
        view.givesVerticalSwipesToShelf = givesVerticalSwipesToShelf
        view.setImage(image, cropRatio: cropRatio, mirrored: mirrored)
        view.onSingleTap = onSingleTap
    }

    static func dismantleUIView(_ uiView: WallpaperZoomScrollView, coordinator: ()) {
        uiView.delegate = nil
    }
}

/// UIKit owns the pinch/pan gesture state, avoiding SwiftUI gesture-state jumps.
@MainActor
private final class WallpaperZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var originalImage: UIImage?
    private var appliedCrop: CGFloat?
    private var isMirrored = false
    private var lastLayoutSize = CGSize.zero
    private var fillScale: CGFloat = 1
    private var lastFramingRequest: Int
    private lazy var singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped(_:)))
    var givesVerticalSwipesToShelf = false
    var onSingleTap: (() -> Void)? {
        didSet {
            let enabled = onSingleTap != nil
            guard singleTap.isEnabled != enabled else { return }
            singleTap.isEnabled = enabled
            var actions = imageView.accessibilityCustomActions ?? []
            let name = "切换纯图片模式"
            if enabled {
                actions.append(UIAccessibilityCustomAction(name: name, target: self,
                                                           selector: #selector(qibiAccessibilityToggleImageOnly)))
            } else {
                actions.removeAll { $0.name == name }
            }
            imageView.accessibilityCustomActions = actions
        }
    }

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
        imageView.accessibilityIdentifier = "detail.preview"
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
        // Do not briefly toggle the chrome on the first tap of a zoom gesture.
        singleTap.require(toFail: doubleTap)
        singleTap.cancelsTouchesInView = false
        singleTap.isEnabled = false
        addGestureRecognizer(singleTap)
    }

    required init?(coder: NSCoder) { fatalError("仅支持代码创建视图") }

    func setImage(_ image: UIImage, cropRatio: CGFloat?, mirrored: Bool) {
        let resetsLayout = originalImage !== image || appliedCrop != cropRatio
        guard resetsLayout || isMirrored != mirrored else { return }
        originalImage = image
        appliedCrop = cropRatio
        isMirrored = mirrored
        // The pipeline already supplies orientation-normalized, downsampled pixels.
        // Edits are applied only to that preview, never to a saved original.
        let edited = Self.editedPreview(image, cropRatio: cropRatio, mirrored: mirrored)
        if resetsLayout {
            minimumZoomScale = 1
            maximumZoomScale = 1
            setZoomScale(1, animated: false)
            imageView.image = edited
            imageView.frame = CGRect(origin: .zero, size: edited.size)
            contentSize = edited.size
            lastLayoutSize = .zero
            setNeedsLayout()
        } else {
            imageView.image = edited
        }
    }

    private static func editedPreview(_ image: UIImage, cropRatio: CGFloat?, mirrored: Bool) -> UIImage {
        guard let original = image.cgImage else { return image }
        var preview = original
        if let cropRatio, cropRatio.isFinite, cropRatio > 0 {
            let width = CGFloat(original.width), height = CGFloat(original.height)
            let croppedWidth = max(1, min(width, (height * cropRatio).rounded(.down)))
            let croppedHeight = max(1, min(height, (width / cropRatio).rounded(.down)))
            let rect = CGRect(x: ((width - croppedWidth) / 2).rounded(.down),
                              y: ((height - croppedHeight) / 2).rounded(.down),
                              width: croppedWidth, height: croppedHeight)
            preview = original.cropping(to: rect) ?? original
        }
        guard preview !== original || mirrored else { return image }
        return UIImage(cgImage: preview, scale: image.scale, orientation: mirrored ? .upMirrored : .up)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if givesVerticalSwipesToShelf, gestureRecognizer === panGestureRecognizer,
           panGestureRecognizer.numberOfTouches <= 1, zoomScale <= fillScale * 1.025 {
            let motion = panGestureRecognizer.velocity(in: self)
            if abs(motion.y) > abs(motion.x) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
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
        reportZoomForTest()
    }

    private func centerImage() {
        let horizontal = max(0, (bounds.width - imageView.frame.width) / 2)
        let vertical = max(0, (bounds.height - imageView.frame.height) / 2)
        let insets = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != insets { contentInset = insets }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        reportZoomForTest()
    }

    private func reportZoomForTest() {
        #if DEBUG && targetEnvironment(simulator)
        guard Self.reportsSearchDetailZoom, fillScale > 0 else { return }
        let value = String(format: "%.3f", Double(zoomScale / fillScale))
        if imageView.accessibilityValue != value { imageView.accessibilityValue = value }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private static let reportsSearchDetailZoom = PresentationFixture.enabled &&
        ProcessInfo.processInfo.arguments.contains("--qibi-test-search-detail-actions")
    #endif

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

    @objc private func singleTapped(_ gesture: UITapGestureRecognizer) {
        guard imageView.image != nil, imageView.bounds.contains(gesture.location(in: imageView)) else { return }
        onSingleTap?()
    }

    @objc private func qibiAccessibilityToggleImageOnly() -> Bool {
        guard let onSingleTap else { return false }
        onSingleTap()
        return true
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
