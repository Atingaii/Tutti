import KettuKit
import SwiftUI

// What the panel's pages share: the page's ground and title, flat tabs, a file's mark, and the
// page that has nothing to show.

extension View {
  /// A panel page's chrome: the list ground, and an inline title over a quiet line.
  func panelPage(_ title: Text, subtitle: String?, gradient: Bool = true) -> some View {
    Group {
      if gradient { listGround() } else { background(Palette.app) }
    }
    .kettuNavigationTitle(title, subtitle: subtitle)
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// A flat tab: the chosen one in ink over a short rule, the others gray.
struct PanelTab: View {
  let name: String
  var note: String?
  /// A dot before the name, such as green while a command runs.
  var dot: Color?
  var on = false

  var body: some View {
    HStack(spacing: 6) {
      if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
      Text(verbatim: name).font(.system(size: 15, weight: on ? .medium : .regular)).fixedSize()
      if let note { Text(verbatim: note).font(.footnote).foregroundStyle(.tertiary).fixedSize() }
    }
    .foregroundStyle(on ? AnyShapeStyle(Palette.ink) : AnyShapeStyle(.secondary))
    .frame(height: 36)
    .overlay(alignment: .bottom) {
      if on { Capsule().fill(Palette.ink).frame(height: 2) }
    }
    .contentShape(Rectangle())
  }
}

/// The row of flat tabs under a page's bar, on a hairline, with what stays at its end.
struct PanelTabBar<Tabs: View, Trail: View>: View {
  @ViewBuilder var tabs: Tabs
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 0) {
      ScrollView(.horizontal) {
        HStack(spacing: 22) { tabs }
          .padding(.leading, 20)
          .padding(.trailing, 12)
      }
      .scrollIndicators(.hidden)
      trail
    }
    .frame(height: 36)
    .padding(.trailing, 10)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }
}

/// A file's type as a small mark.
struct FileMark: View {
  let name: String

  private static let typeScript = Color(light: 0x3178C6, dark: 0x6CA8EE)
  private static let javaScript = Color(light: 0xA88400, dark: 0xE5C453)
  private static let swift = Color(light: 0xE8562E, dark: 0xFF7A52)
  private static let python = Color(light: 0x3572A5, dark: 0x6FA3D6)
  private static let go = Color(light: 0x0089AD, dark: 0x4CC6E6)
  private static let rust = Color(light: 0xA9542F, dark: 0xE08A62)

  var body: some View {
    Group {
      switch name.split(separator: ".").last.map { $0.lowercased() } ?? "" {
      case "ts", "tsx", "mts", "cts": letters("TS", Self.typeScript)
      case "js", "jsx", "mjs", "cjs": letters("JS", Self.javaScript)
      case "swift": Image(systemName: "swift").foregroundStyle(Self.swift)
      case "py": letters("PY", Self.python)
      case "go": letters("GO", Self.go)
      case "rs": letters("RS", Self.rust)
      case "json", "jsonc": Image(icon: .code).foregroundStyle(Palette.warning)
      case "sh", "bash", "zsh", "fish": Image(icon: .terminal).foregroundStyle(.secondary)
      case "html", "htm", "css", "scss", "xml", "plist":
        Image(icon: .code)
          .foregroundStyle(.secondary)
      case "md", "mdx", "txt": Image(icon: .doc).foregroundStyle(.secondary)
      case "yaml", "yml", "toml": Image(icon: .settings).foregroundStyle(.secondary)
      case "gitignore", "npmignore", "dockerignore": Image(icon: .eyeOff).foregroundStyle(.secondary)
      case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": Image(icon: .image).foregroundStyle(.secondary)
      default: Image(icon: .file).foregroundStyle(.secondary)
      }
    }
    .font(Typography.icon(13))
    .frame(width: 18)
    .accessibilityHidden(true)
  }

  private func letters(_ text: String, _ color: Color) -> some View {
    Text(verbatim: text).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(color)
  }
}

/// A panel page with nothing to show: an icon, a title, a plain sentence, and what to do about it.
struct PanelEmpty<Actions: View>: View {
  let icon: ImageResource
  let title: Text
  let detail: Text
  @ViewBuilder var actions: Actions

  init(icon: ImageResource, title: Text, detail: Text, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
    self.icon = icon
    self.title = title
    self.detail = detail
    self.actions = actions()
  }

  var body: some View {
    VStack(spacing: 6) {
      Image(icon: icon)
        .font(Typography.icon(30))
        .foregroundStyle(.secondary)
        .padding(.bottom, 6)
        .accessibilityHidden(true)
      title.font(.headline).foregroundStyle(Palette.ink)
      detail.font(.subheadline).foregroundStyle(.secondary)
      actions
        .buttonStyle(.secondary(.small))
        .padding(.top, 8)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 36)
    .padding(.top, 70)
    .frame(maxWidth: .infinity)
  }
}

/// A row of a dense list while it is pressed, or selected.
struct PanelRowStyle: ButtonStyle {
  var selected = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(Rectangle())
      .background(configuration.isPressed || selected ? Palette.selected : .clear)
  }
}
