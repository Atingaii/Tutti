import ImageIO
import KettuKit
import SwiftUI
import UIKit

/// Renders a theme package's image background and overlay for an applicable surface (`window`,
/// `sidebar`, `thread`, or `composer`), respecting Reduce Transparency, Reduce Motion, and
/// protected trust surfaces.
struct ThemeBackgroundLayer: View {
  let region: KettuThemeBackgroundRegion
  var fallbackRegion: KettuThemeBackgroundRegion? = nil

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.kettuProtectedSurface) private var protectedSurface
  @State private var themes = ThemeStore.shared

  var body: some View {
    let _ = themes.generation
    if !protectedSurface, !reduceTransparency,
      let resolved = activeBackground,
      let image = cachedImage(for: resolved)
    {
      GeometryReader { proxy in
        ZStack {
          imageView(image, fit: resolved.fit, position: resolved.position, size: proxy.size)
            .opacity(resolved.opacity)
            .blur(radius: resolved.blur)
            .clipped()

          if let overlay = resolved.overlay {
            Color(
              red: overlay.r,
              green: overlay.g,
              blue: overlay.b,
              opacity: overlay.a * resolved.overlayOpacity)
          }
        }
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }

  private var activeBackground: KettuResolvedBackground? {
    let mode: KettuThemeMode = colorScheme == .dark ? .dark : .light
    if let direct = themes.resolvedBackground(
      for: region, mode: mode, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion)
    {
      return direct
    }
    if let fallbackRegion {
      return themes.resolvedBackground(
        for: fallbackRegion, mode: mode, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion)
    }
    return nil
  }

  private func cachedImage(for background: KettuResolvedBackground) -> UIImage? {
    guard let url = themes.cachedAssetURL(for: background.assetPath) else { return nil }
    return ThemeBackgroundImageCache.shared.image(at: url, staticOnly: background.staticOnly)
  }

  @ViewBuilder
  private func imageView(_ image: UIImage, fit: KettuThemeBackgroundFit, position: String, size: CGSize) -> some View {
    let alignment = Self.alignment(from: position)
    switch fit {
    case .cover:
      Image(uiImage: image)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: size.width, height: size.height, alignment: alignment)
    case .contain:
      Image(uiImage: image)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: size.width, height: size.height, alignment: alignment)
    case .fill:
      Image(uiImage: image)
        .resizable()
        .frame(width: size.width, height: size.height, alignment: alignment)
    case .tile:
      Image(uiImage: image)
        .resizable(resizingMode: .tile)
        .frame(width: size.width, height: size.height, alignment: alignment)
    }
  }

  private static func alignment(from position: String) -> Alignment {
    switch position.lowercased() {
    case "top": .top
    case "bottom": .bottom
    case "left": .leading
    case "right": .trailing
    case "top left", "left top": .topLeading
    case "top right", "right top": .topTrailing
    case "bottom left", "left bottom": .bottomLeading
    case "bottom right", "right bottom": .bottomTrailing
    default: .center
    }
  }
}

/// Lightweight in-memory image cache for decoded theme background files.
@MainActor
final class ThemeBackgroundImageCache {
  static let shared = ThemeBackgroundImageCache()

  private let cache = NSCache<NSString, UIImage>()

  private init() {
    cache.countLimit = 8
  }

  func image(at url: URL, staticOnly: Bool) -> UIImage? {
    let key = "\(url.path)|\(staticOnly)" as NSString
    if let cached = cache.object(forKey: key) { return cached }
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let decoded: UIImage?
    if staticOnly,
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
    {
      decoded = UIImage(cgImage: cgImage)
    } else {
      decoded = UIImage(contentsOfFile: url.path)
    }
    if let decoded {
      cache.setObject(decoded, forKey: key)
    }
    return decoded
  }

  func clear() {
    cache.removeAllObjects()
  }
}
