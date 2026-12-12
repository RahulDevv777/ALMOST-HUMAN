import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Shrinks screenshots to a size models read well and JPEG-encodes them.
public enum ImageScaler {
    public static func fit(width: Int, height: Int, maxSide: Int = 1568) -> (width: Int, height: Int) {
        let longest = max(width, height)
        guard longest > maxSide, longest > 0 else { return (width, height) }
        let scale = Double(maxSide) / Double(longest)
        return (Int((Double(width) * scale).rounded()), Int((Double(height) * scale).rounded()))
    }

    public static func jpeg(_ image: CGImage, maxSide: Int = 1568, quality: Double = 0.7) -> Data? {
        let size = fit(width: image.width, height: image.height, maxSide: maxSide)
        var source = image
        if size.width != image.width,
           let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            if let scaled = ctx.makeImage() { source = scaled }
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, source, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
