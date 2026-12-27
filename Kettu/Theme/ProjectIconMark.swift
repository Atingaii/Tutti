import KettuKit
import SwiftUI
import UIKit

extension ProjectIconColor {
  /// Theme-adapted preset color matching the desktop `--project-icon-*` tokens.
  var paletteColor: Color {
    switch self {
    case .red: Palette.projectIconRed
    case .orange: Palette.projectIconOrange
    case .yellow: Palette.projectIconYellow
    case .green: Palette.projectIconGreen
    case .blue: Palette.projectIconBlue
    case .purple: Palette.projectIconPurple
    case .pink: Palette.projectIconPink
    case .slate: Palette.projectIconSlate
    }
  }

  /// Localized accessible name for the preset swatch.
  nonisolated var localizedName: String {
    switch self {
    case .red: String(localized: "Red")
    case .orange: String(localized: "Orange")
    case .yellow: String(localized: "Yellow")
    case .green: String(localized: "Green")
    case .blue: String(localized: "Blue")
    case .purple: String(localized: "Purple")
    case .pink: String(localized: "Pink")
    case .slate: String(localized: "Slate")
    }
  }
}

extension ProjectIconName {
  /// Custom SF Symbol resource generated from Hugeicons for this built-in project icon.
  var imageResource: ImageResource {
    switch self {
    case .folder: .folder
    case .code: .code
    case .terminal: .terminal
    case .gitBranch: .branch
    case .bug: .bug
    case .wrench: .wrench
    case .settings: .settings
    case .globe: .globe
    case .server: .serverStack
    case .database: .databaseCylinder
    case .cloud: .cloud
    case .cpu: .cpu
    case .smartphone: .phone
    case .laptop: .laptop
    case .sparkles: .sparkles
    case .brain: .brain
    case .robot: .robotic
    case .flask: .flask
    case .rocket: .rocket
    case .bolt: .bolt
    case .palette: .paint
    case .layers: .layers
    case .cube: .cube
    case .package: .package
    case .file: .file
    case .book: .bookOpen
    case .notebook: .notebook
    case .briefcase: .briefcase
    case .chart: .chartLine
    case .shield: .shield
    case .lock: .padlock
    case .compass: .compass
    case .home: .home
    case .star: .star
    case .heart: .heart
    case .flame: .flame
    case .bulb: .bulb
    case .coffee: .coffee
    case .gamepad: .gamepad
    case .music: .music
    case .camera: .camera
    case .bookmark: .bookmark
    }
  }

  /// Localized accessible name for the built-in icon.
  nonisolated var localizedName: String {
    switch self {
    case .folder: String(localized: "Folder")
    case .code: String(localized: "Source code")
    case .terminal: String(localized: "Terminal")
    case .gitBranch: String(localized: "Git branch")
    case .bug: String(localized: "Bug")
    case .wrench: String(localized: "Tools")
    case .settings: String(localized: "Settings")
    case .globe: String(localized: "Web")
    case .server: String(localized: "Server")
    case .database: String(localized: "Database")
    case .cloud: String(localized: "Cloud")
    case .cpu: String(localized: "CPU")
    case .smartphone: String(localized: "Mobile")
    case .laptop: String(localized: "Desktop")
    case .sparkles: String(localized: "AI")
    case .brain: String(localized: "Brain")
    case .robot: String(localized: "Robot")
    case .flask: String(localized: "Lab")
    case .rocket: String(localized: "Rocket")
    case .bolt: String(localized: "Bolt")
    case .palette: String(localized: "Design")
    case .layers: String(localized: "Layers")
    case .cube: String(localized: "Module")
    case .package: String(localized: "Package")
    case .file: String(localized: "Document")
    case .book: String(localized: "Book")
    case .notebook: String(localized: "Notes")
    case .briefcase: String(localized: "Work")
    case .chart: String(localized: "Analytics")
    case .shield: String(localized: "Security")
    case .lock: String(localized: "Private")
    case .compass: String(localized: "Explore")
    case .home: String(localized: "Home")
    case .star: String(localized: "Favorite")
    case .heart: String(localized: "Heart")
    case .flame: String(localized: "Flame")
    case .bulb: String(localized: "Idea")
    case .coffee: String(localized: "Coffee")
    case .gamepad: String(localized: "Game")
    case .music: String(localized: "Music")
    case .camera: String(localized: "Media")
    case .bookmark: String(localized: "Bookmark")
    }
  }
}

/// A project's default folder in the system's two blues, as the tray and project headers draw it.
struct ProjectFolderMark: View {
  var size: CGFloat = 16
  /// A Git repository's folder carries a white branch, as in the desktop's folder browser.
  var repo = false
  /// One color for both blues, the tab fainter, where a surface has no colors.
  var tint: Color?

  private static let tab = SVGPath.parse(
    "M2.5 6.6A2.6 2.6 0 0 1 5.1 4h3.6c.7 0 1.4.3 1.9.8l.9.9c.2.2.5.3.8.3h6.1A2.6 2.6 0 0 1 21 8.6V12H2.5V6.6Z")
  private static let body = SVGPath.parse(
    "M2 11.6A2.6 2.6 0 0 1 4.6 9h14.8a2.6 2.6 0 0 1 2.6 2.6v4.8a3.6 3.6 0 0 1-3.6 3.6H5.6A3.6 3.6 0 0 1 2 16.4v-4.8Z")

  var body: some View {
    let box = CGRect(x: 0, y: 0, width: 24, height: 24)
    ZStack {
      VectorShape(path: Self.tab, viewBox: box).fill(tint?.opacity(0.65) ?? Color(hex: 0x1A8CF0))
      VectorShape(path: Self.body, viewBox: box).fill(tint ?? Color(hex: 0x45B6FF))
      if repo, tint == nil {
        Image(icon: .branch)
          .font(.system(size: size * 0.5))
          .foregroundStyle(.white)
          .offset(y: size * 0.12)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// 无项目会话使用的虚线文件夹轮廓图标，支持按需指定尺寸（默认 18pt）。
/// 放在 `ProjectIconMark.swift` 内，确保主 App 与 `KettuShare` 扩展均可复用。
struct DashedFolder: View {
  var size: CGFloat = 18

  private static let outline = SVGPath.parse(
    "M8 7H16.75C18.8567 7 19.91 7 20.6667 7.50559C20.9943 7.72447 21.2755 8.00572 21.4944 8.33329C22 9.08996 22 10.1433 22 12.25C22 15.7612 22 17.5167 21.1573 18.7779C20.7926 19.3238 20.3238 19.7926 19.7779 20.1573C18.5167 21 16.7612 21 13.25 21H12C7.28595 21 4.92893 21 3.46447 19.5355C2 18.0711 2 15.714 2 11V7.94427C2 6.1278 2 5.21956 2.38032 4.53806C2.65142 4.05227 3.05227 3.65142 3.53806 3.38032C4.21956 3 5.1278 3 6.94427 3C8.10802 3 8.6899 3 9.19926 3.19101C10.3622 3.62712 10.8418 4.68358 11.3666 5.73313L12 7"
  )

  var body: some View {
    VectorShape(path: Self.outline, viewBox: CGRect(x: 0, y: 0, width: 24, height: 24))
      .stroke(Palette.iconInk, style: StrokeStyle(lineWidth: 1.15, lineCap: .round, dash: [2, 2]))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// Renders a project's custom icon (built-in linear icon with optional preset color, single
/// emoji, or cached custom image) or falls back to the caller's default folder appearance when
/// unconfigured or unreadable.
struct ProjectIconMark: View {
  enum Fallback {
    /// Linear folder symbol tinted with `color` (defaults to `Palette.iconInk` when `nil`).
    case line(Color? = nil)
    /// Two-tone blue folder mark, with an optional Git branch emblem.
    case folder(repo: Bool = false)
  }

  let icon: ProjectIcon?
  private let baseSize: CGFloat
  let fallback: Fallback
  /// Tint used for a custom built-in icon when no preset color is chosen.
  let defaultIconTint: Color
  let dynamicType: Bool
  @ScaledMetric private var scaledSize: CGFloat
  @State private var loadedSvg: (key: String, image: UIImage)?

  init(
    icon: ProjectIcon?,
    size: CGFloat = 18,
    fallback: Fallback = .line(),
    defaultIconTint: Color = Palette.iconInk,
    dynamicType: Bool = true,
    relativeTo textStyle: Font.TextStyle = .body
  ) {
    self.icon = icon
    self.baseSize = size
    self.fallback = fallback
    self.defaultIconTint = defaultIconTint
    self.dynamicType = dynamicType
    _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
  }

  private var resolvedSize: CGFloat {
    dynamicType ? min(scaledSize, baseSize * IconGrowth.largest) : baseSize
  }

  static func imageCornerRadius(for size: CGFloat) -> CGFloat {
    size <= 16 ? 4 : max(4, (size * 0.25).rounded())
  }

  private var svgLoadTaskId: String? {
    guard case .image(let value, let dataUrl?) = icon,
      dataUrl.hasPrefix("data:image/svg+xml;base64,")
    else { return nil }
    return ProjectIconImageCache.taskIdentifier(value: value, dataUrl: dataUrl)
  }

  @ViewBuilder private var fallbackView: some View {
    switch fallback {
    case .line(let tint):
      Image(icon: .folder)
        .font(.system(size: resolvedSize))
        .foregroundStyle(tint ?? Palette.iconInk)
    case .folder(let repo):
      ProjectFolderMark(size: resolvedSize, repo: repo)
    }
  }

  private func resolvedCustomImage(value: String, dataUrl: String?) -> UIImage? {
    guard let dataUrl else { return nil }
    if let cached = ProjectIconImageCache.cachedOrDecodeRaster(value: value, dataUrl: dataUrl) {
      return cached
    }
    if let loadedSvg,
      loadedSvg.key == ProjectIconImageCache.taskIdentifier(value: value, dataUrl: dataUrl)
    {
      return loadedSvg.image
    }
    return nil
  }

  var body: some View {
    Group {
      switch icon {
      case nil:
        fallbackView
      case .icon(let name, let color):
        Image(icon: name.imageResource)
          .font(.system(size: resolvedSize))
          .foregroundStyle(color?.paletteColor ?? defaultIconTint)
      case .emoji(let emoji):
        Text(verbatim: emoji)
          .font(.system(size: max(10, resolvedSize * 0.84)))
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .frame(width: resolvedSize, height: resolvedSize)
      case .image(let value, let dataUrl):
        if let image = resolvedCustomImage(value: value, dataUrl: dataUrl) {
          let radius = Self.imageCornerRadius(for: resolvedSize)
          Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: resolvedSize, height: resolvedSize)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
          fallbackView
        }
      }
    }
    .task(id: svgLoadTaskId) {
      guard let key = svgLoadTaskId,
        case .image(let value, let dataUrl?) = icon
      else { return }
      if let cached = ProjectIconImageCache.cachedImage(value: value, dataUrl: dataUrl) {
        if loadedSvg?.key != key {
          loadedSvg = (key, cached)
        }
        return
      }
      if let image = await ProjectIconImageCache.loadSvgImage(value: value, dataUrl: dataUrl),
        !Task.isCancelled
      {
        loadedSvg = (key, image)
      }
    }
    .accessibilityHidden(true)
  }
}

extension Image {
  /// Generates an original-color project icon bitmap for native system `Menu` items, covering
  /// the default two-tone folder (with optional Git branch emblem), custom built-in icons, emojis,
  /// cached custom images, and the dashed no-project folder so iOS does not flatten them into
  /// monochrome templates.
  init(
    projectIcon icon: ProjectIcon?,
    repo: Bool = false,
    dashed: Bool = false,
    size: CGFloat = 18,
    colorScheme: ColorScheme
  ) {
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let fallbackTint = UIColor(Palette.iconInk).resolvedColor(with: traits)
    if dashed {
      if let rendered = ProjectMenuImageCache.dashed(size: size, colorScheme: colorScheme) {
        self.init(uiImage: rendered)
      } else {
        self.init(icon: .dashed, tint: fallbackTint)
      }
      return
    }
    switch icon {
    case nil:
      if let rendered = ProjectMenuImageCache.folder(repo: repo, size: size) {
        self.init(uiImage: rendered)
      } else {
        self.init(icon: .folder, tint: fallbackTint)
      }
    case .icon(let name, let color):
      let tint = UIColor(color?.paletteColor ?? Palette.iconInk).resolvedColor(with: traits)
      self.init(icon: name.imageResource, tint: tint)
    case .emoji(let emoji):
      if let rendered = ProjectMenuImageCache.emoji(emoji, size: size) {
        self.init(uiImage: rendered)
      } else {
        self.init(icon: .folder, tint: fallbackTint)
      }
    case .image(let value, let dataUrl):
      if let dataUrl,
        let rendered = ProjectIconImageCache.menuImage(value: value, dataUrl: dataUrl, size: size)
      {
        self.init(uiImage: rendered)
      } else if let rendered = ProjectMenuImageCache.folder(repo: repo, size: size) {
        self.init(uiImage: rendered)
      } else {
        self.init(icon: .folder, tint: fallbackTint)
      }
    }
  }
}

/// Bounded in-memory cache and decoder for custom `kind: "image"` project icons (PNG, WebP, and
/// off-screen rasterized SVG), shared by the main app and the Share extension.
@MainActor
enum ProjectIconImageCache {
  private struct Entry {
    let dataUrl: String
    /// `nil` records a deterministic decode failure (invalid payload, magic bytes, or bounds).
    let image: UIImage?
  }

  private static var entries: [String: Entry] = [:]
  private static var order: [String] = []
  private static var inFlightSvgTasks: [String: Task<UIImage?, Never>] = [:]
  private static var svgRasterizer: (@MainActor (String) async -> UIImage?)?
  private static let maxEntries = 128

  /// Registers the app's off-screen SVG rasterizer (e.g. `BlockRenderer.shared.renderSvg`).
  /// Extensions without a WebKit rasterizer leave this unset and safely fall back to folder icons.
  static func registerSvgRasterizer(_ rasterizer: @escaping @MainActor (String) async -> UIImage?) {
    svgRasterizer = rasterizer
  }

  /// Releases cached project icon bitmaps and menu thumbnails on memory warnings.
  static func trimMemory() {
    entries.removeAll(keepingCapacity: false)
    order.removeAll(keepingCapacity: false)
    ProjectMenuImageCache.trimMemory()
  }

  static func lookupKey(value: String, dataUrl: String) -> String {
    if !value.isEmpty { return value }
    return "inline:\(dataUrl.utf8.count):\(dataUrl.prefix(48)):\(dataUrl.suffix(24))"
  }

  static func taskIdentifier(value: String, dataUrl: String) -> String {
    "\(lookupKey(value: value, dataUrl: dataUrl))#\(dataUrl.utf8.count)#\(dataUrl.suffix(16))"
  }

  /// Returns an already cached decoded/rasterized image without triggering new decoding.
  static func cachedImage(value: String, dataUrl: String) -> UIImage? {
    let key = lookupKey(value: value, dataUrl: dataUrl)
    guard let entry = entries[key], entry.dataUrl == dataUrl else { return nil }
    return entry.image
  }

  /// Returns a cached image for any format, or synchronously decodes and caches bounded PNG/WebP
  /// payloads (`<= 32 KiB`, `<= 64px`). Uncached SVG payloads return `nil` for async rasterization.
  static func cachedOrDecodeRaster(value: String, dataUrl: String) -> UIImage? {
    let key = lookupKey(value: value, dataUrl: dataUrl)
    if let entry = entries[key], entry.dataUrl == dataUrl {
      return entry.image
    }
    if dataUrl.hasPrefix("data:image/svg+xml;base64,") {
      return nil
    }
    guard let payload = ProjectIconImagePayload.decode(dataUrl: dataUrl),
      !payload.isSVG,
      let decoded = UIImage(data: payload.data),
      let cgImage = decoded.cgImage,
      cgImage.width > 0,
      cgImage.height > 0,
      cgImage.width <= ProjectIcon.imageMaxPixels,
      cgImage.height <= ProjectIcon.imageMaxPixels
    else {
      store(key: key, dataUrl: dataUrl, image: nil)
      return nil
    }
    store(key: key, dataUrl: dataUrl, image: decoded)
    return decoded
  }

  /// Rasterizes and caches a validated SVG project icon via the registered off-screen rasterizer,
  /// deduplicating concurrent requests for the same icon.
  static func loadSvgImage(value: String, dataUrl: String) async -> UIImage? {
    let key = lookupKey(value: value, dataUrl: dataUrl)
    if let entry = entries[key], entry.dataUrl == dataUrl {
      return entry.image
    }
    guard let payload = ProjectIconImagePayload.decode(dataUrl: dataUrl),
      let svgMarkup = payload.svgMarkup
    else {
      store(key: key, dataUrl: dataUrl, image: nil)
      return nil
    }
    guard let rasterizer = svgRasterizer else { return nil }
    let taskKey = taskIdentifier(value: value, dataUrl: dataUrl)
    if let existingTask = inFlightSvgTasks[taskKey] {
      return await existingTask.value
    }
    let task = Task<UIImage?, Never> {
      await rasterizer(svgMarkup)
    }
    inFlightSvgTasks[taskKey] = task
    let image = await task.value
    inFlightSvgTasks.removeValue(forKey: taskKey)
    if let image {
      store(key: key, dataUrl: dataUrl, image: image)
    }
    return image
  }

  /// Returns an original-color rounded menu bitmap for a custom image icon when available in the
  /// synchronous cache (PNG/WebP decoded on demand; SVG once rasterized).
  static func menuImage(value: String, dataUrl: String, size: CGFloat) -> UIImage? {
    guard let decoded = cachedOrDecodeRaster(value: value, dataUrl: dataUrl) else { return nil }
    let menuKey = taskIdentifier(value: value, dataUrl: dataUrl)
    return ProjectMenuImageCache.customImage(decoded, cacheKey: menuKey, size: size)
  }

  private static func store(key: String, dataUrl: String, image: UIImage?) {
    if entries[key] != nil {
      order.removeAll { $0 == key }
    } else if entries.count >= maxEntries, let oldest = order.first {
      order.removeFirst()
      entries.removeValue(forKey: oldest)
    }
    entries[key] = Entry(dataUrl: dataUrl, image: image)
    order.append(key)
  }
}

/// Caches rasterized project menu bitmaps so opening native menus avoids redundant off-screen draws.
private enum ProjectMenuImageCache {
  private static var cache: [String: UIImage] = [:]
  private static var order: [String] = []
  private static let maxEntries = 128

  static func trimMemory() {
    cache.removeAll(keepingCapacity: false)
    order.removeAll(keepingCapacity: false)
  }

  static func folder(repo: Bool, size: CGFloat) -> UIImage? {
    render(key: "folder:\(repo):\(size)") {
      ProjectFolderMark(size: size, repo: repo)
    }
  }

  static func dashed(size: CGFloat, colorScheme: ColorScheme) -> UIImage? {
    let dark = colorScheme == .dark
    return render(key: "dashed:\(dark):\(size)") {
      DashedFolder(size: size).environment(\.colorScheme, colorScheme)
    }
  }

  static func emoji(_ emoji: String, size: CGFloat) -> UIImage? {
    render(key: "emoji:\(emoji):\(size)") {
      Text(verbatim: emoji)
        .font(.system(size: max(10, size * 0.84)))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: size, height: size)
    }
  }

  static func customImage(_ image: UIImage, cacheKey: String, size: CGFloat) -> UIImage? {
    let key = "image:\(cacheKey):\(size)"
    if let existing = cache[key] { return existing }
    let sourceSize = image.size
    guard size > 0, sourceSize.width > 0, sourceSize.height > 0 else { return nil }
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = max(UITraitCollection.current.displayScale, 2)
    format.opaque = false
    let canvasSize = CGSize(width: size, height: size)
    let radius = ProjectIconMark.imageCornerRadius(for: size)
    let scale = min(size / sourceSize.width, size / sourceSize.height)
    let drawWidth = sourceSize.width * scale
    let drawHeight = sourceSize.height * scale
    let drawRect = CGRect(
      x: (size - drawWidth) / 2,
      y: (size - drawHeight) / 2,
      width: drawWidth,
      height: drawHeight
    )
    let rendered = UIGraphicsImageRenderer(size: canvasSize, format: format).image { _ in
      UIBezierPath(roundedRect: CGRect(origin: .zero, size: canvasSize), cornerRadius: radius).addClip()
      image.draw(in: drawRect)
    }
    let original = rendered.withRenderingMode(.alwaysOriginal)
    store(key: key, image: original)
    return original
  }

  private static func render<Content: View>(key: String, @ViewBuilder content: () -> Content) -> UIImage? {
    if let existing = cache[key] { return existing }
    let renderer = ImageRenderer(content: content())
    renderer.scale = max(UITraitCollection.current.displayScale, 2)
    guard let image = renderer.uiImage, image.size.width > 0, image.size.height > 0 else { return nil }
    let original = image.withRenderingMode(.alwaysOriginal)
    store(key: key, image: original)
    return original
  }

  private static func store(key: String, image: UIImage) {
    if cache[key] != nil {
      order.removeAll { $0 == key }
    } else if cache.count >= maxEntries, let oldest = order.first {
      order.removeFirst()
      cache.removeValue(forKey: oldest)
    }
    cache[key] = image
    order.append(key)
  }
}
