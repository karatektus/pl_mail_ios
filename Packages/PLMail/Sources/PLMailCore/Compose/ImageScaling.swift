import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The composer's image size choice (pl_mail#502, pl_mail_ios#3): photos sent
/// at Large, Medium or Small instead of full size, so a few phone pictures do
/// not make a 20 MB message.
public enum ImageSize: String, CaseIterable, Sendable, Identifiable {
    case original, large, medium, small

    public var id: String { rawValue }

    /// The longest side in pixels; nil keeps the image as it is.
    public var maxPixelSide: Int? {
        switch self {
        case .original: nil
        case .large: 2048
        case .medium: 1280
        case .small: 800
        }
    }
}

/// Scales one image to an ``ImageSize``.
///
/// The rules are the web's: longest side, never enlarged; the photo's
/// rotation applied before scaling; no metadata copied into the smaller file
/// (GPS included); JPEG stays JPEG at 0.85, PNG stays PNG, HEIC becomes JPEG,
/// GIF and anything ImageIO cannot write are left alone.
public enum ImageScaling {
    public struct Scaled: Equatable, Sendable {
        public var data: Data
        public var type: String
        public var name: String
    }

    /// Whether a file is an image the size choice applies to.
    public static func isScalable(type: String) -> Bool {
        type.hasPrefix("image/") && type != "image/gif" && type != "image/svg+xml"
    }

    /// The scaled file, or nil when it stays as it is (Original, not an
    /// image, already small enough, or a format this cannot rewrite).
    public static func scale(
        data: Data, type: String, name: String, to size: ImageSize
    )
        -> Scaled?
    {
        guard let side = size.maxPixelSide, isScalable(type: type),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }

        // Nothing is made bigger, and an image already inside the box is sent
        // as picked rather than recompressed.
        guard max(width, height) > side else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        let (outType, outMIME, outName) = output(for: type, name: name)
        let encoded = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                encoded as CFMutableData, outType.identifier as CFString, 1, nil)
        else { return nil }

        // A fresh destination with no properties copied: no EXIF, no GPS.
        var write: [CFString: Any] = [:]
        if outType == .jpeg { write[kCGImageDestinationLossyCompressionQuality] = 0.85 }
        CGImageDestinationAddImage(destination, image, write as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }

        return Scaled(data: encoded as Data, type: outMIME, name: outName)
    }

    private static func output(for type: String, name: String) -> (UTType, String, String) {
        switch type {
        case "image/png": return (.png, "image/png", name)
        case "image/webp":
            // ImageIO reads WebP everywhere but cannot always write it; a
            // JPEG is what the web's fallback sends too.
            if (CGImageDestinationCopyTypeIdentifiers() as? [String])?
                .contains(UTType.webP.identifier) == true
            {
                return (.webP, "image/webp", name)
            }
            return (.jpeg, "image/jpeg", renamed(name, to: "jpg"))
        case "image/jpeg", "image/jpg": return (.jpeg, "image/jpeg", name)
        default: return (.jpeg, "image/jpeg", renamed(name, to: "jpg"))
        }
    }

    private static func renamed(_ name: String, to ext: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return "\(base.isEmpty ? name : base).\(ext)"
    }
}
