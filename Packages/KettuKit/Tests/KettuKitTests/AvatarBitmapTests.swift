import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import KettuKit

struct AvatarBitmapTests {
  private static let rgba = CGImageAlphaInfo.premultipliedLast.rawValue
  private static let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

  /// A pink square, which turns violet when red and blue change places.
  private static let pink: [Double] = [248.0 / 255, 171.0 / 255, 167.0 / 255, 1]

  @Test(arguments: [
    (CGColorSpace.sRGB as String, 8, rgba),
    (CGColorSpace.sRGB as String, 8, bgra),
    (CGColorSpace.sRGB as String, 8, CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
    (CGColorSpace.sRGB as String, 16, rgba | CGBitmapInfo.byteOrder16Little.rawValue),
    (CGColorSpace.displayP3 as String, 8, bgra),
  ])
  func writtenColorsStayTheSame(space: String, bits: Int, info: UInt32) throws {
    let space = try #require(CGColorSpace(name: space as CFString))
    let context = try #require(
      CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info))
    context.setFillColor(try #require(CGColor(colorSpace: space, components: Self.pink.map { CGFloat($0) })))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let source = try #require(context.makeImage())

    let written = try written(try #require(AvatarBitmap.redrawn(source)))

    try expectSame(written, source)
  }

  #if canImport(UIKit)
    /// Two frames of pink, orange, blue and white blocks; iOS 27 decodes it with red and blue
    /// swapped when asked to prepare it for display.
    private static let animated =
      "UklGRg4BAABXRUJQVlA4WAoAAAASAAAAfwEAfwEAQU5JTQYAAAD/////AABBTk1GkAAAAAAAAAAAAH8BAH8BACwBAAJWUDhMdwAAAC9/wV8AJ0CYbeQPNYNxDOB+Z6IgbQNmR8/8mxuFMNsId5ojmMkJ3Gv+47xXzBoGMGgkSdFZWAtr4Sycf1/0DBXR/wmI5efy+Y//frfUziPVzvzHf/zHf1dHRJTl5/D8x39/Ytrw/Md/orFO/uM/oRg/l89//CdoAEFOTUZKAAAASAAAZAAAYwAAOwAALAEAAFZQOEwyAAAAL2PADhAXIBBIUt2fYBOBbHKe/PmaWDCZP2YYXfMf8K+ATNomJmtyendE9D8CAADswgE="

    @Test func animatedWebPKeepsItsColors() throws {
      let data = try #require(Data(base64Encoded: Self.animated))

      let picture = try #require(AvatarBitmap.picture(data)?.cgImage)

      let pixel = try pixel(try written(picture), x: 0.9, y: 0.9)
      #expect(zip(pixel, [248, 171, 167, 255]).allSatisfy { abs($0 - $1) <= 2 }, "read \(pixel)")
    }
  #endif

  /// Through a PNG file and back, as a face is stored.
  private func written(_ image: CGImage) throws -> CGImage {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    let reader = try #require(CGImageSourceCreateWithData(data, nil))
    return try #require(CGImageSourceCreateImageAtIndex(reader, 0, nil))
  }

  /// The sRGB color at a point given as parts of the picture's size.
  private func pixel(_ image: CGImage, x: Double, y: Double) throws -> [Int] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    try bytes.withUnsafeMutableBytes { buffer in
      let context = try #require(
        CGContext(
          data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
          bytesPerRow: image.width * 4, space: srgb,
          bitmapInfo: Self.rgba))
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    let index = (Int(y * Double(image.height)) * image.width + Int(x * Double(image.width))) * 4
    return (0..<4).map { Int(bytes[index + $0]) }
  }

  private func expectSame(_ a: CGImage, _ b: CGImage) throws {
    let (a, b) = (try pixel(a, x: 0.5, y: 0.5), try pixel(b, x: 0.5, y: 0.5))
    #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 1 }, "wrote \(a), source \(b)")
  }
}
