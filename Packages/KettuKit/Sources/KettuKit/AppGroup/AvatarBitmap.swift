import CoreGraphics
import Foundation

#if canImport(UIKit)
  import UIKit
#endif

/// Decodes a Bot's picture into pixels of a layout chosen here.
///
/// `UIImage.preparingForDisplay()` must not be used for it: for an animated WebP, iOS 27 then hands
/// back the red and blue bytes swapped under an RGBA label. Drawing the lazily decoded picture into
/// a bitmap of our own reads it right, whatever layout the source has.
public enum AvatarBitmap {
  /// `image` as 8-bit premultiplied BGRA, in its own color space when that can be drawn into.
  public static func redrawn(_ image: CGImage) -> CGImage? {
    func context(_ space: CGColorSpace) -> CGContext? {
      CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
    let own = image.colorSpace.flatMap { $0.model == .rgb ? context($0) : nil }
    guard let context = own ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap(context) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
  }

  #if canImport(UIKit)
    /// The picture in `data`, already decoded, so showing it costs the main thread nothing.
    public static func picture(_ data: Data) -> UIImage? {
      guard let image = UIImage(data: data), let decoded = image.cgImage.flatMap(redrawn) else { return nil }
      return UIImage(cgImage: decoded, scale: image.scale, orientation: image.imageOrientation)
    }
  #endif
}
