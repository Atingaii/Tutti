import KettuKit
import SwiftUI

// Writing to an external Bot. The user's words and pictures alone go to the account, so the
// composer has no agent, model, permission mode, commands or mentions; it says where they go.

extension BotView {
  /// Why nothing can be written to its account now; nil while something can.
  var externalLock: LocalizedStringResource? {
    guard isExternal else { return nil }
    if paused { return "Resume to send messages" }
    switch externalTrouble {
    case .signedOut: return "Sign in again to send messages"
    case .unreachable: return "You can send messages once it is connected"
    case .ready, nil: return nil
    }
  }

  /// Why what the draft holds cannot go to its account; nil when it can.
  func externalRefusal(_ attachments: DraftAttachments?) -> String? {
    guard let provider = external?.provider, let items = attachments?.items, !items.isEmpty else { return nil }
    if !provider.abilities.images { return String(localized: "\(provider.name) takes text only") }
    guard items.contains(where: { $0.kind != .image }) else { return nil }
    return String(localized: "\(provider.name) takes text and images only. Remove the other files first.")
  }

  /// "Goes to your Muse account", with the Bot's name once that is not the service's.
  fileprivate func destination(_ provider: ExternalProvider) -> String {
    let own = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == provider.name.lowercased()
    if provider == .dots {
      return own ? String(localized: "Goes to your dots") : String(localized: "Goes to the dots of \(name)")
    }
    return own
      ? String(localized: "Goes to your \(provider.name) account")
      : String(localized: "Goes to the \(provider.name) account of \(name)")
  }
}

/// The start of the row under the words: adding pictures where the account takes them, and where
/// the message goes.
struct ExternalComposerControls: View {
  let bot: BotView
  let provider: ExternalProvider
  let attachments: DraftAttachments?
  /// Something can be written now.
  let open: Bool
  let choosePhotos: @MainActor () -> Void
  let takePhoto: @MainActor () -> Void

  var body: some View {
    if provider.abilities.images {
      PopButton(items: {
        [
          .row(String(localized: "Photos"), icon: .image, action: choosePhotos),
          .row(
            String(localized: "Camera"), icon: .camera, disabled: !CameraPicker.isAvailable, action: takePhoto),
        ]
      }) {
        Image(icon: .imageAdd)
          .font(Typography.icon(20))
          .foregroundStyle(Palette.threadMuted)
          .frame(width: 34, height: 34)
          .contentShape(Rectangle().inset(by: -4))
      }
      .buttonStyle(.plain)
      .layoutPriority(3)
      .disabled(!open || attachments?.canAttach != true)
      .opacity(open ? 1 : 0.38)
      .accessibilityLabel("Add images")
    }
    HStack(spacing: 7) {
      AgentMark(provider, size: 15)
      Text(verbatim: bot.destination(provider)).lineLimit(1).truncationMode(.middle)
    }
    .font(Typography.scaled(14, relativeTo: .subheadline))
    .foregroundStyle(Palette.threadMuted)
    .padding(.horizontal, 8)
    .frame(minHeight: 34)
    .accessibilityElement(children: .combine)
  }
}

/// Why the draft does not go, over the composer.
struct ComposerRefusal: View {
  let words: String

  var body: some View {
    Text(verbatim: words)
      .font(Typography.facts)
      .foregroundStyle(Palette.danger)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 18)
      .padding(.bottom, 6)
  }
}
