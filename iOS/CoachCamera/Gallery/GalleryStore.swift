import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

// One photo in Pixlo's gallery: when it was taken, the composition the guide was following, if any,
// and its shape, so it can be laid out before its picture has loaded.
struct GalleryPhoto: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let rule: String?
    let aspect: Double // Width over height.
}

// The photos taken with Pixlo, oldest first. Each photo is saved to the Photos app as before; the
// gallery keeps its own smaller copy inside the app, because Pixlo is only allowed to add to Photos,
// not to see what's there. A copy is at most 2400 pixels on its long side, with a 360-pixel thumbnail
// beside it. The copies live in Application Support, left out of iCloud backups, since the full
// photos are already in Photos; removing one here leaves the photo in Photos.
@MainActor @Observable
final class GalleryStore {
    private(set) var photos: [GalleryPhoto] = []
    private let folder: URL
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, UIImage>()

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gallery", isDirectory: true)
        self.folder = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var url = base
        try? url.setResourceValues(excluded)
        let saved = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([GalleryPhoto].self, from: $0) } ?? []
        // A photo whose files are gone isn't shown.
        photos = saved.filter { FileManager.default.fileExists(atPath: imageURL(for: $0).path) }
    }

    var latest: GalleryPhoto? { photos.last }

    func imageURL(for photo: GalleryPhoto) -> URL { folder.appendingPathComponent("\(photo.id.uuidString).photo") }
    private func thumbnailURL(for photo: GalleryPhoto) -> URL { folder.appendingPathComponent("\(photo.id.uuidString).thumb") }
    private var indexURL: URL { folder.appendingPathComponent("gallery.json") }

    // The small picture for the strip and the camera's last-photo button. Read once, then remembered.
    func thumbnail(for photo: GalleryPhoto) -> UIImage? {
        if let cached = thumbnails.object(forKey: photo.id as NSUUID) { return cached }
        guard let image = UIImage(contentsOfFile: thumbnailURL(for: photo).path) else { return nil }
        thumbnails.setObject(image, forKey: photo.id as NSUUID)
        return image
    }

    // The larger copy, decoded away from the main thread.
    func image(for photo: GalleryPhoto) async -> UIImage? {
        let url = imageURL(for: photo)
        return await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)?.preparingForDisplay()
        }.value
    }

    // Keeps a copy of a photo that was just saved to Photos. The copy is made away from the main thread.
    func add(_ data: Data, rule: String?) async {
        let id = UUID(), folder = folder
        let aspect = await Task.detached(priority: .utility) { Self.writeCopies(of: data, to: folder, id: id) }.value
        guard let aspect else { return }
        photos.append(GalleryPhoto(id: id, date: .now, rule: rule, aspect: aspect))
        saveIndex()
    }

    // Removes every photo from the gallery, when the account is deleted. The photos in Photos stay.
    func removeAll() {
        for photo in photos {
            try? FileManager.default.removeItem(at: imageURL(for: photo))
            try? FileManager.default.removeItem(at: thumbnailURL(for: photo))
        }
        thumbnails.removeAllObjects()
        photos = []
        saveIndex()
    }

    // Removes a photo from the gallery. The photo in the Photos app stays.
    func remove(_ photo: GalleryPhoto) {
        try? FileManager.default.removeItem(at: imageURL(for: photo))
        try? FileManager.default.removeItem(at: thumbnailURL(for: photo))
        thumbnails.removeObject(forKey: photo.id as NSUUID)
        photos.removeAll { $0.id == photo.id }
        saveIndex()
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(photos) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    // Writes the larger copy and the thumbnail, both turned the way the photo is shown, and returns
    // the photo's width over its height, or nil if it couldn't be read.
    nonisolated private static func writeCopies(of data: Data, to folder: URL, id: UUID) -> Double? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        func picture(longSide: Int) -> CGImage? {
            CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                                            kCGImageSourceThumbnailMaxPixelSize: longSide] as CFDictionary)
        }
        guard let large = picture(longSide: 2400), let small = picture(longSide: 360),
              write(large, to: folder.appendingPathComponent("\(id.uuidString).photo"), quality: 0.82),
              write(small, to: folder.appendingPathComponent("\(id.uuidString).thumb"), quality: 0.75) else { return nil }
        return Double(large.width) / Double(max(large.height, 1))
    }

    // HEIF where the device can write it, which keeps the copies small, else JPEG.
    nonisolated private static func write(_ image: CGImage, to url: URL, quality: Double) -> Bool {
        for type in [UTType.heic, UTType.jpeg] {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination) { return true }
        }
        return false
    }
}
