import Photos
import UIKit

struct PhotoService {
    func save(_ data: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw PhotoError.permission }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
    enum PhotoError: LocalizedError {
        case permission, invalidImage
        var errorDescription: String? {
            switch self {
            case .permission: return "Allow Photos access in Settings to save this photo."
            case .invalidImage: return "This image could not be prepared for coaching."
            }
        }
    }

    // Redrawing normalizes orientation and drops original EXIF/GPS metadata.
    static func analysisJPEG(from data: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { throw PhotoError.invalidImage }
            let scale = min(1, 1280 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            guard let jpeg = rendered.jpegData(compressionQuality: 0.75) else { throw PhotoError.invalidImage }
            return jpeg
        }.value
    }
}
