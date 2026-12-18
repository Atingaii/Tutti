import KettuKit
import SwiftUI

/// The sheet that reviews a library server's tools that changed since the user accepted them:
/// each changed tool with its description and parameters, what was taken out in red and what was
/// put in in green, a check on each that waits, and Keep all held or Accept the checked ones.
/// Session info opens it for a project's own server, the Marketplace for a library server.
struct McpToolReviewSheet: View {
  let host: HostModel
  let serverId: String
  /// The server's name as its row shows it.
  let title: String
  /// What the row knew changed, if anything; the sheet reads the diff itself.
  var changes: McpToolChanges?

  @Environment(\.dismiss) private var dismiss
  @State private var diffs: [McpToolDiff]?
  @State private var readError: String?
  @State private var checked: Set<String> = []
  @State private var accepting = false
  @State private var acceptError: String?
  @State private var guardKind: McpToolChanges.Guard?
  @State private var since: Double?
  /// What each tool does, by name, as the server's insight tags it; none when the host gives none.
  @State private var tags: [String: [String]] = [:]

  private var waiting: [McpToolDiff] { (diffs ?? []).filter { $0.kind != .removed } }
  private var removed: [McpToolDiff] { (diffs ?? []).filter { $0.kind == .removed } }
  private var holds: Bool { (guardKind ?? changes?.guardKind) != .note }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        SheetHeader(
          title: Text("Tool changes in \(title)"),
          note: holds
            ? Text("Agents get the tools you check once you accept them; the rest stay held back.")
            : Text("Accepting a change stops the notice; agents have these tools either way."),
          noteLines: 3)
        content
      }
      .padding(.bottom, 16)
    }
    .scrollBounceBehavior(.basedOnSize)
    .kettuAnchoredBottomBar { footer }
    .presentationDetents([.large])
    .kettuSheet(desk: true)
    .task(id: serverId) { await read() }
    .task { await follow() }
  }

  @ViewBuilder private var content: some View {
    if let readError {
      Banner(tone: .bad, icon: .alertCircle) {
        Text("Could not read the changes: \(readError)").fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 16)
      .padding(.top, 4)
    } else if diffs == nil {
      HStack(spacing: 8) {
        DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        Text("Reading the changes…")
      }
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 32)
    } else if waiting.isEmpty && removed.isEmpty || waiting.isEmpty && !holds {
      Text("Nothing waits to be accepted any more.")
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    } else {
      VStack(spacing: 0) {
        ForEach(Array((waiting + removed).enumerated()), id: \.element.id) { index, diff in
          ToolChangeItem(
            diff: diff, checked: diff.kind == .removed ? nil : checked.contains(diff.name), first: index == 0,
            tags: tags[diff.name] ?? []
          ) { on in
            if on { checked.insert(diff.name) } else { checked.remove(diff.name) }
          }
        }
      }
      .kitCard(padding: nil)
      .padding(.horizontal, 16)
      .padding(.top, 4)
      Text(footnote)
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 32)
        .padding(.top, 8)
      if let acceptError {
        Banner(tone: .bad, icon: .alertCircle) {
          Text(verbatim: acceptError).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
      }
    }
  }

  /// When the changes came, and that the rest of the server keeps working.
  private var footnote: String {
    let date = (since ?? changes?.since).map {
      Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.month(.abbreviated).day())
    }
    if holds {
      if let date {
        return String(
          localized: "Changed on \(date). Tools you don't accept stay held back; the rest of \(title) keeps working.")
      }
      return String(localized: "Tools you don't accept stay held back; the rest of \(title) keeps working.")
    }
    return date.map { String(localized: "Changed on \($0).") } ?? ""
  }

  private var footer: some View {
    GeometryReader { geometry in
      HStack(spacing: 8) {
        Button {
          dismiss()
        } label: {
          Text("Keep all held")
        }
        .buttonStyle(.secondary(.large, fill: true))
        .frame(width: max(0, (geometry.size.width - 8) * 0.43))
        Button {
          Task { await accept() }
        } label: {
          Label {
            Text("Accept \(checked.count)")
          } icon: {
            if accepting { DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk) } else { Image(icon: .check) }
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(checked.isEmpty || accepting || !host.state.isConnected)
      }
    }
    .frame(height: 48)
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 8)
    .background {
      Rectangle().fill(.bar).ignoresSafeArea(.container, edges: .bottom)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
  }

  private func read() async {
    do {
      let found = try await host.client.mcpToolDiff(serverId: serverId)
      if let insight = try? await host.client.mcpInsight(serverId: serverId).first(where: { $0.serverId == serverId }) {
        tags = Dictionary((insight.tools ?? []).map { ($0.name, $0.tags) }, uniquingKeysWith: { a, _ in a })
      }
      diffs = found
      readError = nil
      // Nothing starts checked: the sheet exists so the user looks at each change first.
      checked = []
    } catch {
      readError = host.words(for: error) ?? error.localizedDescription
    }
  }

  /// The server's changes moved on elsewhere: the diff is read again.
  private func follow() async {
    for await event in host.events() {
      guard let change = McpToolsChange(event: event), change.serverId == serverId else { continue }
      guardKind = change.changes?.guardKind
      since = change.changes?.since
      await read()
    }
  }

  private func accept() async {
    accepting = true
    acceptError = nil
    defer { accepting = false }
    do {
      try await host.client.acceptMcpTools(serverId: serverId, names: checked.sorted())
      dismiss()
    } catch {
      acceptError = String(
        localized: "Could not accept the changes: \(host.words(for: error) ?? error.localizedDescription)")
    }
  }
}

/// One changed tool (`.item`): its check, its name, what kind of change, then its description and
/// parameters as they were and as they are.
private struct ToolChangeItem: View {
  let diff: McpToolDiff
  /// Nil for a tool gone from the server, which waits for nothing.
  let checked: Bool?
  let first: Bool
  var tags: [String] = []
  let toggle: (Bool) -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      if let checked {
        Button {
          toggle(!checked)
        } label: {
          CheckBox(on: checked)
        }
        .buttonStyle(.plain)
        .padding(.top, 1)
        .accessibilityLabel(Text("Accept \(diff.name)"))
        .accessibilityAddTraits(checked ? .isSelected : [])
      } else {
        Color.clear.frame(width: 20, height: 20)
      }
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: diff.name)
          .font(Typography.mono(14.5, relativeTo: .subheadline, weight: .medium))
          .tracking(-0.29)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)
        HStack(spacing: 5) {
          ChangeTag(kind: diff.kind)
          ForEach(tags, id: \.self) { McpToolTag(tag: $0) }
        }
        .padding(.top, 5)
        if diff.kind == .removed {
          Text("Gone from the server; nothing to accept.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .padding(.top, 8)
        } else {
          let description = diff.descriptionLines
          let parameters = diff.parameterLines
          if !description.isEmpty || !parameters.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
              if !description.isEmpty {
                DiffLabel(text: Text("Description"))
                ForEach(Array(description.enumerated()), id: \.offset) { _, line in DiffLine(line: line, mono: false) }
              }
              if !parameters.isEmpty {
                DiffLabel(text: Text("Parameters")).padding(.top, description.isEmpty ? 0 : 4)
                ForEach(Array(parameters.enumerated()), id: \.offset) { _, line in DiffLine(line: line, mono: true) }
              }
              Color.clear.frame(height: 5)
            }
            .background(Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
            .padding(.top, 8)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46) }
    }
    .accessibilityElement(children: .contain)
  }
}

/// The kit's checkbox (`.cbx`): a ring, or the blue square with a white check.
private struct CheckBox: View {
  let on: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    ZStack {
      if on {
        shape.fill(Palette.control)
        Image(icon: .check).font(Typography.icon(14, .semibold)).foregroundStyle(.white)
      } else {
        shape.strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 20, height: 20)
    .contentShape(Rectangle().inset(by: -12))
  }
}

/// What kind of change (`.ttag`): New in blue, Changed in amber, Removed in gray.
private struct ChangeTag: View {
  let kind: McpToolDiff.Kind

  var body: some View {
    let (text, ink, ground): (Text, Color, Color) =
      switch kind {
      case .added: (Text("New"), Palette.primaryInk, Palette.primaryBg)
      case .changed: (Text("Changed"), Palette.warning, Palette.warningTint)
      case .removed: (Text("Removed"), Palette.ink2, Palette.subtle)
      }
    text
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption))
      .foregroundStyle(ink)
      .padding(.horizontal, 6)
      .frame(minHeight: 19)
      .background(ground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
  }
}

/// A part of a tool's diff (`.tdiff .lab`): small capitals in the faint gray.
private struct DiffLabel: View {
  let text: Text

  var body: some View {
    text
      .textCase(.uppercase)
      .font(Typography.scaled(11, .medium, relativeTo: .caption2))
      .tracking(0.22)
      .foregroundStyle(Palette.faint)
      .padding(.horizontal, 10)
      .padding(.top, 6)
      .padding(.bottom, 2)
      .accessibilityAddTraits(.isHeader)
  }
}

/// One line taken out (red, struck through) or put in (green), with its mark and edge.
private struct DiffLine: View {
  let line: McpToolDiff.Line
  let mono: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(verbatim: line.added ? "+" : "-")
        .font(Typography.mono(12, relativeTo: .footnote, weight: .semibold))
        .foregroundStyle(line.added ? Palette.ghOpen : Palette.ghClosed)
        .frame(width: 9, alignment: .leading)
      Text(verbatim: line.text)
        .font(mono ? Typography.mono(12.5, relativeTo: .footnote) : Typography.scaled(13, relativeTo: .footnote))
        .strikethrough(!line.added, color: Palette.ghClosed.opacity(0.55))
        .foregroundStyle(line.added ? Palette.ink : Palette.ink2)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 3)
    .background(line.added ? Palette.diffAdd : Palette.diffDel)
    .overlay(alignment: .leading) {
      Rectangle().fill(line.added ? Palette.ghOpen : Palette.ghClosed).frame(width: 2.5)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(line.added ? Text("Added: \(line.text)") : Text("Removed: \(line.text)"))
  }
}
