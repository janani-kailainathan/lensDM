import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes a chosen photo ready to upload.
enum PhotoPreparer {
    nonisolated static let maxSide = 1600
    nonisolated static let maxBytes = 2 << 20 // the server's limit

    /// In pixels.
    static func size(of jpeg: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// A smaller JPEG with nothing but the picture in it: the place, time and
    /// camera that phones save in photos are left out.
    @concurrent nonisolated static func jpeg(from data: Data, maxSide: Int = maxSide, maxBytes: Int = maxBytes) async throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // turn it the right way up
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw InputProblem(tr("This photo can't be opened. Try another one.")) }
        for quality in [0.85, 0.7, 0.5, 0.3] {
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), out.length <= maxBytes { return out as Data }
        }
        throw InputProblem(tr("This photo is too large. Try another one."))
    }
}
