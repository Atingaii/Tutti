import SwiftUI

extension Notification.Name {
  /// Focuses the active session composer (`⌘L`).
  static let kettuFocusComposer = Notification.Name("ai.kettu.shortcut.focusComposer")
  /// Toggles Find in session (`⌘F`).
  static let kettuToggleFind = Notification.Name("ai.kettu.shortcut.toggleFind")
  /// Stops the active running session (`esc`).
  static let kettuStopSession = Notification.Name("ai.kettu.shortcut.stopSession")
  /// Toggles Side chat (`⌘J`).
  static let kettuToggleSideChat = Notification.Name("ai.kettu.shortcut.toggleSideChat")
  /// Toggles the Terminal panel (`⌃\``).
  static let kettuToggleTerminal = Notification.Name("ai.kettu.shortcut.toggleTerminal")
  /// Creates a new Terminal (`⌃⇧\``).
  static let kettuNewTerminal = Notification.Name("ai.kettu.shortcut.newTerminal")
  /// Opens the composer `+` attach menu (`⇧⌘A`).
  static let kettuOpenAttachMenu = Notification.Name("ai.kettu.shortcut.openAttachMenu")
  /// Opens the file/photo picker (`⌘U`).
  static let kettuAddFiles = Notification.Name("ai.kettu.shortcut.addFiles")
  /// Opens Jump to message (`⇧⌘J`).
  static let kettuJumpToMessage = Notification.Name("ai.kettu.shortcut.jumpToMessage")
  /// Opens Session info from the Workbench action list.
  static let kettuShowSessionInfo = Notification.Name("ai.kettu.shortcut.showSessionInfo")
}

/// Callbacks for hardware keyboard shortcuts wired at the app shell level (`SplitMain` / `MainView`).
struct KeyboardShortcutHandlers {
  var newSession: () -> Void
  var search: () -> Void
  var openYou: () -> Void
  var toggleSidebar: () -> Void
  var goBack: () -> Void
  var toggleHelp: () -> Void
  var closeOrLeave: () -> Void
  var previousSession: () -> Void
  var nextSession: () -> Void
  var toggleTerminal: () -> Void
  var newTerminal: () -> Void
  var answerRequest: (Int) -> Void
}

/// Registers iPadOS/iOS hardware keyboard shortcuts matching Kettu desktop's subset (`g14-tablet-keys`).
struct KettuKeyboardShortcutsModifier: ViewModifier {
  let handlers: KeyboardShortcutHandlers
  @Binding var showingHelp: Bool

  func body(content: Content) -> some View {
    content
      .background {
        ZStack {
          // General
          shortcut("n", modifiers: .command, title: "New session", action: handlers.newSession)
          shortcut("k", modifiers: .command, title: "Search", action: handlers.search)
          shortcut(",", modifiers: .command, title: "You", action: handlers.openYou)
          shortcut("b", modifiers: .command, title: "Toggle sidebar", action: handlers.toggleSidebar)
          shortcut("[", modifiers: .command, title: "Back", action: handlers.goBack)
          shortcut("/", modifiers: .command, title: "Keyboard shortcuts", action: handlers.toggleHelp)
          shortcut("w", modifiers: .command, title: "Close tab or leave session", action: handlers.closeOrLeave)

          // Terminal
          shortcut("`", modifiers: .control, title: "Show or hide terminal", action: handlers.toggleTerminal)
          shortcut("`", modifiers: [.control, .shift], title: "New terminal", action: handlers.newTerminal)

          // Sessions
          shortcut("[", modifiers: [.command, .shift], title: "Previous session", action: handlers.previousSession)
          shortcut("]", modifiers: [.command, .shift], title: "Next session", action: handlers.nextSession)
          shortcut("f", modifiers: .command, title: "Find in session") {
            NotificationCenter.default.post(name: .kettuToggleFind, object: nil)
          }
          shortcut("j", modifiers: [.command, .shift], title: "Jump to message") {
            NotificationCenter.default.post(name: .kettuJumpToMessage, object: nil)
          }

          // Composer
          shortcut("l", modifiers: .command, title: "Focus composer") {
            NotificationCenter.default.post(name: .kettuFocusComposer, object: nil)
          }
          shortcut("j", modifiers: .command, title: "Toggle side chat") {
            NotificationCenter.default.post(name: .kettuToggleSideChat, object: nil)
          }
          shortcut("u", modifiers: .command, title: "Add files or photos") {
            NotificationCenter.default.post(name: .kettuAddFiles, object: nil)
          }
          shortcut("a", modifiers: [.command, .shift], title: "Open + menu") {
            NotificationCenter.default.post(name: .kettuOpenAttachMenu, object: nil)
          }
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .sheet(isPresented: $showingHelp) {
        KeyboardShortcutsOverlay()
      }
  }

  private func shortcut(
    _ key: KeyEquivalent,
    modifiers: EventModifiers,
    title: LocalizedStringKey,
    action: @escaping () -> Void
  ) -> some View {
    Button(title, action: action)
      .keyboardShortcut(key, modifiers: modifiers)
  }
}

extension View {
  func kettuKeyboardShortcuts(handlers: KeyboardShortcutHandlers, showingHelp: Binding<Bool>) -> some View {
    modifier(KettuKeyboardShortcutsModifier(handlers: handlers, showingHelp: showingHelp))
  }
}

/// Three-column hardware keyboard shortcuts overlay (`⌘/`), matching `g14-tablet-keys.png`.
struct KeyboardShortcutsOverlay: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass

  private struct Entry: Identifiable {
    let keys: [String]
    let label: LocalizedStringKey
    var id: String { keys.joined(separator: "+") + "\(label)" }
  }

  private let general: [Entry] = [
    Entry(keys: ["⌘", "N"], label: "New session"),
    Entry(keys: ["⌘", "K"], label: "Search"),
    Entry(keys: ["⌘", ","], label: "You"),
    Entry(keys: ["⌘", "B"], label: "Toggle sidebar"),
    Entry(keys: ["⌘", "["], label: "Back"),
    Entry(keys: ["⌘", "/"], label: "This list"),
    Entry(keys: ["⌘", "W"], label: "Close tab or leave session"),
  ]

  private let terminal: [Entry] = [
    Entry(keys: ["⌃", "`"], label: "Show or hide terminal"),
    Entry(keys: ["⌃", "⇧", "`"], label: "New terminal"),
    Entry(keys: ["⌘", "L"], label: "Ask about selection"),
  ]

  private let sessions: [Entry] = [
    Entry(keys: ["⇧", "⌘", "["], label: "Previous session"),
    Entry(keys: ["⇧", "⌘", "]"], label: "Next session"),
    Entry(keys: ["1–9"], label: "Answer a request"),
    Entry(keys: ["esc"], label: "Stop active session"),
    Entry(keys: ["⌘", "F"], label: "Find in session"),
    Entry(keys: ["⇧", "⌘", "J"], label: "Jump to message"),
  ]

  private let composer: [Entry] = [
    Entry(keys: ["↩"], label: "Send"),
    Entry(keys: ["⌘", "↩"], label: "Send now while running"),
    Entry(keys: ["⇧", "↩"], label: "New line"),
    Entry(keys: ["⌘", "L"], label: "Focus composer"),
    Entry(keys: ["⌘", "J"], label: "Toggle side chat"),
    Entry(keys: ["⌘", "U"], label: "Add files or photos"),
    Entry(keys: ["⇧", "⌘", "A"], label: "Open + menu"),
  ]

  var body: some View {
    NavigationStack {
      ScrollView {
        if sizeClass == .regular {
          HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 20) {
              group(title: "General", entries: general)
              group(title: "Terminal", entries: terminal)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 20) {
              group(title: "Sessions", entries: sessions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 20) {
              group(title: "Composer", entries: composer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .padding(24)
        } else {
          VStack(alignment: .leading, spacing: 20) {
            group(title: "General", entries: general)
            group(title: "Sessions", entries: sessions)
            group(title: "Composer", entries: composer)
            group(title: "Terminal", entries: terminal)
          }
          .padding(20)
        }
      }
      .background(Palette.desk)
      .navigationTitle("Keyboard shortcuts")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", image: .close) { dismiss() }
        }
      }
    }
    .presentationDetents([.large])
    .kettuSheet(desk: true)
  }

  private func group(title: LocalizedStringKey, entries: [Entry]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)
      VStack(spacing: 0) {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
          if index > 0 {
            Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
          }
          HStack(spacing: 10) {
            Text(entry.label)
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
              ForEach(Array(entry.keys.enumerated()), id: \.offset) { _, cap in
                KeyCap(label: cap)
              }
            }
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 42)
        }
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
      )
    }
  }
}

private struct KeyCap: View {
  let label: String

  var body: some View {
    Text(verbatim: label)
      .font(Typography.mono(12, relativeTo: .caption2).weight(.medium))
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 6)
      .frame(minWidth: 24, minHeight: 24)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
      )
  }
}
