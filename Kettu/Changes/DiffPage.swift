import KettuKit
import SwiftUI

/// One file's change as a compact unified diff: hunk headers, both line numbers, changed lines
/// tinted with a bar at the edge and their changed words marked darker.
/// Lines wrap, unchanged stretches fold away, and the arrows or a sideways swipe step to the
/// previous or next changed file.
struct DiffPage: View {
  let changes: DiffSet
  @State private var path: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(changes: DiffSet, path: String) {
    self.changes = changes
    _path = State(initialValue: path)
  }

  private var index: Int? { changes.files.firstIndex { $0.path == path } }
  private var file: ChangedFile? { index.map { changes.files[$0] } }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        summary
        if let file { DiffBody(changes: changes, file: file) }
      }
      .padding(.bottom, 24)
    }
    .id(path)
    .simultaneousGesture(
      DragGesture(minimumDistance: 40).onEnded { drag in
        let x = drag.translation.width
        guard abs(x) > abs(drag.translation.height) * 2, abs(x) > 80 else { return }
        step(x < 0 ? 1 : -1)
      }
    )
    .panelPage(Text(verbatim: FilePath.name(path)), subtitle: subtitle, gradient: false)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Previous file", image: .chevronUp) { step(-1) }
          .disabled((index ?? 0) == 0)
      }
      KettuToolbarSpacer(placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) {
        Button("Next file", image: .chevronDown) { step(1) }
          .disabled((index ?? changes.files.count) >= changes.files.count - 1)
      }
    }
    .onChange(of: path, initial: true) { if let file { changes.open(file) } }
    .sensoryFeedback(.selection, trigger: path)
  }

  /// The file's folder, the commit when the change is one's, and which file of the change it is.
  private var subtitle: String? {
    let folder = FilePath.folder(path)
    let place = index.map { String(localized: "\($0 + 1) of \(changes.files.count)") }
    let parts = [folder.isEmpty ? nil : folder, changes.commit.map { String($0.oid.prefix(7)) }, place]
      .compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private func step(_ by: Int) {
    guard let index, changes.files.indices.contains(index + by) else { return }
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { path = changes.files[index + by].path }
  }

  /// What happened to the file, and its line counts.
  private var summary: some View {
    HStack(spacing: 8) {
      if let file {
        ChangeLetter(status: file.status).frame(width: 14)
        Text(verbatim: file.status.label)
      }
      Spacer(minLength: 0)
      if let file, let counts = changes.counts(file) {
        DiffCounts(insertions: counts.insertions, deletions: counts.deletions)
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .frame(height: 34)
  }
}

/// A commit's diff: its files, read first, then each one's change against its first parent.
struct CommitDiffPage: View {
  @State private var changes: DiffSet
  /// The file to open on; the commit's first when nil.
  private let path: String?

  init(host: HostModel, projectPath: String, commit: CommitSummary, path: String? = nil) {
    _changes = State(initialValue: DiffSet(host: host, projectPath: projectPath, commit: commit))
    self.path = path
  }

  var body: some View {
    Group {
      if let first = changes.files.first {
        DiffPage(changes: changes, path: changes.files.first { $0.path == path }?.path ?? first.path)
      } else if changes.loaded {
        PanelEmpty(
          icon: .branch, title: Text(changes.commit?.subject ?? ""),
          detail: Text("This commit changes no files."))
      } else if let failure = changes.failure {
        PanelEmpty(
          icon: .alert, title: Text("Couldn't read this commit"), detail: Text(failure))
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(Palette.app)
    .task { await changes.loadCommit() }
  }
}

/// The file's diff, every line a row of its own so a long diff draws only what is on screen.
private struct DiffBody: View {
  let changes: DiffSet
  let file: ChangedFile

  var body: some View {
    switch changes.diffs[file.path] {
    case .ready(let document):
      UnifiedDiffRows(document: document, revealed: changes.revealed[file.path] ?? []) {
        changes.reveal($0, in: file.path)
      }
    case .binary:
      message(Text("A binary file's change is not shown."))
    case .tooLarge:
      message(Text("One side of this change is over 1 MB, so it is only described here."))
    case .failed(let text):
      message(Text(verbatim: String(localized: "Couldn't show this change") + ": " + text))
    case .loading, nil:
      ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 60)
    }
  }

  private func message(_ text: Text) -> some View {
    text
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
  }
}

/// One file's unified diff rows: hunk headers, dual line numbers, syntax-highlighted diff lines,
/// and collapsible unchanged stretches.
struct UnifiedDiffRows: View {
  let document: DiffDocument
  let revealed: Set<Int>
  let reveal: (Int) -> Void

  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private enum Row: Identifiable {
    case empty
    case hunk(Int, header: String)
    case line(Int)
    /// Hidden unchanged lines: above a hunk, or below the last one.
    case gap(Int, count: Int)

    var id: String {
      switch self {
      case .empty: "m"
      case .hunk(let index, _): "h\(index)"
      case .line(let index): "l\(index)"
      case .gap(let index, _): "g\(index)"
      }
    }
  }

  var body: some View {
    ForEach(rows) { view($0) }
  }

  private var rows: [Row] {
    let diff = document.diff
    guard !diff.hunks.isEmpty else { return [.empty] }
    var rows: [Row] = []
    func lines(_ range: Range<Int>) {
      for index in range { rows.append(.line(index)) }
    }
    for (index, hunk) in diff.hunks.enumerated() {
      let gap = diff.gap(before: index)
      if revealed.contains(index) {
        lines(gap)
      } else {
        if !gap.isEmpty { rows.append(.gap(index, count: gap.count)) }
        rows.append(.hunk(index, header: hunk.header))
      }
      lines(hunk.range)
    }
    let rest = diff.trailingGap
    if revealed.contains(diff.hunks.count) {
      lines(rest)
    } else if !rest.isEmpty {
      rows.append(.gap(diff.hunks.count, count: rest.count))
    }
    return rows
  }

  @ViewBuilder private func view(_ row: Row) -> some View {
    switch row {
    case .empty:
      Text("Both sides of this file are the same now.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    case .hunk(_, let header):
      let _ = dynamicTypeSize
      let codeTraits = TextSizeChoice.effectiveTraits(codeTextSize)
      let gutter = DiffLineRow.gutterWidth(codeTraits: codeTraits)
      Text(verbatim: header)
        .font(Typography.codeMono(11, relativeTo: .caption2, traits: codeTraits))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.leading, gutter)
        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
        .background(Palette.subtle)
    case .line(let index):
      DiffLineRow(line: document.diff.lines[index], text: document.text(index))
    case .gap(let index, let count):
      let _ = dynamicTypeSize
      let gutter = DiffLineRow.gutterWidth(codeTraits: TextSizeChoice.effectiveTraits(codeTextSize))
      Button {
        reveal(index)
      } label: {
        HStack(spacing: 7) {
          Image(icon: .upDown).font(Typography.icon(15))
          Text("Show ^[\(count) unchanged line](inflect: true)")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, gutter)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }
}

/// One line of a diff: its old and new numbers, its sign, its colored text wrapped, and a changed
/// line's tint and bar at the edge.
private struct DiffLineRow: View {
  let line: DiffLine
  let text: AttributedString

  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// Where the code starts: the edge, two number columns and the sign.
  static func gutterWidth(codeTraits: UITraitCollection?) -> CGFloat {
    let scale = numScale(codeTraits: codeTraits)
    return 67 * scale
  }

  private static func numScale(codeTraits: UITraitCollection?) -> CGFloat {
    let pt = Typography.codeMonoUI(10.5, like: .caption2, traits: codeTraits).pointSize
    return max(1, pt / 10.5)
  }

  private var color: Color { line.kind == .added ? Palette.ghOpen : Palette.ghClosed }

  var body: some View {
    let _ = dynamicTypeSize
    let codeTraits = TextSizeChoice.effectiveTraits(codeTextSize)
    let scale = Self.numScale(codeTraits: codeTraits)
    let numFont = Typography.codeMono(10.5, relativeTo: .caption2, traits: codeTraits)
    let lineFont = Typography.codeMono(12, relativeTo: .footnote, traits: codeTraits)
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(verbatim: line.oldNumber.map(String.init) ?? "").frame(width: 26 * scale, alignment: .trailing)
      Text(verbatim: line.newNumber.map(String.init) ?? "").frame(width: 26 * scale, alignment: .trailing)
      Text(verbatim: line.kind == .added ? "+" : line.kind == .removed ? "\u{2212}" : " ")
        .foregroundStyle(line.kind == .context ? AnyShapeStyle(.tertiary) : AnyShapeStyle(color))
        .frame(width: 15 * scale, alignment: .trailing)
      Text(text.characters.isEmpty ? AttributedString(" ") : text)
        .font(lineFont)
        .padding(.leading, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(numFont)
    .foregroundStyle(.tertiary)
    .padding(.vertical, 1.5)
    .padding(.leading, 3)
    .padding(.trailing, 10)
    .background(tint)
    .overlay(alignment: .leading) {
      if line.kind != .context { Rectangle().fill(color).frame(width: 3) }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityValue(Text(line.text))
  }

  private var tint: Color {
    switch line.kind {
    case .added: Palette.diffAdd
    case .removed: Palette.diffDel
    case .context: .clear
    }
  }

  private var label: Text {
    switch line.kind {
    case .added: Text("Added line \(line.newNumber ?? 0)")
    case .removed: Text("Removed line \(line.oldNumber ?? 0)")
    case .context: Text("Line \(line.newNumber ?? 0)")
    }
  }
}
