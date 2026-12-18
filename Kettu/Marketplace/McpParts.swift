import KettuKit
import SwiftUI

// What the MCP servers tab and a server's page are drawn with: a library row (`.srv`), its state
// with a dot (`.st`), the small tags (`.htag`), the gray line at a group's end (`.gline`) and a
// file's path.

/// A check's state with its dot (`.st`): green when connected, amber for a sign-in, red with the
/// reason when it failed, a hollow dot when idle, a spinner while it checks.
struct McpStateLabel: View {
  let check: McpCheck?
  let spec: McpSpec
  var dot = true

  private var tone: Color? {
    switch check {
    case .connected?: Palette.success
    case .needsSignIn?: Palette.warning
    case .error?: Palette.danger
    default: nil
    }
  }

  var body: some View {
    HStack(spacing: 5) {
      if dot {
        if check == .checking {
          DotMatrix(phase: .chase, size: 12, tint: Palette.ink3)
        } else if let tone {
          Circle().fill(tone).frame(width: 7, height: 7)
        } else {
          Circle().strokeBorder(Palette.faint, lineWidth: 1.4).frame(width: 7, height: 7)
        }
      }
      Text(verbatim: McpWords.state(check, spec: spec)).lineLimit(1)
    }
    .foregroundStyle(tone ?? Palette.ink3)
    .layoutPriority(1)
  }
}

/// A small tag on its tint (`.htag`): amber for what needs the user, blue, red, green or gray.
struct McpTag: View {
  let text: Text
  var tone: Tone? = .warn

  var body: some View {
    text
      .font(Typography.scaled(12, .medium, relativeTo: .caption))
      .lineLimit(1)
      .foregroundStyle(tone?.ink ?? Palette.ink2)
      .padding(.horizontal, 7)
      .frame(minHeight: 20)
      .background(tone?.tint ?? Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}

/// What a tool does, as the host tags it from a trusted source: Read-only, Changes things or
/// Deletes, the last in red.
struct McpToolTag: View {
  let tag: String

  var body: some View {
    McpTag(text: words, tone: tag == "deletes" ? .bad : nil)
  }

  private var words: Text {
    switch tag {
    case "read-only": Text("Read-only")
    case "deletes": Text("Deletes")
    default: Text("Changes things")
    }
  }
}

/// One line of a row's facts (`.srv-l`), its parts between faint dots.
struct McpFacts: View {
  let parts: [AnyView]

  init(_ parts: [AnyView]) { self.parts = parts }

  var body: some View {
    HStack(spacing: 5) {
      ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
        if index > 0 { Text(verbatim: "·").foregroundStyle(Palette.faint) }
        // The first part, a state with its reason, keeps its words before the rest.
        part.layoutPriority(index == 0 ? 1 : 0)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
  }
}

/// The marks of the agents a server goes to, 13 points, close together.
struct McpAgentMarks: View {
  let ids: [String]
  var size: CGFloat = 13

  var body: some View {
    HStack(spacing: 4) {
      ForEach(ids.prefix(5), id: \.self) { AgentMark($0, size: size) }
      if ids.count > 5 { Text(verbatim: "+\(ids.count - 5)") }
    }
    .accessibilityHidden(true)
  }
}

/// A library or a terminal row (`.srv`): the 40-point tile, the name, lines of facts, the buttons
/// a row needs under them, and its end centred.
struct McpRow<Lines: View, Actions: View, Trailing: View>: View {
  var tile: AnyView?
  let name: Text
  var newDot = false
  var dim = false
  @ViewBuilder var lines: Lines
  @ViewBuilder var actions: Actions
  @ViewBuilder var trailing: Trailing

  var body: some View {
    // The buttons line runs under the switch too, so only the lines above it center the switch.
    VStack(alignment: .mcpText, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        if let tile { tile.padding(.top, 3).opacity(dim ? 0.45 : 1) }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            name.font(Typography.scaled(15.5, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
              .lineLimit(1)
            if newDot {
              Circle().fill(Palette.control).frame(width: 7, height: 7)
                .accessibilityLabel(Text("New"))
            }
          }
          lines
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        .opacity(dim ? 0.45 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .alignmentGuide(.mcpText) { $0[.leading] }
        HStack(spacing: 6) { trailing }
          .frame(maxHeight: .infinity, alignment: .center)
      }
      Group(subviews: actions) { views in
        if !views.isEmpty {
          HStack(spacing: 9) { views }
            .padding(.top, 8)
            .opacity(dim ? 0.45 : 1)
            .alignmentGuide(.mcpText) { $0[.leading] }
        }
      }
    }
    .contentShape(Rectangle())
  }
}

extension HorizontalAlignment {
  /// The leading edge of a row's name and lines, which its buttons line starts at.
  fileprivate enum McpText: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.leading] }
  }
  fileprivate static let mcpText = HorizontalAlignment(McpText.self)
}

extension McpRow where Actions == EmptyView {
  init(
    tile: AnyView?, name: Text, newDot: Bool = false, dim: Bool = false, @ViewBuilder lines: () -> Lines,
    @ViewBuilder trailing: () -> Trailing
  ) {
    self.init(
      tile: tile, name: name, newDot: newDot, dim: dim, lines: lines, actions: { EmptyView() }, trailing: trailing)
  }
}

extension View {
  /// A library row's padding in its card (`.srv`): 11 by 14.
  func mcpRowInsets() -> some View {
    formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
  }
}

/// A file's path in mono, its middle cut when it is long, so its name stays.
struct McpPath: View {
  let path: String
  var size: CGFloat = 12

  var body: some View {
    // Whole folders drop out of the middle first, so the file's name and its folder stay readable.
    ViewThatFits(in: .horizontal) {
      ForEach(McpPath.forms(McpWords.short(path)), id: \.self) { form in
        Text(verbatim: form).fixedSize()
      }
      Text(verbatim: McpWords.short(path)).truncationMode(.middle)
    }
    .font(Typography.mono(size, relativeTo: .caption))
    .tracking(-0.24)
    .lineLimit(1)
    .accessibilityLabel(Text(verbatim: McpWords.short(path)))
  }

  /// The path whole, then with ever more folders after its first two replaced by an ellipsis,
  /// then its last folders alone, then its file name.
  static func forms(_ path: String) -> [String] {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count > 3 else { return [path] }
    var forms = [path]
    let head = parts.prefix(2).joined(separator: "/")
    for keep in stride(from: parts.count - 3, through: 1, by: -1) {
      forms.append(head + "/…/" + parts.suffix(keep).joined(separator: "/"))
    }
    for keep in stride(from: min(3, parts.count - 1), through: 2, by: -1) {
      forms.append("…/" + parts.suffix(keep).joined(separator: "/"))
    }
    forms.append(parts.last ?? path)
    return forms
  }
}

/// Copy path: the phone opens no file on the computer, so it gives the path instead.
struct McpCopyPath: View {
  let path: String
  var show: (String) -> Void

  var body: some View {
    Button("Copy path") {
      UIPasteboard.general.string = path
      show(String(localized: "Copied the path"))
    }
    .buttonStyle(.secondary(.small))
  }
}

/// The gray line at a group's end (`.gline`): an icon, what it says with a path under it, and an
/// action; `warn` puts it on the amber tint.
struct McpLine<Action: View>: View {
  let icon: ImageResource
  let text: Text
  var path: String?
  var warn = false
  @ViewBuilder var action: Action

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(icon: icon).font(Typography.icon(16)).foregroundStyle(warn ? Palette.warning : Palette.faint)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 1) {
        text.foregroundStyle(warn ? Palette.warning : Palette.ink3)
        if let path { McpPath(path: path).foregroundStyle(Palette.ink2) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      action.frame(maxHeight: .infinity, alignment: .center)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .lineSpacing(1.5)
    .formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
    .modifier(WarnGround(warn: warn))
  }
}

/// The amber tint for a line that warns; the card's own ground otherwise.
private struct WarnGround: ViewModifier {
  let warn: Bool

  func body(content: Content) -> some View {
    if warn { content.listRowBackground(Palette.warningTint) } else { content }
  }
}

/// A server's tile, as the Marketplace draws a kept one: its service's mark, its site's icon or
/// the MCP glyph in its own hue.
@MainActor
enum McpTiles {
  static func kept(_ server: MarketServer, model: MarketplaceModel, size: MarketTileSize = .list) -> AnyView {
    AnyView(MarketTile(art: model.art(.kept(server)), size: size))
  }

  /// A found server's tile: its service's mark by name, its site's icon, or the glyph in its hue.
  static func found(name: String, spec: McpSpec, size: MarketTileSize = .list) -> AnyView {
    let art: MarketTileArt =
      if let mark = BrandMark.named(name) {
        .mark(mark)
      } else if let url = spec.url.flatMap(URL.init(string:)), let icon = SiteIcons.shared.icon(for: url) {
        .site(icon)
      } else {
        .tinted(MarketTileArt.server, MarketHue.of(name))
      }
    return AnyView(MarketTile(art: art, size: size))
  }

  /// An agent's mark on a white tile, or an app's: Claude Desktop and Cursor take their makers'
  /// marks, the others a glyph in their own hue.
  static func target(_ target: String, size: MarketTileSize = .list) -> AnyView {
    switch McpTerminalApps.app(of: target) {
    case nil: return AnyView(MarketTile(art: .agent(target), size: size))
    case "claude-desktop": return AnyView(MarketTile(art: .agent("claude-code"), size: size))
    case "cursor": return AnyView(MarketTile(art: .agent("cursor"), size: size))
    case "vscode": return AnyView(MarketTile(art: .tinted(.code, .blue), size: size))
    case "windsurf", "devin": return AnyView(MarketTile(art: .tinted(.apps, .teal), size: size))
    default: return AnyView(MarketTile(art: .tinted(.computer, .slate), size: size))
    }
  }
}

/// A key or a setting's name inside a sentence, in the app's inline code style.
enum McpInlineCode {
  static func text(_ code: String) -> Text {
    // Thin spaces give the tint a little room around the letters.
    var piece = AttributedString("\u{2009}\(code)\u{2009}")
    piece.font = Typography.mono(12, relativeTo: .caption)
    piece.foregroundColor = Palette.codeInline
    piece.backgroundColor = Palette.codeInlineBg
    return Text(piece)
  }
}

/// A command or name in mono 14 / 500 (`.kq b`). SF Mono runs about 2.5% wider than the frames'
/// mono, so a value the frame fits on one line shrinks that little before it wraps.
struct McpMonoValue: View {
  let text: String
  @State private var room: CGFloat = 0

  private static var font: UIFont {
    Typography.scale(.monospacedSystemFont(ofSize: 14, weight: .medium), like: .subheadline)
  }

  var body: some View {
    let need = NSAttributedString(string: text, attributes: [.font: Self.font, .kern: -0.28]).size().width
    Text(verbatim: text).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).kerning(-0.28)
      .lineLimit(room > 0 && need > room && need * 0.97 <= room ? 1 : nil)
      .minimumScaleFactor(0.97)
      .frame(maxWidth: .infinity, alignment: .leading)
      .onGeometryChange(for: CGFloat.self, of: \.size.width) { room = $0 }
  }
}
