import KettuKit
import SwiftUI

/// Publishing an artifact and who can open it: on Kettu only its publisher signed in, anyone with
/// the access code, or anyone with the link; on the host's Cloudflare account, anyone with the
/// link. New artifacts are usually published privately on their own already, so the sheet mostly
/// opens on the published page: where it is, the level, its address and code, who is looking,
/// the version it shows, the storage used and Unpublish.
struct ShareSheet: View {
  let model: ArtifactViewerModel
  @Environment(\.openURL) private var openURL
  @State private var choice: ShareAccess = .private
  @State private var target: SharingTarget?
  @State private var busy = false
  @State private var copied = false
  @State private var unpublishing = false
  @State private var visitors: Int?

  private var host: HostModel { model.host }
  private var page: PublishedArtifact? { model.published }
  private var status: SharingStatus? { model.sharing }
  /// Where an unpublished artifact can go: Kettu once signed in and host cloud is on, Cloudflare once connected.
  private var targets: [SharingTarget] {
    (host.cloudEnabled && status?.kettu.account != nil ? [.kettu] : [])
      + (status?.cloudflare == nil ? [] : [.cloudflare])
  }

  var body: some View {
    FittedSheet {
      SheetHeader(title: Text("Share"), note: Text(model.title))
    } content: {
      VStack(alignment: .leading, spacing: 0) {
        if let page {
          published(page)
        } else if let chosen = target ?? targets.first {
          unpublished(chosen)
        } else if !host.cloudEnabled {
          note(
            Text(
              "Kettu cloud is off on \(host.displayName). Connect a Cloudflare account in Settings › Sharing to publish."
            )
          )
        } else {
          note(Text("Publishing to Kettu needs a Kettu account signed in on \(host.displayName)."))
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
    }
    .task(id: "\(page?.id ?? ""):\(page?.access.rawValue ?? ""):\(host.cloudEnabled)") { await followVisitors() }
  }

  // MARK: Parts

  /// A row of the sheet (`.sh-row`): its label, then what goes at its end.
  private func row<Trail: View>(_ label: Text, @ViewBuilder trail: () -> Trail) -> some View {
    HStack(spacing: 10) {
      label.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
      Spacer(minLength: 0)
      trail()
    }
    .frame(minHeight: 44)
    .padding(.horizontal, 4)
  }

  /// A group's label (`.sh-l`).
  private func label(_ text: Text, top: CGFloat = 16) -> some View {
    text
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 4)
      .padding(.top, top)
      .padding(.bottom, 7)
      .accessibilityAddTraits(.isHeader)
  }

  /// A quiet line under the rows (`.sh-note`).
  private func note(_ text: Text) -> some View {
    text
      .font(Typography.scaled(13, relativeTo: .footnote))
      .lineSpacing(2)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4)
      .padding(.top, 12)
  }

  private static func name(_ target: SharingTarget) -> Text {
    target == .cloudflare ? Text(verbatim: "Cloudflare") : Text(verbatim: "Tutti")
  }

  /// Where it is published, a choice only while there is one to make.
  private func publishTo(_ current: SharingTarget, choosing: Bool) -> some View {
    row(Text("Publish to")) {
      let value = HStack(spacing: 6) {
        Self.name(current).font(Typography.scaled(15, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
        if choosing { Image(icon: .upDown).font(Typography.icon(14)).foregroundStyle(Palette.ink2) }
      }
      if choosing {
        Menu {
          Picker("Publish to", selection: Binding(get: { current }, set: { target = $0 })) {
            ForEach(targets, id: \.self) { Self.name($0).tag($0) }
          }
        } label: {
          value.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Publish to"))
        .accessibilityValue(Self.name(current))
      } else {
        value
      }
    }
  }

  /// Who can open a page on Kettu (`.opts`), one card per level with what it means.
  private func levels(_ selected: ShareAccess, pick: @escaping (ShareAccess) -> Void) -> some View {
    VStack(spacing: 8) {
      ForEach([ShareAccess.private, .code, .public], id: \.self) { level in
        let on = level == selected
        Button {
          guard !on else { return }
          UISelectionFeedbackGenerator().selectionChanged()
          pick(level)
        } label: {
          HStack(alignment: .top, spacing: 10) {
            Image(icon: ArtifactViewer.symbol(level))
              .font(Typography.icon(20))
              .foregroundStyle(on ? Palette.control : Palette.iconInk)
              .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
              Text(ArtifactViewer.level(level))
                .font(Typography.scaled(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
              Self.levelNote(level)
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if on { Image(icon: .check).font(Typography.icon(18)).foregroundStyle(Palette.control) }
          }
          .multilineTextAlignment(.leading)
        }
        .buttonStyle(OptionStyle(selected: on))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }

  /// What a level lets people do.
  static func levelNote(_ level: ShareAccess) -> Text {
    switch level {
    case .private: Text("Only you can open it, signed in to your Tutti account.")
    case .code: Text("Anyone with the link and its access code can open it.")
    case .public: Text("Anyone with the link can open it.")
    }
  }

  // MARK: Published

  @ViewBuilder private func published(_ page: PublishedArtifact) -> some View {
    let cloudLocked = page.target == .kettu && !host.cloudEnabled
    let locked = busy || page.otherAccount || cloudLocked
    publishTo(page.target, choosing: false)
    if page.target == .kettu {
      label(Text("Who can open"), top: 8)
      levels(page.access) { level in run { try await host.client.setShareAccess(model.id, level) } }
        .disabled(locked)
    }
    label(Text("Published URL"))
    address(page)
    if page.access == .code, let code = page.code {
      row(Text("Access code")) {
        accessCode(code)
        Button("New code") { run { try await host.client.newShareCode(model.id) } }
          .buttonStyle(.secondary(.small))
          .disabled(locked)
      }
      .padding(.top, 8)
      if page.codeLocked {
        note(
          Text("Too many wrong codes were entered, so the page takes none for now. A new code lets people in again.")
        )
        .foregroundStyle(Palette.att)
      }
    }
    if page.access != .private, !cloudLocked {
      row(Text("Viewing now")) {
        HStack(spacing: 5) {
          Text(visitors ?? 0, format: .number).monospacedDigit().foregroundStyle(Palette.ink)
          Text("· counted, not named")
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
      }
      .accessibilityElement(children: .combine)
    }
    versionLine(page)
    if let storage = status?.kettu.storage, storage.limit > 0, page.target == .kettu { storageLine(storage) }
    if cloudLocked {
      note(Text("Kettu cloud is off on \(host.displayName), so this page cannot be changed here."))
    } else if page.otherAccount {
      note(
        page.accountEmail.map { Text("This page was published with \($0). Sign in with that account to change it.") }
          ?? Text("This page was published with another Tutti account. Sign in with that account to change it."))
    }
    Button {
      unpublishing = true
    } label: {
      Text("Unpublish…")
        .font(Typography.scaled(16, .medium, relativeTo: .callout))
        .foregroundStyle(Palette.danger)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.top, 10)
    .disabled(locked)
    .opacity(locked ? 0.45 : 1)
    .confirmationDialog(Text("Unpublish “\(model.title)”?"), isPresented: $unpublishing, titleVisibility: .visible) {
      Button("Unpublish", role: .destructive) { run { try await host.client.unpublish(model.id) } }
    } message: {
      Text("Its link stops working for everyone who has it. The artifact stays here.")
    }
  }

  /// The address without the scheme (`.field.urlf`), then Copy and Open in Safari; both use the
  /// full one.
  private func address(_ page: PublishedArtifact) -> some View {
    HStack(spacing: 8) {
      Image(icon: .link).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
      Text(verbatim: page.shortURL)
        .font(Typography.mono(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .truncationMode(.middle)
        .textSelection(.enabled)
      Spacer(minLength: 0)
      Button {
        copy(page)
      } label: {
        Label {
          copied ? Text("Copied") : Text("Copy")
        } icon: {
          Image(icon: copied ? .check : .copy).font(Typography.icon(14))
        }
      }
      .buttonStyle(.quiet(.small))
      Button {
        Task {
          let own =
            page.target == .kettu && host.cloudEnabled && !page.otherAccount
            ? try? await host.client.openSharedLink(model.id) : nil
          if let url = own ?? URL(string: page.url) { openURL(url) }
        }
      } label: {
        Image(icon: .external)
          .font(Typography.icon(18))
          .foregroundStyle(Palette.iconInk)
          .frame(width: 34, height: 34)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open in Safari")
    }
    .padding(.leading, 12)
    .padding(.trailing, 6)
    .frame(minHeight: 44)
    .raised(.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  /// The code as tiles (`.code`), which copy it alone.
  private func accessCode(_ code: String) -> some View {
    Button {
      UIPasteboard.general.string = code
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    } label: {
      HStack(spacing: 5) {
        ForEach(Array(code.enumerated()), id: \.offset) { _, character in
          Text(String(character))
            .font(Typography.mono(15, relativeTo: .subheadline).weight(.medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 28, height: 32)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Access code \(code.map(String.init).joined(separator: " "))"))
    .accessibilityHint("Copies the access code")
  }

  /// The version the page shows and when it went up, whether it follows new ones, and Update
  /// while it does not and a newer one is written.
  @ViewBuilder private func versionLine(_ page: PublishedArtifact) -> some View {
    let when = Date(timeIntervalSince1970: page.publishedAt / 1000).formatted(.relative(presentation: .named))
    let follows = page.target == .kettu ? status?.auto?.enabled : nil
    switch follows {
    case true?: note(Text("Version \(page.version), published \(when) · Follows the latest version automatically."))
    case false?: note(Text("Version \(page.version), published \(when) · Stays on this version until you update it."))
    case nil: note(Text("Version \(page.version), published \(when)."))
    }
    if follows != true, let head = model.head, page.version < head {
      Button("Update to version \(head)") { run { try await host.client.updatePublished(model.id, version: head) } }
        .buttonStyle(.secondary(.small))
        .disabled(busy || page.otherAccount || (page.target == .kettu && !host.cloudEnabled))
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }
  }

  /// How much of the account's cloud storage is used (`.sh-store`).
  private func storageLine(_ storage: SharingStatus.Kettu.Storage) -> some View {
    let used = Int64(storage.used).formatted(.byteCount(style: .file))
    let limit = Int64(storage.limit).formatted(.byteCount(style: .file))
    return VStack(alignment: .leading, spacing: 7) {
      GeometryReader { geometry in
        let width = GeometrySafety.nonNegativeFinite(geometry.size.width)
        let ratio =
          storage.limit > 0 && storage.used.isFinite && storage.limit.isFinite
          ? GeometrySafety.clamped(storage.used / storage.limit, min: 0, max: 1) : 0
        Capsule().fill(Palette.ringTrack)
          .overlay(alignment: .leading) {
            Capsule().fill(Palette.limitOk)
              .frame(width: min(width, max(4, width * CGFloat(ratio))))
          }
      }
      .frame(height: 4)
      .accessibilityHidden(true)
      Text("\(used) of \(limit) cloud storage used")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 4)
    .padding(.top, 12)
  }

  // MARK: Not published

  @ViewBuilder private func unpublished(_ current: SharingTarget) -> some View {
    publishTo(current, choosing: targets.count > 1)
    if current == .kettu {
      label(Text("Who can open"), top: 8)
      levels(choice) { choice = $0 }
    } else {
      note(Text("Pages on Cloudflare are public: anyone with the link can open them.")).padding(.top, -4)
    }
    Button {
      guard let version = model.shown?.version ?? model.head else { return }
      run { try await host.client.publish(model.id, version: version, access: choice, target: current) }
    } label: {
      Group {
        if busy { ProgressView() } else { Text("Publish") }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.primary(.large, fill: true))
    .disabled(busy || model.head == nil)
    .padding(.top, 16)
    note(Text("The page loads its scripts and fonts from public CDNs."))
  }

  // MARK: Actions

  /// With a code, the link and the code go together, ready to paste into a message.
  private func copy(_ page: PublishedArtifact) {
    if page.access == .code, let code = page.code {
      UIPasteboard.general.string = String(localized: "\(page.url)\nAccess code: \(code)")
    } else {
      UIPasteboard.general.string = page.url
    }
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    copied = true
    Task {
      try? await Task.sleep(for: .seconds(2))
      copied = false
    }
  }

  private func run(_ action: @escaping () async throws -> SharingStatus) {
    busy = true
    Task {
      await model.share(action)
      busy = false
    }
  }

  /// Visitors are only counted, never named; the count comes from the page while it is open.
  private func followVisitors() async {
    guard let page, page.access != .private, page.target != .kettu || host.cloudEnabled else {
      visitors = nil
      return
    }
    while !Task.isCancelled {
      visitors = try? await host.client.shareVisitors(page.id)
      try? await Task.sleep(for: .seconds(15))
    }
  }

  /// A sharing call's failure, said for the user.
  static func failureText(_ failure: SharingFailure) -> String {
    switch failure.reason {
    case "network": String(localized: "The sharing service could not be reached. Check your connection and try again.")
    case "signed_out": String(localized: "Sign in to Tutti to publish.")
    case "other_account": String(localized: "This page was published with another account.")
    case "storage_full":
      String(localized: "Your Tutti cloud storage is full. Unpublish a page to free space, then try again.")
    case "page_too_large": String(localized: "This page is too large to publish to Tutti.")
    case "taken_down":
      String(localized: "Tutti took this page down, so it can no longer be updated. Unpublish it to free its space.")
    case "rate_limited": String(localized: "Too many publishes in a short time. Try again in a few minutes.")
    case "not_found": String(localized: "The page is no longer online. Publish it again.")
    case "invalid_token": String(localized: "Cloudflare refused the API token. Check it in Settings › Sharing.")
    case "no_subdomain":
      String(localized: "The account has no workers.dev subdomain. Choose one in Cloudflare's dashboard.")
    case "worker_limit":
      String(localized: "The account already has 100 Workers, the most its plan allows. Unpublish one first.")
    case "no_account": String(localized: "Connect a Cloudflare account in Settings › Sharing.")
    case "encryption": String(localized: "The system cannot encrypt the API token, so it was not saved.")
    case "unavailable": String(localized: "The host did not answer. Try again in a moment.")
    default: failure.message ?? String(localized: "Something went wrong. Try again.")
    }
  }
}
