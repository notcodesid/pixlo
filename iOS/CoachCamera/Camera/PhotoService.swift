import Photos
import Foundation

struct PhotoService {
    func save(_ data: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw PhotoError.permission }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
    enum PhotoError: LocalizedError {
        case permission
        var errorDescription: String? {
            switch self {
            case .permission: return "Allow Photos access in Settings to save this photo."
            }
        }
    }
}
