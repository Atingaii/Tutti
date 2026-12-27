import KettuKit
import SwiftUI

/// Sessions the agents kept outside Kettu on a computer, by project, to bring in several at once.
struct ImportSessionsPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var found: [FoundSession]?
  @State private var cursor: String?
  @State private var readingMore = false
  @State private var total = 0
  @State private var filter = Filter.all
  @State private var picked: Set<String> = []
  @State private var importing = false
  @State private var failure: String?
  @State private var notice: String?

  private enum Filter: Hashable {
    case all, week
    case harness(String)
  }

  private struct Group: Identifiable {
    let path: String
    var sessions: [FoundSession]
    var id: String { path }
  }

  var body: some View {
    Form {
      Section {
        Text("Sessions you started in a terminal. They go on here; the originals stay.")
          .font(Typography.scaled(16, relativeTo: .callout))
          .lineSpacing(3)
          .foregroundStyle(Palette.ink2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.bottom, 12)
          .formBareRow()
        if let found, !found.isEmpty { chips(found).padding(.horizontal, -16).formBareRow() }
      }
      if let found {
        if found.isEmpty {
          Section {
            Text("Nothing left to import from this computer.").foregroundStyle(Palette.ink3)
          }
        }
        ForEach(groups(found)) { group in
          section(group)
        }
        if cursor != nil {
          Section {
            Button {
              Task { await more() }
            } label: {
              HStack {
                Text("Show more")
                Spacer()
                if readingMore { DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3) }
              }
              .foregroundStyle(Palette.primaryInk)
            }
            .disabled(readingMore)
          }
        }
      } else if host.state.isConnected {
        Section { FormLoadingRow() }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Import sessions"), computer: host)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !picked.isEmpty { bar.transition(.move(edge: .bottom).combined(with: .opacity)) }
    }
    .animation(.snappy, value: picked.isEmpty)
    .overlay(alignment: .bottom) {
      if let notice {
        ToastPill(icon: .check, text: Text(verbatim: notice))
          .padding(.bottom, 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: notice) {
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(4))
            withAnimation { self.notice = nil }
          }
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .refreshable { await read() }
    .task(id: host.state.isConnected) { if found == nil { await read() } }
    .failureAlert($failure)
  }

  // MARK: The list

  private func chips(_ found: [FoundSession]) -> some View {
    let harnesses = Dictionary(grouping: found, by: \.harnessId).mapValues(\.count).sorted { $0.value > $1.value }
    return ScrollView(.horizontal) {
      HStack(spacing: 8) {
        FilterChip(title: Text("All \(max(total, found.count))"), on: filter == .all, large: true) {
          filter = .all
        }
        ForEach(harnesses, id: \.key) { harness, count in
          let on = filter == .harness(harness)
          Button {
            filter = .harness(harness)
          } label: {
            HStack(spacing: 6) {
              AgentMark(harness, size: 15)
              Text(count, format: .number).monospacedDigit()
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(on ? Palette.onFill : Palette.ink2)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(on ? Palette.inkFill : Palette.selected, in: Capsule())
            .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(verbatim: "\(host.agentName(harness)) \(count)"))
          .accessibilityAddTraits(on ? .isSelected : [])
        }
        FilterChip(title: Text("This week"), on: filter == .week, large: true) { filter = .week }
      }
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
    .contentMargins(.horizontal, 16, for: .scrollContent)
  }

  private func groups(_ found: [FoundSession]) -> [Group] {
    let week = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .distantPast
    var groups: [Group] = []
    for session in found {
      switch filter {
      case .all: break
      case .week: guard let date = session.updated, date >= week else { continue }
      case .harness(let id): guard session.harnessId == id else { continue }
      }
      let path = session.attributedProjectPath ?? session.cwd ?? ""
      if let index = groups.firstIndex(where: { $0.path == path }) {
        groups[index].sessions.append(session)
      } else {
        groups.append(Group(path: path, sessions: [session]))
      }
    }
    return groups
  }

  private func section(_ group: Group) -> some View {
    let ids = Set(group.sessions.map(\.id))
    let all = ids.isSubset(of: picked)
    return Section {
      ForEach(group.sessions) { row($0) }
    } header: {
      HStack(spacing: 6) {
        ProjectIconMark(
          icon: host.projects.first { $0.path == group.path }?.icon, size: 15, fallback: .line(Palette.ink3),
          defaultIconTint: Palette.ink3)
        Text(verbatim: group.path.isEmpty ? String(localized: "No project") : host.projectName(group.path)).lineLimit(1)
        Spacer(minLength: 8)
        Button(all ? "Select none" : "Select all") {
          if all { picked.subtract(ids) } else { picked.formUnion(ids) }
        }
        .font(Typography.scaled(14, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
      }
    }
  }

  private func row(_ session: FoundSession) -> some View {
    let on = picked.contains(session.id)
    return Button {
      if on { picked.remove(session.id) } else { picked.insert(session.id) }
    } label: {
      HStack(spacing: 12) {
        Label {
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title(session)).foregroundStyle(Palette.ink).lineLimit(2)
            if let note = note(session) {
              Text(verbatim: note).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
            }
          }
        } icon: {
          AgentMark(session.agentId ?? session.harnessId, size: 21)
        }
        Spacer(minLength: 0)
        ZStack {
          if on {
            Circle().fill(Palette.control)
            Image(icon: .check).font(Typography.icon(14, .bold)).foregroundStyle(.white)
          } else {
            Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
          }
        }
        .frame(width: 24, height: 24)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .sensoryFeedback(.selection, trigger: on)
  }

  private func title(_ session: FoundSession) -> String {
    let words = [session.title, session.firstPrompt].compactMap(\.self).first { !$0.isEmpty }
    return words ?? String(localized: "Untitled session")
  }

  /// "38 messages · 2 min ago".
  private func note(_ session: FoundSession) -> String? {
    var parts: [String] = []
    if let count = session.messageCount { parts.append(Inflected.text("^[\(count) message](inflect: true)")) }
    if let date = session.updated {
      let local = date.addingTimeInterval(host.clock.offset / 1000)
      parts.append(local.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
    }
    if session.held == true { parts.append(String(localized: "Open in a terminal")) }
    if session.earlierVersion == true { parts.append(String(localized: "Earlier version")) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var bar: some View {
    GlassBar {
      Text("\(picked.count) selected").foregroundStyle(Palette.ink3).monospacedDigit().padding(.leading, 14)
      Spacer(minLength: 8)
      Button(action: bringIn) {
        HStack(spacing: 8) {
          if importing { DotMatrix(phase: .think, size: 13, tint: Palette.primaryInk) }
          Text("Import \(picked.count)")
        }
      }
      .buttonStyle(.primary(.large, pill: true))
      .disabled(importing || !host.state.isConnected)
    }
  }

  // MARK: Reading and importing

  private func read() async {
    guard host.state.isConnected else { return }
    do {
      let page = try await host.client.findSessions()
      found = page.sessions
      total = page.total
      cursor = page.nextCursor
      picked.formIntersection(page.sessions.map(\.id))
    } catch is CancellationError {
    } catch {
      found = found ?? []
      failure = error.localizedDescription
    }
  }

  private func more() async {
    guard let cursor, !readingMore else { return }
    readingMore = true
    defer { readingMore = false }
    do {
      let page = try await host.client.findSessions(cursor: cursor)
      let known = Set((found ?? []).map(\.id))
      found = (found ?? []) + page.sessions.filter { !known.contains($0.id) }
      self.cursor = page.nextCursor
    } catch {
      failure = error.localizedDescription
    }
  }

  private func bringIn() {
    let chosen = (found ?? []).filter { picked.contains($0.id) }
    guard !chosen.isEmpty, !importing else { return }
    importing = true
    Task {
      defer { importing = false }
      do {
        let done = try await host.client.importSessions(chosen)
        picked = []
        await read()
        withAnimation {
          notice =
            done.failedCount == 0
            ? Inflected.text("^[\(done.importedCount) session](inflect: true) imported")
            : String(localized: "\(done.importedCount) imported, \(done.failedCount) could not be")
        }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
