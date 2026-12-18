import KettuKit
import SwiftUI

// What plugins offer the composer's `@` menu: each source of an installed plugin is asked for the
// word typed, and its answers are a group of their own under the files. A choice goes into the
// text as `@word` and into the message as a reference the plugin turns into content when it is sent.

/// One source's answer to the word typed.
struct PluginMentionGroup: Identifiable {
  let plugin: PluginRefSource
  let source: PluginMentionDecl
  var items: [PluginMentionItem]
  /// Why the source gave nothing, in a word the menu shows.
  var failure: String?

  var id: String { "\(plugin.pluginId):\(source.id)" }

  /// The reference a chosen item stands for in the message.
  func ref(_ item: PluginMentionItem) -> PluginMentionRef {
    PluginMentionRef(
      pluginId: plugin.pluginId, source: source.id, item: item.id, word: PluginMention.word(for: item),
      name: item.title)
  }
}

/// Asks the plugins' sources while the user types an `@` word, after a short pause, and keeps the
/// answers that came for the latest word.
@Observable
@MainActor
final class PluginMentionSearch {
  private(set) var groups: [PluginMentionGroup] = []
  @ObservationIgnored private var task: Task<Void, Never>?

  func search(_ query: String, host: HostModel) {
    task?.cancel()
    let sources = HostPlugins.of(host).mentionSources
    guard !sources.isEmpty, host.state.isConnected else {
      groups = []
      return
    }
    let client = host.client
    task = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      await withTaskGroup(of: PluginMentionGroup.self) { group in
        for (plugin, source) in sources {
          group.addTask {
            var found = PluginMentionGroup(plugin: plugin, source: source, items: [])
            do {
              switch try await client.searchMentions(pluginId: plugin.pluginId, source: source.id, query: query) {
              case .found(let items, _): found.items = items
              case .failed(let error): found.failure = error.code
              }
            } catch {
              found.failure = "unavailable"
            }
            return found
          }
        }
        var answered: [PluginMentionGroup] = []
        for await result in group {
          guard !Task.isCancelled else { return }
          answered.append(result)
          self?.groups = sources.compactMap { _, source in answered.first { $0.source.id == source.id } }
        }
      }
    }
  }

  func clear() {
    task?.cancel()
    groups = []
  }
}

/// The plugins' groups in the `@` menu: the plugin's tile and the source's title, then its items.
struct PluginMentionSection: View {
  let groups: [PluginMentionGroup]
  let pick: (PluginMentionGroup, PluginMentionItem) -> Void

  var body: some View {
    ForEach(groups.filter { !$0.items.isEmpty || $0.failure != nil }) { group in
      HStack(spacing: 6) {
        MarketTile(art: .kettuPlugin(name: group.plugin.name, icon: group.plugin.icon), size: .tiny)
        Text(verbatim: PluginText.pick(group.source.title, own: group.source.id, locale: WorkflowLocale.code))
      }
      .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
      .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
      if group.items.isEmpty {
        Text("\(group.plugin.title) couldn't answer").font(.system(size: 13)).foregroundStyle(.secondary)
          .padding(.horizontal, 10).frame(minHeight: 32, alignment: .leading)
      }
      ForEach(group.items.prefix(6)) { item in
        Button {
          pick(group, item)
        } label: {
          HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 0) {
              Text(verbatim: item.title).font(.system(size: 15)).foregroundStyle(Palette.ink).lineLimit(1)
              if let subtitle = item.subtitle {
                Text(verbatim: subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
              }
            }
            Spacer(minLength: 6)
            if let end = item.end {
              Text(verbatim: end).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
            }
          }
          .padding(.horizontal, 10)
          .frame(minHeight: 40)
          .contentShape(Rectangle())
        }
        .buttonStyle(MenuCardRowStyle())
      }
    }
  }
}
