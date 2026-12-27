import KettuKit
import SwiftUI

// The slides type drawn natively, as the desktop's viewer lays a slide out: each layout at the
// deck's size in CSS pixels, its sizes those of the PowerPoint export, in the deck's own colors
// whatever the color mode, scaled to fit. Read-only, as the phone shows artifacts.

/// A deck one slide at a time at the screen's width: swipe to turn, the dots say where it is, and
/// the strip of slides under them jumps to one.
struct SlidesViewer: View {
  let deck: SlideDeck
  let version: Int
  let files: ArtifactSchemeHandler
  /// The bars over the top, kept clear.
  let top: CGFloat
  @State private var index = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var at: Int { min(index, max(0, deck.slides.count - 1)) }

  var body: some View {
    GeometryReader { geometry in
      let containerWidth = GeometrySafety.nonNegativeFinite(geometry.size.width)
      let containerHeight = GeometrySafety.nonNegativeFinite(geometry.size.height)
      let landscape = containerWidth > containerHeight
      let safeDeckWidth = max(GeometrySafety.nonNegativeFinite(CGFloat(deck.size.width), fallback: 1), 1)
      let safeDeckHeight = GeometrySafety.nonNegativeFinite(CGFloat(deck.size.height), fallback: 1)
      let ratio = safeDeckHeight / safeDeckWidth
      let thumbWidth: CGFloat = landscape ? 72 : 92
      let thumbHeight = thumbWidth * ratio + 4
      let topPad = GeometrySafety.nonNegativeFinite(top) + (landscape ? 8 : 48)
      // Constrain stage height on landscape displays so the dots and thumbnail strip stay visible.
      let reservedBottom: CGFloat = landscape ? (thumbHeight + 28) : (thumbHeight + 48)
      let maxStageHeight = max(120, containerHeight - topPad - reservedBottom)
      let widthByScreen = max(0, containerWidth - 24)
      let height = max(0, min(widthByScreen * ratio, maxStageHeight))
      VStack(spacing: 0) {
        TabView(selection: $index) {
          ForEach(deck.slides.indices, id: \.self) { i in
            SlideStage(size: deck.size, framed: true) {
              SlideView(deck: deck, slide: deck.slides[i], version: version, files: files)
            }
            .padding(.horizontal, 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Slide \(i + 1) of \(deck.slides.count)"))
            .tag(i)
          }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: height + (landscape ? 12 : 24))
        dots.padding(.top, landscape ? 4 : 8)
        strip(thumbWidth: thumbWidth).padding(.top, landscape ? 8 : 14)
        Spacer(minLength: 0)
      }
      .padding(.top, topPad)
    }
    .background(Palette.desk)
    .onChange(of: deck.slides.count) { index = at }
  }

  /// Where the slide is in the deck; a long deck shows the dots around it.
  private var dots: some View {
    let count = deck.slides.count
    let shown = min(count, 9)
    let first = max(0, min(at - shown / 2, count - shown))
    return HStack(spacing: 6) {
      ForEach(first..<(first + shown), id: \.self) { i in
        Capsule()
          .fill(i == at ? Palette.ink : Palette.lineStrong)
          .frame(width: i == at ? 16 : 6, height: 6)
      }
    }
    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: at)
    .accessibilityHidden(true)
  }

  /// 底部缩略图条，当前页以墨色描边突出显示，点击可直达对应页。
  private func strip(thumbWidth: CGFloat) -> some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        LazyHStack(spacing: 8) {
          ForEach(deck.slides.indices, id: \.self) { i in
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            Button {
              withAnimation(reduceMotion ? nil : .snappy) { index = i }
            } label: {
              SlideStage(size: deck.size) {
                SlideView(deck: deck, slide: deck.slides[i], version: version, files: files)
              }
              .frame(width: thumbWidth, height: thumbWidth * deck.size.height / max(deck.size.width, 1))
              .clipShape(shape)
              .overlay(shape.strokeBorder(i == at ? Palette.ink : Palette.line, lineWidth: i == at ? 2 : 0.5))
              .overlay(alignment: .bottomLeading) {
                Text(i + 1, format: .number)
                  .font(.system(size: 9).monospacedDigit())
                  .foregroundStyle(Palette.ink3)
                  .padding(.horizontal, 3)
                  .background(Palette.card.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                  .padding(4)
              }
            }
            .buttonStyle(.plain)
            .id(i)
            .accessibilityLabel(Text("Slide \(i + 1)"))
            .accessibilityAddTraits(i == at ? .isSelected : [])
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
      }
      .scrollIndicators(.hidden)
      .frame(height: thumbWidth * deck.size.height / max(deck.size.width, 1) + 4)
      .onChange(of: at) { withAnimation { proxy.scrollTo(at, anchor: .center) } }
    }
  }
}

/// Fills its box with content of `size`, scaled to fit and centred; framed, it is set off from
/// the page around it.
struct SlideStage<Content: View>: View {
  let size: (width: Double, height: Double)
  var framed = false
  @ViewBuilder let content: () -> Content

  var body: some View {
    GeometryReader { geometry in
      let containerWidth = GeometrySafety.nonNegativeFinite(geometry.size.width)
      let containerHeight = GeometrySafety.nonNegativeFinite(geometry.size.height)
      let contentWidth = max(GeometrySafety.nonNegativeFinite(CGFloat(size.width), fallback: 1), 1)
      let contentHeight = max(GeometrySafety.nonNegativeFinite(CGFloat(size.height), fallback: 1), 1)
      let scale = GeometrySafety.fitScale(
        contentWidth: contentWidth,
        contentHeight: contentHeight,
        containerWidth: containerWidth,
        containerHeight: containerHeight
      )
      content()
        .frame(width: contentWidth, height: contentHeight)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: contentWidth * scale, height: contentHeight * scale, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: framed ? 4 : 0, style: .continuous))
        .shadow(color: .black.opacity(framed ? 0.1 : 0), radius: 10, y: 4)
        .position(x: containerWidth / 2, y: containerHeight / 2)
    }
  }
}

/// A deck's colors, the same in the viewer and the exports, so a slide looks as it will in
/// PowerPoint whatever the color mode.
struct SlidePalette {
  let background: Color
  let text: Color
  let muted: Color
  let accent: Color
  let surface: Color
  let line: Color

  init(_ theme: SlideDeck.Theme) {
    switch theme {
    case .light:
      background = Color(hex: 0xFFFFFF)
      text = Color(hex: 0x1B1E23)
      muted = Color(hex: 0x5D6672)
      accent = Color(hex: 0xD9590F)
      surface = Color(hex: 0xF3F4F6)
      line = Color(hex: 0xDDE0E5)
    case .dark:
      background = Color(hex: 0x16181C)
      text = Color(hex: 0xF2F3F5)
      muted = Color(hex: 0xA4ABB5)
      accent = Color(hex: 0xFF8D4D)
      surface = Color(hex: 0x22252B)
      line = Color(hex: 0x363A41)
    }
  }
}

/// One slide at the deck's size, laid out by its layout with the desktop's sizes.
struct SlideView: View {
  let deck: SlideDeck
  let slide: Slide
  let version: Int
  let files: ArtifactSchemeHandler

  private var palette: SlidePalette { SlidePalette(deck.theme) }

  var body: some View {
    ZStack(alignment: .topLeading) {
      if let boxes = slide.boxes, !boxes.isEmpty {
        boxedLayout(boxes)
      } else {
        layout
          .padding(EdgeInsets(top: 51, leading: 77, bottom: 64, trailing: 77))
          .frame(width: deck.size.width, height: deck.size.height, alignment: .topLeading)
      }
      if let elements = slide.elements, !elements.isEmpty {
        ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
          SlideElementView(element: element, palette: palette, version: version, files: files)
        }
      }
    }
    .frame(width: deck.size.width, height: deck.size.height, alignment: .topLeading)
    .background(palette.background)
    .foregroundStyle(palette.text)
    .font(.system(size: 32))
    .clipped()
  }

  /// Places layout parts at their explicit `SlideBox` rectangles when moved/resized on the slide.
  private func boxedLayout(_ boxes: [String: SlideBox]) -> some View {
    ZStack(alignment: .topLeading) {
      switch slide.layout {
      case .title(let title, let subtitle):
        placed(boxes, "title") { Text(title).font(.system(size: 71, weight: .bold)).kerning(-71 * 0.015) }
        if let subtitle {
          placed(boxes, "subtitle") { Text(subtitle).font(.system(size: 36)).foregroundStyle(palette.muted) }
        }
      case .section(let title, let subtitle):
        placed(boxes, "title") { Text(title).font(.system(size: 60, weight: .bold)).kerning(-60 * 0.015) }
        if let subtitle {
          placed(boxes, "subtitle") { Text(subtitle).font(.system(size: 36)).foregroundStyle(palette.muted) }
        }
      case .bullets(let title, let bullets, let image, let alt):
        placed(boxes, "title") { heading(title) }
        placed(boxes, "bullets") { SlideBullets(bullets: bullets, palette: palette) }
        if let image {
          placed(boxes, "image") {
            ArtifactImage(path: image, alt: alt ?? "", version: version, files: files, fit: true)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      case .twoColumn(let title, let left, let right):
        if let title { placed(boxes, "title") { heading(title) } }
        placed(boxes, "left") { column(left) }
        placed(boxes, "right") { column(right) }
      case .image(let title, let image, let alt, let caption):
        if let title { placed(boxes, "title") { heading(title) } }
        placed(boxes, "image") {
          ArtifactImage(path: image, alt: alt, version: version, files: files, fit: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        if let caption {
          placed(boxes, "caption") {
            Text(caption).font(.system(size: 21)).foregroundStyle(palette.muted).multilineTextAlignment(.center)
          }
        }
      case .quote(let quote, let attribution):
        placed(boxes, "quote") {
          Text(verbatim: "\u{201C}\(quote)\u{201D}")
            .font(.system(size: 53).italic())
            .lineSpacing(53 * 0.08)
        }
        if let attribution {
          placed(boxes, "attribution") {
            Text(verbatim: "\u{2014} \(attribution)").font(.system(size: 28)).foregroundStyle(palette.muted)
          }
        }
      case .stats(let title, let stats):
        if let title { placed(boxes, "title") { heading(title) } }
        placed(boxes, "stats") {
          HStack(alignment: .center, spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
              VStack(spacing: 8) {
                Text(stat.value).font(.system(size: 78, weight: .bold)).foregroundStyle(palette.accent)
                if let label = stat.label {
                  Text(label).font(.system(size: 28)).foregroundStyle(palette.muted)
                }
              }
              .multilineTextAlignment(.center)
              .frame(maxWidth: .infinity)
            }
          }
        }
      case .table(let title, let columns, let rows):
        if let title { placed(boxes, "title") { heading(title) } }
        placed(boxes, "table") { SlideTable(columns: columns, rows: rows, palette: palette) }
      case .blank:
        EmptyView()
      }
    }
    .frame(width: deck.size.width, height: deck.size.height, alignment: .topLeading)
  }

  @ViewBuilder
  private func placed<V: View>(
    _ boxes: [String: SlideBox], _ key: String, @ViewBuilder content: () -> V
  ) -> some View {
    if let box = boxes[key] {
      content()
        .frame(width: max(1, box.w), height: max(1, box.h), alignment: .topLeading)
        .position(x: box.x + box.w / 2, y: box.y + box.h / 2)
    }
  }

  @ViewBuilder private var layout: some View {
    switch slide.layout {
    case .title(let title, let subtitle):
      cover(title: title, subtitle: subtitle, size: 71)
    case .section(let title, let subtitle):
      cover(title: title, subtitle: subtitle, size: 60)
    case .bullets(let title, let bullets, let image, let alt):
      VStack(alignment: .leading, spacing: 0) {
        heading(title)
        HStack(alignment: .top, spacing: 38) {
          SlideBullets(bullets: bullets, palette: palette).frame(maxWidth: .infinity, alignment: .topLeading)
          if let image {
            ArtifactImage(path: image, alt: alt ?? "", version: version, files: files, fit: true)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    case .twoColumn(let title, let left, let right):
      VStack(alignment: .leading, spacing: 0) {
        if let title { heading(title) }
        HStack(alignment: .top, spacing: 38) {
          column(left)
          column(right)
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    case .image(let title, let image, let alt, let caption):
      VStack(alignment: .leading, spacing: 0) {
        if let title { heading(title) }
        VStack(spacing: 14) {
          ArtifactImage(path: image, alt: alt, version: version, files: files, fit: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          if let caption {
            Text(caption).font(.system(size: 21)).foregroundStyle(palette.muted).multilineTextAlignment(.center)
          }
        }
      }
    case .quote(let quote, let attribution):
      VStack(spacing: 28) {
        Text(verbatim: "\u{201C}\(quote)\u{201D}")
          .font(.system(size: 53).italic())
          .lineSpacing(53 * 0.08)
        if let attribution {
          Text(verbatim: "\u{2014} \(attribution)").font(.system(size: 28)).foregroundStyle(palette.muted)
        }
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 51)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .stats(let title, let stats):
      VStack(alignment: .leading, spacing: 0) {
        if let title { heading(title) }
        HStack(alignment: .center, spacing: 0) {
          ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
            VStack(spacing: 8) {
              Text(stat.value).font(.system(size: 78, weight: .bold)).foregroundStyle(palette.accent)
              if let label = stat.label {
                Text(label).font(.system(size: 28)).foregroundStyle(palette.muted)
              }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
          }
        }
        .frame(maxHeight: .infinity)
      }
    case .table(let title, let columns, let rows):
      VStack(alignment: .leading, spacing: 0) {
        if let title { heading(title) }
        SlideTable(columns: columns, rows: rows, palette: palette)
      }
    case .blank:
      Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// A slide's title: at least the room of two lines' worth, its text centred in it.
  private func heading(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 50, weight: .bold))
      .kerning(-0.5)
      .frame(maxWidth: .infinity, minHeight: 115, alignment: .leading)
      .padding(.bottom, 20)
  }

  private func cover(title: String, subtitle: String?, size: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      Rectangle().fill(palette.accent).frame(width: 102, height: 8)
      Text(title).font(.system(size: size, weight: .bold)).kerning(-size * 0.015)
      if let subtitle {
        Text(subtitle).font(.system(size: 36)).foregroundStyle(palette.muted)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private func column(_ column: Slide.Column) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if let heading = column.heading { Text(heading).font(.system(size: 36, weight: .bold)) }
      if let text = column.text { Text(text).lineSpacing(32 * 0.1) }
      if let bullets = column.bullets { SlideBullets(bullets: bullets, palette: palette) }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }
}

/// Points with the deck's accent dots, and the points under them a step smaller and muted.
private struct SlideBullets: View {
  let bullets: [Slide.Bullet]
  let palette: SlidePalette

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array(bullets.enumerated()), id: \.offset) { _, bullet in
        VStack(alignment: .leading, spacing: 8) {
          point(bullet.text, marker: "\u{2022}", color: palette.accent, size: 32)
          if !bullet.bullets.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              ForEach(Array(bullet.bullets.enumerated()), id: \.offset) { _, sub in
                point(sub, marker: "\u{25E6}", color: palette.accent, size: 28)
              }
            }
            .foregroundStyle(palette.muted)
            .padding(.leading, 35)
          }
        }
      }
    }
  }

  private func point(_ text: String, marker: String, color: Color, size: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(marker).foregroundStyle(color).frame(width: size * 1.1, alignment: .leading)
      Text(text).lineSpacing(size * 0.15)
    }
    .font(.system(size: size))
  }
}

/// A slide's table: ruled cells, the header on the deck's surface; smaller when it is long,
/// or drawn at the explicit size set on a freeform table element.
private struct SlideTable: View {
  let columns: [String]
  let rows: [[String]]
  let palette: SlidePalette
  /// Explicit cell font size in slide CSS pixels (used by freeform table elements); nil uses the
  /// layout table's default sizing.
  var fontSize: CGFloat? = nil

  var body: some View {
    let size = CGFloat(
      SlideTableSizing.fontSize(
        explicitSize: fontSize.map(Double.init),
        bodyRowCount: rows.count,
        isFreeElement: false
      )
    )
    VStack(spacing: 0) {
      row(columns, size: size).fontWeight(.bold).background(palette.surface)
      ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in row(cells, size: size) }
    }
    .border(palette.line, width: 1)
  }

  /// A row as tall as its tallest cell, every cell filling it for its rules.
  private func row(_ cells: [String], size: CGFloat) -> some View {
    HStack(spacing: 0) {
      ForEach(Array(cells.enumerated()), id: \.offset) { _, value in cell(value, size: size) }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private func cell(_ text: String, size: CGFloat) -> some View {
    Text(text)
      .font(.system(size: size))
      .padding(.horizontal, size * 0.6)
      .padding(.vertical, size * 0.35)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .border(palette.line, width: 0.5)
  }
}

/// Renders one freeform `SlideElement` (`text`, `image`, `shape`, or `table`) inside the slide's
/// logical coordinate space (`1280×720` or `960×720`).
private struct SlideElementView: View {
  let element: SlideElement
  let palette: SlidePalette
  let version: Int
  let files: ArtifactSchemeHandler

  var body: some View {
    let w = max(1, CGFloat(element.box.w))
    let h = max(1, CGFloat(element.box.h))
    let cx = CGFloat(element.box.x) + w / 2
    let cy = CGFloat(element.box.y) + h / 2

    content(width: w, height: h)
      .frame(width: w, height: h)
      .position(x: cx, y: cy)
  }

  @ViewBuilder
  private func content(width: CGFloat, height: CGFloat) -> some View {
    switch element.kind {
    case .text(let text, _, let style):
      styledText(text, style: style)
        .frame(width: width, height: height, alignment: boxAlignment(style))
    case .image(let image, let alt):
      ArtifactImage(path: image, alt: alt ?? "", version: version, files: files, fit: true)
        .frame(width: width, height: height)
        .clipped()
    case .shape(let shape, let fillHex, let lineHex, let text, let style):
      let fill = fillHex.flatMap(Color.fromHexString)
      let stroke = lineHex.flatMap(Color.fromHexString)
      ZStack {
        switch shape {
        case .rect:
          Rectangle().fill(fill ?? .clear)
            .overlay { if let stroke { Rectangle().strokeBorder(stroke, lineWidth: 2) } }
        case .roundRect:
          let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
          shape.fill(fill ?? .clear)
            .overlay { if let stroke { shape.strokeBorder(stroke, lineWidth: 2) } }
        case .ellipse:
          Ellipse().fill(fill ?? .clear)
            .overlay { if let stroke { Ellipse().strokeBorder(stroke, lineWidth: 2) } }
        case .line:
          Path { path in
            path.move(to: CGPoint(x: 0, y: height / 2))
            path.addLine(to: CGPoint(x: width, y: height / 2))
          }
          .stroke(stroke ?? fill ?? palette.line, lineWidth: max(2, min(height, 4)))
        }
        if let text, !text.isEmpty {
          styledText(text, style: style)
            .padding(8)
            .frame(
              width: width, height: height,
              alignment: boxAlignment(style, defaultValign: .middle, defaultAlign: .center))
        }
      }
    case .table(let rows, let size):
      let bodyRows = Array(rows.dropFirst())
      let fontSize = CGFloat(
        SlideTableSizing.fontSize(
          explicitSize: size,
          bodyRowCount: bodyRows.count,
          isFreeElement: true
        )
      )
      if let header = rows.first {
        SlideTable(columns: header, rows: bodyRows, palette: palette, fontSize: fontSize)
          .frame(width: width, height: height, alignment: .topLeading)
      }
    case .unknown:
      EmptyView()
    }
  }

  @ViewBuilder
  private func styledText(_ text: String, style: SlideTextStyle) -> some View {
    let fontSize = CGFloat(style.size ?? 28)
    let color = style.color.flatMap(Color.fromHexString) ?? palette.text
    let alignment: TextAlignment =
      switch style.align {
      case .center: .center
      case .right: .trailing
      case .left, nil: .leading
      }

    if style.bullets == true {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
      VStack(
        alignment: alignment == .center ? .center : (alignment == .trailing ? .trailing : .leading),
        spacing: fontSize * 0.35
      ) {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
          if !line.trimmingCharacters(in: .whitespaces).isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
              Text("\u{2022}")
                .foregroundStyle(palette.accent)
                .frame(width: fontSize * 1.0, alignment: .leading)
              Text(verbatim: line)
            }
          }
        }
      }
      .font(.system(size: fontSize, weight: style.bold == true ? .bold : .regular))
      .italic(style.italic == true)
      .foregroundStyle(color)
      .multilineTextAlignment(alignment)
    } else {
      Text(verbatim: text)
        .font(.system(size: fontSize, weight: style.bold == true ? .bold : .regular))
        .italic(style.italic == true)
        .foregroundStyle(color)
        .multilineTextAlignment(alignment)
        .lineSpacing(fontSize * 0.15)
    }
  }

  private func boxAlignment(
    _ style: SlideTextStyle,
    defaultValign: SlideTextValign = .top,
    defaultAlign: SlideTextAlign = .left
  ) -> Alignment {
    let h: HorizontalAlignment =
      switch style.align ?? defaultAlign {
      case .left: .leading
      case .center: .center
      case .right: .trailing
      }
    let v: VerticalAlignment =
      switch style.valign ?? defaultValign {
      case .top: .top
      case .middle: .center
      case .bottom: .bottom
      }
    return Alignment(horizontal: h, vertical: v)
  }
}
