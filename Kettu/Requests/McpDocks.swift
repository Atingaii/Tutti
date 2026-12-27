import KettuKit
import SwiftUI

// What the dock shows above the answers of the two MCP requests: the folder's card for its own
// settings, and an agent's card that adds or switches a library server.

/// Facts as rows on the white card (`.kv`): a gray label in a column of its own, the value beside
/// it, a hairline between rows.
struct DockFacts<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          row.overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
          }
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 2)
    .frame(maxWidth: .infinity, alignment: .leading)
    .kitCard(padding: nil, radius: 14)
  }
}

/// One of `DockFacts`' rows: its label in a fixed column, its value at the left of the rest.
struct DockFact<Value: View>: View {
  let label: Text
  /// The label column's width: 72 points, 86 where labels are longer.
  var width: CGFloat = 72
  /// Five points above and below for a row whose value takes two lines, seven for one.
  var compact = false
  @ViewBuilder var value: Value

  var body: some View {
    HStack(alignment: compact ? .top : .firstTextBaseline, spacing: 10) {
      label
        .font(Typography.scaled(compact ? 12.5 : 13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, compact ? 1 : 0)
      value
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, compact ? 5 : 7)
    .accessibilityElement(children: .combine)
  }
}

/// A value in the code face, 12.5 points, on one line cut in the middle.
private func mono(_ text: String, size: CGFloat = 12.5) -> some View {
  Text(verbatim: text)
    .font(Typography.mono(size, relativeTo: .footnote))
    .tracking(-size * 0.02)
    .lineLimit(1)
    .truncationMode(.middle)
}

/// The folder's own settings in the dock: where they come from and that they run as the user once
/// used, then what the project runs or changes by kind. A card that asks for MCP servers alone,
/// from hosts before every harness's card, lists only those.
struct ProjectSettingsDock: View {
  let entry: ProjectMcpEntry
  let agentName: String

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      reason
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
      Text(entry.whole ? "What this project runs or changes" : "Servers")
        .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .accessibilityAddTraits(.isHeader)
      DockFacts {
        ForEach(Array(entry.servers.enumerated()), id: \.offset) { _, server in
          DockFact(label: Text("MCP server"), width: 86, compact: true) {
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: server.name).fontWeight(.medium)
              if !server.target.isEmpty {
                mono(server.target, size: 12).foregroundStyle(Palette.ink2)
              }
            }
          }
        }
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
          DockFact(label: row.label, width: 86, compact: true) {
            mono(row.text, size: 12.5)
          }
        }
      }
    }
  }

  /// "From the project's .mcp.json and .codex/config.toml. Once used, …", with what the harness
  /// runs itself.
  private var reason: Text {
    guard let files = entry.files else {
      return Text("Declared in the project’s .mcp.json. Once used, they run on this computer as you.")
    }
    let named = files.map {
      Text(verbatim: $0).font(Typography.mono(12, relativeTo: .footnote)).foregroundStyle(Palette.ink)
    }
    let list = named.isEmpty ? Text(verbatim: "") : Self.joined(named)
    var text = Text(
      "From the project’s \(list). Once used, they run on this computer as you; until then this session works without them."
    )
    if let selfRun = entry.selfRun, !selfRun.isEmpty {
      let names = selfRun.formatted(.list(type: .and))
      text = Text(
        "\(text) \(Text("\(selfRun.count) \(agentName) runs \(names) itself once used, so Tutti shows no calls or tool changes for them."))"
      )
    }
    return text
  }

  /// "a, b and c" with each part keeping its own look.
  private static func joined(_ parts: [Text]) -> Text {
    guard parts.count > 1 else { return parts.first ?? Text(verbatim: "") }
    var out = parts[0]
    for (index, part) in parts.enumerated().dropFirst() {
      let joint = index == parts.count - 1 ? String(localized: " and ") : ", "
      out = Text("\(out)\(Text(verbatim: joint))\(part)")
    }
    return out
  }

  /// The other things it runs or changes, one row each, environment variables together by name.
  private var rows: [(label: Text, text: String)] {
    let items = entry.items ?? []
    var out: [(Text, String)] = []
    let env = items.filter { $0.kind == .env }.map(\.target)
    var envShown = false
    for item in items {
      if item.kind == .env {
        if !envShown { out.append((Text("Environment variable"), env.joined(separator: ", "))) }
        envShown = true
      } else {
        out.append((item.kind.label, item.target))
      }
    }
    return out
  }
}

extension ProjectMcpEntry.Item.Kind {
  /// The kind's mark on a card's line.
  var icon: ImageResource {
    switch self {
    case .hook, .command: .terminal
    case .plugin: .marketplace
    case .provider: .globe
    case .env, .setting, .other: .settings
    }
  }

  /// The kind as the card names it.
  var label: Text {
    switch self {
    case .hook: Text("Hook")
    case .plugin: Text("Plugin")
    case .command: Text("Command")
    case .env: Text("Environment variable")
    case .provider: Text("Address")
    case .setting, .other: Text("Setting")
    }
  }
}

/// An agent's card that adds a server, or turns servers on or off, in the dock: the server's
/// name, what it runs and how it signs in, its variables by name and the agents it goes to; or
/// each switch from its old to its new state.
struct McpChangeDock: View {
  let entry: McpChangeEntry
  let host: HostModel

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if let server = entry.server {
        DockFacts {
          DockFact(label: Text("Name")) { mono(server.name, size: 13.5) }
          DockFact(label: server.remote ? Text("Address") : Text("Command")) { mono(server.target, size: 13.5) }
          DockFact(label: Text(LocalizedStringResource("What it runs", defaultValue: "Runs"))) {
            runs(server).lineLimit(2)
          }
          if server.remote {
            DockFact(label: Text("Sign-in")) { signIn(server) }
          }
          ForEach(server.values, id: \.name) { value in
            DockFact(label: Text(verbatim: value.name)) {
              switch value.state {
              case .reference: mono(value.reference ?? "", size: 13.5)
              case .unset: Text("Not set").foregroundStyle(Palette.warning)
              case .fixed: Text("Fixed value, not shown").foregroundStyle(Palette.ink2)
              }
            }
          }
          DockFact(label: Text("For")) { agents(server) }
        }
        if !server.remote {
          note(Text("It runs with your own permissions."))
        }
        if server.values.contains(where: { $0.state == .unset }) || server.oauth == true {
          note(
            Text(
              "Fill in what is not set under Change… on the server’s page once it is added; it never goes through the agent."
            ))
        }
      } else {
        DockFacts {
          ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
            DockFact(label: Text(verbatim: item.title)) {
              HStack(spacing: 5) {
                McpTargetWords(target: item.target, host: host).lineLimit(1)
                Spacer(minLength: 4)
                Text(item.from ? "On" : "Off").strikethrough(color: Palette.ink3).foregroundStyle(Palette.ink3)
                Image(icon: .arrowRight).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
                  .accessibilityLabel(Text("to"))
                Text(item.to ? "On" : "Off").fontWeight(.medium)
              }
            }
          }
        }
      }
    }
  }

  private func note(_ text: Text) -> some View {
    text
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4)
  }

  private func runs(_ server: McpChangeEntry.Server) -> Text {
    guard server.remote else { return Text("Tutti starts it on this computer, in each session’s folder") }
    return server.transport == "sse" ? Text("Remote, over SSE") : Text("Remote, over HTTP")
  }

  private func signIn(_ server: McpChangeEntry.Server) -> Text {
    switch server.oauth {
    case true?: Text("Tutti signs in with OAuth")
    case nil: Text("Not known until it is checked")
    case false?: server.values.isEmpty ? Text("None") : Text("With the headers below")
    }
  }

  @ViewBuilder private func agents(_ server: McpChangeEntry.Server) -> some View {
    if let ids = server.agents {
      HStack(spacing: 6) {
        ForEach(ids, id: \.self) { id in
          HStack(spacing: 4) {
            AgentMark(id, size: 14)
            Text(verbatim: host.agentName(id))
          }
        }
      }
      .lineLimit(1)
    } else {
      Text("Every agent")
    }
  }
}

/// What a switch is for, in the app's words: the whole server, an agent, a project or a tool.
struct McpTargetWords: View {
  let target: McpChangeEntry.Target
  let host: HostModel

  var body: some View { Self.text(target, host: host) }

  static func text(_ target: McpChangeEntry.Target, host: HostModel) -> Text {
    switch target {
    case .server: Text("Whole server")
    case .agent(let id): Text("For \(host.agentName(id))")
    case .project(let path): Text("In \(SessionLocationInfo.lastPathComponent(path))")
    case .tool(let tool): Text("Tool \(tool)")
    }
  }
}

/// What the dock shows above its answers, scrolling past 300 points so the answers stay at the
/// thumb with the keyboard down.
struct DockScroll<Content: View>: View {
  var limit: CGFloat = 300
  @ViewBuilder var content: Content
  @State private var height: CGFloat = 0

  var body: some View {
    ScrollView {
      content.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(height: height > 0 ? min(height, limit) : nil)
  }
}
