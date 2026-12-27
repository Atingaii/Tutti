import KettuKit
import SwiftUI

// What can be done with one of a Bot's chats, for the menu of the chat on screen and its row on Home.

extension AppModel {
  func renameBotChat(_ chat: BotChat, of bot: BotView, on host: HostModel, to title: String) {
    Task {
      do {
        _ = try await host.renameBotChat(botId: bot.id, chatId: chat.id, title: title)
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  func makeMainBotChat(_ chat: BotChat, of bot: BotView, on host: HostModel) {
    let title = BotDisplay.chatTitle(chat, bot: bot, on: host)
    Task {
      do {
        _ = try await host.setBotDefaultChat(botId: bot.id, chatId: chat.id)
        toast = Toast(
          message: String(localized: "“\(title)” is now the main chat"),
          action: String(localized: "OK")
        ) {}
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  /// Puts a chat away, with Undo; one nothing was said in just closes. `sessionId` is the chat's
  /// session, which a chat whose first message is on its way has before its computer says so.
  func archiveBotChat(
    _ chat: BotChat, of bot: BotView, on host: HostModel, sessionId: String?,
    archived: @escaping @MainActor (BotView) -> Void
  ) {
    let wasDefault = bot.isDefaultChat(chat)
    let isEmpty = chat.sessionId == nil && sessionId == nil
    let title = BotDisplay.chatTitle(chat, bot: bot, on: host)
    Task {
      do {
        let updated = try await host.archiveBotChat(botId: bot.id, chatId: chat.id)
        archived(updated)
        guard !isEmpty else { return }
        let message: String =
          if wasDefault, let next = updated.defaultChat, next.sessionId != nil {
            String(
              localized:
                "Archived “\(title)”; “\(BotDisplay.chatTitle(next, bot: updated, on: host))” is now the main chat")
          } else {
            String(localized: "Archived “\(title)”")
          }
        toast = Toast(message: message) {
          Task { _ = try? await host.restoreBotChat(botId: bot.id, chatId: chat.id) }
        }
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  func deleteBotChat(
    _ chat: BotChat, of bot: BotView, on host: HostModel, deleted: @escaping @MainActor (BotView) -> Void
  ) {
    let wasDefault = !chat.archived && bot.isDefaultChat(chat)
    let title = BotDisplay.chatTitle(chat, bot: bot, on: host)
    Task {
      do {
        let updated = try await host.deleteBotChat(botId: bot.id, chatId: chat.id)
        dropFirstDraft(for: BotFirstMessageTarget(hostId: host.id, botId: bot.id, chatId: chat.id), on: host)
        deleted(updated)
        let message: String =
          if wasDefault, let next = updated.defaultChat, next.sessionId != nil {
            String(
              localized:
                "Deleted “\(title)”; “\(BotDisplay.chatTitle(next, bot: updated, on: host))” is now the main chat")
          } else {
            String(localized: "Deleted “\(title)”")
          }
        toast = Toast(message: message, action: String(localized: "OK")) {}
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  /// Drops the draft of a deleted chat, with the attachments its computer holds for it.
  private func dropFirstDraft(for target: BotFirstMessageTarget, on host: HostModel) {
    let key = target.draftKey
    let records = draftStore.draft(key, on: target.hostId)?.items.map(\.attachment.id) ?? []
    draftStore.remove(key, on: target.hostId)
    if !records.isEmpty { host.removeAttachments(records) }
  }
}

/// A Bot chat archived or deleted outside its own page, and the chat to show in its place. The same
/// chat can go again after an Undo, so each has an identity.
struct BotChatGone: Equatable {
  let id = UUID()
  let chat: BotFirstMessageTarget
  let next: String
}

/// A chat of a Bot asked for from the list beside its page. The page stays when the route names it
/// already, or names another chat of the same Bot, so it has to be told.
struct BotChatAsked: Equatable {
  let id = UUID()
  let chat: BotFirstMessageTarget
}

extension BotFirstMessageTarget {
  /// Where an empty chat's draft is kept on this device, until its first message goes.
  var draftKey: String { "bot-chat/\(botId)/\(chatId)" }
}

extension View {
  /// Asks for a Bot chat's new title, and before one is deleted for good. `sessionId` is the session
  /// of the chat asked about.
  func botChatDialogs(
    renaming: Binding<BotChat?>, deleting: Binding<BotChat?>, bot: BotView?, host: HostModel, sessionId: String?,
    archived: @escaping @MainActor (BotView) -> Void, deleted: @escaping @MainActor (BotChat, BotView) -> Void
  ) -> some View {
    modifier(
      BotChatDialogs(
        renaming: renaming, deleting: deleting, bot: bot, host: host, sessionId: sessionId, archived: archived,
        deleted: deleted))
  }
}

private struct BotChatDialogs: ViewModifier {
  @Binding var renaming: BotChat?
  @Binding var deleting: BotChat?
  let bot: BotView?
  let host: HostModel
  let sessionId: String?
  let archived: @MainActor (BotView) -> Void
  let deleted: @MainActor (BotChat, BotView) -> Void
  @Environment(AppModel.self) private var app
  @State private var title = ""

  func body(content: Content) -> some View {
    content
      .alert(
        "Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
        presenting: renaming
      ) { chat in
        TextField("Chat title", text: $title)
        Button("Cancel", role: .cancel) {}
        Button("Save") {
          let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
          if let bot, !title.isEmpty { app.renameBotChat(chat, of: bot, on: host, to: title) }
        }
      }
      .onChange(of: renaming) { _, chat in
        if let chat, let bot { title = BotDisplay.chatTitle(chat, bot: bot, on: host) }
      }
      .alert(
        deleting.flatMap { chat in
          bot.map { String(localized: "Delete “\(BotDisplay.chatTitle(chat, bot: $0, on: host))”?") }
        } ?? "",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
      ) { chat in
        Button("Delete permanently", role: .destructive) {
          if let bot { app.deleteBotChat(chat, of: bot, on: host) { deleted(chat, $0) } }
        }
        if let bot, bot.choices(for: chat, sessionId: sessionId).archive {
          Button("Archive instead") {
            app.archiveBotChat(chat, of: bot, on: host, sessionId: sessionId, archived: archived)
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        if let bot {
          Text(
            "This permanently deletes all messages in this chat and cannot be undone. \(bot.name)'s memory, workspace, grants and running work sessions are not affected."
          )
        }
      }
  }
}
