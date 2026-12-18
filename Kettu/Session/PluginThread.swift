import KettuKit
import SwiftUI

// What plugins leave in a thread: the line a plugin's denial of a permission request makes, what a
// message carries from a command or from plugins under it, and the card a plugin's link opens.

/// A plugin denied a permission request, which the agent was told: one red line with the plugin,
/// the request and why.
struct PluginDenialLine: View {
  let entry: PluginDenialEntry

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Image(icon: .shield).font(Typography.icon(14)).foregroundStyle(Palette.dangerStrong)
        .frame(width: Typography.iconSpace(14))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(
          "\(Text(verbatim: entry.plugin).fontWeight(.medium).foregroundStyle(Palette.danger)) denied \(Text(verbatim: entry.request).font(Typography.mono(12.5, relativeTo: .footnote)))"
        )
        .lineLimit(2)
        if !entry.reason.isEmpty {
          Text(verbatim: entry.reason).foregroundStyle(Palette.threadFaint).lineLimit(3)
        }
      }
    }
    .threadFont(13.5, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

/// The note under a sent message that a command or plugins added to: where it came from or what
/// was added, and one tap to read what was actually sent.
struct SentExpansion: View {
  let run: CommandRun?
  let attached: [PluginAttached]
  @State private var open = false

  var body: some View {
    VStack(alignment: .trailing, spacing: 6) {
      Button {
        withAnimation(.snappy(duration: 0.25)) { open.toggle() }
      } label: {
        HStack(spacing: 4) {
          Image(icon: .puzzle).font(Typography.icon(12)).accessibilityHidden(true)
          summary.lineLimit(1)
          Image(icon: open ? .chevronUp : .chevronDown).font(Typography.icon(11)).accessibilityHidden(true)
        }
        .threadFont(12.5, relativeTo: .caption)
        .foregroundStyle(Palette.ink3)
        .padding(.trailing, 2)
        .frame(minHeight: 24)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(open ? Text("Hide what was sent") : Text("Show what was sent"))
      if open {
        VStack(alignment: .leading, spacing: 8) {
          if let run {
            block(title: Text("What the agent got"), text: run.sent)
          }
          ForEach(attached, id: \.pluginId) { plugin in
            ForEach(Array(plugin.items.enumerated()), id: \.offset) { _, item in
              if let failed = item.failed {
                Text("\(plugin.plugin) couldn't add \(item.title ?? String(localized: "an item")): \(failed)")
                  .foregroundStyle(Palette.danger)
              } else {
                block(title: Text(verbatim: item.title ?? plugin.plugin), text: item.text)
              }
            }
          }
        }
        .threadFont(13, relativeTo: .footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }

  /// "From Release tools · Show what was sent", or what plugins added.
  private var summary: Text {
    var parts: [Text] = []
    if let run {
      switch run.origin {
      case .plugin(_, _, let title): parts.append(Text("From \(title)"))
      case .user: parts.append(Text("From your commands"))
      }
    }
    let added = attached.flatMap(\.added).count
    if added > 0 {
      let names = attached.filter { !$0.added.isEmpty }.map(\.plugin).formatted(.list(type: .and))
      parts.append(Text("\(names) added ^[\(added) item](inflect: true)"))
    }
    let missed = attached.flatMap(\.missed).count
    if missed > 0 { parts.append(Text("^[\(missed) item](inflect: true) couldn't be added")) }
    let head = parts.enumerated().reduce(Text(verbatim: "")) { line, part in
      part.offset == 0 ? part.element : Text("\(line) · \(part.element)")
    }
    return head
  }

  private func block(title: Text, text: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      title.fontWeight(.medium).foregroundStyle(Palette.ink2)
      Text(verbatim: text).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: A plugin's link

extension EnvironmentValues {
  @Entry var openPluginLink: OpenPluginLinkAction?
}

/// Opens an address a plugin's link kind names in its card; false leaves the link to the system.
struct OpenPluginLinkAction: Equatable {
  let handler: (URL) -> Bool

  func callAsFunction(_ url: URL) -> Bool { handler(url) }

  static func == (_: Self, _: Self) -> Bool { true }
}

/// An address and the plugin link kind that names it.
struct PluginLinkTarget: Identifiable, Hashable {
  let url: String
  let plugin: PluginRefSource
  let link: PluginLinkDecl
  var id: String { "\(plugin.pluginId):\(link.id):\(url)" }
}

/// What a plugin says of an address in a reply: its label and state, title, words and figures, with
/// Copy link and Open.
struct PluginLinkSheet: View {
  let host: HostModel
  let target: PluginLinkTarget

  @State private var result: PluginLinkResult?
  @State private var unreachable = false
  @State private var confirming = false
  @State private var copied = false
  @State private var height: CGFloat = 320
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch result {
      case .card(let card): self.card(card)
      case .failed(let error): unreadable(PluginLinkSheet.reason(error.code))
      case nil:
        if unreachable {
          unreadable(String(localized: "The computer didn't answer."))
        } else {
          ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        }
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .top)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
      height = measured
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, fallback: 320))])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
    .presentationCornerRadius(26)
    .task { await load() }
    .alert("Open this link?", isPresented: $confirming) {
      Button("Open") { if let url = URL(string: target.url) { openURL(url) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(verbatim: target.url)
    }
  }

  private func card(_ card: PluginLinkCard) -> some View {
    let badge = card.badges?.first
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        MarketTile(art: .kettuPlugin(name: target.plugin.name, icon: target.plugin.icon), size: .tiny)
        Text(verbatim: card.label ?? target.plugin.title)
          .font(Typography.mono(13, relativeTo: .caption)).lineLimit(1)
        Spacer(minLength: 6)
        if let badge { Pill(Text(verbatim: badge.text), tone: PluginLinkSheet.tone(badge.tone)) }
      }
      .foregroundStyle(Palette.ink3)
      Text(verbatim: card.title)
        .font(.system(size: 19, weight: .semibold)).tracking(-0.15)
        .foregroundStyle(Palette.ink).lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 12).padding(.bottom, card.subtitle == nil ? 0 : 4)
      if let subtitle = card.subtitle {
        Text(verbatim: subtitle).font(.system(size: 13.5)).foregroundStyle(Palette.ink3)
      }
      if let body = card.body, !body.isEmpty {
        Text(verbatim: body).font(.system(size: 14.5)).foregroundStyle(Palette.ink2)
          .lineLimit(6).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
      }
      let others = Array((card.badges ?? []).dropFirst())
      if !others.isEmpty {
        HStack(spacing: 6) {
          ForEach(Array(others.enumerated()), id: \.offset) { _, other in
            Pill(Text(verbatim: other.text), tone: PluginLinkSheet.tone(other.tone), outline: true)
          }
        }
        .padding(.top, 12)
      }
      if let fields = card.fields, !fields.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(verbatim: field.label).foregroundStyle(Palette.ink3)
              Spacer(minLength: 6)
              Text(verbatim: field.value)
                .font(field.mono == true ? Typography.mono(13, relativeTo: .caption) : nil)
                .foregroundStyle(Palette.ink2).multilineTextAlignment(.trailing)
            }
            .font(.system(size: 13.5))
          }
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
        .padding(.top, 12)
      }
      actions
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var actions: some View {
    HStack(spacing: 8) {
      Button {
        UIPasteboard.general.string = target.url
        copied = true
      } label: {
        Label {
          copied ? Text("Copied") : Text("Copy link")
        } icon: {
          Image(icon: copied ? .check : .copy).font(Typography.icon(15.5)).accessibilityHidden(true)
        }
      }
      .buttonStyle(.secondary(.regular, fill: true))
      .sensoryFeedback(.success, trigger: copied) { _, new in new }
      Button {
        confirming = true
      } label: {
        Label {
          Text("Open")
        } icon: {
          Image(icon: .external).font(Typography.icon(15.5)).accessibilityHidden(true)
        }
      }
      .buttonStyle(.primary(.regular, fill: true))
    }
    .labelStyle(.titleAndIcon)
    .padding(.top, 22)
  }

  /// Why the plugin gave no card, and Retry.
  private func unreadable(_ reason: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        MarketTile(art: .kettuPlugin(name: target.plugin.name, icon: target.plugin.icon), size: .tiny)
        Text(verbatim: target.plugin.title).font(.system(size: 13.5)).foregroundStyle(Palette.ink3)
      }
      Text("Can't read this link")
        .font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.ink)
        .padding(.top, 6)
      Text(verbatim: reason).font(.system(size: 14.5)).foregroundStyle(Palette.ink2)
      HStack(spacing: 8) {
        Button("Retry") {
          result = nil
          unreachable = false
          Task { await load() }
        }
        .buttonStyle(.secondary(.regular, fill: true))
        Button {
          confirming = true
        } label: {
          Label("Open", image: .external)
        }
        .buttonStyle(.primary(.regular, fill: true))
      }
      .labelStyle(.titleAndIcon)
      .padding(.top, 16)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func load() async {
    do {
      result = try await host.client.pluginLinkCard(
        pluginId: target.plugin.pluginId, link: target.link.id, url: target.url)
    } catch {
      unreachable = true
    }
  }

  static func tone(_ name: String?) -> Tone {
    switch name {
    case "success": .ok
    case "danger": .bad
    case "warning": .warn
    case "info": .blue
    default: .neutral
    }
  }

  private static func reason(_ code: String) -> String {
    switch code {
    case "not_found": String(localized: "The plugin found nothing at this address.")
    case "disabled": String(localized: "The plugin is off.")
    case "crashed": String(localized: "The plugin's script stopped.")
    case "timeout": String(localized: "The plugin took too long to answer.")
    case "unavailable": String(localized: "The plugin couldn't be reached.")
    default: String(localized: "The plugin couldn't read it.")
    }
  }
}
