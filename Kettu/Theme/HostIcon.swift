import KettuKit
import SwiftUI

/// The system a host runs, which its icon shows everywhere the host appears.
enum HostSystem {
  case macOS, linux, windows

  init?(_ system: String?) {
    guard let system, let hostOS = DevicePlatform.hostOS(system) else { return nil }
    switch hostOS {
    case .macOS: self = .macOS
    case .linux: self = .linux
    case .windows: self = .windows
    }
  }

  var name: String {
    switch self {
    case .macOS: "macOS"
    case .linux: "Linux"
    case .windows: "Windows"
    }
  }

  // Apple and Tux: Simple Icons, https://simpleicons.org (CC0); Tux keeps its outline with the
  // belly and eyes cut out, so it reads at 16 points like the Apple logo.
  fileprivate var path: CGPath {
    switch self {
    case .macOS: OSPaths.macOS
    case .linux: OSPaths.linux
    case .windows: OSPaths.windows
    }
  }

  /// The four squares fill their grid edge to edge, so they get more room to look the same size.
  fileprivate var padding: CGFloat { self == .windows ? 3.2 : 2.4 }
}

private enum OSPaths {
  static let macOS = SVGPath.parse(
    "M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"
  )
  static let linux = SVGPath.parse(
    "M12.504 0c-.155 0-.315.008-.48.021-4.226.333-3.105 4.807-3.17 6.298-.076 1.092-.3 1.953-1.05 3.02-.885 1.051-2.127 2.75-2.716 4.521-.278.832-.41 1.684-.287 2.489a.424.424 0 00-.11.135c-.26.268-.45.6-.663.839-.199.199-.485.267-.797.4-.313.136-.658.269-.864.68-.09.189-.136.394-.132.602 0 .199.027.4.055.536.058.399.116.728.04.97-.249.68-.28 1.145-.106 1.484.174.334.535.47.94.601.81.2 1.91.135 2.774.6.926.466 1.866.67 2.616.47.526-.116.97-.464 1.208-.946.587-.003 1.23-.269 2.26-.334.699-.058 1.574.267 2.577.2.025.134.063.198.114.333l.003.003c.391.778 1.113 1.132 1.884 1.071.771-.06 1.592-.536 2.257-1.306.631-.765 1.683-1.084 2.378-1.503.348-.199.629-.469.649-.853.023-.4-.2-.811-.714-1.376v-.097l-.003-.003c-.17-.2-.25-.535-.338-.926-.085-.401-.182-.786-.492-1.046h-.003c-.059-.054-.123-.067-.188-.135a.357.357 0 00-.19-.064c.431-1.278.264-2.55-.173-3.694-.533-1.41-1.465-2.638-2.175-3.483-.796-1.005-1.576-1.957-1.56-3.368.026-2.152.236-6.133-3.544-6.139zM8.1 15.6a3.9 5.4 0 1 1 7.8 0a3.9 5.4 0 1 1 -7.8 0zM9.55 6.1a0.95 1.1875 0 1 1 1.9 0a0.95 1.1875 0 1 1 -1.9 0zM12.55 6.1a0.95 1.1875 0 1 1 1.9 0a0.95 1.1875 0 1 1 -1.9 0z"
  )
  static let windows = SVGPath.parse("M0 0h11.4v11.4H0zM12.6 0H24v11.4H12.6zM0 12.6h11.4V24H0zM12.6 12.6H24V24H12.6z")
}

extension HostInfo.Kind {
  /// The kind of computer, for a host that did not say its system.
  var icon: ImageResource {
    switch self {
    case .laptop: .laptop
    case .desktop: .computer
    case .server: .server
    }
  }
}

/// A host's icon: its system's logo, or the kind of computer when the host did not say its system.
struct HostIcon: View {
  let info: HostInfo
  private let base: CGFloat
  @ScaledMetric private var scaled: CGFloat
  private var size: CGFloat { min(scaled, base * IconGrowth.largest) }

  init(_ info: HostInfo, size: CGFloat = 20, relativeTo style: Font.TextStyle = .body) {
    self.info = info
    base = size
    _scaled = ScaledMetric(wrappedValue: size, relativeTo: style)
  }

  var body: some View {
    Group {
      if let system = HostSystem(info.system) {
        let pad = system.padding
        // The holes in Tux are drawn over its body, so they are cut out by the even-odd rule.
        VectorShape(path: system.path, viewBox: CGRect(x: -pad, y: -pad, width: 24 + 2 * pad, height: 24 + 2 * pad))
          .fill(style: FillStyle(eoFill: true))
          .frame(width: size, height: size)
      } else {
        Image(icon: info.kind.icon).font(.system(size: size))
          .frame(width: size, height: size)
      }
    }
    .accessibilityHidden(true)
  }
}

/// Compact OS mark drawn from a raw platform string (e.g. `"darwin"`, `"win32"`, `"linux"`).
struct HostPlatformIcon: View {
  let platform: String?
  var size: CGFloat = 12

  var body: some View {
    Group {
      if let system = HostSystem(platform) {
        let pad = system.padding
        VectorShape(path: system.path, viewBox: CGRect(x: -pad, y: -pad, width: 24 + 2 * pad, height: 24 + 2 * pad))
          .fill(style: FillStyle(eoFill: true))
          .frame(width: size, height: size)
      } else {
        Image(icon: .laptop)
          .font(.system(size: size))
          .frame(width: size, height: size)
      }
    }
    .accessibilityHidden(true)
  }
}

extension UIImage {
  /// Renders an OS platform mark (macOS / Linux / Windows, or computer fallback) as a `UIImage`
  /// for inline chips and UIKit `NSTextAttachment` runs.
  static func hostPlatformMark(_ platform: String, size: CGFloat = 14, tint: UIColor? = nil) -> UIImage {
    guard let system = HostSystem(platform) else {
      let base = UIImage(resource: .computer)
      if let tint { return base.withTintColor(tint, renderingMode: .alwaysOriginal) }
      return base.withRenderingMode(.alwaysTemplate)
    }
    let pad = system.padding
    let box = CGRect(x: -pad, y: -pad, width: 24 + 2 * pad, height: 24 + 2 * pad)
    let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
      let path = VectorShape(path: system.path, viewBox: box).path(in: CGRect(x: 0, y: 0, width: size, height: size))
      if let tint { context.cgContext.setFillColor(tint.cgColor) }
      context.cgContext.addPath(path.cgPath)
      context.cgContext.fillPath(using: .evenOdd)
    }
    return image.withRenderingMode(tint == nil ? .alwaysTemplate : .alwaysOriginal)
  }
}

extension Image {
  /// A host's icon as a template image, for menus and labels the system draws; with `tint`, in
  /// that one color, for a system menu that would otherwise tint it with the accent.
  init(host info: HostInfo, size: CGFloat = 20, tint: UIColor? = nil) {
    self.init(hostSystem: HostSystem(info.system), fallback: info.kind.icon, size: size, tint: tint)
  }

  /// A platform OS mark rendered from a raw Node platform string (e.g. `"darwin"`, `"win32"`,
  /// `"linux"`), for inline computer chips in sent messages.
  init(hostPlatform platform: String, size: CGFloat = 14, tint: UIColor? = nil) {
    self.init(uiImage: UIImage.hostPlatformMark(platform, size: size, tint: tint))
  }

  private init(hostSystem system: HostSystem?, fallback: ImageResource, size: CGFloat, tint: UIColor?) {
    guard let system else {
      if let tint { self.init(icon: fallback, tint: tint) } else { self.init(icon: fallback) }
      return
    }
    let pad = system.padding
    let box = CGRect(x: -pad, y: -pad, width: 24 + 2 * pad, height: 24 + 2 * pad)
    let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
      let path = VectorShape(path: system.path, viewBox: box).path(in: CGRect(x: 0, y: 0, width: size, height: size))
      if let tint { context.cgContext.setFillColor(tint.cgColor) }
      context.cgContext.addPath(path.cgPath)
      context.cgContext.fillPath(using: .evenOdd)
    }
    self.init(uiImage: image.withRenderingMode(tint == nil ? .alwaysTemplate : .alwaysOriginal))
  }
}
