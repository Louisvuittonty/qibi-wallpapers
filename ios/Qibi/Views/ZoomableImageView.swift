import SwiftUI
import UIKit

/// A bounded preview, not a full-resolution decode. Saving always uses the original file.
@MainActor
struct ZoomableImageView: View {
    let url: URL
    let maxPixel: CGFloat
    @State private var image: UIImage?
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
        ZStack {
            Color.black
            if let image {
                ZoomScrollContainer(image: image)
                VStack {
                    Spacer()
                    Text("双指缩放 · 双击切换")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .qibiGlass(cornerRadius: 22)
                        .environment(\.colorScheme, .dark)
                        .padding(12)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
                    .tint(Color(red: 0.38, green: 0.72, blue: 0.60))
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(24)
            }
        }
        .clipped()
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

    func makeUIView(context: Context) -> WallpaperZoomScrollView {
        let view = WallpaperZoomScrollView(frame: .zero)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: WallpaperZoomScrollView, context: Context) {
        uiView.setImage(image)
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .black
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
        imageView.accessibilityHint = "可通过辅助操作放大或还原图片。"
        imageView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "放大预览", target: self, selector: #selector(qibiAccessibilityZoomIn)),
            UIAccessibilityCustomAction(name: "还原预览", target: self, selector: #selector(qibiAccessibilityZoomOut))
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

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image,
              image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        if lastLayoutSize != bounds.size {
            lastLayoutSize = bounds.size
            let fit = max(0.0001, min(bounds.width / image.size.width, bounds.height / image.size.height))
            minimumZoomScale = fit
            maximumZoomScale = fit * 6
            setZoomScale(fit, animated: false)
            centerImage()
            setContentOffset(CGPoint(x: -contentInset.left, y: -contentInset.top), animated: false)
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

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.05 {
            setZoomScale(minimumZoomScale, animated: !UIAccessibility.isReduceMotionEnabled)
        } else {
            let scale = min(maximumZoomScale, minimumZoomScale * 2.5)
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    @objc private func qibiAccessibilityZoomIn() -> Bool {
        setZoomScale(min(maximumZoomScale, zoomScale * 2), animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }

    @objc private func qibiAccessibilityZoomOut() -> Bool {
        setZoomScale(minimumZoomScale, animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }
}
