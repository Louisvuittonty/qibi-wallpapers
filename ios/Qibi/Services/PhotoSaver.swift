import Foundation
import Combine
import Photos

@MainActor
final class PhotoSaver: ObservableObject {
    @Published private(set) var isSaving = false
    @Published private(set) var message: String?

    init() {}

    /// Call only in direct response to a user's save action. No library read access is requested.
    @discardableResult
    func save(_ wallpaper: Wallpaper, whileAllowed: @MainActor () -> Bool = { true }) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        message = "正在准备保存…"
        defer { isSaving = false }

        do {
            try Task.checkCancellation()
            guard whileAllowed() else { throw CancellationError() }
            if Int64(wallpaper.fileSize) > ImagePipeline.maximumDownloadBytes {
                throw ImagePipelineError.tooLarge
            }
            guard wallpaper.path.scheme?.lowercased() == "https",
                  !(wallpaper.path.host ?? "").isEmpty,
                  wallpaper.path.user == nil, wallpaper.path.password == nil else {
                throw ImagePipelineError.insecureURL
            }
            message = "正在检查照片添加权限…"
            var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if status == .notDetermined {
                status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            }
            try Task.checkCancellation()
            guard whileAllowed() else { throw CancellationError() }
            guard status == .authorized || status == .limited else {
                if status == .restricted {
                    message = "系统限制了照片添加权限，暂时无法保存到相册。"
                } else {
                    message = "未获得照片添加权限。请前往系统设置中的「栖壁 → 照片」允许添加照片后重试。"
                }
                return false
            }

            message = "正在下载原图，请稍候…"
            let file = try await ImagePipeline.downloadOriginal(from: wallpaper.path)
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            // A batch can lose its content grant while awaiting the network.
            guard whileAllowed() else { throw CancellationError() }
            message = "正在写入系统相册…"
            // Photos reads the original encoded file; do not replace this with UIImage decoding.
            // Keep the file until completion. A committed Photos transaction cannot be cancelled.
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: file, options: options)
            }
            message = "原图已保存到系统相册。"
            return true
        } catch is CancellationError {
            message = "保存已取消。"
        } catch let error as ImagePipelineError {
            message = error.errorDescription ?? "图片下载失败，请稍后重试。"
        } catch {
            message = "未能保存到相册。请检查照片添加权限和设备可用空间后重试。"
        }
        return false
    }
}
