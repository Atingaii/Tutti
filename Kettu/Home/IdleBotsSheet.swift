import KettuKit
import SwiftUI

extension HostBot {
  /// The Bots of these computers nothing has asked for in 30 days, which can be cleaned up.
  @MainActor static func idle(on hosts: [HostModel], routines: RoutinesStore) -> [HostBot] {
    let now = Date.now.timeIntervalSince1970 * 1000
    return hosts.filter(\.state.isConnected).flatMap { host in
      BotView.idle(host.bots, routines: routines.lists[host.id]?.routines, channels: host.botChannels, now: now)
        .map { HostBot(host: host, bot: $0) }
    }
  }
}

/// The Bots nobody has used for a month: delete some, or keep them all.
struct IdleBotsSheet: View {
  let hosts: [HostModel]
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var selectedIds: Set<String> = []
  @State private var working = false
  @State private var failure: String?

  /// As things stand now: a Bot that gets work or a routine leaves the list.
  private var items: [HostBot] { HostBot.idle(on: hosts, routines: app.requests.routines) }
  private var picked: [HostBot] { items.filter { selectedIds.contains($0.id) } }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(items) { item in
            let picked = selectedIds.contains(item.id)
            Button {
              if picked { selectedIds.remove(item.id) } else { selectedIds.insert(item.id) }
            } label: {
              HStack(spacing: 12) {
                Image(icon: picked ? .checkCircle : .circle)
                  .font(Typography.icon(19))
                  .foregroundStyle(picked ? Palette.danger : Palette.ink3)
                BotAvatarView(
                  avatar: item.bot.avatar,
                  size: 36,
                  isPrivate: item.bot.isPrivate,
                  host: item.host,
                  botId: item.bot.id,
                  fallbackName: item.bot.name
                )
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: item.bot.name)
                    .font(Typography.scaled(15, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                  Text(verbatim: "\(item.host.displayName) · \(lastActiveLabel(item))")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 6)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        } header: {
          Text("Idle for 30+ days")
        } footer: {
          Text("Deleting removes the Bot and its workspace files while keeping historical work sessions.")
        }

        Section {
          Button(role: .destructive) {
            deleteSelected()
          } label: {
            HStack {
              Spacer()
              if working {
                DotMatrix(phase: .chase, size: 14)
              } else {
                Text("Delete ^[\(picked.count) selected Bot](inflect: true)")
                  .fontWeight(.semibold)
              }
              Spacer()
            }
          }
          .disabled(picked.isEmpty || working)

          Button {
            dismissAll()
          } label: {
            HStack {
              Spacer()
              Text("Keep all & dismiss reminder")
              Spacer()
            }
          }
          .disabled(working)
        }
      }
      .kettuNavigationTitle(Text("Clean up idle Bots"), ground: Color(.systemBackground))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
      }
      .failureAlert($failure, title: "Couldn't clean up Bots")
    }
    .onAppear {
      selectedIds = Set(items.map(\.id))
    }
    .task {
      for host in hosts where host.state.isConnected { await app.requests.routines.load(host) }
    }
  }

  private func lastActiveLabel(_ item: HostBot) -> String {
    let bot = item.bot
    if let ts = bot.lastWorkTimestamp {
      return String(localized: "Last active \(BotV2Labels.relativeTime(item.host.clock.local(ts)))")
    }
    return String(localized: "Never active")
  }

  private func deleteSelected() {
    let targets = picked
    guard !targets.isEmpty else { return }
    working = true
    Task {
      defer { working = false }
      var kept: [String] = []
      for item in targets {
        do {
          // Checked again right before, as it may have got work or a routine since it was listed.
          guard try await stillIdle(item) else {
            kept.append(item.bot.name)
            continue
          }
          try await item.host.deleteBot(item.bot.id, keepSessions: true)
        } catch {
          failure = error.localizedDescription
          return
        }
      }
      if kept.isEmpty {
        dismiss()
      } else {
        failure = String(localized: "Not deleted, because no longer idle: \(kept.formatted(.list(type: .and)))")
      }
    }
  }

  /// Reads the computer's routines anew; throws when they cannot be read, so nothing is deleted.
  private func stillIdle(_ item: HostBot) async throws -> Bool {
    let routines = try await item.host.client.routines().routines
    guard item.host.state.isConnected, let bot = item.host.bot(item.bot.id) else { return false }
    let now = Date.now.timeIntervalSince1970 * 1000
    return !BotView.idle([bot], routines: routines, channels: item.host.botChannels, now: now).isEmpty
  }

  private func dismissAll() {
    working = true
    Task {
      defer { working = false }
      let grouped = Dictionary(grouping: items, by: \.host.id)
      for (_, group) in grouped {
        guard let host = group.first?.host else { continue }
        await host.dismissIdleBots(group.map(\.bot.id))
      }
      dismiss()
    }
  }
}
