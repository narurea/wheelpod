import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ジャケットの画像。
nonisolated enum Artwork {
    private static let maxSize = 600

    /// 画像の中央を正方形に切り抜いて、JPEG にする。画像として読めなければ `nil`。
    ///
    /// ImageIO が標準で書き出すベースライン形式の JPEG なので、Rockbox 4.0 でも表示できる。
    static func squareJPEG(from file: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        // YouTube の小さい画像は、上下に黒い帯を足して 4:3 にしてある
        let isLetterboxed = image.width * 3 == image.height * 4
        let side = min(image.width, isLetterboxed ? image.width * 9 / 16 : image.height)
        let square = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        let size = min(side, maxSize)
        guard let cropped = image.cropping(to: square),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: size, height: size))

        let data = NSMutableData()
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(
                  data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
              )
        else { return nil }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
