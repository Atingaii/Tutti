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

  private static let tab = SVGPath.parse(
    "M2.5 6.6A2.6 2.6 0 0 1 5.1 4h3.6c.7 0 1.4.3 1.9.8l.9.9c.2.2.5.3.8.3h6.1A2.6 2.6 0 0 1 21 8.6V12H2.5V6.6Z")
  private static let body = SVGPath.parse(
    "M2 11.6A2.6 2.6 0 0 1 4.6 9h14.8a2.6 2.6 0 0 1 2.6 2.6v4.8a3.6 3.6 0 0 1-3.6 3.6H5.6A3.6 3.6 0 0 1 2 16.4v-4.8Z")

  var body: some View {
    let box = CGRect(x: 0, y: 0, width: 24, height: 24)
    ZStack {
      VectorShape(path: Self.tab, viewBox: box).fill(Color(hex: 0x1A8CF0))
      VectorShape(path: Self.body, viewBox: box).fill(Color(hex: 0x45B6FF))
      if repo {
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

/// Renders a project's custom icon (built-in linear icon with optional preset color, or single
/// emoji) or falls back to the caller's default folder appearance when unconfigured.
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

  var body: some View {
    Group {
      switch icon {
      case nil:
        switch fallback {
        case .line(let tint):
          Image(icon: .folder)
            .font(.system(size: resolvedSize))
            .foregroundStyle(tint ?? Palette.iconInk)
        case .folder(let repo):
          ProjectFolderMark(size: resolvedSize, repo: repo)
        }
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
      }
    }
    .accessibilityHidden(true)
  }
}

extension Image {
  /// 生成供原生系统 `Menu` 使用的原色项目图标，覆盖默认双色文件夹（含可选 Git 分支标）、
  /// 自定义内置彩色图标、Emoji 与无项目虚线文件夹，避免被系统菜单压成单色模板。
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
    }
  }
}

/// 缓存光栅化后的项目菜单位图，避免每次展开原生菜单重复离屏渲染。
private enum ProjectMenuImageCache {
  private static var cache: [String: UIImage] = [:]
  private static let maxEntries = 128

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

  private static func render<Content: View>(key: String, @ViewBuilder content: () -> Content) -> UIImage? {
    if let existing = cache[key] { return existing }
    let renderer = ImageRenderer(content: content())
    renderer.scale = max(UITraitCollection.current.displayScale, 2)
    guard let image = renderer.uiImage, image.size.width > 0, image.size.height > 0 else { return nil }
    let original = image.withRenderingMode(.alwaysOriginal)
    if cache.count >= maxEntries { cache.removeAll(keepingCapacity: true) }
    cache[key] = original
    return original
  }
}
