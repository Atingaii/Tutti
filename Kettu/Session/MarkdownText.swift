import CoreText
import KettuHighlight
import KettuKit
import SwiftUI

/// The agent's Markdown in the system font, drawn natively from Foundation's parse: block
/// structure from each run's presentation intent, inline styles from the attributed runs, and
/// every single line break kept, as the desktop keeps it in agent and user text. Inline
/// code is a pale fox orange, links and file references read as links with their site's or file's
/// icon, a pull request or an issue is a reference with its state's icon, tables are tables and a
/// task list item has its box.
struct MarkdownText: View {
  let markdown: String
  /// Nil draws the reply's own type: 16 points at the desktop's line height.
  var font: Font?
  /// Sets a document's title in a serif face, as a plan on paper has it.
  var serifTitle = false
  /// The session's project, which file references are named relative to.
  var projectPath: String?
  /// The session's pull request, whose number in the text takes its state's icon and color.
  var pr: PullRequestRef?
  /// Blocks parsed already, as a document's and a Markdown file's are; nil parses `markdown`.
  var blocks: [MarkdownBlock]?
  /// Adds Reply to the edit menu of the reply's selectable text, which hands over the selected passage.
  var onReply: ((String) -> Void)?
  /// False leaves a long press to the view around it, as the user's bubble has its own menu.
  var selectsText = true
  /// The message is still being written: its last block may be cut short, so a diagram or a
  /// picture there stays code until it is done.
  var streaming = false
  /// Draws the media files a block names under it, each under the first block that names it.
  var mediaUnder: (([MediaReference]) -> AnyView)?
  /// Draws mentions and addresses as raised chips and a leading slash command in blue, as a sent
  /// message has them.
  var chips = false
  /// The block above the text's first when the text goes on from a part of a reply drawn above
  /// it, which sets the space between them.
  var follows: MarkdownBlock.Kind?
  /// Formulas on lines of their own in the parts above, which this text's go on numbering from.
  var formulasBefore = 0
  /// Media files the parts above named, as `mediaFiles` gives them, which are not drawn again.
  var mediaBefore: Set<String> = []
  /// The sessions a sent message references, whose places `markdown` holds.
  var sent: SentSessions?
  /// Active session backing native media cards such as `ui gallery`.
  var sessionModel: SessionModel?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @AppStorage(TextSizeChoice.replyKey) private var replyTextSize = TextSizeChoice.followsInterface
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.openPullRequest) private var openPullRequest
  @Environment(\.openPluginLink) private var openPluginLink
  @Environment(\.openFileLink) private var openFileLink
  @Environment(\.githubReferences) private var references
  @Environment(\.threadMarks) private var marks
  @Environment(\.threadRefs) private var threadRefs
  @State private var mathRetention = BlockRenderer.Retention()
  @State private var nonSelectableWidth: CGFloat = 0

  var body: some View {
    let _ = dynamicTypeSize
    let context = ReferenceContext(
      table: references, repository: projectPath.flatMap { references?.repositories[$0] }, session: pr,
      enabled: references != nil)
    // Outside a thread nothing takes the sessions' places, so their titles do.
    let markdown = threadRefs == nil ? sent?.mentions.restored(markdown) ?? markdown : markdown
    let written = Self.linked(blocks ?? MarkdownBlock.text(markdown, keep: !streaming, streaming: streaming), context)
    // Before the references, whose titles are not the reply's words and name no media.
    let media =
      mediaUnder == nil ? [:] : Self.mediaByBlock(written, after: mediaBefore, nativeGallery: sessionModel != nil)
    let parsed = threadRefs.map { refs in written.map { Self.referring($0, refs, sent) } } ?? written
    let formulas = Self.formulaNumbers(parsed, after: formulasBefore)
    let dark = colorScheme == .dark
    let named = Self.named(parsed, context)
    let rawLinks: [URL] = parsed.flatMap { block -> [URL] in
      if case .table(let table) = block.kind {
        return (table.header + table.rows.flatMap { $0 }).flatMap { $0.runs.compactMap(\.link) }
      }
      return block.text.runs.compactMap(\.link)
    }
    let links: [URL] = rawLinks.filter { url in
      (url.scheme == "http" || url.scheme == "https") && (!context.enabled || GitHubReference(link: url) == nil)
    }
    // A bare number and the short form need the project's own repository.
    let repositoryOf = references != nil && (!named.isEmpty || markdown.contains("#")) ? projectPath : nil
    let replyFont = ReplyType.font(sizeChoice: replyTextSize)
    let font = self.font ?? Font(replyFont)
    let spacing = self.font == nil ? ReplyType.lineSpacing(replyFont) : Self.lineSpacing
    let inlineCodeSize = ReplyType.inlineCode(
      for: replyFont, baseSize: 16, style: .callout, codeChoice: codeTextSize
    ).pointSize
    // The reply's own type is UIKit text, which draws inline code's rounded box. Without selection,
    // as in a preview, the text is SwiftUI's, which costs far less than a text view.
    let selectable = selectsText && (onReply != nil || self.font == nil)
    let inlineKeys = Self.inlineMathKeys(
      parsed, replyFont: replyFont, replyTextSize: replyTextSize, selectable: selectable, dark: dark)
    VStack(alignment: .leading, spacing: 0) {
      if selectable && self.font == nil {
        let drawn = Drawn(
          parsed: parsed, media: media, context: context, font: replyFont, spacing: spacing,
          codeSize: inlineCodeSize)
        ForEach(Self.pieces(parsed, media: media)) { piece in
          if piece.run {
            let first = parsed[piece.range.lowerBound]
            let last = parsed[piece.range.upperBound - 1]
            SelectableReplyText(text: runText(piece.range, drawn), onReply: onReply)
              .padding(
                .top,
                Self.gap(
                  first.kind, after: piece.range.lowerBound > 0 ? parsed[piece.range.lowerBound - 1].kind : follows,
                  em: replyFont.pointSize, leading: spacing))
            if let paths = media[last.id], let mediaUnder {
              mediaUnder(paths)
            }
          } else {
            blockView(
              piece.range.lowerBound, parsed, media: media, formulas: formulas, context: context,
              replyFont: replyFont, font: font, spacing: spacing, selectable: selectable)
          }
        }
      } else {
        ForEach(Array(parsed.indices), id: \.self) { index in
          blockView(
            index, parsed, media: media, formulas: formulas, context: context,
            replyFont: replyFont, font: font, spacing: spacing, selectable: selectable)
        }
      }
    }
    .foregroundStyle(Palette.prose)
    .modifier(TextSelection(enabled: selectsText))
    .environment(\.openURL, linkAction)
    .onGeometryChange(for: CGFloat.self) { proxy in
      let width = proxy.size.width
      return width.isFinite && width > 0 ? width : 0
    } action: { newWidth in
      if !selectable, GeometrySafety.valueChangedMeaningfully(from: nonSelectableWidth, to: newWidth) {
        nonSelectableWidth = newWidth
      }
    }
    .task(id: links) { await SiteIcons.shared.load(links) }
    .task {
      mathRetention.update(inlineKeys)
      defer { mathRetention.clear() }
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }
    .onChange(of: inlineKeys) { _, next in
      mathRetention.update(next)
    }
    .task(id: repositoryOf) { if let repositoryOf { references?.needRepository(repositoryOf) } }
    .task(id: named) {
      // On screen until the row leaves it, which cancels this.
      guard let references, !named.isEmpty else { return }
      references.show(named)
      defer { references.hide(named) }
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }
  }

  /// A block drawn on its own, with the space above it and the media it names under it.
  @ViewBuilder private func blockView(
    _ index: Int, _ parsed: [MarkdownBlock], media: [Int: [MediaReference]], formulas: [Int: Int],
    context: ReferenceContext, replyFont: UIFont, font: Font, spacing: CGFloat, selectable: Bool
  ) -> some View {
    let block = parsed[index]
    let last = index == parsed.count - 1
    Group {
      switch block.kind {
      case .paragraph:
        // A paragraph that is only a media file's image link draws the file alone, under the gap.
        if media[block.id] != nil, Self.bare(block) {
          EmptyView()
        } else if selectable {
          SelectableReplyText(text: uiText(block.text, replyFont, context, baseSize: 16), onReply: onReply)
        } else {
          inline(block.text, context, leading: index == 0, replyFont: replyFont)
            .font(font).lineSpacing(spacing)
            .modifier(ChipsDrawn(on: chips))
        }
      case .heading(let level):
        Group {
          if selectable {
            let headingBase: CGFloat = level <= 2 ? 17 : 16
            SelectableReplyText(
              text: uiText(
                block.text, ReplyType.font(headingBase, weight: .semibold, sizeChoice: replyTextSize), context,
                color: Palette.ink, baseSize: headingBase),
              onReply: onReply)
          } else {
            inline(block.text, context, replyFont: replyFont)
              .font(
                serifTitle && level == 1
                  ? .system(.title3, design: .serif, weight: .semibold)
                  : level <= 2 ? .headline : .subheadline.weight(.semibold))
          }
        }
      case .listItem(let marker, let depth, let task, let continued):
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if let task {
            // A blank in the reply's font keeps the box on the first line, where the bullet goes.
            Text(verbatim: " ").font(font).frame(width: TaskBox.side).overlay { TaskBox(done: task) }
              .opacity(continued ? 0 : 1)
            // As on the desktop, a done task's text is gray and struck through.
            if selectable {
              SelectableReplyText(
                text: uiText(
                  block.text, replyFont, context, color: task ? Palette.ink3 : Palette.prose, strike: task,
                  baseSize: 16),
                onReply: onReply)
            } else {
              inline(block.text, context, replyFont: replyFont).font(font).lineSpacing(spacing)
                .foregroundStyle(task ? Palette.ink3 : Palette.prose)
                .strikethrough(task)
            }
          } else {
            // A later paragraph keeps the marker's room, so it lines up under the first.
            Text(marker).font(font).foregroundStyle(Palette.ink3).monospacedDigit()
              .opacity(continued ? 0 : 1).accessibilityHidden(continued)
            if selectable {
              SelectableReplyText(text: uiText(block.text, replyFont, context, baseSize: 16), onReply: onReply)
            } else {
              inline(block.text, context, replyFont: replyFont).font(font).lineSpacing(spacing)
            }
          }
        }
        .padding(.leading, CGFloat(depth - 1) * 18)
      case .code(let fence):
        let code = String(block.text.characters)
        let incomplete = last && (streaming || ShellBlock.fenceOpen(markdown))
        switch fence.language?.lowercased() {
        case "mermaid":
          if streaming && last {
            DiagramStreamingView(kind: "mermaid", code: code)
          } else {
            MermaidBlockView(code: code)
          }
        case "math":
          let hasContent = !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          if hasContent && !(streaming && last && MathMarkup.hasOpenCodeFence(markdown)) {
            MathBlockView(tex: code, number: formulas[block.id] ?? 1)
          } else {
            CodeFrame(code: code, fence: fence, incomplete: incomplete)
          }
        case "svg":
          if streaming && last {
            DiagramStreamingView(kind: "svg", code: code)
          } else {
            SvgBlockView(code: code, title: fence.title)
          }
        default:
          if let name = fence.card {
            ReplyCardText(
              card: ReplyCard(
                name: name, source: code, done: !(streaming && last && ShellBlock.fenceOpen(markdown))),
              font: self.font, projectPath: projectPath, pr: pr, onReply: onReply, selectsText: selectsText,
              sessionModel: sessionModel)
          } else {
            CodeFrame(code: code, fence: fence, incomplete: incomplete)
          }
        }
      case .quote(let alert):
        if let alert {
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              Image(icon: alert.icon)
                .font(Typography.icon(15))
              Text(alert.title)
                .font(
                  self.font == nil
                    ? Typography.reply(
                      14, .semibold, like: .subheadline, traits: TextSizeChoice.effectiveTraits(replyTextSize))
                    : Typography.scaled(14, .semibold, relativeTo: .subheadline))
            }
            .foregroundStyle(alert.color)
            if !block.text.characters.isEmpty {
              if selectable {
                SelectableReplyText(
                  text: uiText(block.text, replyFont, context, color: Palette.prose, baseSize: 16), onReply: onReply)
              } else {
                inline(block.text, context, replyFont: replyFont)
                  .font(font).foregroundStyle(Palette.prose)
              }
            }
          }
          .padding(.vertical, 2)
          .padding(.leading, 14)
          .overlay(alignment: .leading) { Rectangle().fill(alert.color).frame(width: 2) }
        } else {
          Group {
            if selectable {
              SelectableReplyText(
                text: uiText(block.text, replyFont, context, color: Palette.ink2, baseSize: 16), onReply: onReply)
            } else {
              inline(block.text, context, replyFont: replyFont)
                .font(font).foregroundStyle(Palette.ink2)
            }
          }
          .padding(.leading, 12)
          .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
        }
      case .rule:
        Divider()
      case .table(let table):
        DocumentTableView(
          table: table,
          selectable: selectable,
          onReply: onReply,
          context: context,
          pr: pr,
          followsReply: self.font == nil
        )
      }
    }
    .padding(.leading, Self.listIndent(index, in: parsed, font: replyFont))
    .padding(
      .top,
      Self.gap(
        block.kind, after: index > 0 ? parsed[index - 1].kind : follows,
        em: self.font == nil ? replyFont.pointSize : nil, leading: spacing))
    if let paths = media[block.id], let mediaUnder {
      mediaUnder(paths)
    }
  }

  /// What a run's text is made from, worked out once per draw.
  private struct Drawn {
    let parsed: [MarkdownBlock]
    let media: [Int: [MediaReference]]
    let context: ReferenceContext
    let font: UIFont
    let spacing: CGFloat
    let codeSize: CGFloat
  }

  /// Neighbouring text blocks drawn as one selectable text, or a block drawn on its own.
  private struct Piece: Identifiable {
    let range: Range<Int>
    let run: Bool
    let id: Int
  }

  /// A run holds about this many characters at most, so a long document is not one text.
  private static let runLength = 3000

  /// The blocks in pieces: paragraphs, headings, list items and quotes next to each other share
  /// one text, which costs far less to make and lay out than one per block, and can be selected
  /// across. A block that names media ends its run, which the media follows.
  private static func pieces(_ blocks: [MarkdownBlock], media: [Int: [MediaReference]]) -> [Piece] {
    var pieces: [Piece] = []
    var start: Int?
    var length = 0
    func close(_ end: Int) {
      guard let first = start else { return }
      pieces.append(Piece(range: first..<end, run: true, id: blocks[first].id))
      start = nil
      length = 0
    }
    for (index, block) in blocks.enumerated() {
      let text =
        switch block.kind {
        case .paragraph: !(media[block.id] != nil && bare(block))
        case .heading, .listItem: true
        case .quote(let alert): alert == nil
        default: false
        }
      guard text else {
        close(index)
        pieces.append(Piece(range: index..<index + 1, run: false, id: block.id))
        continue
      }
      if start == nil { start = index }
      length += block.text.characters.count
      if media[block.id] != nil || length >= runLength { close(index + 1) }
    }
    close(blocks.count)
    return pieces
  }

  /// A run's text, the one made before when its blocks, look and lookups are the same, so a reply
  /// drawn again makes only the runs that changed.
  private func runText(_ range: Range<Int>, _ drawn: Drawn) -> NSAttributedString {
    let look = RunLook(
      font: drawn.font.fontName, size: drawn.font.pointSize, codeSize: drawn.codeSize, spacing: drawn.spacing,
      dark: colorScheme == .dark,
      pr: pr, repository: drawn.context.repository, references: drawn.context.enabled,
      table: drawn.context.table.map(ObjectIdentifier.init), words: marks.words, current: marks.current,
      comments: marks.comments)
    let key = RunKey(
      blocks: Array(drawn.parsed[range]),
      leads: range.map { Self.listIndent($0, in: drawn.parsed, font: drawn.font) }, look: look)
    if let kept = Self.runs.object(forKey: key), kept.lookups.current == kept.read { return kept.text }
    let lookups = ReplyLookups(table: drawn.context.table)
    let text = makeRunText(range, drawn, lookups: lookups)
    // The run still being written changes with each update, so keeping it would only push out others.
    if !(streaming && range.upperBound == drawn.parsed.count) {
      Self.runs.setObject(KeptRun(text: text, lookups: lookups, read: lookups.current), forKey: key, cost: text.length)
    }
    return text
  }

  /// Runs' texts, up to 400 of them and `MarkdownBlock.keptText` of their text.
  private static let runs: NSCache<RunKey, KeptRun> = {
    let cache = NSCache<RunKey, KeptRun>()
    cache.countLimit = 400
    cache.totalCostLimit = MarkdownBlock.keptText
    return cache
  }()

  /// Lets go of the texts, parsed blocks and colored code kept for replies, as under memory
  /// pressure.
  static func trimMemory() {
    runs.removeAllObjects()
    MarkdownBlock.trimMemory()
    CodeBlockView.trimMemory()
  }

  /// How a run is drawn besides its blocks.
  private nonisolated struct RunLook: Hashable, Sendable {
    let font: String
    let size: CGFloat
    let codeSize: CGFloat
    let spacing: CGFloat
    let dark: Bool
    let pr: PullRequestRef?
    let repository: GitStatus.GitHubRepository?
    let references: Bool
    let table: ObjectIdentifier?
    let words: [String]
    let current: Bool
    let comments: [String]
  }

  /// A run's blocks, their indents and look, to find the text made of them before.
  private nonisolated final class RunKey: NSObject, Sendable {
    let blocks: [MarkdownBlock]
    let leads: [CGFloat]
    let look: RunLook
    private let hashed: Int

    init(blocks: [MarkdownBlock], leads: [CGFloat], look: RunLook) {
      self.blocks = blocks
      self.leads = leads
      self.look = look
      var hasher = Hasher()
      for block in blocks {
        hasher.combine(block.id)
        hasher.combine(block.text)
      }
      hasher.combine(leads)
      hasher.combine(look)
      hashed = hasher.finalize()
    }

    override var hash: Int { hashed }

    override func isEqual(_ object: Any?) -> Bool {
      guard let other = object as? RunKey else { return false }
      return hashed == other.hashed && leads == other.leads && look == other.look
        && blocks.elementsEqual(other.blocks) { $0.id == $1.id && $0.kind == $1.kind && $0.text == $1.text }
    }
  }

  /// A run's text as made, with what it read of the drawings, icons and references that come later.
  private final class KeptRun {
    let text: NSAttributedString
    let lookups: ReplyLookups
    let read: [AnyHashable]

    init(text: NSAttributedString, lookups: ReplyLookups, read: [AnyHashable]) {
      self.text = text
      self.lookups = lookups
      self.read = read
    }
  }

  /// A run's blocks as one text. Each block is a paragraph set in where its own view was, with the
  /// space its view had above it; a list item hangs its marker or task box before its text.
  private func makeRunText(_ range: Range<Int>, _ drawn: Drawn, lookups: ReplyLookups) -> NSAttributedString {
    let blocks = drawn.parsed
    let font = drawn.font
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let out = NSMutableAttributedString()
    for index in range {
      let block = blocks[index]
      var blockFont = font
      var baseSize: CGFloat = 16
      var color = Palette.prose
      var strike = false
      var lead = Self.listIndent(index, in: blocks, font: font)
      var hang = lead
      var mark: NSAttributedString?
      var bar = false
      switch block.kind {
      case .heading(let level):
        baseSize = level <= 2 ? 17 : 16
        blockFont = ReplyType.font(baseSize, weight: .semibold, sizeChoice: replyTextSize)
        color = Palette.ink
      case .listItem(let marker, let depth, let task, let continued):
        let indent = CGFloat(depth - 1) * 18
        let width: CGFloat
        if let task {
          // As on the desktop, a done task's text is gray and struck through.
          color = task ? Palette.ink3 : Palette.prose
          strike = task
          width = TaskBox.side
          if !continued { mark = TaskBox.mark(done: task, font: font, traits: traits) }
        } else {
          let digits = Self.digits(font)
          width = (marker as NSString).size(withAttributes: [.font: digits]).width
          if !continued {
            mark = NSAttributedString(
              string: marker, attributes: [.font: digits, .foregroundColor: UIColor(Palette.ink3)])
          }
        }
        // A later paragraph of the item lines up under its first.
        hang = indent + width + 8
        lead = continued ? hang : indent
      case .quote(nil):
        color = Palette.ink2
        lead += 12
        hang = lead
        bar = true
      default: break
      }
      let text = NSMutableAttributedString()
      if let mark {
        text.append(mark)
        text.append(NSAttributedString(string: "\t", attributes: [.font: font]))
      }
      text.append(
        ReplyAttributes(
          font: blockFont, color: UIColor(color), strike: strike, pr: pr, references: drawn.context, traits: traits,
          baseSize: baseSize, baseStyle: .callout, codeChoice: codeTextSize, lookups: lookups
        ).make(block.text))
      let first = NSMutableParagraphStyle()
      first.lineSpacing = ReplyType.lineSpacing(blockFont)
      first.firstLineHeadIndent = lead
      first.headIndent = hang
      first.tabStops = mark == nil ? [] : [NSTextTab(textAlignment: .natural, location: hang)]
      if index > range.lowerBound {
        // The text puts the line spacing between paragraphs itself.
        first.paragraphSpacingBefore = max(
          0,
          Self.gap(block.kind, after: blocks[index - 1].kind, em: font.pointSize, leading: drawn.spacing)
            - first.lineSpacing)
      }
      // A line break inside the block starts a paragraph of the text, which goes on under it.
      let string = text.string as NSString
      let breakAt = string.rangeOfCharacter(from: .newlines)
      let firstEnd = breakAt.location == NSNotFound ? text.length : NSMaxRange(breakAt)
      text.addAttribute(.paragraphStyle, value: first, range: NSRange(location: 0, length: firstEnd))
      if firstEnd < text.length {
        let rest = first.mutableCopy() as! NSMutableParagraphStyle
        rest.paragraphSpacingBefore = 0
        rest.firstLineHeadIndent = hang
        text.addAttribute(
          .paragraphStyle, value: rest, range: NSRange(location: firstEnd, length: text.length - firstEnd))
      }
      if bar {
        let color = UIColor(Palette.lineStrong).resolvedColor(with: traits)
        text.addAttribute(
          .quoteBar, value: QuoteBar(x: lead - 12, color: color, opens: true),
          range: NSRange(location: 0, length: firstEnd))
        if firstEnd < text.length {
          text.addAttribute(
            .quoteBar, value: QuoteBar(x: lead - 12, color: color, opens: false),
            range: NSRange(location: firstEnd, length: text.length - firstEnd))
        }
      }
      if out.length > 0 {
        // The break between blocks takes the earlier block's paragraph, and nothing it draws.
        var keep = out.attributes(at: out.length - 1, effectiveRange: nil).filter {
          [.font, .paragraphStyle, .quoteBar].contains($0.key)
        }
        keep[.font] = keep[.font] ?? font
        out.append(NSAttributedString(string: "\n", attributes: keep))
      }
      out.append(text)
    }
    return marks.apply(to: out)
  }

  /// The reply's font with digits of one width, as a numbered list's markers take.
  private static func digits(_ font: UIFont) -> UIFont {
    let feature: [UIFontDescriptor.FeatureKey: Int] = [
      .type: kNumberSpacingType, .selector: kMonospacedNumbersSelector,
    ]
    return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: 0)
  }

  /// Where a code block, quote or table inside a list item starts: under the item's text, past
  /// its marker or task box.
  static func listIndent(_ index: Int, in blocks: [MarkdownBlock], font: UIFont) -> CGFloat {
    let block = blocks[index]
    if case .listItem = block.kind { return 0 }
    guard block.listDepth > 0 else { return 0 }
    let item = blocks[..<index].last {
      if case .listItem(_, let depth, _, _) = $0.kind { depth == block.listDepth } else { false }
    }
    guard case .listItem(let marker, let depth, let task, _) = item?.kind else { return 0 }
    let mark = task != nil ? TaskBox.side : (marker as NSString).size(withAttributes: [.font: font]).width
    return CGFloat(depth - 1) * 18 + ceil(mark) + 8
  }

  /// The space between lines in a font of the caller's.
  static let lineSpacing: CGFloat = 5

  /// A paragraph with no words of its own, such as one or more local image links to media files.
  private static func bare(_ block: MarkdownBlock) -> Bool {
    guard case .paragraph = block.kind else { return false }
    var hasLocalImage = false
    for run in block.text.runs {
      if let imageURL = run.imageURL {
        guard LocalFileLink.isLocalURL(imageURL) else { return false }
        hasLocalImage = true
      } else if !String(block.text[run.range].characters).allSatisfy(\.isWhitespace) {
        return false
      }
    }
    return hasLocalImage
  }

  /// The media files each block names that no block before it named, by block. Explicit Markdown
  /// images (`![alt](src)`) and `ui gallery` cards take precedence over prose/table mentions so
  /// each image renders in place without duplicating under prose blocks.
  private static func mediaByBlock(
    _ blocks: [MarkdownBlock], after before: Set<String>, nativeGallery: Bool = true
  ) -> [Int: [MediaReference]] {
    let perBlock = blocks.map { (block: $0, refs: mediaPaths($0)) }
    let explicitImages = Set(
      perBlock.flatMap(\.refs).filter { $0.origin == .image }.map { MediaReferences.sameFile($0.path) })
    var seen = before
    var out: [Int: [MediaReference]] = [:]
    for (block, refs) in perBlock {
      let kept = refs.filter { ref in
        let key = MediaReferences.sameFile(ref.path)
        if ref.origin != .image && explicitImages.contains(key) { return false }
        return seen.insert(key).inserted
      }
      // A native `ui gallery` card draws its own images, so keep its files in `seen` /
      // `explicitImages` for deduplication without attaching a second strip via `mediaUnder`.
      if !kept.isEmpty && !(nativeGallery && isGalleryCard(block)) { out[block.id] = kept }
    }
    return out
  }

  /// The media files blocks name, one entry per file.
  static func mediaFiles(_ blocks: [MarkdownBlock]) -> Set<String> {
    Set(blocks.flatMap(mediaPaths).map { MediaReferences.sameFile($0.path) })
  }

  private static func isGalleryCard(_ block: MarkdownBlock) -> Bool {
    if case .code(let fence) = block.kind, fence.card == "gallery" { true } else { false }
  }

  private static func mediaPaths(_ block: MarkdownBlock) -> [MediaReference] {
    switch block.kind {
    case .code(let fence):
      guard fence.card == "gallery" else { return [] }
      let card = ReplyCard(name: "gallery", source: String(block.text.characters), done: true)
      return MediaReferences.references(inGalleryCard: card)
    case .rule:
      return []
    case .table(let table):
      return MediaReferences.references(inTexts: table.header + table.rows.flatMap { $0 })
    default:
      return MediaReferences.references(inText: block.text)
    }
  }

  /// Each formula on a line of its own numbered in the message's order, by block.
  private static func formulaNumbers(_ blocks: [MarkdownBlock], after before: Int) -> [Int: Int] {
    var out: [Int: Int] = [:]
    for block in blocks where block.isFormula { out[block.id] = before + out.count + 1 }
    return out
  }

  /// The inline formula render keys the blocks hold, matched to each block's rendered font size
  /// (so H1/H2 headings retain and request their larger 17pt formula bitmaps as well).
  private static func inlineMathKeys(
    _ blocks: [MarkdownBlock], replyFont: UIFont, replyTextSize: Int, selectable: Bool, dark: Bool
  ) -> [BlockRenderer.Key] {
    var keys: [BlockRenderer.Key] = []
    var seen: Set<BlockRenderer.Key> = []
    let headingPointSize = ReplyType.font(17, weight: .semibold, sizeChoice: replyTextSize).pointSize
    for block in blocks {
      let pointSize: CGFloat
      if selectable, case .heading(let level) = block.kind, level <= 2 {
        pointSize = headingPointSize
      } else {
        pointSize = replyFont.pointSize
      }
      for run in block.text.runs where run.inlinePresentationIntent?.contains(.code) == true {
        if let tex = MathMarkup.tex(String(block.text[run.range].characters)) {
          let key = InlineMath.key(tex, size: pointSize, dark: dark)
          if seen.insert(key).inserted {
            keys.append(key)
          }
        }
      }
    }
    return keys
  }

  /// The block with the sessions and Bot requests it names put in as references.
  private static func referring(
    _ block: MarkdownBlock, _ refs: ThreadRefDirectory, _ sent: SentSessions?
  ) -> MarkdownBlock {
    var block = block
    switch block.kind {
    case .code:
      if let sent { block.text = AttributedString(sent.mentions.restored(String(block.text.characters))) }
    case .rule: break
    case .table(var table):
      table.header = table.header.map { refs.linking($0, sent: sent) }
      table.rows = table.rows.map { $0.map { refs.linking($0, sent: sent) } }
      let listDepth = block.listDepth
      block = MarkdownBlock(id: block.id, kind: .table(table), text: block.text)
      block.listDepth = listDepth
    default: block.text = refs.linking(block.text, sent: sent)
    }
    return block
  }

  /// The blocks with the references written in their prose made links.
  private static func linked(_ blocks: [MarkdownBlock], _ context: ReferenceContext) -> [MarkdownBlock] {
    guard context.enabled else { return blocks }
    return blocks.map { block in
      switch block.kind {
      case .code, .rule: return block
      case .table(let table):
        var updated = table
        updated.header = table.header.map { context.linkingMentions(in: $0) }
        updated.rows = table.rows.map { $0.map { context.linkingMentions(in: $0) } }
        var linked = MarkdownBlock(id: block.id, kind: .table(updated), text: block.text)
        linked.listDepth = block.listDepth
        return linked
      default:
        var linked = block
        linked.text = context.linkingMentions(in: block.text)
        return linked
      }
    }
  }

  /// Each pull request and issue the blocks name, once.
  private static func named(_ blocks: [MarkdownBlock], _ context: ReferenceContext) -> [GitHubReference] {
    var named: [GitHubReference] = []
    for block in blocks {
      let texts: [AttributedString] =
        if case .table(let table) = block.kind {
          table.header + table.rows.flatMap { $0 }
        } else {
          [block.text]
        }
      for text in texts {
        for reference in context.references(in: text) where !named.contains(reference) {
          named.append(reference)
        }
      }
    }
    return named
  }

  /// A pull request, plugin link, or local file-path link opens in its viewer/sheet; web links ask
  /// before leaving the app.
  private var linkAction: OpenURLAction {
    OpenURLAction { [openPullRequest, openPluginLink, openFileLink, threadRefs] url in
      if threadRefs?.open(url) == true { return .handled }
      if openPullRequest?(url) == true || openPluginLink?(url) == true { return .handled }
      if openFileLink?(url) == true { return .handled }
      if LinkConfirmation.shared.ask(url) { return .handled }
      return url.scheme == "mailto" ? .systemAction : .discarded
    }
  }

  /// A block as UIKit text for the selectable reply, its icons drawn for the current appearance.
  private func uiText(
    _ text: AttributedString, _ font: UIFont, _ context: ReferenceContext, color: Color = Palette.prose,
    strike: Bool = false, baseSize: CGFloat = 16
  ) -> NSAttributedString {
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    return marks.apply(
      to: ReplyAttributes(
        font: font, color: UIColor(color), strike: strike, pr: pr, references: context, traits: traits,
        baseSize: baseSize, baseStyle: .callout, codeChoice: codeTextSize
      ).make(text))
  }

  /// A block's runs as one text, with a link's site or file icon before it: a gray globe for a site
  /// without one.
  private func inline(
    _ text: AttributedString, _ context: ReferenceContext, leading: Bool = false, replyFont: UIFont
  ) -> Text {
    let text = marks.apply(to: text)
    let replyPointSize = replyFont.pointSize
    let codeTraits = TextSizeChoice.effectiveTraits(codeTextSize)
    let inlineCodeFont =
      self.font == nil
      ? Font(ReplyType.inlineCode(for: replyFont, baseSize: 16, style: .callout, codeChoice: codeTextSize))
      : Typography.codeMono(13.5, relativeTo: .callout, traits: codeTraits)
    var parts: [Text] = []
    var first = leading && chips
    var chip: (id: Int, parts: [Text])?
    for run in text.runs {
      var piece = AttributedString(text[run.range])
      let ref = run[ThreadRefAttribute.self]
      if let done = chip, done.id != ref?.chip {
        parts.append(SentChips.session(done.parts))
        chip = nil
      }
      if let ref {
        first = false
        let drawn = ref.text(
          piece, points: self.font == nil ? replyPointSize : UIFont.preferredFont(forTextStyle: .callout).pointSize,
          dark: colorScheme == .dark)
        if chips, let id = ref.chip {
          chip = (id, (chip?.parts ?? []) + [drawn])
        } else {
          parts.append(drawn)
        }
        continue
      }
      if first, run.link == nil, run.inlinePresentationIntent?.contains(.code) != true,
        let (command, rest) = SentChips.command(piece)
      {
        parts.append(command)
        piece = rest
      }
      first = false
      if chips, let url = run.link, url.scheme == "http" || url.scheme == "https" {
        parts.append(SentChips.link(url, context: context))
      } else if let url = run.link {
        let web = url.scheme == "http" || url.scheme == "https"
        if !web, let wrapped = LocalFileLink.wrap(url) { piece.link = wrapped }
        piece.foregroundColor = Palette.ink
        piece.underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.lineStrong)
        if let reference = context.reference(url, text: String(piece.characters)) {
          parts.append(
            Text(Image(icon: reference.look.icon)).font(Typography.icon(15))
              .foregroundStyle(reference.look.color))
          parts.append(Text(verbatim: "\u{2009}"))
          // A bare address reads as the short form and the title; the agent's own words stay.
          if let short = reference.short {
            var name = AttributedString(short)
            name.mergeAttributes(piece.runs.first?.attributes ?? AttributeContainer())
            parts.append(Text(name).fontWeight(.medium))
            if let title = reference.title {
              var quiet = AttributedString(" · " + title)
              quiet.mergeAttributes(piece.runs.first?.attributes ?? AttributeContainer())
              quiet.foregroundColor = Palette.ink3
              parts.append(Text(quiet))
            }
          } else {
            parts.append(Text(piece))
          }
          continue
        }
        if let pr, url.absoluteString == pr.url {
          parts.append(
            Text(Image(icon: PullRequestLook.icon(pr.state))).font(Typography.icon(15))
              .foregroundStyle(PullRequestLook.color(pr.state)))
        } else if web, let icon = SiteIcons.shared.icon(for: url), let image = icon.cgImage {
          parts.append(Text(Image(decorative: image, scale: icon.scale)).baselineOffset(-3))
        } else {
          let target = LocalFileLink.displayPath(for: url) ?? url.relativeString
          let isImage = !web && FilePath.mediaKind(LocalFileLink.splitLineSuffix(target).path) == .image
          parts.append(
            Text(Image(icon: web ? .globe : (isImage ? .image : .doc))).font(Typography.icon(15))
              .foregroundStyle(web ? Palette.ink3 : FileReference.color))
        }
        parts.append(Text(verbatim: "\u{2009}"))
        if web {
          parts.append(Text(piece))
        } else {
          let line = FileReference.split(String(piece.characters)).1
          var head = piece
          head.characters.removeLast(line.count)
          parts.append(Text(head))
          if !line.isEmpty {
            var linePiece = AttributedString(line)
            linePiece.link = piece.link
            linePiece.foregroundColor = Palette.ink3
            parts.append(Text(linePiece))
          }
        }
      } else if let imageURL = run.imageURL, imageURL.scheme == "http" || imageURL.scheme == "https" {
        let label = String(piece.characters).trimmingCharacters(in: .whitespaces)
        var linked = AttributedString(
          label.isEmpty ? (imageURL.host(percentEncoded: false) ?? imageURL.absoluteString) : label)
        linked.link = imageURL
        linked.foregroundColor = Palette.ink
        linked.underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.lineStrong)
        if let icon = SiteIcons.shared.icon(for: imageURL), let image = icon.cgImage {
          parts.append(Text(Image(decorative: image, scale: icon.scale)).baselineOffset(-3))
        } else {
          parts.append(Text(Image(icon: .globe)).font(Typography.icon(15)).foregroundStyle(Palette.ink3))
        }
        parts.append(Text(verbatim: "\u{2009}"))
        parts.append(Text(linked))
      } else if run.inlinePresentationIntent?.contains(.code) == true,
        let tex = MathMarkup.tex(String(piece.characters))
      {
        let capWidth: CGFloat? = nonSelectableWidth > 48 ? max(48, nonSelectableWidth - 24) : nil
        parts.append(
          InlineMath.text(
            tex, size: replyPointSize, dark: colorScheme == .dark, maxWidth: capWidth, codeTraits: codeTraits))
      } else if run.inlinePresentationIntent?.contains(.code) == true {
        piece.font = inlineCodeFont
        piece.backgroundColor = Palette.codeInlineBg
        piece.foregroundColor = Palette.codeInline
        parts.append(Text(piece))
      } else if let pr, String(piece.characters).contains("#\(pr.number)") {
        parts.append(contentsOf: Self.pullRequest(piece, pr))
      } else if chips, let split = SentChips.texts(piece, context: context) {
        parts.append(contentsOf: split)
      } else {
        parts.append(Text(piece))
      }
    }
    if let chip { parts.append(SentChips.session(chip.parts)) }
    // Balanced binary reduction keeps `Text.Storage` depth O(log N) instead of O(N), preventing
    // main-thread `SIGSEGV` stack overflows on messages with thousands of inline runs or chips.
    return BalancedReduce.reduce(parts) { Text("\($0)\($1)") } ?? Text(verbatim: "")
  }

  /// The space above a block. The reply's own text, `em` its size, keeps the desktop's rhythm: a
  /// list's items close together and hung under their lead-in, more room after a list and above a
  /// heading than between paragraphs. Each gap adds the `leading` a block's last line leaves out.
  static func gap(_ kind: MarkdownBlock.Kind, after previous: MarkdownBlock.Kind?, em: CGFloat?, leading: CGFloat)
    -> CGFloat
  {
    let heading = if case .heading = kind { true } else { false }
    let item = if case .listItem = kind { true } else { false }
    guard let previous else { return heading && em == nil ? 4 : 0 }
    guard let em else { return heading ? 14 : 10 }
    if heading { return em * 1.2 + leading }
    switch previous {
    case .heading: return em * 0.4 + leading
    case .listItem: return (item ? em * 0.4 : em * 1.0667) + leading
    case .paragraph where item: return em * 0.4 + leading
    default: return em * 0.8 + leading
    }
  }

  /// A run with the pull request's number in it, the number led by its state's icon and colored.
  private static func pullRequest(_ piece: AttributedString, _ pr: PullRequestRef) -> [Text] {
    let token = "#\(pr.number)"
    let whole = String(piece.characters)
    guard let range = whole.range(of: token) else { return [Text(piece)] }
    let before = String(whole[..<range.lowerBound])
    let after = String(whole[range.upperBound...])
    let color = PullRequestLook.color(pr.state)
    var parts: [Text] = []
    if !before.isEmpty { parts.append(Text(before)) }
    parts.append(
      Text(Image(icon: PullRequestLook.icon(pr.state))).font(Typography.icon(15))
        .foregroundStyle(color))
    parts.append(Text(verbatim: token).foregroundStyle(Palette.ink).fontWeight(.medium))
    if !after.isEmpty { parts.append(Text(after)) }
    return parts
  }
}

/// A task list item's box, checked or not as the agent wrote it and never something to tap: the
/// desktop's, accent blue with a white check when done.
private struct TaskBox: View {
  static let side: CGFloat = 16
  let done: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
    shape
      .fill(done ? Palette.control : Palette.card)
      .overlay {
        if done {
          Image(icon: .check).font(Typography.icon(13)).foregroundStyle(.white)
        } else {
          shape.strokeBorder(Palette.ink3, lineWidth: 1.5)
        }
      }
      .frame(width: Self.side, height: Self.side)
      .accessibilityElement()
      .accessibilityLabel(done ? Text("Done") : Text("Not done"))
  }

  private nonisolated(unsafe) static var images: [String: UIImage] = [:]

  /// The box as a picture in a selectable text's first line, centered on the line as the box
  /// beside a text view is.
  static func mark(done: Bool, font: UIFont, traits: UITraitCollection) -> NSAttributedString {
    let dark = traits.userInterfaceStyle == .dark
    let key = "\(done)\(dark)"
    let image =
      images[key]
      ?? {
        let made = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
          let rect = CGRect(x: 0, y: 0, width: side, height: side)
          if done {
            UIColor(Palette.control).resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 4.5).fill()
            let check = UIImage(resource: .check)
              .applyingSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 13))?
              .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let check {
              check.draw(
                at: CGPoint(x: (side - check.size.width) / 2, y: (side - check.size.height) / 2))
            }
          } else {
            UIColor(Palette.card).resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 4.5).fill()
            UIColor(Palette.ink3).resolvedColor(with: traits).setStroke()
            let ring = UIBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 3.75)
            ring.lineWidth = 1.5
            ring.stroke()
          }
        }
        images[key] = made
        return made
      }()
    // Keyed, so a text drawn again with the same box reads as unchanged.
    let attachment = ReplyAttributes.KeyedTextAttachment(image: image, cacheKey: "task:\(key)")
    attachment.accessibilityLabel = done ? String(localized: "Done") : String(localized: "Not done")
    attachment.bounds = CGRect(x: 0, y: font.ascender - font.lineHeight / 2 - side / 2, width: side, height: side)
    return NSAttributedString(attachment: attachment)
  }
}

/// A sunken frameless code block: quiet header only when titled or multi-line (> 3 lines),
/// automatic folding past 20 lines with a soft fade and toggle pill, and 12.5-point mono
/// highlighted by Tree-sitter with sideways scroll.
struct CodeBlockView: View {
  let code: String
  let fence: CodeFence
  var incomplete = false
  @Environment(\.openInPlace) private var openInPlace
  @State private var copied = false
  @State private var expanded = false
  @State private var colored: Colored?
  @State private var parses = Parses()
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private static let collapseThreshold = 20
  private static let collapsedPreviewLines = 7

  private struct Colored {
    let code: String
    let language: String?
    let text: AttributedString
  }

  private struct HighlightKey: Equatable {
    let code: String
    let language: String?
  }

  private var lineCount: Int {
    let trimmed = code.hasSuffix("\n") ? code.dropLast() : Substring(code)
    guard !trimmed.isEmpty else { return 0 }
    return trimmed.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
  }

  private var isCompact: Bool {
    fence.header == nil && lineCount <= 3
  }

  private var canCollapse: Bool {
    !incomplete && lineCount > Self.collapseThreshold
  }

  private var isCollapsed: Bool {
    canCollapse && !expanded
  }

  /// The colored code; while the code is still being written, its colored part and what came since.
  private var shown: AttributedString {
    guard let colored, colored.language == fence.language else { return AttributedString(code) }
    if colored.code == code { return colored.text }
    guard code.hasPrefix(colored.code) else { return AttributedString(code) }
    return colored.text + AttributedString(String(code.dropFirst(colored.code.count)))
  }

  private var copyButton: some View {
    Button {
      UIPasteboard.general.string = code
      copied = true
    } label: {
      Image(icon: copied ? .check : .copy)
        .font(Typography.icon(12, .medium))
        .foregroundStyle(copied ? Palette.ok : Palette.threadMuted)
        .frame(width: 32, height: 30)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(copied ? "Copied" : "Copy the code")
    .sensoryFeedback(.selection, trigger: copied)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      if !isCompact {
        HStack(spacing: 8) {
          Text(verbatim: fence.header ?? "")
            .font(.caption)
            .foregroundStyle(Palette.threadMuted)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 0)
          copyButton
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.top, 2)
      }
      ZStack(alignment: .topTrailing) {
        ScrollView(.horizontal, showsIndicators: false) {
          let _ = dynamicTypeSize
          Text(shown)
            .font(
              Typography.codeMono(
                12.5, relativeTo: .footnote, traits: TextSizeChoice.effectiveTraits(codeTextSize))
            )
            .foregroundStyle(Palette.ink)
            .lineSpacing(3)
            .fixedSize()
            .padding(.leading, 12)
            .padding(.trailing, isCompact ? 38 : 12)
            .padding(.top, isCompact ? 10 : 4)
            .padding(.bottom, isCollapsed ? 28 : 10)
        }
        .frame(maxHeight: isCollapsed ? 168 : nil, alignment: .top)
        .clipped()
        .overlay(alignment: .bottom) {
          if isCollapsed {
            LinearGradient(
              colors: [Palette.codeBlock.opacity(0), Palette.codeBlock.opacity(0.92), Palette.codeBlock],
              startPoint: .top,
              endPoint: .bottom
            )
            .frame(height: 52)
            .allowsHitTesting(false)
          }
        }
        if isCompact {
          copyButton
            .padding(.top, 4)
            .padding(.trailing, 4)
        }
      }
      if canCollapse {
        let remaining = max(1, lineCount - Self.collapsedPreviewLines)
        Button {
          openInPlace { expanded.toggle() }
        } label: {
          HStack(spacing: 4) {
            if expanded {
              Text("Show less")
            } else {
              Text("Show ^[\(remaining) more line](inflect: true)")
            }
            Image(icon: expanded ? .chevronUp : .chevronDown)
              .font(Typography.icon(11))
          }
          .threadFont(12, .medium, relativeTo: .caption)
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(Palette.card.opacity(0.85), in: Capsule())
          .overlay(Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
          .frame(maxWidth: .infinity)
          .padding(.top, isCollapsed ? 0 : 2)
          .padding(.bottom, 8)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
    .task(id: HighlightKey(code: code, language: fence.language)) {
      parses.shown = code
      let fenceLanguage = fence.language
      guard let language = CodeLanguage(fenceLanguage: fenceLanguage) else {
        colored = nil
        return
      }
      if let cached = Self.highlighted.object(forKey: Self.cacheKey(code, language)), cached.source == code {
        colored = Colored(code: code, language: fenceLanguage, text: cached.text)
        return
      }
      // Code still streaming in waits a moment, so Tree-sitter is not started for every batch.
      if colored != nil {
        try? await Task.sleep(for: .milliseconds(160))
        guard !Task.isCancelled else { return }
      }
      let colors = $colored
      parses.color(code, language) { lit in
        colors.wrappedValue = Colored(code: code, language: fenceLanguage, text: lit)
      }
    }
  }

  private static func cacheKey(_ code: String, _ language: CodeLanguage) -> NSString {
    "\(language.rawValue)#\(code.hashValue)#\(code.utf8.count)" as NSString
  }

  /// The block's Tree-sitter parses, one at a time: code that comes while one runs waits for it, and
  /// only the latest of it is parsed next. A parse is kept and colors the block only while its code
  /// is still the code shown: a long block colored again with each batch costs far more to draw
  /// than once its code stops changing.
  @MainActor private final class Parses {
    /// The code the block shows now.
    var shown: String?
    private var running = false
    private var wanted: (code: String, language: CodeLanguage, done: (AttributedString) -> Void)?

    func color(_ code: String, _ language: CodeLanguage, done: @escaping (AttributedString) -> Void) {
      wanted = (code, language, done)
      guard !running else { return }
      running = true
      Task {
        while let next = wanted {
          wanted = nil
          #if DEBUG
            SessionBench.parsesStarted += 1
            SessionBench.parsesRunning += 1
          #endif
          let (text, kind) = (next.code, next.language)
          let lit = await Task.detached(priority: .utility) {
            let lines = CodeLines(text, language: kind).lines
            var joined = AttributedString()
            for (index, line) in lines.enumerated() {
              if index > 0 { joined += AttributedString("\n") }
              joined += line
            }
            return joined
          }.value
          #if DEBUG
            SessionBench.parsesRunning -= 1
          #endif
          if next.code == shown {
            CodeBlockView.highlighted.setObject(
              Highlighted(source: next.code, text: lit), forKey: CodeBlockView.cacheKey(next.code, next.language),
              cost: Highlighted.cost(source: next.code, text: lit))
            next.done(lit)
          }
          // A large block still streaming in is not parsed back to back.
          if wanted != nil { try? await Task.sleep(for: .milliseconds(160)) }
        }
        running = false
      }
    }
  }

  private final class Highlighted {
    let source: String
    let text: AttributedString

    init(source: String, text: AttributedString) {
      self.source = source
      self.text = text
    }

    /// About what it takes: the code twice over, and the colors of each run.
    static func cost(source: String, text: AttributedString) -> Int {
      source.utf8.count * 2 + text.runs.count * 64
    }
  }

  /// Code blocks' highlighting kept across cells, up to 4 MB, so a row the list draws again does
  /// not run Tree-sitter again.
  private static let highlighted: NSCache<NSString, Highlighted> = {
    let cache = NSCache<NSString, Highlighted>()
    cache.countLimit = 80
    cache.totalCostLimit = 4 * 1024 * 1024
    return cache
  }()

  static func trimMemory() {
    highlighted.removeAllObjects()
  }
}

nonisolated struct MarkdownBlock: Identifiable, Sendable {
  enum Kind: Equatable, Sendable {
    case paragraph
    case heading(Int)
    /// `task` is nil for an ordinary item, else whether a task list item is done. `continued` is
    /// a later paragraph of the item, set under its first without the marker.
    case listItem(marker: String, depth: Int, task: Bool? = nil, continued: Bool = false)
    case code(CodeFence)
    case quote(alert: MarkdownAlertKind? = nil)
    case rule
    case table(DocumentTable)
  }

  fileprivate(set) var id: Int
  let kind: Kind
  var text: AttributedString

  /// A formula on lines of its own, which the message numbers. Empty fences stay raw code blocks.
  var isFormula: Bool {
    if case .code(let fence) = kind {
      fence.language?.lowercased() == "math"
        && !String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    } else {
      false
    }
  }

  /// Every single line break kept as one, as the desktop keeps it: a hard break on each line that
  /// another line follows in the same block, fenced code aside.
  fileprivate static func keepingLineBreaks(_ markdown: String) -> String {
    MathMarkup.keepingLineBreaks(markdown)
  }

  /// A text's blocks, kept for a text that no longer changes, so a reply drawn again, as when it
  /// scrolls back into view, is not parsed again. A long text is parsed a part at a time and each
  /// finished part kept, so a reply being written parses only its last part on each update.
  static func text(_ markdown: String, keep: Bool, streaming: Bool = false) -> [MarkdownBlock] {
    let key = markdown as NSString
    if !streaming, let kept = kept.object(forKey: key) { return kept.blocks }
    let parts = parts(markdown)
    var blocks: [MarkdownBlock] = []
    for (index, part) in parts.enumerated() {
      let offset = blocks.count
      let isLastPart = index == parts.count - 1
      let partStreaming = streaming && isLastPart
      // A text of one part is kept whole, not as a part too.
      for var block in partBlocks(
        part, keep: !partStreaming && parts.count > 1 && (keep || !isLastPart), streaming: partStreaming)
      {
        block.id += offset
        blocks.append(block)
      }
    }
    if keep && !streaming { kept.setObject(Kept(blocks), forKey: key, cost: key.length) }
    return blocks
  }

  private static func partBlocks(_ part: Substring, keep: Bool, streaming: Bool = false) -> [MarkdownBlock] {
    let key = String(part) as NSString
    if !streaming, let kept = keptParts.object(forKey: key) { return kept.blocks }
    let raw = MarkdownHtmlComments.strip(String(part))
    let prepared = keepingLineBreaks(MathMarkup.prepare(InlineSvgMarkup.prepare(raw, streaming: streaming)))
    let blocks = parsePrepared(prepared)
    if keep && !streaming { keptParts.setObject(Kept(blocks), forKey: key, cost: key.length) }
    return blocks
  }

  /// The least a part holds before the text may be cut after it, in UTF-8 bytes.
  static let partLength = 1024

  /// Where a text can be parsed a part at a time: before a line at the margin that follows a
  /// blank line, outside fenced code and display math, once the part is `partLength` long. A part
  /// never starts with an indented line, which can belong to the item above, nor with an ordered
  /// item, which would number itself from 1; a text with a link reference definition, which can
  /// serve links in any part, stays whole.
  static func parts(_ markdown: String) -> [Substring] {
    guard markdown.utf8.count >= 2 * partLength else { return [markdown[...]] }
    var text = markdown
    // On the bytes, since a long reply is split again on every update and every mark is ASCII.
    guard let cuts = text.withUTF8(cuts), !cuts.isEmpty else { return [markdown[...]] }
    let utf8 = markdown.utf8
    let at = { utf8.index(utf8.startIndex, offsetBy: $0) }
    var parts: [Substring] = []
    var start = 0
    for cut in cuts {
      parts.append(markdown[at(start)..<at(cut.end)])
      start = cut.next
    }
    parts.append(markdown[at(start)...])
    return parts
  }

  /// Where `parts` cuts a text: where a part's text ends and where the next part starts, in bytes;
  /// nil when the text stays whole. A text with a carriage return stays whole, since a cut there
  /// could fall inside a CR LF.
  private static func cuts(_ bytes: UnsafeBufferPointer<UInt8>) -> [(end: Int, next: Int)]? {
    guard !bytes.contains(0x0D) else { return nil }
    var cuts: [(end: Int, next: Int)] = []
    var start = 0
    var lastText = 0
    // The fenced block's mark, a backtick or a tilde, while one is open.
    var fence: UInt8?
    var math = false
    // Protect multi-line `\[ ... \]` display math, bare `<svg>...</svg>`, and multi-line HTML
    // comments so chunk splitting never breaks an unclosed block across parts.
    var bracketMath = false
    var svgDepth = 0
    var htmlComment = false
    var afterBlank = false
    var line = 0
    while line < bytes.count {
      var end = line
      while end < bytes.count, bytes[end] != 0x0A { end += 1 }
      defer { line = end + 1 }
      var content = line
      while content < end, bytes[content] == 0x20 || bytes[content] == 0x09 { content += 1 }
      let opens = { (mark: UInt8) in end - content >= 3 && (0..<3).allSatisfy { bytes[content + $0] == mark } }
      let lineSlice = UnsafeBufferPointer(rebasing: bytes[line..<end])
      let dollars = displayMath(lineSlice)
      let needsLineText =
        bracketMath || svgDepth > 0 || htmlComment || lineSlice.contains(0x5C) || lineSlice.contains(0x3C)
      let lineText = needsLineText ? String(decoding: lineSlice, as: UTF8.self) : nil
      if let mark = fence {
        if opens(mark) { fence = nil }
        lastText = end
        continue
      }
      if math {
        if dollars { math = false }
        lastText = end
        continue
      }
      if bracketMath {
        if let text = lineText, MathMarkup.closesMultilineBracketBlock(text) {
          bracketMath = false
        }
        lastText = end
        continue
      }
      if svgDepth > 0 {
        if let text = lineText {
          InlineSvgMarkup.updateSvgDepth(in: text, depth: &svgDepth)
        }
        lastText = end
        continue
      }
      if htmlComment {
        if let text = lineText {
          MarkdownHtmlComments.updateBlockCommentState(in: text, inComment: &htmlComment)
        }
        lastText = end
        continue
      }
      if content == end {
        afterBlank = true
        continue
      }
      if bytes[content] == 0x5B, (content..<end - 1).contains(where: { bytes[$0] == 0x5D && bytes[$0 + 1] == 0x3A }) {
        return nil
      }
      if afterBlank, content == line, !orderedItem(bytes, content, end), line - start >= partLength {
        cuts.append((lastText, line))
        start = line
      }
      afterBlank = false
      lastText = end
      if opens(0x60) || opens(0x7E) {
        fence = bytes[content]
      } else if dollars {
        math = true
      } else if let text = lineText, MathMarkup.opensMultilineBracketBlock(text) {
        bracketMath = true
      } else if let text = lineText, InlineSvgMarkup.startsInlineSvg(text) {
        InlineSvgMarkup.updateSvgDepth(in: text, depth: &svgDepth)
      } else if let text = lineText, MarkdownHtmlComments.opensMultilineBlockComment(text) {
        htmlComment = true
      }
    }
    return cuts
  }

  /// A line `MathMarkup` takes for a formula's `$$`: only the marks between blanks, Unicode's
  /// among them.
  private static func displayMath(_ line: UnsafeBufferPointer<UInt8>) -> Bool {
    guard line.contains(0x24) else { return false }
    guard line.allSatisfy({ $0 < 0x80 }) else {
      return String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces) == "$$"
    }
    let marks = line.filter { $0 != 0x20 && $0 != 0x09 }
    guard marks == [0x24, 0x24], let first = line.firstIndex(of: 0x24) else { return false }
    return line[first + 1] == 0x24
  }

  /// A line that starts an ordered list item: up to nine digits, then `.` or `)`, then a blank or
  /// the line's end.
  private static func orderedItem(_ bytes: UnsafeBufferPointer<UInt8>, _ content: Int, _ end: Int) -> Bool {
    var mark = content
    while mark < end, mark - content < 10, (0x30...0x39).contains(bytes[mark]) { mark += 1 }
    guard (1...9).contains(mark - content), mark < end, bytes[mark] == 0x2E || bytes[mark] == 0x29 else { return false }
    return mark + 1 == end || bytes[mark + 1] == 0x20 || bytes[mark + 1] == 0x09
  }

  private final class Kept: @unchecked Sendable {
    let blocks: [MarkdownBlock]
    init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
  }

  /// Texts' blocks, by their text, up to 400 texts and `keptText` of them.
  private nonisolated(unsafe) static let kept: NSCache<NSString, Kept> = {
    let cache = NSCache<NSString, Kept>()
    cache.countLimit = 400
    cache.totalCostLimit = keptText
    return cache
  }()

  /// The finished parts of long texts, by their text, up to `keptText` of them.
  private nonisolated(unsafe) static let keptParts: NSCache<NSString, Kept> = {
    let cache = NSCache<NSString, Kept>()
    cache.totalCostLimit = keptText
    return cache
  }()

  /// The most text each of the replies' caches keeps, in UTF-16 units: about what a thread of a
  /// hundred long replies draws, so the sessions opened before it leave little behind.
  static let keptText = 256 * 1024

  static func trimMemory() {
    kept.removeAllObjects()
    keptParts.removeAllObjects()
  }

  static func parse(_ markdown: String) -> [MarkdownBlock] {
    let stripped = MarkdownHtmlComments.strip(markdown)
    return parsePrepared(MathMarkup.prepare(stripped))
  }

  private static func parsePrepared(_ markdown: String) -> [MarkdownBlock] {
    let prepared = EmptyRefLinks.marked(CJKMarkdown.prepare(MediaReferences.prepareMarkdown(markdown)))
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: prepared, options: options) else {
      return [MarkdownBlock(id: 0, kind: .paragraph, text: AttributedString(markdown))]
    }
    return blocks(in: EmptyRefLinks.named(parsed))
  }

  /// The blocks of Markdown Foundation parsed already, by each run's presentation intent; a
  /// table's cells gather into one table.
  static func blocks(in parsed: AttributedString) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    var table:
      (id: Int, cells: [Int: [Int: AttributedString]], columns: Int, alignments: [MarkdownTableColumnAlignment])?
    // The list items a block was already made for, by their component's identity.
    var items: Set<Int> = []

    func flushTable() {
      guard let found = table else { return }
      table = nil
      let row = { (index: Int) in (0..<found.columns).map { found.cells[index]?[$0] ?? AttributedString() } }
      let rows = found.cells.keys.filter { $0 > 0 }.sorted().map(row)
      let alignments = MarkdownTableColumnAlignment.normalized(found.alignments, columnCount: found.columns)
      let kind = Kind.table(DocumentTable(header: row(0), rows: rows, alignments: alignments))
      blocks.append(MarkdownBlock(id: blocks.count, kind: kind, text: AttributedString()))
    }

    let parsed = CJKMarkdown.strip(parsed)
    for (intent, range) in parsed.runs[\.presentationIntent] {
      let components = intent?.components ?? []
      if let whole = components.first(where: { if case .table = $0.kind { true } else { false } }) {
        if table?.id != whole.identity {
          flushTable()
          let columns: [PresentationIntent.TableColumn] =
            if case .table(let cols) = whole.kind { cols } else { [] }
          table = (whole.identity, [:], columns.count, columns.map { MarkdownTableColumnAlignment($0.alignment) })
        }
        var row = 0
        var column = 0
        for component in components {
          switch component.kind {
          case .tableHeaderRow: row = 0
          case .tableRow(let index): row = index
          case .tableCell(let index): column = index
          default: break
          }
        }
        table!.columns = max(table!.columns, column + 1)
        var cellPiece = AttributedString(parsed[range])
        styleInline(&cellPiece)
        table!.cells[row, default: [:]][column, default: AttributedString()].append(cellPiece)
        continue
      }
      flushTable()
      var text = AttributedString(parsed[range])
      styleInline(&text)
      var kind = kind(of: intent)
      // Runs of one block share its intent; a new intent starts a new block.
      if let last = blocks.last, last.intent == intent, last.kind == kind {
        blocks[blocks.count - 1].text.append(text)
      } else {
        if case .listItem(let marker, let depth, _, _) = kind,
          let item = intent?.components.first(where: { if case .listItem = $0.kind { true } else { false } })
        {
          kind = .listItem(marker: marker, depth: depth, continued: !items.insert(item.identity).inserted)
        }
        let item = intent?.components.first { if case .listItem = $0.kind { true } else { false } }
        let quoteComponent = intent?.components.first { $0.kind == .blockQuote }
        var block = MarkdownBlock(id: blocks.count, kind: kind, text: text, intent: intent)
        block.item = item?.identity
        block.quoteId = quoteComponent?.identity
        block.listDepth = intent?.components.filter { $0.kind == .orderedList || $0.kind == .unorderedList }.count ?? 0
        blocks.append(block)
      }
    }
    flushTable()
    // A task item's later paragraphs keep the task box's room, so they line up under its text.
    var tasks: [Int: Bool] = [:]
    // 识别并合并同一引用组内的 GitHub Alert（`> [!NOTE]` 等），使多段 Alert 共享完整连续的左侧色条。
    var alertQuotes: [Int: MarkdownAlertKind] = [:]
    var seenQuoteIds: Set<Int> = []
    var result: [MarkdownBlock] = []
    result.reserveCapacity(blocks.count)

    for block in blocks {
      if case .listItem(let marker, let depth, _, false) = block.kind, let task = task(block.text) {
        if let item = block.item { tasks[item] = task.done }
        var out = MarkdownBlock(
          id: result.count, kind: .listItem(marker: marker, depth: depth, task: task.done), text: task.text)
        out.listDepth = block.listDepth
        result.append(out)
      } else if case .listItem(let marker, let depth, _, true) = block.kind, let item = block.item,
        let done = tasks[item]
      {
        var out = MarkdownBlock(
          id: result.count, kind: .listItem(marker: marker, depth: depth, task: done, continued: true), text: block.text
        )
        out.listDepth = block.listDepth
        result.append(out)
      } else if case .quote(nil) = block.kind {
        let qid = block.quoteId
        let isFirstInQuote = qid.map { seenQuoteIds.insert($0).inserted } ?? true
        if isFirstInQuote, let parsedAlert = MarkdownAlerts.parseMarker(from: block.text) {
          if let qid { alertQuotes[qid] = parsedAlert.kind }
          var out = MarkdownBlock(
            id: result.count, kind: .quote(alert: parsedAlert.kind), text: trimmed(parsedAlert.body, code: false))
          out.listDepth = block.listDepth
          out.quoteId = qid
          result.append(out)
        } else if let qid, let existingKind = alertQuotes[qid] {
          let piece = trimmed(block.text, code: false)
          if let lastIndex = result.indices.last,
            result[lastIndex].quoteId == qid,
            case .quote(alert: existingKind) = result[lastIndex].kind
          {
            if !result[lastIndex].text.characters.isEmpty && !piece.characters.isEmpty {
              result[lastIndex].text.append(AttributedString("\n\n"))
            }
            result[lastIndex].text.append(piece)
          } else {
            var out = MarkdownBlock(id: result.count, kind: .quote(alert: existingKind), text: piece)
            out.listDepth = block.listDepth
            out.quoteId = qid
            result.append(out)
          }
        } else {
          var out = MarkdownBlock(id: result.count, kind: .quote(alert: nil), text: trimmed(block.text, code: false))
          out.listDepth = block.listDepth
          out.quoteId = qid
          result.append(out)
        }
      } else {
        let code = if case .code = block.kind { true } else { false }
        var out = MarkdownBlock(id: result.count, kind: block.kind, text: trimmed(block.text, code: code))
        out.listDepth = block.listDepth
        result.append(out)
      }
    }
    return result
  }

  private var intent: PresentationIntent?
  /// The list item it belongs to, by its component's identity.
  fileprivate var item: Int?
  /// 所属引用块的组件标识，用于将多段 GitHub Alert 归入同一语义色条组。
  fileprivate var quoteId: Int?
  /// How many lists it sits in; a code block, quote or table in a list item is set under its text.
  var listDepth = 0

  init(id: Int, kind: Kind, text: AttributedString, intent: PresentationIntent? = nil) {
    self.id = id
    self.kind = kind
    self.text = text
    self.intent = intent
  }

  /// Components run from the innermost block out.
  private static func kind(of intent: PresentationIntent?) -> Kind {
    guard let intent else { return .paragraph }
    let components = intent.components
    for component in components {
      switch component.kind {
      case .codeBlock(let language): return .code(CodeFence(info: language))
      case .header(let level): return .heading(level)
      case .thematicBreak: return .rule
      case .blockQuote: return .quote(alert: nil)
      default: break
      }
    }
    guard let item = components.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }),
      case .listItem(let ordinal) = components[item].kind
    else { return .paragraph }
    let depth = components.filter { $0.kind == .orderedList || $0.kind == .unorderedList }.count
    let ordered =
      components[item...].first { $0.kind == .orderedList || $0.kind == .unorderedList }?.kind == .orderedList
    return .listItem(marker: ordered ? "\(ordinal)." : "•", depth: max(depth, 1))
  }

  /// Bold and italic keep their weight; code and links are styled as the text is drawn.
  private static func styleInline(_ text: inout AttributedString) {
    for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
      text[run.range].foregroundColor = Palette.ink
    }
  }

  /// A task list item's `[ ]` or `[x]` and the blank after it, which Foundation's parser leaves in
  /// the text: whether it is done, and the text without it.
  private static func task(_ text: AttributedString) -> (done: Bool, text: AttributedString)? {
    let marker = Array(text.characters.prefix(4))
    guard marker.count == 4, marker[0] == "[", marker[2] == "]", marker[3] == " " || marker[3] == "\t",
      [" ", "x", "X"].contains(marker[1]), text.runs.first?.inlinePresentationIntent?.contains(.code) != true
    else { return nil }
    var rest = text
    rest.characters.removeFirst(4)
    return (marker[1] != " ", rest)
  }

  private static func trimmed(_ text: AttributedString, code: Bool) -> AttributedString {
    guard code else { return text }
    var text = text
    while text.characters.last == "\n" { text.characters.removeLast() }
    return text
  }
}

/// A link to a session with no words, `[](kettu://…)`, which Foundation's parser drops with its
/// address: marked before the parse, and its id put in after it, so the reference can take its place.
nonisolated private enum EmptyRefLinks {
  private static let mark = "\u{F8F2}"

  static func marked(_ markdown: String) -> String {
    guard markdown.contains("[](kettu://"), !markdown.contains(mark) else { return markdown }
    return markdown.replacingOccurrences(of: "[](kettu://", with: "[\(mark)](kettu://")
  }

  static func named(_ parsed: AttributedString) -> AttributedString {
    guard parsed.characters.contains(Character(mark)) else { return parsed }
    var out = AttributedString()
    for run in parsed.runs {
      let text = String(parsed[run.range].characters)
      guard text.contains(mark) else {
        out += parsed[run.range]
        continue
      }
      // In code the mark goes, which leaves the text as it was written.
      let target = run.link.flatMap { ThreadRefs.parse(link: $0.absoluteString) }
      let shown = text.replacingOccurrences(of: mark, with: target?.id ?? "")
      out += AttributedString(shown, attributes: run.attributes)
    }
    return out
  }
}

/// Draws a sent message's chips behind its text.
private struct ChipsDrawn: ViewModifier {
  let on: Bool

  func body(content: Content) -> some View {
    if on { content.textRenderer(ChipRenderer()) } else { content }
  }
}

/// Text selection on, or left to the views around.
private struct TextSelection: ViewModifier {
  let enabled: Bool

  func body(content: Content) -> some View {
    if enabled { content.textSelection(.enabled) } else { content }
  }
}

/// GitHub Alert 在 iOS 端的图标、语义色与本地化标题（与桌面端 `alert.tsx` / `globals.css` 1:1 对齐）。
private extension MarkdownAlertKind {
  var icon: ImageResource {
    switch self {
    case .note: .info
    case .tip: .bulb
    case .important: .alertCircle
    case .warning: .alert
    case .caution: .stopCircle
    }
  }

  var color: Color {
    switch self {
    case .note: Palette.primaryInk
    case .tip: Palette.success
    case .important: Palette.merged
    case .warning: Palette.warning
    case .caution: Palette.danger
    }
  }

  var title: LocalizedStringKey {
    switch self {
    case .note: "Note"
    case .tip: "Tip"
    case .important: "Important"
    case .warning: "Warning"
    case .caution: "Caution"
    }
  }
}
