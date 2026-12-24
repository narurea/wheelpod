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
        return squareJPEG(from: image, side: side)
    }

    /// 選んだ写真などを、中央で正方形に切り抜いて、JPEG にする。画像として読めなければ `nil`。
    static func squareJPEG(fromPhoto data: Data) -> Data? {
        // 写真の向きは、画像とは別に記録されていることがある
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize * 4,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return squareJPEG(from: image, side: min(image.width, image.height))
    }

    private static func squareJPEG(from image: CGImage, side: Int) -> Data? {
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
        // 透明なところは、白にする
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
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
