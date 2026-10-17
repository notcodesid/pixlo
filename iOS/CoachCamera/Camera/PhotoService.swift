import ImageIO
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

    // Keeps the centered share of the photo's upright width that the screen showed, with its metadata.
    // Returns the original data if the photo can't be read or there's nothing to crop.
    static func cropped(_ data: Data, toWidth fraction: CGFloat) async -> Data {
        guard fraction < 0.999 else { return data }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return data }
            var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            // Photos stored sideways (EXIF orientations 5–8) keep their upright width along the stored height.
            let sideways = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
            let width = CGFloat(image.width), height = CGFloat(image.height)
            let kept = sideways
                ? CGRect(x: 0, y: height * (1 - fraction) / 2, width: width, height: height * fraction)
                : CGRect(x: width * (1 - fraction) / 2, y: 0, width: width * fraction, height: height)
            let output = NSMutableData()
            guard let crop = image.cropping(to: kept.integral),
                  let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return data }
            if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif[kCGImagePropertyExifPixelXDimension] = crop.width
                exif[kCGImagePropertyExifPixelYDimension] = crop.height
                properties[kCGImagePropertyExifDictionary] = exif
            }
            properties[kCGImageDestinationLossyCompressionQuality] = 0.92
            CGImageDestinationAddImage(destination, crop, properties as CFDictionary)
            return CGImageDestinationFinalize(destination) ? output as Data : data
        }.value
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
