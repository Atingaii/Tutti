import CoreText
import ImageIO
import KettuKit
import SwiftUI
import UIKit

// The document type drawn natively, as the desktop's viewer draws it with its chat's Markdown: the
// same renderer as the agent's replies, in a reading column, with the document's tables and its
// pictures, which are files of the version. Read-only, as the phone shows artifacts.

/// A document's Markdown on a sheet of paper that scrolls under the bar: its line of kind, version,
/// author and time first, then the text in the serif face.
struct DocumentViewer: View {
  let markdown: String
  let version: Int
  let files: ArtifactSchemeHandler
  var byline: String?
  var showSource = false
  /// How far the page moved down since the last call; up is negative.
  var onScroll: ((CGFloat) -> Void)?
  @State private var blocks: [DocumentBlock] = []

  var body: some View {
    ScrollView {
      let (titleHeading, rest) = DocumentBlock.titleHeading(blocks)
      VStack(alignment: .leading, spacing: 0) {
        if showSource {
          Text(verbatim: markdown)
            .font(Typography.mono(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          if let titleHeading {
            DocumentTitleView(text: titleHeading)
              .padding(.bottom, 4)
          }
          if let byline {
            Text(verbatim: byline).font(.system(size: 12)).foregroundStyle(Palette.ink3).padding(.bottom, 16)
          }
          DocumentContent(
            blocks: rest, version: version, files: files, font: Typography.prose(15.5, relativeTo: .callout))
        }
      }
      .padding(.horizontal, 22)
      .padding(.top, 26)
      .padding(.bottom, 48)
      .frame(maxWidth: 672, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(DocumentPaper())
      .padding(.horizontal, 12)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity)
    }
    .onScrollGeometryChange(for: CGFloat.self) {
      $0.contentOffset.y + $0.contentInsets.top
    } action: { old, new in
      guard new >= 0 else { return }
      onScroll?(new - old)
    }
    .background(Palette.desk)
    .task(id: markdown) {
      let source = markdown
      // 在后台线程解析长文档 Markdown，避免打开文档时阻塞主线程。
      let parsed = await Task.detached(priority: .userInitiated) {
        DocumentBlock.parse(source)
      }.value
      guard !Task.isCancelled else { return }
      blocks = parsed
    }
  }
}

/// The white sheet a document is printed on.
private struct DocumentPaper: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    shape.fill(Color(light: 0xFFFFFF, dark: 0x1D1E22))
      .shadow(color: .black.opacity(0.1), radius: 10, y: 6)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

/// The document's leading H1 title, rendering inline KaTeX formulas when present while keeping
/// plain titles in the document's serif display font.
private struct DocumentTitleView: View {
  let text: AttributedString
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var retention = BlockRenderer.Retention()

  private var titlePointSize: CGFloat {
    Typography.system(23, .semibold, like: .title2).pointSize
  }

  private var mathKeys: [BlockRenderer.Key] {
    let dark = colorScheme == .dark
    let size = titlePointSize
    return text.runs.compactMap { run in
      guard run.inlinePresentationIntent?.contains(.code) == true,
        let tex = MathMarkup.tex(String(text[run.range].characters))
      else { return nil }
      return InlineMath.key(tex, size: size, dark: dark)
    }
  }

  var body: some View {
    let _ = dynamicTypeSize
    let keys = mathKeys
    Group {
      if keys.isEmpty {
        Text(MathMarkup.stripSentinel(String(text.characters)))
      } else {
        renderedTitle
      }
    }
    .font(Typography.prose(23, relativeTo: .title2).weight(.semibold))
    .foregroundStyle(Palette.ink)
    .accessibilityAddTraits(.isHeader)
    .task {
      retention.update(keys)
      defer { retention.clear() }
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }
    .onChange(of: keys) { _, next in
      retention.update(next)
    }
  }

  private var renderedTitle: Text {
    let dark = colorScheme == .dark
    let size = titlePointSize
    var parts: [Text] = []
    for run in text.runs {
      let piece = String(text[run.range].characters)
      if run.inlinePresentationIntent?.contains(.code) == true, let tex = MathMarkup.tex(piece) {
        parts.append(InlineMath.text(tex, size: size, dark: dark))
      } else {
        parts.append(Text(verbatim: MathMarkup.stripSentinel(piece)))
      }
    }
    return BalancedReduce.reduce(parts) { Text("\($0)\($1)") } ?? Text(verbatim: "")
  }
}

/// A document's blocks one under another: runs of the reply's Markdown and pictures.
struct DocumentContent: View {
  let blocks: [DocumentBlock]
  let version: Int
  let files: ArtifactSchemeHandler
  /// The body's face, where it is not the reply's.
  var font: Font?
  /// 缩略图等非交互预览关闭文本选择，避免卡片网格中实例化大量活体 UITextView。
  var selectsText = true

  private var formulaOffsets: [Int: Int] {
    var offsets: [Int: Int] = [:]
    var count = 0
    for block in blocks {
      offsets[block.id] = count
      if case .text(let inner) = block.kind {
        count += inner.count(where: \.isFormula)
      }
    }
    return offsets
  }

  var body: some View {
    let offsets = formulaOffsets
    LazyVStack(alignment: .leading, spacing: 10) {
      ForEach(blocks) { block in
        switch block.kind {
        case .text(let blocks):
          MarkdownText(
            markdown: "", font: font, blocks: blocks, selectsText: selectsText,
            formulasBefore: offsets[block.id] ?? 0)
        case .image(let path, let alt):
          ArtifactImage(path: path, alt: alt, version: version, files: files)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
      }
    }
  }
}

/// A block of a document: a run of the reply's Markdown blocks, or a picture on its own.
nonisolated struct DocumentBlock: Identifiable, Sendable {
  enum Kind: Sendable {
    case text([MarkdownBlock])
    case image(path: String, alt: String)
  }

  let id: Int
  let kind: Kind

  /// The document's title, its leading top-level heading, and the blocks after it.
  static func title(_ blocks: [DocumentBlock]) -> (String?, [DocumentBlock]) {
    let (heading, rest) = titleHeading(blocks)
    return (heading.map { MathMarkup.stripSentinel(String($0.characters)) }, rest)
  }

  /// The document's leading top-level heading as parsed attributed text (preserving inline math)
  /// alongside the remaining blocks.
  static func titleHeading(_ blocks: [DocumentBlock]) -> (AttributedString?, [DocumentBlock]) {
    guard case .text(let text)? = blocks.first?.kind, let first = text.first, first.kind == .heading(1) else {
      return (nil, blocks)
    }
    let rest = Array(text.dropFirst())
    let head = rest.isEmpty ? [] : [DocumentBlock(id: blocks[0].id, kind: .text(rest))]
    return (first.text, head + blocks.dropFirst())
  }

  static func parse(_ markdown: String) -> [DocumentBlock] {
    let stripped = MarkdownHtmlComments.strip(markdown)
    let prepared = CJKMarkdown.prepare(MediaReferences.prepareMarkdown(MathMarkup.prepare(stripped)))
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: prepared, options: options) else {
      return [DocumentBlock(id: 0, kind: .text(MarkdownBlock.parse(stripped)))]
    }
    return splitImages(MarkdownBlock.blocks(in: parsed)).enumerated().map {
      DocumentBlock(id: $0.offset, kind: $0.element)
    }
  }

  /// A paragraph's pictures stand apart from its text, each as a picture of its own.
  private static func splitImages(_ blocks: [MarkdownBlock]) -> [Kind] {
    var kinds: [Kind] = []
    var text: [MarkdownBlock] = []
    func flushText() {
      if !text.isEmpty { kinds.append(.text(text)) }
      text = []
    }
    for block in blocks {
      guard block.kind == .paragraph, block.text.runs.contains(where: { $0.imageURL != nil }) else {
        text.append(MarkdownBlock(id: text.count, kind: block.kind, text: block.text))
        continue
      }
      var piece = AttributedString()
      for run in block.text.runs {
        guard let url = run.imageURL else {
          piece.append(block.text[run.range])
          continue
        }
        if !piece.characters.allSatisfy(\.isWhitespace) {
          text.append(MarkdownBlock(id: text.count, kind: .paragraph, text: piece))
        }
        piece = AttributedString()
        flushText()
        kinds.append(.image(path: imagePath(url) ?? "", alt: String(block.text[run.range].characters)))
      }
      if !piece.characters.allSatisfy(\.isWhitespace) {
        text.append(MarkdownBlock(id: text.count, kind: .paragraph, text: piece))
      }
    }
    flushText()
    return kinds
  }

  /// A picture's file in the version, by its path relative to the document; nil for an address
  /// elsewhere, which the phone does not load.
  static func imagePath(_ url: URL) -> String? {
    guard url.scheme == nil else { return nil }
    var path = url.relativeString.removingPercentEncoding ?? url.relativeString
    while path.hasPrefix("./") { path.removeFirst(2) }
    return path.isEmpty || path.hasPrefix("/") ? nil : path
  }
}

nonisolated struct DocumentTable: Equatable, Sendable {
  var header: [AttributedString]
  var rows: [[AttributedString]]
  var alignments: [MarkdownTableColumnAlignment] = []
}

/// A clean editorial Markdown table without an outer box: dedicated 2D layout with mobile column
/// bounds, top-aligned cells, Markdown column alignment, selectable UIKit cell text when enabled,
/// horizontal scroll edge fades with a swipe cue, and a quiet copy action below the bottom rule.
struct DocumentTableView: View {
  let table: DocumentTable
  var selectable = false
  var onReply: ((String) -> Void)?
  var context = ReferenceContext()
  var pr: PullRequestRef?
  var followsReply = false

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.threadMarks) private var marks
  @AppStorage(TextSizeChoice.replyKey) private var replyTextSize = TextSizeChoice.followsInterface
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @State private var copied = false
  /// The width to fit the columns in: that of the last table drawn until this one is measured, as
  /// a thread's tables are of one width, so its columns are not laid out twice.
  @State private var containerWidth = DocumentTableView.lastWidth
  @State private var scrollEdges = MarkdownTableScrollEdgeState()

  private static var lastWidth: CGFloat = 0

  private var textRole: TextSizeRole { followsReply ? .reply : .interface }

  private var textTraits: UITraitCollection? {
    followsReply ? TextSizeChoice.effectiveTraits(replyTextSize) : Typography.sizeTraits
  }

  private var headerFont: UIFont {
    Typography.system(13, .medium, like: .footnote, for: textRole, traitsOverride: textTraits)
  }

  private var bodyFont: UIFont {
    Self.tabularDigits(Typography.system(14, .regular, like: .subheadline, for: textRole, traitsOverride: textTraits))
  }

  /// 收集表格表头与表体中的所有行内公式渲染键，确保单元格可见期间持续保活。
  private var inlineMathKeys: [BlockRenderer.Key] {
    let dark = colorScheme == .dark
    let headerSize = headerFont.pointSize
    let bodySize = bodyFont.pointSize
    var keys: [BlockRenderer.Key] = []
    for cell in table.header {
      for tex in Self.cellFormulas(cell) {
        keys.append(InlineMath.key(tex, size: headerSize, dark: dark))
      }
    }
    for row in table.rows {
      for cell in row {
        for tex in Self.cellFormulas(cell) {
          keys.append(InlineMath.key(tex, size: bodySize, dark: dark))
        }
      }
    }
    return keys
  }

  var body: some View {
    let _ = dynamicTypeSize
    let columnCount = max(table.header.count, table.rows.map(\.count).max() ?? 0)
    if columnCount > 0 {
      let alignments = MarkdownTableColumnAlignment.normalized(table.alignments, columnCount: columnCount)
      let rowCount = 1 + table.rows.count
      let headerUIFont = headerFont
      let bodyUIFont = bodyFont
      let mathKeys = inlineMathKeys

      VStack(alignment: .leading, spacing: 2) {
        ScrollView(.horizontal) {
          let grid = TableGridLayout(
            columnCount: columnCount,
            rowCount: rowCount,
            alignments: alignments,
            availableWidth: containerWidth > 0 ? containerWidth : nil,
            minRowHeight: ceil(bodyUIFont.lineHeight)
          )
          if selectable {
            SelectableTable(
              cells: selectableCells(
                columns: columnCount, alignments: alignments, header: headerUIFont, body: bodyUIFont),
              grid: grid, onReply: onReply)
          } else {
            grid {
              ForEach(0..<columnCount, id: \.self) { col in
                let cell = col < table.header.count ? table.header[col] : AttributedString()
                plainCell(cell, isHeader: true, alignment: alignments[col], font: headerUIFont)
              }
              ForEach(0..<table.rows.count, id: \.self) { rowIndex in
                let row = table.rows[rowIndex]
                ForEach(0..<columnCount, id: \.self) { col in
                  let cell = col < row.count ? row[col] : AttributedString()
                  plainCell(cell, isHeader: false, alignment: alignments[col], font: bodyUIFont)
                }
              }
              Rectangle().fill(Palette.line)
              ForEach(0..<table.rows.count, id: \.self) { rowIndex in
                Rectangle().fill(rowIndex == table.rows.count - 1 ? Palette.line : Palette.lineSubtle)
              }
            }
          }
        }
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: MarkdownTableScrollEdgeState.self) { geo in
          MarkdownTableScrollEdgeState.resolve(
            offsetX: Double(geo.contentOffset.x),
            contentWidth: Double(geo.contentSize.width),
            containerWidth: Double(geo.containerSize.width),
            leadingInset: Double(geo.contentInsets.leading)
          )
        } action: { _, next in
          if scrollEdges != next {
            scrollEdges = next
          }
        }
        .mask { horizontalEdgeMask }

        HStack(spacing: 8) {
          if scrollEdges.isScrollable {
            HStack(spacing: 4) {
              if scrollEdges.canScrollLeft {
                Image(icon: .chevronLeft)
                  .font(Typography.icon(10))
              }
              Text("Swipe to view more")
                .font(.caption2)
              if scrollEdges.canScrollRight {
                Image(icon: .chevronRight)
                  .font(Typography.icon(10))
              }
            }
            .foregroundStyle(Palette.threadFaint)
            .accessibilityHidden(true)
          }
          Spacer(minLength: 0)
          Button {
            UIPasteboard.general.string = Self.markdown(table, alignments: alignments)
            copied = true
          } label: {
            Image(icon: copied ? .check : .copy)
              .font(Typography.icon(12))
              .foregroundStyle(copied ? Palette.ok : Palette.threadFaint)
              .frame(width: 28, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(copied ? "Copied" : "Copy table")
          .sensoryFeedback(.selection, trigger: copied)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .onGeometryChange(for: CGFloat.self) { proxy in
        let width = proxy.size.width
        return width.isFinite && width > 0 ? width : 0
      } action: { newWidth in
        if GeometrySafety.valueChangedMeaningfully(from: containerWidth, to: newWidth) {
          containerWidth = newWidth
        }
        if newWidth > 0 { Self.lastWidth = newWidth }
      }
      .task(id: mathKeys) {
        guard !mathKeys.isEmpty else { return }
        await BlockRenderer.shared.keepAlive(mathKeys)
      }
      .task(id: copied) {
        guard copied else { return }
        try? await Task.sleep(for: .seconds(1.5))
        if !Task.isCancelled { copied = false }
      }
    }
  }

  /// A cell of a table that is only looked at, such as a preview's or a thumbnail's.
  private func plainCell(
    _ cell: AttributedString,
    isHeader: Bool,
    alignment: MarkdownTableColumnAlignment,
    font: UIFont
  ) -> some View {
    lightweightCellText(cell, isHeader: isHeader, font: font)
      .font(Font(font))
      .foregroundStyle(isHeader ? Palette.ink3 : Palette.prose)
      .lineSpacing(isHeader ? 3 : 4)
      .multilineTextAlignment(alignment.swiftUITextAlignment)
  }

  /// Every cell's text, row by row from the header, for a table whose text can be selected.
  private func selectableCells(
    columns: Int, alignments: [MarkdownTableColumnAlignment], header: UIFont, body: UIFont
  ) -> [NSAttributedString] {
    ([table.header] + table.rows).enumerated().flatMap { index, row in
      (0..<columns).map { col in
        selectableCellText(
          col < row.count ? row[col] : AttributedString(), isHeader: index == 0, alignment: alignments[col],
          font: index == 0 ? header : body)
      }
    }
  }

  private func selectableCellText(
    _ cell: AttributedString,
    isHeader: Bool,
    alignment: MarkdownTableColumnAlignment,
    font: UIFont
  ) -> NSAttributedString {
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let attributed = ReplyAttributes(
      font: font,
      color: UIColor(isHeader ? Palette.ink3 : Palette.prose),
      alignment: alignment.nsTextAlignment,
      lineSpacing: isHeader ? 3 : 4,
      pr: pr,
      references: context,
      traits: traits,
      baseSize: isHeader ? 13 : 14,
      baseStyle: isHeader ? .footnote : .subheadline,
      codeChoice: codeTextSize
    ).make(cell)
    return marks.apply(to: attributed)
  }

  /// Soft horizontal alpha mask driven by `onScrollGeometryChange`, fading overhanging left/right
  /// content cleanly over any surface or theme background.
  private var horizontalEdgeMask: some View {
    GeometryReader { proxy in
      let width = max(1, proxy.size.width)
      let fadeFraction = min(0.18, 24 / width)
      let stops: [Gradient.Stop] =
        switch (scrollEdges.canScrollLeft, scrollEdges.canScrollRight) {
        case (false, false):
          [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        case (false, true):
          [
            .init(color: .black, location: 0),
            .init(color: .black, location: max(0, 1 - fadeFraction)),
            .init(color: .clear, location: 1),
          ]
        case (true, false):
          [
            .init(color: .clear, location: 0),
            .init(color: .black, location: min(1, fadeFraction)),
            .init(color: .black, location: 1),
          ]
        case (true, true):
          [
            .init(color: .clear, location: 0),
            .init(color: .black, location: min(1, fadeFraction)),
            .init(color: .black, location: max(0, 1 - fadeFraction)),
            .init(color: .clear, location: 1),
          ]
        }
      LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }
  }

  /// Lightweight SwiftUI `Text` renderer used when `selectable == false` (such as thumbnails),
  /// keeping inline code, bold, links, and KaTeX formulas styled consistently with prose.
  private func lightweightCellText(_ cell: AttributedString, isHeader: Bool, font: UIFont) -> Text {
    let linkedCell = marks.apply(to: Self.linked(cell))
    let dark = colorScheme == .dark
    let size = font.pointSize
    let codeFont = Font(
      ReplyType.inlineCode(
        for: font, baseSize: isHeader ? 13 : 14, style: isHeader ? .footnote : .subheadline, codeChoice: codeTextSize))
    let codeTraits = TextSizeChoice.effectiveTraits(codeTextSize)
    var parts: [Text] = []
    for run in linkedCell.runs {
      var piece = AttributedString(linkedCell[run.range])
      if let ref = run[ThreadRefAttribute.self] {
        parts.append(ref.text(piece, points: size, dark: dark))
      } else if run.inlinePresentationIntent?.contains(.code) == true,
        let tex = MathMarkup.tex(String(piece.characters))
      {
        parts.append(InlineMath.text(tex, size: size, dark: dark, codeTraits: codeTraits))
      } else if run.inlinePresentationIntent?.contains(.code) == true {
        piece.font = codeFont
        piece.backgroundColor = Palette.codeInlineBg
        piece.foregroundColor = Palette.codeInline
        parts.append(Text(piece))
      } else {
        if run.link != nil {
          piece.foregroundColor = Palette.ink
          piece.underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.lineStrong)
        } else if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
          piece.foregroundColor = Palette.ink
          if isHeader {
            piece.font = Font(
              Typography.system(13, .semibold, like: .footnote, for: textRole, traitsOverride: textTraits))
          }
        }
        parts.append(Text(piece))
      }
    }
    return BalancedReduce.reduce(parts) { Text("\($0)\($1)") } ?? Text(verbatim: "")
  }

  /// Extracts every inline LaTeX formula inside a cell for `BlockRenderer` keep-alive.
  private static func cellFormulas(_ cell: AttributedString) -> [String] {
    cell.runs.compactMap { run in
      run.inlinePresentationIntent?.contains(.code) == true
        ? MathMarkup.tex(String(cell[run.range].characters)) : nil
    }
  }

  private static func tabularDigits(_ font: UIFont) -> UIFont {
    let feature: [UIFontDescriptor.FeatureKey: Int] = [
      .type: kNumberSpacingType, .selector: kMonospacedNumbersSelector,
    ]
    return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: 0)
  }

  private static func markdown(_ table: DocumentTable, alignments: [MarkdownTableColumnAlignment]) -> String {
    func escape(_ cell: AttributedString) -> String {
      // 复制表格时将行内公式还原为 `$...$`，避免私用区哨兵字符写入剪贴板。
      var raw = ""
      for run in cell.runs {
        let text = String(cell[run.range].characters)
        if run.inlinePresentationIntent?.contains(.code) == true, let tex = MathMarkup.tex(text) {
          raw += "$\(tex)$"
        } else {
          raw += MathMarkup.stripSentinel(text)
        }
      }
      return raw.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }
    let columnCount = alignments.count
    let pad = { (row: [AttributedString]) -> [AttributedString] in
      (0..<columnCount).map { $0 < row.count ? row[$0] : AttributedString() }
    }
    let header = "| " + pad(table.header).map(escape).joined(separator: " | ") + " |"
    let sep = "| " + alignments.map(\.markdownSeparator).joined(separator: " | ") + " |"
    let body = table.rows.map { row in "| " + pad(row).map(escape).joined(separator: " | ") + " |" }
    return ([header, sep] + body).joined(separator: "\n")
  }

  /// Wraps local file links inside table cells with the internal `kettu-file` scheme so SwiftUI's
  /// `Text` reliably routes taps through `openURL` even for schemeless relative and POSIX paths.
  private static func linked(_ cell: AttributedString) -> AttributedString {
    var out = cell
    for run in out.runs {
      if let url = run.link, let wrapped = LocalFileLink.wrap(url) {
        out[run.range].link = wrapped
      } else if let imageURL = run.imageURL {
        if let wrapped = LocalFileLink.wrap(imageURL) {
          out[run.range].link = wrapped
        } else if imageURL.scheme == "http" || imageURL.scheme == "https" {
          out[run.range].link = imageURL
        }
      }
    }
    return out
  }
}

/// Dedicated 2D SwiftUI `Layout` for Markdown tables: measures natural column widths across all
/// rows, allocates mobile-bounded column widths via `MarkdownTableLayout`, top-aligns every cell,
/// preserves Markdown column alignment, and places full-width horizontal rules between rows.
private struct TableGridLayout: Layout, Equatable {
  struct Cache {
    var availableWidth: CGFloat?
    var columnWidths: [CGFloat] = []
    var rowHeights: [CGFloat] = []
    var cellSizes: [[CGSize]] = []
    var totalWidth: CGFloat = 0
    var totalHeight: CGFloat = 0
    var isValid = false
  }

  let columnCount: Int
  let rowCount: Int
  let alignments: [MarkdownTableColumnAlignment]
  let availableWidth: CGFloat?
  let minRowHeight: CGFloat
  var columnSpacing: CGFloat = 16
  var leadingInset: CGFloat = 4
  var trailingOverflowInset: CGFloat = 20
  var headerTopPadding: CGFloat = 6
  var headerBottomPadding: CGFloat = 8
  var bodyVerticalPadding: CGFloat = 9
  var headerRuleHeight: CGFloat = 1
  var rowRuleHeight: CGFloat = 0.5

  func makeCache(subviews: Subviews) -> Cache {
    Cache()
  }

  func updateCache(_ cache: inout Cache, subviews: Subviews) {
    cache.isValid = false
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
    measure(subviews: subviews, cache: &cache)
    return CGSize(width: cache.totalWidth, height: cache.totalHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
    measure(subviews: subviews, cache: &cache)
    let places = places(cache, in: bounds)
    for (subview, place) in zip(subviews, places.cells + places.rules) {
      subview.place(at: place.origin, anchor: .topLeading, proposal: ProposedViewSize(place.size))
    }
  }

  /// Where the cells go, row by row and each as wide as its column, and the rule under each row.
  func places(_ cache: Cache, in bounds: CGRect) -> (cells: [CGRect], rules: [CGRect]) {
    guard columnCount > 0, rowCount > 0, cache.columnWidths.count == columnCount else { return ([], []) }
    var cells: [CGRect] = []
    var rules: [CGRect] = []
    var y = bounds.minY

    for row in 0..<rowCount {
      let topPad = row == 0 ? headerTopPadding : bodyVerticalPadding
      let bottomPad = row == 0 ? headerBottomPadding : bodyVerticalPadding
      var x = bounds.minX + leadingInset

      for col in 0..<columnCount {
        let colWidth = cache.columnWidths[col]
        let cellSize = cache.cellSizes[row][col]
        let placedWidth = min(colWidth, cellSize.width)
        let alignment = col < alignments.count ? alignments[col] : .leading
        let cellX: CGFloat =
          switch alignment {
          case .leading: x
          case .center: x + (colWidth - placedWidth) / 2
          case .trailing: x + (colWidth - placedWidth)
          }
        cells.append(CGRect(x: cellX, y: y + topPad, width: colWidth, height: cellSize.height))
        x += colWidth + columnSpacing
      }

      y += topPad + cache.rowHeights[row] + bottomPad
      let ruleHeight = row == 0 ? headerRuleHeight : rowRuleHeight
      rules.append(CGRect(x: bounds.minX, y: y, width: bounds.width, height: ruleHeight))
      y += ruleHeight
    }
    return (cells, rules)
  }

  private func measure(subviews: Subviews, cache: inout Cache) {
    if cache.isValid, cache.availableWidth == availableWidth { return }
    cache = measured(
      natural: { index in index < subviews.count ? subviews[index].sizeThatFits(.unspecified).width : 0 },
      fitted: { index, width in
        index < subviews.count ? subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) : .zero
      })
  }

  /// The table's measures, from the width each cell takes on one line and its size in its column;
  /// cells are counted row by row.
  func measured(natural: (Int) -> CGFloat, fitted: (Int, CGFloat) -> CGSize) -> Cache {
    guard columnCount > 0, rowCount > 0 else { return Cache(availableWidth: availableWidth, isValid: true) }

    var naturalWidths = Array(repeating: 0.0, count: columnCount)
    for row in 0..<rowCount {
      for col in 0..<columnCount {
        let measured = GeometrySafety.nonNegativeFinite(natural(row * columnCount + col))
        naturalWidths[col] = max(naturalWidths[col], Double(measured))
      }
    }

    let baseInsets = Double(leadingInset * 2)
    let effectiveAvailable: Double? = availableWidth.flatMap { width in
      width.isFinite && width > 0 ? max(0, Double(width) - baseInsets) : nil
    }
    let resolvedWidths = MarkdownTableLayout.columnWidths(
      naturalWidths: naturalWidths,
      availableWidth: effectiveAvailable,
      columnSpacing: Double(columnSpacing)
    ).map { CGFloat($0) }

    var rowHeights = Array(repeating: CGFloat(0), count: rowCount)
    var cellSizes = Array(repeating: Array(repeating: CGSize.zero, count: columnCount), count: rowCount)
    for row in 0..<rowCount {
      var tallest: CGFloat = 0
      for col in 0..<columnCount {
        let colWidth = resolvedWidths[col]
        let size = fitted(row * columnCount + col, colWidth)
        let safeSize = CGSize(
          width: min(colWidth, GeometrySafety.nonNegativeFinite(size.width)),
          height: GeometrySafety.nonNegativeFinite(size.height)
        )
        cellSizes[row][col] = safeSize
        tallest = max(tallest, safeSize.height)
      }
      rowHeights[row] = tallest > 0 ? tallest : minRowHeight
    }

    let contentWidth = resolvedWidths.reduce(0, +) + CGFloat(max(0, columnCount - 1)) * columnSpacing
    let fitsContainer =
      availableWidth.map { $0.isFinite && $0 > 0 && leadingInset + contentWidth + leadingInset <= $0 }
      ?? true
    let trailingInset = fitsContainer ? leadingInset : trailingOverflowInset
    let totalWidth = leadingInset + contentWidth + trailingInset

    var totalHeight: CGFloat = 0
    for row in 0..<rowCount {
      let topPad = row == 0 ? headerTopPadding : bodyVerticalPadding
      let bottomPad = row == 0 ? headerBottomPadding : bodyVerticalPadding
      let ruleHeight = row == 0 ? headerRuleHeight : rowRuleHeight
      totalHeight += topPad + rowHeights[row] + bottomPad + ruleHeight
    }

    return Cache(
      availableWidth: availableWidth,
      columnWidths: resolvedWidths,
      rowHeights: rowHeights,
      cellSizes: cellSizes,
      totalWidth: GeometrySafety.nonNegativeFinite(totalWidth),
      totalHeight: GeometrySafety.nonNegativeFinite(totalHeight),
      isValid: true
    )
  }
}

/// A table whose text can be selected, as one view that holds a text for each cell: a SwiftUI view
/// for each made a reply with a table the slowest row to scroll in.
private struct SelectableTable: UIViewRepresentable {
  /// Row by row, the header first.
  let cells: [NSAttributedString]
  let grid: TableGridLayout
  let onReply: ((String) -> Void)?

  func makeUIView(context: Context) -> SelectableTableView {
    context.coordinator.threadRefs = context.environment.threadRefs
    return SelectableTableView(coordinator: context.coordinator)
  }

  func updateUIView(_ view: SelectableTableView, context: Context) {
    context.coordinator.onReply = onReply
    context.coordinator.sideChat = context.environment.sideChatPassage
    context.coordinator.openURL = context.environment.openURL
    context.coordinator.threadRefs = context.environment.threadRefs
    view.show(cells, grid)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelectableTableView, context: Context) -> CGSize? {
    // The cells first, as a size may be asked before the update.
    uiView.show(cells, grid)
    return uiView.size
  }

  func makeCoordinator() -> ReplyTextCoordinator { ReplyTextCoordinator(onReply: onReply) }
}

private final class SelectableTableView: UIView {
  private let coordinator: ReplyTextCoordinator
  private var cells: [ReplyTextView] = []
  private var rules: [UIView] = []
  private var grid: TableGridLayout?
  private var measures = TableGridLayout.Cache()

  var size: CGSize { CGSize(width: measures.totalWidth, height: measures.totalHeight) }

  init(coordinator: ReplyTextCoordinator) {
    self.coordinator = coordinator
    super.init(frame: .zero)
    backgroundColor = .clear
    registerForTraitChanges([KettuThemeGenerationTrait.self]) { (self: SelectableTableView, _: UITraitCollection) in
      self.colorRules()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ texts: [NSAttributedString], _ next: TableGridLayout) {
    var changed = grid != next || cells.count != texts.count
    while cells.count > texts.count { cells.removeLast().removeFromSuperview() }
    for (index, text) in texts.enumerated() {
      if index == cells.count {
        let cell = ReplyTextView(coordinator: coordinator)
        cells.append(cell)
        addSubview(cell)
      }
      guard !text.isEqual(to: cells[index].text) else { continue }
      cells[index].setText(text, invalidateSize: false)
      changed = true
    }
    guard changed else { return }
    grid = next
    while rules.count > next.rowCount { rules.removeLast().removeFromSuperview() }
    while rules.count < next.rowCount {
      let rule = UIView()
      rule.isUserInteractionEnabled = false
      rules.append(rule)
      addSubview(rule)
    }
    colorRules()
    measures = next.measured(
      natural: { cells[$0].size(for: nil).width },
      fitted: { index, width in CGSize(width: width, height: cells[index].size(for: max(width, 1)).height) })
    setNeedsLayout()
  }

  private func colorRules() {
    for (index, rule) in rules.enumerated() {
      let strong = index == 0 || index == rules.count - 1
      rule.backgroundColor = UIColor(strong ? Palette.line : Palette.lineSubtle)
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let grid else { return }
    let places = grid.places(measures, in: bounds)
    for (cell, place) in zip(cells, places.cells) { cell.frame = place }
    // On whole pixels, so every rule is as sharp and as thick as the next.
    let scale = max(1, traitCollection.displayScale)
    for (rule, place) in zip(rules, places.rules) {
      let top = (place.minY * scale).rounded() / scale
      let bottom = max(top + 1 / scale, (place.maxY * scale).rounded() / scale)
      rule.frame = CGRect(x: place.minX, y: top, width: place.width, height: bottom - top)
    }
  }
}

private extension MarkdownTableColumnAlignment {
  var nsTextAlignment: NSTextAlignment {
    switch self {
    case .leading: .left
    case .center: .center
    case .trailing: .right
    }
  }

  var swiftUITextAlignment: TextAlignment {
    switch self {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }
}

/// A picture that is a file of the version, read from the host; its description while it loads
/// or when it cannot.
struct ArtifactImage: View {
  let path: String
  let alt: String
  let version: Int
  let files: ArtifactSchemeHandler
  var fit = false
  @State private var image: UIImage?
  @State private var failed = false

  /// 缓存已解码的产物图片，避免滚动复用或切换视图时重复解码。
  private static let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 48 * 1024 * 1024
    return cache
  }()

  private nonisolated static func decode(_ data: Data) -> UIImage? {
    // 大图在后台按最大边 2048px 降采样解码，兼顾高清与内存/帧率。
    let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
    if let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) {
      let thumbOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048,
      ]
      if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
        return UIImage(cgImage: cg)
      }
    }
    return UIImage(data: data)?.preparingForDisplay()
  }

  var body: some View {
    Group {
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: fit ? .infinity : image.size.width, maxHeight: fit ? .infinity : nil)
          .accessibilityLabel(alt)
      } else {
        VStack(spacing: 6) {
          if failed {
            Image(icon: .image).font(Typography.icon(16)).accessibilityHidden(true)
          } else {
            ProgressView()
          }
          if !alt.isEmpty { Text(alt).font(.caption).multilineTextAlignment(.center) }
        }
        .foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
    .task(id: "\(files.cacheScope)/\(version)/\(path)") {
      let key = "\(files.cacheScope)/\(version)/\(path)" as NSString
      if let cached = Self.cache.object(forKey: key) {
        image = cached
        return
      }
      guard !path.isEmpty, let data = try? await files.file(version, path: path) else {
        failed = true
        return
      }
      let decoded: UIImage?
      if path.lowercased().hasSuffix(".svg"), let svg = String(data: data, encoding: .utf8),
        svg.range(of: "<svg", options: .caseInsensitive) != nil
      {
        decoded = await BlockRenderer.shared.renderSvg(svg)?.image
      } else {
        decoded = await Task.detached(priority: .userInitiated) { Self.decode(data) }.value
      }
      guard !Task.isCancelled else { return }
      guard let decoded else {
        failed = true
        return
      }
      let rawCost =
        Double(decoded.size.width) * Double(decoded.size.height) * Double(decoded.scale) * Double(decoded.scale) * 4
      let cost = GeometrySafety.safeInt(rawCost, rounding: .towardZero, in: 0...Int.max)
      Self.cache.setObject(decoded, forKey: key, cost: cost)
      image = decoded
    }
  }
}
