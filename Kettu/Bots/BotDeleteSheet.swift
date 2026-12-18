import KettuKit
import SwiftUI

/// Delete Bot confirmation sheet (`g8-bots/delete.html`):
/// - Clear `Deleted` (red X) and `Kept` (green check) sections;
/// - `Keep project work sessions` toggle + `Export its chats, memory and files first (.zip)` toggle;
/// - Bottom actions: `Cancel` + `Export and delete` (or `Delete <Bot>` when export toggle is off).
struct BotDeleteSheet: View {
  let host: HostModel
  let bot: BotView
  let onDeleted: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var keepSessions = true
  @State private var exportFirst = true
  @State private var exportedFileURL: URL?
  @State private var shareItem: SharedFileItem?
  @State private var busy = false
  @State private var failure: String?

  private var online: Bool { host.state.isConnected }

  private var workSessionsCount: Int {
    host.requests(forBot: bot.id).count { $0.sessionId != nil }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 12) {
            BotAvatarView(
              avatar: bot.avatar, size: 46, host: host, botId: bot.id,
              fallbackName: bot.name, ground: Palette.card)
            VStack(alignment: .leading, spacing: 2) {
              Text("Delete \(bot.name)?")
                .font(Typography.scaled(17, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
              Text(verbatim: "@\(bot.handle) · \(host.displayName)")
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
            }
          }
          .padding(.vertical, 3)
        }

        // Deleted
        Section("Deleted") {
          bulletRow(
            icon: .xCircle, color: Palette.danger,
            text: String(localized: "All ^[\(bot.allChats.count) chat](inflect: true) with \(bot.name)"))
          bulletRow(
            icon: .xCircle, color: Palette.danger,
            text: String(localized: "^[\(bot.memoryCount) shared memory entry](inflect: true)"))
          bulletRow(
            icon: .xCircle, color: Palette.danger,
            text: String(localized: "Files in \(bot.name)’s workspace and ROLE.md"))
          bulletRow(
            icon: .xCircle, color: Palette.danger,
            text: String(localized: "Attached webhooks and per-Bot channel connections"))
        }

        // Kept
        Section("Kept") {
          bulletRow(
            icon: .checkCircle, color: Palette.online,
            text: String(localized: "Your projects, git branches, pull requests, and code changes"))
          if keepSessions {
            bulletRow(
              icon: .checkCircle, color: Palette.online,
              text: workSessionsCount > 0
                ? String(
                  localized: "^[\(workSessionsCount) project work session](inflect: true) stay as regular sessions")
                : String(localized: "Project work sessions stay in their projects as your own"))
          }
        }

        // Options toggles
        Section {
          Toggle(isOn: $keepSessions) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Keep project work sessions")
                .font(Typography.scaled(15, .medium, relativeTo: .body))
              Text("Keep past work sessions inside their projects as regular sessions.")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
          }
          .tint(Palette.control)

          Toggle(isOn: $exportFirst) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Export its chats, memory and files first (.zip)")
                .font(Typography.scaled(15, .medium, relativeTo: .body))
              Text("Builds a backup archive you can save before deleting.")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
          }
          .tint(Palette.control)

          if let exportedFileURL {
            ShareLink(item: exportedFileURL) {
              Label("Save \(exportedFileURL.lastPathComponent)", image: .share)
                .foregroundStyle(Palette.primaryInk)
            }
          }
        }
      }
      .deskForm()
      .kettuAnchoredBottomBar {
        HStack(spacing: 10) {
          Button("Cancel") {
            dismiss()
          }
          .buttonStyle(.card(.secondary))
          .disabled(busy)

          Button(role: .destructive) {
            if exportFirst && exportedFileURL == nil {
              exportArchive()
            } else {
              performDelete()
            }
          } label: {
            HStack(spacing: 6) {
              if busy {
                DotMatrix(phase: .chase, size: 13, tint: .white)
              }
              Text(
                exportFirst && exportedFileURL == nil
                  ? String(localized: "Export and delete")
                  : String(localized: "Delete \(bot.name)")
              )
              .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.card(.danger))
          .disabled(!online || busy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: .tray)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
      }
      .navigationTitle("Delete Bot")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .sheet(item: $shareItem) { item in
        ActivityShareSheet(url: item.url)
      }
      .failureAlert($failure)
    }
    .presentationDetents([.large])
  }

  private func bulletRow(icon: ImageResource, color: Color, text: String) -> some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(Typography.icon(15.5)).foregroundStyle(color).frame(width: 20)
      Text(verbatim: text)
        .font(Typography.scaled(14, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
    }
  }

  private func exportArchive() {
    busy = true
    Task {
      defer { busy = false }
      do {
        let exported = try await host.exportBot(bot.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(exported.fileName)
        try exported.data.write(to: url, options: .atomic)
        exportedFileURL = url
        shareItem = SharedFileItem(url: url, name: exported.fileName)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func performDelete() {
    busy = true
    Task {
      defer { busy = false }
      do {
        try await host.deleteBot(bot.id, keepSessions: keepSessions)
        dismiss()
        onDeleted()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
