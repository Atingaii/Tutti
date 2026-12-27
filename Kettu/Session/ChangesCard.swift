import KettuKit
import SwiftUI

/// What a finished turn changed, as one card: the files and lines in all, then the three most
/// changed files, each opening its own compact diff; "Show N more files" beyond them, which
/// "Show less" folds back.
struct ChangesCard: View {
  let files: [FileChange]
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @State private var opened: Set<String> = []
  @State private var all = false

  var body: some View {
    let ranked = files.sorted { $0.added + $0.removed > $1.added + $1.removed }
    let shown = all ? ranked : Array(ranked.prefix(3))
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Image(icon: .fileEdit).font(Typography.icon(16)).foregroundStyle(Palette.iconInk).accessibilityHidden(true)
        Text("^[\(files.count) file](inflect: true) changed")
          .threadFont(14, .medium, relativeTo: .subheadline)
          .foregroundStyle(Palette.threadInk)
        Spacer(minLength: 0)
        LineCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 40)
      ForEach(shown) { file in
        fileRow(file)
        if opened.contains(file.path) {
          VStack(spacing: 0) {
            ForEach(Array(file.edits.enumerated()), id: \.offset) { _, edit in
              CompactDiff(
                oldText: edit.oldText, newText: edit.newText,
                oldStart: edit.oldStart, newStart: edit.newStart, inset: 14)
            }
            if !file.digested.isEmpty { digested(file) }
          }
        }
      }
      if ranked.count > 3 {
        Button {
          openInPlace { all.toggle() }
        } label: {
          HStack(spacing: 4) {
            if all { Text("Show less") } else { Text("Show ^[\(ranked.count - 3) more file](inflect: true)") }
            Image(icon: all ? .chevronUp : .chevronDown).font(Typography.icon(12))
          }
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .frame(maxWidth: .infinity, minHeight: 34)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
      }
    }
    .clipShape(shape)
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
  }

  /// The file's diffs the host sent as digests, read whole once the file opens.
  private func digested(_ file: FileChange) -> some View {
    let failed = file.digested.contains { model.wholeFailed.contains($0) }
    return Group {
      if failed {
        Button {
          Task { await readWhole(file) }
        } label: {
          Label("Couldn't read", image: .refresh)
            .threadFont(13, relativeTo: .footnote)
            .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 38)
    .task(id: file.digested) { await readWhole(file) }
  }

  private func readWhole(_ file: FileChange) async {
    await withTaskGroup(of: Void.self) { group in
      for id in file.digested { group.addTask { await model.readWhole(id) } }
    }
  }

  private func fileRow(_ file: FileChange) -> some View {
    let open = opened.contains(file.path)
    let path = ToolEntry.relative(file.path, to: model.folder)
    let name = SessionLocationInfo.lastPathComponent(path)
    let folder = String(path.dropLast(name.count))
    return Button {
      if open { opened.remove(file.path) } else { opened.insert(file.path) }
    } label: {
      HStack(spacing: 8) {
        Image(icon: .file).font(Typography.icon(15)).foregroundStyle(Palette.iconInk).accessibilityHidden(true)
        Text("\(Text(verbatim: folder).foregroundStyle(Palette.threadMuted))\(Text(verbatim: name))")
          .font(Typography.mono(13, relativeTo: .footnote))
          .tracking(-0.26)
          .foregroundStyle(Palette.threadInk)
          .lineLimit(1)
          .truncationMode(.head)
        Spacer(minLength: 6)
        LineCounts(added: file.added, removed: file.removed)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 34)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 12) }
    .accessibilityHint(open ? "Hides the changes" : "Shows the changes")
  }
}

/// "+18 −3" in mono, green and red.
struct LineCounts: View {
  let added: Int
  let removed: Int
  var size: CGFloat = 12.5

  var body: some View {
    HStack(spacing: 6) {
      if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(Palette.added) }
      if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(Palette.removed) }
    }
    .font(Typography.mono(size, relativeTo: .footnote))
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(added) added, \(removed) removed"))
  }
}

/// An edit's changed lines with a line of context each side, a bar at the edge of each added or
/// removed line and no repeated file header; a long line scrolls sideways inside the diff. Multi-hunk
/// diffs or hunks carrying explicit 1-based line numbers show `@@ -old +new @@` hunk headers.
struct CompactDiff: View {
  let segments: [ToolDiff.Segment]
  /// The space before the code, past the bar.
  var inset: CGFloat = 14
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var width: CGFloat = 0

  init(oldText: String?, newText: String, oldStart: Int? = nil, newStart: Int? = nil, inset: CGFloat = 14) {
    self.segments = [ToolDiff.Segment(oldStart: oldStart, newStart: newStart, oldText: oldText, newText: newText)]
    self.inset = inset
  }

  init(diff: ToolDiff, inset: CGFloat = 14) {
    self.segments = diff.segments
    self.inset = inset
  }

  init(segments: [ToolDiff.Segment], inset: CGFloat = 14) {
    self.segments = segments
    self.inset = inset
  }

  private final class DiffBox {
    let diff: LineDiff
    init(_ diff: LineDiff) { self.diff = diff }
  }

  private static let cache: NSCache<NSString, DiffBox> = {
    let cache = NSCache<NSString, DiffBox>()
    cache.countLimit = 64
    cache.totalCostLimit = 2 * 1024 * 1024
    return cache
  }()

  private static let maxCachedUnits = 256 * 1024

  static func trimMemory() {
    cache.removeAllObjects()
  }

  private static func diff(for segment: ToolDiff.Segment) -> LineDiff {
    let old = segment.oldText
    let new = segment.newText
    let oldStart = segment.oldStart ?? 1
    let newStart = segment.newStart ?? 1
    let cost = (old?.utf16.count ?? 0) + new.utf16.count
    let key: NSString? =
      cost <= maxCachedUnits
      ? ("\(oldStart):\(newStart):\(old.map { "1:\($0.utf16.count):\($0)" } ?? "0")|\(new)" as NSString)
      : nil
    if let key, let cached = cache.object(forKey: key) {
      return cached.diff
    }
    let built = LineDiff(old: old, new: new, context: 1, oldStart: oldStart, newStart: newStart)
    if let key {
      cache.setObject(DiffBox(built), forKey: key, cost: cost)
    }
    return built
  }

  private var showsHunkHeaders: Bool {
    segments.count > 1 || segments.contains { ($0.oldStart ?? 1) > 1 || ($0.newStart ?? 1) > 1 }
  }

  var body: some View {
    let _ = dynamicTypeSize
    let codeTraits = TextSizeChoice.effectiveTraits(codeTextSize)
    let computed = segments.map { Self.diff(for: $0) }
    let showHeaders = showsHunkHeaders
    ScrollView(.horizontal, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(computed.enumerated()), id: \.offset) { segIndex, diff in
          ForEach(Array(diff.hunks.enumerated()), id: \.offset) { hunkIndex, hunk in
            if showHeaders {
              Text(verbatim: hunk.header)
                .font(Typography.codeMono(11, relativeTo: .caption2, traits: codeTraits))
                .foregroundStyle(Palette.ink3)
                .padding(.leading, inset)
                .padding(.trailing, 12)
                .padding(.vertical, 3)
                .frame(minWidth: width, alignment: .leading)
                .background(Palette.subtle.opacity(0.65))
            } else if segIndex > 0 || hunkIndex > 0 {
              Text(verbatim: "⋯").foregroundStyle(Palette.ink3).padding(.leading, inset)
                .frame(minWidth: width, alignment: .leading)
            }
            ForEach(hunk.range, id: \.self) { line in row(diff.lines[line]) }
          }
        }
      }
      .font(Typography.codeMono(12, relativeTo: .caption, traits: codeTraits))
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: { next in
      if abs(next - width) > 0.5 { width = next }
    }
    .padding(.bottom, 4)
  }

  private func row(_ line: DiffLine) -> some View {
    let sign =
      switch line.kind {
      case .added: "+"
      case .removed: "-"
      case .context: " "
      }
    return Text(verbatim: "\(sign) \(line.text)")
      .foregroundStyle(Palette.ink)
      .lineLimit(1)
      .fixedSize()
      .padding(.leading, inset)
      .padding(.trailing, 12)
      .frame(minWidth: width, minHeight: 19.2, alignment: .leading)
      .background {
        switch line.kind {
        case .added: Palette.diffAdd.overlay(alignment: .leading) { Palette.ghOpen.frame(width: 3) }
        case .removed: Palette.diffDel.overlay(alignment: .leading) { Palette.ghClosed.frame(width: 3) }
        case .context: Color.clear
        }
      }
  }
}
