import KettuKit
import SwiftUI

// What a listing's page is drawn with (`.lcard`, `.kv2`, `.kvl`, `.glassbar`): the head card with
// its tile, name and kind, who publishes it, one line and its facts; the bar at the foot with the
// page's one action, or Installed with its switch and the rest in a menu; and the rows that ask
// which agents get it.

/// A listing's head (`.card.lcard`): the 64-point tile, the name with its kind, who publishes it,
/// its line, and the facts under a hairline.
struct MarketHeadCard<By: View, Facts: View>: View {
  let art: MarketTileArt
  let title: String
  var kind: MarketKind?
  var line: String?
  @ViewBuilder var by: By
  @ViewBuilder var facts: Facts

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 14) {
        MarketTile(art: art, size: .xlarge)
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .center, spacing: 8) {
            Text(verbatim: title)
              .font(Typography.scaled(20, .semibold, relativeTo: .title3))
              .tracking(-0.4)
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
            if let kind { kind }
          }
          by
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let line, !line.isEmpty {
        Text(verbatim: line)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineSpacing(3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 13)
      }
      facts
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .kitCard(padding: nil)
    .padding(.top, 6)
    .formBareRow()
  }
}

/// Who publishes a listing, then the seal and Official for an official one (`.lhead-by`).
struct MarketByLine: View {
  let parts: [Text]
  var official = false
  /// Kettu's own icon before the part at this index, the publisher's.
  var markAt: Int?

  var body: some View {
    // Too narrow, the last of three or more parts goes before the publisher is cut.
    ViewThatFits(in: .horizontal) {
      line(parts).fixedSize(horizontal: true, vertical: false)
      if parts.count > 2 { line(Array(parts.dropLast())).fixedSize(horizontal: true, vertical: false) }
      line(parts)
    }
    .tracking(-0.135)
  }

  private func line(_ shown: [Text]) -> some View {
    HStack(spacing: 5) {
      ForEach(Array(shown.enumerated()), id: \.offset) { index, part in
        if index > 0 { Text(verbatim: "·") }
        if index == markAt { KettuPublisherMark() }
        part
      }
      if official {
        if !shown.isEmpty { Text(verbatim: "·") }
        MarketVerified()
        Text("Official")
      }
    }
  }
}

/// A listing's facts in two or three columns (`.kv2`): each its name over its value.
struct MarketFactGrid: View {
  struct Fact {
    let name: Text
    let value: AnyView
  }

  var columns = 2
  let facts: [Fact]

  var body: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading), count: columns),
      alignment: .leading, spacing: 13.5
    ) {
      ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
        // The spacing stands in for the frame's 1.4 line height.
        VStack(alignment: .leading, spacing: 4) {
          fact.name.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
          fact.value.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.top, 15.5)
    .padding(.bottom, 1.5)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 15.5)
  }
}

/// The round check on the success tint, with what is here and a line under it.
struct MarketInstalledState: View {
  var title: Text = Text("Installed")
  var note: Text?

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: .check).font(Typography.icon(20, .semibold)).foregroundStyle(Palette.success)
        .frame(width: 40, height: 40)
        .background(Palette.successTint, in: Circle())
        .overlay(Circle().strokeBorder(Palette.successEdge, lineWidth: 0.5))
      VStack(alignment: .leading, spacing: 0) {
        title.font(Typography.scaled(16, .semibold, relativeTo: .callout)).foregroundStyle(Palette.ink)
        if let note {
          note.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.leading, 4)
    .accessibilityElement(children: .combine)
  }
}

/// The bar's one wide action (`.btn.lg.pri`), turning while it runs.
struct MarketBarAction: View {
  let title: Text
  var icon: ImageResource?
  var prominent = true
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        if busy {
          DotMatrix(phase: .chase, size: 16, tint: prominent ? Palette.primaryInk : Palette.ink3)
        } else {
          HStack(spacing: 6) {
            if let icon { Image(icon: icon).font(Typography.icon(18)) }
            title
          }
        }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(prominent ? .primary(.large, fill: true) : .secondary(.large, fill: true))
    .disabled(busy)
  }
}

extension MarketAgents {
  /// The agents ids it names, every agent the host lists for `.all`.
  @MainActor func ids(in model: MarketplaceModel, skills: Bool = false) -> [String] {
    let all = model.agents.filter { !skills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    switch self {
    case .all: return all
    case .some(let list): return all.filter(list.contains)
    }
  }

  /// This choice with one agent ticked or not; every agent ticked is `.all`.
  @MainActor func setting(_ agentId: String, _ on: Bool, in model: MarketplaceModel, skills: Bool = false)
    -> MarketAgents
  {
    let all = model.agents.filter { !skills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    var ids = Set(self.ids(in: model, skills: skills))
    if on { ids.insert(agentId) } else { ids.remove(agentId) }
    return Set(all).isSubset(of: ids) ? .all : .some(all.filter(ids.contains))
  }
}

/// "Every agent", or the agents named.
@MainActor func marketAgentWords(_ agents: MarketAgents, model: MarketplaceModel) -> Text {
  switch agents {
  case .all: Text("Every agent")
  case .some(let ids):
    ids.isEmpty
      ? Text("No agent") : Text(verbatim: ids.map(model.host.agentName).formatted(.list(type: .and)))
  }
}

/// Dates as a listing's facts show them: "Nov 14".
enum MarketDay {
  static func text(_ iso: String?) -> String? {
    guard let iso, let date = MarketDates.parse(iso) else { return nil }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

// MARK: What an item needs and tells

/// A fact about an item, with its icon.
struct MarketBeforeInstallRow: View {
  let icon: ImageResource
  let title: Text
  var detail: Text?

  var body: some View {
    HStack(spacing: 12) {
      Image(icon: icon)
        .font(Typography.icon(20))
        .foregroundStyle(Palette.iconInk)
        .frame(width: 22)
      VStack(alignment: .leading, spacing: 1) {
        title
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        if let detail {
          detail
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// What an MCP server needs and where it runs: its sign-in or its keys, and the command or address.
struct MarketServerNeedsSection: View {
  let host: HostModel
  let title: String
  let spec: McpSpec
  var website: String?

  var body: some View {
    Section {
      if let flow = spec.oauthFlow {
        MarketBeforeInstallRow(
          icon: .key, title: Text("Your \(title) account"),
          detail: flow == "device"
            ? Text("You enter a short code at \(site). Agents never see the sign-in.")
            : Text("\(site) opens in the computer’s browser. Agents never see the sign-in."))
      } else if !spec.inputs.isEmpty {
        MarketBeforeInstallRow(
          icon: .key, title: Text(verbatim: spec.inputs.map(\.name).joined(separator: ", ")),
          detail: Text("Kept in the computer’s keychain, not on this \(UIDevice.current.model)."))
      } else {
        MarketBeforeInstallRow(icon: .checkCircle, title: Text("No sign-in"), detail: nil)
      }
      if spec.isRemote {
        MarketBeforeInstallRow(
          icon: .cloud, title: Text("Runs at \(URL(string: spec.runs)?.host() ?? spec.runs)"),
          detail: Text("Nothing of it runs on your computer."))
      } else {
        MarketBeforeInstallRow(
          icon: .terminal, title: Text("Runs on your computer"),
          detail: Text(verbatim: spec.runs).font(Typography.mono(12.5, relativeTo: .footnote)))
      }
    } header: {
      Text("What it needs")
    }
  }

  private var site: String {
    for link in [website, spec.isRemote ? spec.runs : nil] {
      if let host = link.flatMap({ URL(string: $0)?.host() }), !host.isEmpty {
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
      }
    }
    return title
  }
}

/// Read-only `What it tells agents` section for a Skill backed by `market.skillFiles`.
struct MarketSkillFilesSection: View {
  let files: SkillFilesResult

  private var previewText: String {
    let lines = files.skillMd.split(separator: "\n", omittingEmptySubsequences: false)
    if lines.count <= 10 { return files.skillMd.trimmingCharacters(in: .whitespacesAndNewlines) }
    return lines.prefix(10).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n…"
  }

  private var otherFileCount: Int {
    max(0, files.files.count - 1)
  }

  var body: some View {
    Section {
      if !previewText.isEmpty {
        Text(verbatim: previewText)
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineSpacing(3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, 4)
      }
      NavigationLink {
        SkillFilesViewerPage(files: files)
      } label: {
        Label {
          if otherFileCount > 0 {
            Text("Open SKILL.md and ^[\(otherFileCount) other file](inflect: true)")
          } else {
            Text("Open SKILL.md")
          }
        } icon: {
          Image(icon: .doc)
        }
      }
    } header: {
      Text("What it tells agents")
    }
  }
}

/// Full read-only viewer for a skill's `SKILL.md` and bundled file list.
struct SkillFilesViewerPage: View {
  let name: String
  let skillMd: String
  let files: [SkillFileEntry]
  var truncated = false

  init(files result: SkillFilesResult) {
    self.name = result.name
    self.skillMd = result.skillMd
    self.files = result.files
    self.truncated = result.truncated == true
  }

  init(name: String, skillMd: String, files: [SkillFileEntry], truncated: Bool = false) {
    self.name = name
    self.skillMd = skillMd
    self.files = files
    self.truncated = truncated
  }

  var body: some View {
    Form {
      if !skillMd.isEmpty {
        Section {
          Text(verbatim: skillMd)
            .font(Typography.mono(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .lineSpacing(3)
            .padding(.vertical, 4)
        } header: {
          Text("SKILL.md")
        } footer: {
          if truncated {
            Text("Showing the beginning of SKILL.md because the file is large.")
          }
        }
      }
      if !files.isEmpty {
        Section {
          ForEach(files) { entry in
            HStack {
              Text(verbatim: entry.path)
                .font(Typography.mono(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
              Spacer(minLength: 8)
              Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
            }
          }
        } header: {
          MarketCountHeader(title: Text("Files"), count: files.count)
        }
      }
    }
    .deskForm()
    .kettuNavigationTitle(Text(verbatim: MarketText.title(name)), ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
  }
}
