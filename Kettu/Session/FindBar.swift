import KettuKit
import SwiftUI

/// What a find in the session found: the messages that hold every word, oldest first.
@Observable
final class SessionFinder {
  var query = ""
  private(set) var matches: [String] = []
  /// The match shown, counted from the newest.
  var index = 0
  private(set) var capped = false
  /// The computer's find failed, so only the loaded messages were searched.
  private(set) var loadedOnly = false
  /// Each match's position in the thread, from the host.
  @ObservationIgnored private var positions: [String: Int] = [:]

  func position(of entryId: String) -> Int? { positions[entryId] }

  var current: String? { matches.isEmpty ? nil : matches[matches.count - 1 - min(index, matches.count - 1)] }

  /// Reads the host's matches, or searches what is loaded on a host without find.
  func search(_ model: SessionModel) async {
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard words.count >= 2 else {
      matches = []
      loadedOnly = false
      return
    }
    try? await Task.sleep(for: .milliseconds(250))
    guard !Task.isCancelled else { return }
    do {
      let found = try await model.host.client.find(model.id, query: words)
      guard !Task.isCancelled else { return }
      var seen = Set<String>()
      matches = found.matches.map(\.entryId).filter { seen.insert($0).inserted }
      positions = Dictionary(found.matches.map { ($0.entryId, $0.pos) }, uniquingKeysWith: { first, _ in first })
      capped = found.capped
      loadedOnly = false
    } catch {
      // Typing on gives this search up, which is not a failure.
      guard !Task.isCancelled else { return }
      // A computer without find is searched here as a matter of course.
      loadedOnly = (error as? HostRequestError)?.unknownMethod != true
      matches = Self.loaded(model.entries, words)
      positions = [:]
      capped = false
    }
    index = 0
  }

  private static func loaded(_ entries: [ThreadEntry], _ query: String) -> [String] {
    let words = query.lowercased().split(whereSeparator: \.isWhitespace)
    return entries.compactMap { entry in
      let text: String
      switch entry {
      case .user(let user): text = SessionMentions.visibleText(user.content.plainText)
      case .agent(let agent): text = ReplyCard.plain(agent.markdown)
      default: return nil
      }
      let lower = text.lowercased()
      return words.allSatisfy { lower.contains($0) } ? entry.id : nil
    }
  }
}

/// The find bar under the title: the words, which match of how many, older and newer, close.
struct FindBar: View {
  @Bindable var finder: SessionFinder
  let move: () -> Void
  let close: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 6) {
      bar
      if finder.loadedOnly, finder.query.trimmingCharacters(in: .whitespaces).count >= 2 {
        Text("Only loaded messages were searched.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .kettuGlass(in: Capsule())
          .padding(.horizontal, 16)
      }
    }
    .onAppear { focused = true }
  }

  private var bar: some View {
    HStack(spacing: 8) {
      Image(icon: .search).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
      TextField("Find in session", text: $finder.query)
        .font(.system(size: 15))
        .frame(minWidth: 0, maxWidth: .infinity)
        .focused($focused)
        .submitLabel(.search)
        .onSubmit { step(1) }
      if finder.query.trimmingCharacters(in: .whitespaces).count >= 2 {
        Text(
          verbatim: finder.matches.isEmpty ? "0" : "\(finder.matches.count - finder.index) / \(finder.matches.count)"
        )
        .font(.system(size: 13).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .fixedSize()
      }
      button(.chevronUp, "Earlier match") { step(1) }
        .disabled(finder.index >= finder.matches.count - 1)
      button(.chevronDown, "Later match") { step(-1) }
        .disabled(finder.index == 0)
      button(.close, "Close") { close() }
    }
    .padding(.leading, 12)
    .padding(.trailing, 6)
    .frame(height: 40)
    // Glass alone lets the thread's words show through between those typed here.
    .background(Palette.card.opacity(0.84), in: Capsule())
    .kettuGlass(in: Capsule())
    .padding(.horizontal, 16)
  }

  private func step(_ by: Int) {
    guard !finder.matches.isEmpty else { return }
    finder.index = max(0, min(finder.matches.count - 1, finder.index + by))
    move()
  }

  private func button(_ icon: ImageResource, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon).font(Typography.icon(17)).foregroundStyle(Palette.ink2)
        .frame(width: 30, height: 30).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(label))
  }
}
