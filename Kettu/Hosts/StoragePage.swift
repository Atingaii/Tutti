import KettuKit
import SwiftUI

/// What Kettu keeps on a computer: how much of the disk it takes and what may go, the sessions
/// put away, those to bring in, and what it counts from the agents' own logs.
struct StoragePage: View {
  let host: HostModel
  @State private var found: FoundCount?
  @State private var clearing = false
  @State private var freed: Double?
  @State private var removing = false
  @State private var failure: String?

  private struct FoundCount { let count: Int, more: Bool }

  private var admin: HostAdminModel { host.admin }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    Form {
      if admin.details?.storage == true {
        Section {
          StorageCard(scan: admin.storage, clearing: clearing, freed: freed, clear: clear).formBareRow()
        }
      }
      Section {
        NavigationLink(value: AppRoute.hostSessions(host.id, filter: .all)) {
          value(Text("Sessions"), .sessions, host.visibleSessions.count)
        }
        NavigationLink(value: AppRoute.archivedSessions(host.id)) {
          value(Text("Archived sessions"), .archive, host.archivedSessions.count)
        }
        NavigationLink(value: AppRoute.noProject(hostId: host.id)) {
          LabeledContent {
            let count = host.visibleSessions.count { $0.scratch }
            Text(count, format: .number)
          } label: {
            TwoLineLabel(title: Text("Sessions without a project"), icon: .chat)
          }
        }
        NavigationLink(value: AppRoute.hostProjects(host.id)) {
          value(Text("Projects"), .folder, host.projects.count { !$0.missing })
        }
      } header: {
        Text("Sessions")
      }
      if admin.details?.sessionImportV2 == true {
        Section {
          NavigationLink(value: AppRoute.manage(host.id, .importSessions)) {
            LabeledContent {
              if let found { Text(found.more ? "\(found.count)+ found" : "\(found.count) found") }
            } label: {
              Label("Sessions from outside Tutti", image: .download)
            }
          }
        } header: {
          Text("Bring things in")
        }
      }
      if let settings = admin.settings {
        Section {
          HostSettingSwitch(
            host: host, title: String(localized: "Count use outside Tutti"),
            detail: String(localized: "Reads token counts the agents keep on this computer, never the text"),
            value: settings.usage.fromComputer
          ) { HostSettingsPatch().usageFromComputer($0) }
          NavigationLink {
            UsageSettingsPage(host: host)
          } label: {
            Text("What was counted")
          }
        } header: {
          Text("Usage records")
        }
      }
      Section {
        Button(role: .destructive) {
          removing = true
        } label: {
          Label("Remove all sessions…", image: .trash)
        }
        .labelStyle(DangerLabelStyle())
        .disabled(host.summaries.isEmpty || !online)
      } footer: {
        FormFootnoteMark {
          Text("Clears the list on \(host.displayName) and every device. Agents keep their own transcripts.")
        }
      }
    }
    .formPage(Text("Storage"), computer: host)
    .task(id: "\(online):\(admin.details?.sessionImportV2 == true):\(admin.details?.storage == true)") { await read() }
    .refreshable { await read() }
    .alert(removeTitle, isPresented: $removing) {
      Button("Cancel", role: .cancel) {}
      Button("Remove all", role: .destructive) {
        run { try await host.client.removeAllSessions() }
      }
    } message: {
      Text(
        "Home starts empty. The agents keep their transcripts, so you can import the sessions again from each project\u{2019}s page."
      )
    }
    .failureAlert($failure)
  }

  private func value(_ title: Text, _ icon: ImageResource, _ count: Int) -> some View {
    LabeledContent {
      Text(count, format: .number).monospacedDigit()
    } label: {
      Label {
        title
      } icon: {
        Image(icon: icon)
      }
    }
  }

  private var removeTitle: String {
    let count = host.summaries.count
    return count == 1
      ? String(localized: "Remove the only session from Tutti?")
      : String(localized: "Remove all \(count) sessions from Tutti?")
  }

  private func read() async {
    guard online else { return }
    async let storage: Void = admin.refreshStorage()
    if admin.details?.sessionImportV2 == true, let page = try? await host.client.findSessions() {
      found = FoundCount(
        count: max(page.total, page.sessions.count), more: page.nextCursor != nil && page.total <= page.sessions.count)
    }
    await storage
  }

  private func clear() {
    guard !clearing, let scan = admin.storage else { return }
    clearing = true
    freed = nil
    Task {
      defer { clearing = false }
      do {
        let done = try await admin.cleanStorage(scan.cleanable)
        withAnimation(.snappy) { freed = done?.freedBytes }
        if let failed = done?.items.first(where: { !$0.ok })?.error { failure = failed }
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func run(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

/// How much Kettu takes on the computer: the total, a bar by kind with its legend, and clearing
/// what comes back by itself.
private struct StorageCard: View {
  let scan: StorageScan?
  let clearing: Bool
  let freed: Double?
  let clear: () -> Void

  var body: some View {
    let kinds = (scan?.categories ?? []).filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    let safe = scan?.cleanable.isEmpty == false ? scan?.cleanableBytes ?? 0 : 0
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        Text(verbatim: scan.map { LoadText.diskBytes($0.totalBytes) } ?? "–")
          .font(Typography.scaled(22, .semibold, relativeTo: .title2)).foregroundStyle(Palette.ink)
          .contentTransition(.numericText())
        Spacer(minLength: 8)
        Group {
          if let freed, freed > 0 {
            Text("\(LoadText.diskBytes(freed)) cleared")
          } else if safe > 0 {
            Text("\(LoadText.diskBytes(safe)) safe to clear")
          } else if scan != nil {
            Text("Nothing to clear")
          } else {
            Text("Measuring…")
          }
        }
        .font(Typography.scaled(14, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
      }
      GeometryReader { proxy in
        let gaps = CGFloat(max(0, kinds.count - 1)) * 2
        let total = kinds.reduce(0) { $0 + $1.bytes }
        HStack(spacing: 2) {
          ForEach(kinds) { kind in
            RoundedRectangle(cornerRadius: 3, style: .continuous)
              .fill(Self.color(kind.kind))
              .frame(width: max(3, (proxy.size.width - gaps) * kind.bytes / max(1, total)))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(height: 10)
      .background(kinds.isEmpty ? Palette.subtle : .clear, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
      .clipped()
      .padding(.top, 12)
      .accessibilityHidden(true)
      WrapLayout(spacing: 14, lineSpacing: 6) {
        ForEach(kinds) { kind in
          HStack(spacing: 6) {
            Circle().fill(Self.color(kind.kind)).frame(width: 8, height: 8)
            Self.name(kind.kind)
            Text(verbatim: LoadText.diskBytes(kind.bytes)).foregroundStyle(Palette.faint).monospacedDigit()
          }
          .fixedSize()
          .accessibilityElement(children: .combine)
        }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 10)
      if safe > 0 {
        Button(action: clear) {
          HStack(spacing: 8) {
            if clearing { DotMatrix(phase: .think, size: 13, tint: .white) }
            Text(clearing ? "Clearing…" : "Clear \(LoadText.diskBytes(safe)) safely")
          }
        }
        .buttonStyle(.primary(fill: true))
        .disabled(clearing)
        .padding(.top, 14)
      }
    }
    .padding(14)
    .hairlineCard(radius: 20)
  }

  private static func color(_ kind: StorageCategory.Kind) -> Color {
    switch kind {
    case .sessions: Palette.control
    case .searchIndex: Color(light: 0x8B5CF6, dark: 0x9D7BFA)
    case .logs: Palette.fox
    case .updates: Color(light: 0x22A06B, dark: 0x3DBB85)
    case .caches, .other: Palette.faint
    }
  }

  private static func name(_ kind: StorageCategory.Kind) -> Text {
    switch kind {
    case .sessions: Text("Sessions")
    case .logs: Text("Old logs")
    case .caches: Text("Caches")
    case .updates: Text("Old updates")
    case .searchIndex: Text("Search index")
    case .other: Text("Other")
    }
  }
}
