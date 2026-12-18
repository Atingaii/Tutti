import KettuKit
import SwiftUI

/// One artifact as a library card (`.art`): the title, a line with its agent's mark, its kind and
/// version and when, ending with a lock or a globe while it is shared, then a panel where its page
/// lies as a sheet over a glow in the kind's color. One an agent is writing now carries a Writing tag.
struct ArtifactCard: View {
  let host: HostModel
  let artifact: ArtifactSummary
  /// Who can open its published page; nil while it isn't published.
  var access: ShareAccess?
  /// When the line says, where it is not the latest version's: when it was opened here.
  var time: Double?
  /// The computer it is on, named where several are shown together.
  var hostName: String?
  /// A tag on its panel, such as This session in a session's panel; Writing wins over it.
  var tag: LocalizedStringResource?
  /// 是否处于批量多选模式。
  var selecting: Bool = false
  /// 多选模式下当前卡片是否已勾选。
  var selected: Bool = false
  /// 当前卡片是否允许在多选模式下勾选（离线主机缓存副本不可勾选）。
  var selectable: Bool = true

  private var agentId: String? { host.summaries[artifact.sessionId]?.agentId }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      Text(artifact.title)
        .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .padding(.trailing, selecting && selectable ? 26 : 0)
      HStack(spacing: 5) {
        if let agentId { AgentMark(agentId, size: 13) }
        Text(verbatim: "\(artifact.kind.shortName) · v\(artifact.version)")
        Text(verbatim: "·").foregroundStyle(Palette.faint)
        Text(verbatim: ArtifactTime.card(time ?? artifact.updatedAt))
        if let hostName {
          Text(verbatim: "·").foregroundStyle(Palette.faint)
          Text(verbatim: hostName)
        }
        Spacer(minLength: 0)
        switch access {
        case .code: Image(icon: .lock).font(Typography.icon(13))
        case .public: Image(icon: .globe).font(Typography.icon(13))
        case .private, nil: EmptyView()
        }
      }
      .font(Typography.scaled(12, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      // Chinese kind names and dates run a little wider than a half-width card holds.
      .minimumScaleFactor(0.85)
      .padding(.top, 2)
      ArtifactCardPanel(host: host, artifact: artifact, tag: tag).padding(.top, 9)
    }
    .padding(11)
    .raised(.card, in: shape)
    .overlay {
      if selecting && selected {
        shape.strokeBorder(Palette.control, lineWidth: 2)
      }
    }
    .overlay(alignment: .topTrailing) {
      if selecting && selectable {
        ArtifactSelectionBadge(selected: selected)
          .padding(9)
      }
    }
    .contentShape(shape)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(artifact.title))
    .accessibilityValue(accessibilityStatus)
    .accessibilityAddTraits(selecting && selected ? [.isButton, .isSelected] : .isButton)
  }

  private var accessibilityStatus: String {
    let version = String(localized: "version \(artifact.version)")
    var parts = [artifact.kind.name, version, ArtifactTime.caption(time ?? artifact.updatedAt)]
    if !artifact.editing.isEmpty, artifact.deletedAt == nil {
      parts.insert(String(localized: "Writing"), at: 0)
    } else if let tag {
      parts.insert(String(localized: tag), at: 0)
    }
    if let hostName { parts.append(hostName) }
    if let access { parts.append(String(localized: "shared \(access.word)")) }
    return parts.joined(separator: ", ")
  }
}

extension ArtifactCard {
  /// A canvas by its pages, anything else by its version.
  static func amount(_ artifact: ArtifactSummary) -> String {
    artifact.kind == .canvas && artifact.pages >= 2
      ? String(localized: "\(artifact.pages) pages") : "v\(artifact.version)"
  }
}

/// 产物卡片右上角的多选圆形勾选徽标（独立非泛型视图，保持主卡片修饰符链浅显）。
private struct ArtifactSelectionBadge: View {
  let selected: Bool

  var body: some View {
    ZStack {
      if selected {
        Circle()
          .fill(Palette.control)
        Image(icon: .check)
          .font(Typography.icon(12, .bold))
          .foregroundStyle(.white)
      } else {
        Circle()
          .fill(Palette.card.opacity(0.92))
        Circle()
          .strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 22, height: 22)
    .accessibilityHidden(true)
  }
}

/// A library card's panel (`.art-p`): the sunk gray with the kind's glow rising from under its lower
/// edge; a page or a document lies on it as a portrait sheet, a deck as a wide one, and a canvas's
/// pages lie on it bare.
struct ArtifactCardPanel: View {
  let host: HostModel
  let artifact: ArtifactSummary
  var tag: LocalizedStringResource?
  private static let height: CGFloat = 112

  var body: some View {
    let kind = artifact.kind
    GeometryReader { geometry in
      let width = geometry.size.width
      ZStack(alignment: .top) {
        // 用 RadialGradient 替代每张卡片的高开销 Ellipse().blur(radius: 22)，保留柔和底晕且消除 GPU 离屏模糊。
        RadialGradient(
          stops: [
            .init(color: kind.glows.0.opacity(0.45), location: 0),
            .init(color: kind.glows.0.opacity(0.18), location: 0.55),
            .init(color: kind.glows.0.opacity(0), location: 1),
          ],
          center: UnitPoint(x: 0.5, y: 1.0),
          startRadius: 2,
          endRadius: max(56, width * 0.56)
        )
        switch kind {
        case .canvas:
          ArtifactThumbnail(host: host, artifact: artifact, ground: .clear, placeholder: .board)
            .frame(width: width - 8, height: (width - 8) * 10 / 16)
            .padding(.top, 10)
        case .slides, .sheet:
          sheet(width: min(148, width - 10), height: 92).padding(.top, 24)
        case .web, .document:
          sheet(width: 104, height: 120).padding(.top, 16)
        }
      }
      .frame(width: width, height: Self.height)
    }
    .frame(height: Self.height)
    .background(Palette.subtle)
    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(alignment: .topLeading) {
      if !artifact.editing.isEmpty, artifact.deletedAt == nil {
        ArtifactWritingTag().padding(7)
      } else if let tag {
        Text(tag).font(Typography.scaled(11.5, .medium, relativeTo: .caption2)).foregroundStyle(Palette.primaryInk)
          .padding(.horizontal, 7)
          .frame(height: 20)
          .raised(.card, in: Capsule())
          .padding(7)
      }
    }
  }

  private func sheet(width: CGFloat, height: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    return ArtifactThumbnail(host: host, artifact: artifact, placeholder: .sheet)
      .frame(width: width, height: height)
      .clipShape(shape)
      .overlay(shape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.16), radius: 7, y: 7)
  }
}

/// The tag on the panel of an artifact an agent is writing now (`.art-w`).
struct ArtifactWritingTag: View {
  var body: some View {
    HStack(spacing: 5) {
      DotMatrix(phase: .write, size: 9)
      Text("Writing…").font(Typography.scaled(11.5, .medium, relativeTo: .caption2)).foregroundStyle(Palette.att)
    }
    .padding(.leading, 6)
    .padding(.trailing, 7)
    .frame(height: 20)
    .raised(.card, in: Capsule())
  }
}

/// A card's inset panel with the artifact's page lying in it.
struct ArtifactPanel: View {
  let host: HostModel
  let artifact: ArtifactSummary
  /// The room around the page.
  var inset: CGFloat = 12
  /// The page's width over its height; nil has it fill the panel's own frame.
  var aspect: CGFloat? = 16.0 / 10

  var body: some View {
    ArtifactPanelShell(
      kind: artifact.kind, glow: artifact.deletedAt == nil,
      writing: !artifact.editing.isEmpty && artifact.deletedAt == nil, inset: inset, aspect: aspect
    ) {
      ArtifactThumbnail(host: host, artifact: artifact)
    }
  }
}

/// The panel itself: the tray, the glow coming up from its lower half, the page lying flat on it
/// with room all around, and the Writing tag.
struct ArtifactPanelShell<Content: View>: View {
  let kind: ArtifactKind
  var glow = true
  var writing = false
  var inset: CGFloat = 12
  var aspect: CGFloat? = 16.0 / 10
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let page = RoundedRectangle(cornerRadius: 6, style: .continuous)
    Group {
      if let aspect {
        Palette.artifactPage.aspectRatio(aspect, contentMode: .fit)
      } else {
        Palette.artifactPage.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .overlay { content }
    .clipShape(page)
    .shadow(color: .black.opacity(0.1), radius: 5, y: 3)
    .shadow(color: .black.opacity(0.06), radius: 0.5, y: 0.5)
    .padding(inset)
    .background {
      ZStack {
        Palette.artifactPanel
        if glow { ArtifactGlow(kind: kind) }
      }
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .overlay(alignment: .topLeading) {
      if writing {
        HStack(spacing: 5) {
          DotMatrix(phase: .write, size: 9)
          Text("Writing").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.att)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 20)
        .background(Palette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
        .padding(6)
      }
    }
  }
}

/// A page sketched for an example card: a window with blocks, a document's lines, a slide with a
/// chart, drawn to the page's width.
struct ArtifactSketch: View {
  let kind: ArtifactKind
  private let line = Color(light: 0x000000, 0.13, dark: 0xFFFFFF, 0.2)
  /// The sketch's own measure, 16 by 10.
  private static let width: CGFloat = 96

  var body: some View {
    GeometryReader { geometry in
      lines
        .frame(width: Self.width, height: Self.width * 10 / 16, alignment: .topLeading)
        .scaleEffect(geometry.size.width / Self.width, anchor: .topLeading)
    }
    .accessibilityHidden(true)
  }

  private func bar(_ width: CGFloat, _ color: Color? = nil, height: CGFloat = 2.5) -> some View {
    Capsule().fill(color ?? line).frame(width: width, height: height)
  }

  @ViewBuilder private var lines: some View {
    let tint = kind.color
    switch kind {
    case .web, .canvas:
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 2) {
          ForEach(0..<3, id: \.self) { _ in Circle().fill(line).frame(width: 3, height: 3) }
        }
        bar(30, tint, height: 3.5)
        HStack(spacing: 4) {
          RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.22)).frame(width: 23, height: 26)
          RoundedRectangle(cornerRadius: 2).fill(line.opacity(0.6)).frame(width: 23, height: 26)
        }
        bar(40)
      }
      .padding(6)
    case .document:
      VStack(alignment: .leading, spacing: 4.5) {
        bar(28, tint, height: 3.5)
        bar(46)
        bar(42)
        bar(46)
        bar(24)
        bar(44).padding(.top, 3)
        bar(38)
      }
      .padding(7)
    case .slides:
      HStack(alignment: .bottom, spacing: 6) {
        VStack(alignment: .leading, spacing: 4) {
          bar(26, tint, height: 3.5)
          bar(30)
          bar(22)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        HStack(alignment: .bottom, spacing: 3) {
          ForEach(Array([12, 20, 15, 27].enumerated()), id: \.offset) { _, height in
            RoundedRectangle(cornerRadius: 1.5).fill(tint.opacity(0.75)).frame(width: 5, height: CGFloat(height))
          }
        }
      }
      .padding(7)
    case .sheet:
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 3) {
          bar(16, tint, height: 3.5)
          bar(14, tint, height: 3.5)
          bar(14, tint, height: 3.5)
        }
        ForEach(0..<4, id: \.self) { _ in
          HStack(spacing: 3) {
            bar(16)
            bar(14)
            bar(14)
          }
        }
      }
      .padding(7)
    }
  }
}

/// A page whose picture is on its way: its kind's sketch with a band of light crossing it, in
/// step on every card. Reduce Motion keeps the sketch still.
struct ArtifactLoading: View {
  let kind: ArtifactKind

  var body: some View {
    ArtifactSketch(kind: kind).lightBand().accessibilityHidden(true)
  }
}

/// A library card's page while its picture is on its way, as the sheet sketches it
/// (`.sheet-thumb`), or a canvas's frames side by side (`.board-thumb`), under the band of light.
struct ArtifactSheetLoading: View {
  let kind: ArtifactKind
  var board = false
  private let line = Color(light: 0x000000, 0.09, dark: 0xFFFFFF, 0.12)
  private let strong = Color(light: 0x000000, 0.16, dark: 0xFFFFFF, 0.2)

  var body: some View {
    Group {
      if board {
        HStack(alignment: .top, spacing: 8) {
          frame([.head, .block(18), .line, .line])
          frame([.head, .line, .block(18), .line])
          frame([.head, .line])
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      } else {
        VStack(alignment: .leading, spacing: 5) {
          switch kind {
          case .web, .canvas:
            HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(strong).frame(width: 4, height: 4) } }
              .padding(.bottom, 2)
            bar(.head)
            bar(.block(26))
            bar(.line)
            bar(.short)
            bar(.line)
          case .document:
            ForEach(Array([Bar.head, .line, .line, .short, .line, .line, .short, .line].enumerated()), id: \.offset) {
              bar($0.element)
            }
          case .slides:
            bar(.head)
            bar(.short)
            columns.padding(.top, 3)
          case .sheet:
            bar(.head)
            ForEach(0..<4, id: \.self) { _ in
              HStack(spacing: 4) {
                bar(.line)
                bar(.line)
                bar(.line)
              }
            }
          }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, kind == .slides ? 11 : 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .lightBand()
    .accessibilityHidden(true)
  }

  private enum Bar { case head, line, short, block(CGFloat) }

  @ViewBuilder private func bar(_ bar: Bar) -> some View {
    // 消除每根骨架横条独立包裹 GeometryReader（单屏可减少 60~80 个 GeometryReader 布局节点）。
    switch bar {
    case .head:
      HStack(spacing: 0) {
        Capsule().fill(kind.color.opacity(0.75)).frame(height: 6)
        Color.clear.frame(height: 6).frame(maxWidth: .infinity)
      }
    case .line:
      Capsule().fill(line).frame(height: 4)
    case .short:
      Capsule().fill(line).frame(height: 4).padding(.trailing, 16)
    case .block(let height):
      RoundedRectangle(cornerRadius: 4, style: .continuous).fill(kind.tint).frame(height: height)
    }
  }

  private var columns: some View {
    HStack(alignment: .bottom, spacing: 5) {
      ForEach(Array([0.4, 0.7, 0.55, 1, 0.62].enumerated()), id: \.offset) { index, share in
        UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
          .fill(kind.color.opacity(index == 3 ? 0.8 : 0.5))
          .frame(height: 34 * share)
      }
    }
    .frame(height: 34, alignment: .bottom)
  }

  private func frame(_ bars: [Bar]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
        switch bar {
        case .head: Capsule().fill(kind.color.opacity(0.75)).frame(height: 4).padding(.trailing, 8)
        case .block(let height):
          RoundedRectangle(cornerRadius: 3, style: .continuous).fill(kind.tint).frame(height: height)
        case .line, .short: Capsule().fill(line).frame(height: 3)
        }
      }
    }
    .padding(.vertical, 7)
    .padding(.horizontal, 6)
    .frame(width: 44, height: 100, alignment: .top)
    .background(Palette.artifactPage, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
    )
    .shadow(color: .black.opacity(0.16), radius: 7, y: 7)
  }
}

extension View {
  /// The band of light that crosses a page whose picture is on its way, in step on every card.
  /// Reduce Motion keeps it still.
  func lightBand() -> some View { modifier(LightBand()) }
}

private struct LightBand: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  private static let period = 1.5

  func body(content: Content) -> some View {
    content
      .overlay {
        if !reduceMotion {
          // 降频至 20fps 扫光，避免首屏多张加载卡片同时以 120Hz 驱动 GeometryReader 布局。
          TimelineView(.periodic(from: .now, by: 0.05)) { context in
            GeometryReader { geometry in
              let size = geometry.size
              let time = context.date.timeIntervalSinceReferenceDate
              let progress = time.truncatingRemainder(dividingBy: Self.period) / Self.period
              let light = Color.white.opacity(colorScheme == .dark ? 0.09 : 0.75)
              LinearGradient(
                colors: [light.opacity(0), light, light.opacity(0)], startPoint: .leading, endPoint: .trailing
              )
              .frame(width: size.width * 0.55, height: size.height * 1.6)
              .rotationEffect(.degrees(14))
              .offset(x: size.width * (-0.6 + 1.7 * progress), y: -size.height * 0.3)
            }
          }
          .allowsHitTesting(false)
        }
      }
      .clipped()
  }
}

/// A version's picture, asked for while the card is on screen: a page fills the area; a
/// canvas's pages lie on a tray of desk, each with its edge; a type's content is drawn as its
/// viewer draws it.
struct ArtifactThumbnail: View {
  let host: HostModel
  let artifact: ArtifactSummary
  /// What a canvas's pages lie on; a page always lies on white.
  var ground: Color = Palette.desk
  /// What shows while the picture is on its way.
  var placeholder: Placeholder = .sketch

  enum Placeholder {
    /// The kind's sketch across the page's width.
    case sketch
    /// A library card's sheet, sketched.
    case sheet
    /// A canvas's frames side by side, on a library card.
    case board
  }
  private let thumbnails = ArtifactThumbnails.shared
  @State private var claimedKey: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  private var dark: Bool { scheme == .dark }
  private var key: String { ArtifactThumbnails.key(hostId: host.id, artifact, dark: dark) }

  var body: some View {
    ZStack {
      if artifact.isCanvas { ground } else { Palette.artifactPage }
      switch thumbnails.made[key] {
      case .ready(let image):
        // A page shows its top, as it opens; a canvas is laid out to fit and stays centered.
        // A page's white comes with its picture, so the dark page does not flash white first.
        (artifact.isCanvas ? Color.clear : Color.white)
          .overlay(alignment: artifact.isCanvas ? .center : .top) {
            Image(uiImage: image)
              .resizable()
              .scaledToFill()
              .overlay { pageEdges }
          }
          .transition(.blurRise(reduceMotion: reduceMotion))
      case .typed(let preview):
        TypedThumbnail(preview: preview).transition(.blurRise(reduceMotion: reduceMotion))
      case .failed:
        VStack(spacing: 6) {
          Image(icon: .image).font(Typography.icon(15)).accessibilityHidden(true)
          Text("No preview").font(.caption)
        }
        .foregroundStyle(Palette.ink3)
      case nil:
        Group {
          switch placeholder {
          case .sketch: ArtifactLoading(kind: artifact.kind)
          case .sheet: ArtifactSheetLoading(kind: artifact.kind)
          case .board: ArtifactSheetLoading(kind: artifact.kind, board: true)
          }
        }
        .transition(.opacity.animation(.easeOut(duration: 0.12)))
      }
    }
    .saturation(artifact.deletedAt == nil ? 1 : 0.15)
    .opacity(artifact.deletedAt == nil ? 1 : 0.75)
    .clipped()
    .accessibilityHidden(true)
    .onAppear { claim(key) }
    .onDisappear { release() }
    .onChange(of: key) { claim(key) }
  }

  private func claim(_ next: String) {
    guard claimedKey != next else { return }
    if let previous = claimedKey { thumbnails.drop(key: previous) }
    claimedKey = next
    thumbnails.ask(hostId: host.id, client: host.client, summary: artifact, dark: dark)
  }

  private func release() {
    guard let previous = claimedKey else { return }
    claimedKey = nil
    thumbnails.drop(key: previous)
  }

  /// A canvas's image draws its pages on a clear ground; each page takes its edge over it.
  private var pageEdges: some View {
    GeometryReader { geometry in
      ForEach(Array((thumbnails.pages[key] ?? []).enumerated()), id: \.offset) { _, box in
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
          .frame(width: box.width * geometry.size.width, height: box.height * geometry.size.height)
          .position(
            x: (box.left + box.width / 2) * geometry.size.width, y: (box.top + box.height / 2) * geometry.size.height)
      }
    }
  }
}
