import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// A problem report the agent drafted for Kettu, as the permission card: its title, the agent's
/// account of what happened and the error, what goes with it, and Don't send, Edit… and Send to
/// Kettu, or Save locally when this device or the computer keeps off Kettu's cloud. Sending uses
/// the computer's sign-in; nothing leaves it before the answer, and the turn does not wait for one.
struct ProblemReportCard: View {
  let entry: ProblemReportEntry
  let model: SessionModel
  /// Drawn as the dock's answer: Don't send, Edit… and Send.
  var dock = false
  @Environment(\.answersInDock) private var inDock
  @Environment(AppModel.self) private var app
  @State private var busy: String?
  @State private var saving: ZipDocument?
  @State private var failure: String?

  var body: some View {
    Group {
      if dock { dockBody } else { card }
    }
    .task(id: model.host.state.isConnected) {
      if model.host.state.isConnected { await model.host.refreshCloudEnabled() }
    }
    .fileExporter(
      isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
      contentType: .zip, defaultFilename: "kettu-report"
    ) { result in
      if case .success = result { answer("send", .saved) }
    }
    .failureAlert($failure, title: "Couldn't report the problem")
  }

  private var dockBody: some View {
    AnswerDock {
      DockHead(icon: .bug) {
        Text("Send \(Text(verbatim: entry.title).fontWeight(.semibold).foregroundStyle(Palette.ink)) to Kettu")
      } trail: {
        EmptyView()
      }
    } content: {
      EmptyView()
    } actions: {
      DockActions {
        Button {
          saveOnly ? save() : send()
        } label: {
          Label(saveOnly ? "Save locally" : "Send to Tutti", image: .arrowUp)
        }
        .buttonStyle(.dock(.primary))
        .tint(Palette.primaryInk)
      } others: {
        Button {
          answer("skip", .skipped)
        } label: {
          Label {
            Text("Don't send")
          } icon: {
            Image(icon: .close).foregroundStyle(Palette.dangerStrong)
          }
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)
        Button {
          model.editReport(entry)
        } label: {
          Label("Edit…", image: .edit)
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)
      }
      .disabled(busy != nil)
    }
    .disabled(!model.host.state.isConnected)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Problem report")
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text(
            "\(Text(verbatim: model.agentName).fontWeight(.semibold)) wants to \(Text("send a problem report to Tutti").fontWeight(.semibold))"
          ))
        RequestSubject(icon: .bug, text: entry.title)
        if !entry.details.isEmpty { RequestReason(Text(verbatim: entry.details)) }
        if let error = entry.error, !error.isEmpty {
          Text(verbatim: error)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(.secondary)
            .lineLimit(6)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.leading, 26)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text("Sent with it").threadFont(12.5, .medium, relativeTo: .caption).foregroundStyle(.secondary)
          attached(.info, Text("Tutti's version and your system"))
          attached(.doc, Text("Logs and steps of the last hour"))
          attached(.chat, Text("This session and agent"))
        }
        .padding(.leading, 26)
        .padding(.top, 4)
      }
      .padding(12)
      if !inDock {
        CardRule()
        AnswerButtons(
          answers: [
            .init(id: "skip", title: String(localized: "Don't send"), look: .deny),
            .init(id: "edit", title: String(localized: "Edit…"), look: .quiet, icon: .edit),
            .init(
              id: "send", title: saveOnly ? String(localized: "Save locally") : String(localized: "Send to Tutti"),
              look: .allow),
          ], busy: busy
        ) { item in
          switch item.id {
          case "skip": answer("skip", .skipped)
          case "edit": model.editReport(entry)
          default: saveOnly ? save() : send()
          }
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(inDock)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Problem report")
  }

  private var saveOnly: Bool { app.localMode || !model.host.cloudEnabled }

  private func attached(_ icon: ImageResource, _ text: Text) -> some View {
    HStack(spacing: 7) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(.secondary).frame(width: Typography.iconSpace(16))
        .accessibilityHidden(true)
      text.threadFont(13.5, relativeTo: .footnote).foregroundStyle(Palette.ink)
    }
  }

  private func send() {
    busy = "send"
    Task {
      defer { busy = nil }
      do {
        let report = try await model.packReport(entry)
        let sent = try await model.host.client.submitReport(report.ref)
        try await model.host.client.answerReport(model.id, entryId: entry.id, outcome: .sent(reportId: sent.id))
      } catch {
        failure = ReportWords.failure(error, host: model.host.displayName)
      }
    }
  }

  private func save() {
    busy = "send"
    Task {
      defer { busy = nil }
      do {
        saving = ZipDocument(data: try await model.packReport(entry).zip)
      } catch {
        failure = ReportWords.failure(error, host: model.host.displayName)
      }
    }
  }

  private func answer(_ id: String, _ outcome: ProblemReportEntry.Outcome) {
    busy = id
    Task {
      defer { busy = nil }
      do {
        try await model.host.client.answerReport(model.id, entryId: entry.id, outcome: outcome)
      } catch let error as HostRequestError where error.answeredAlready {
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A drafted problem report once answered, as one line.
struct ProblemReportLine: View {
  let entry: ProblemReportEntry
  let model: SessionModel

  var body: some View {
    AnsweredRequestLine(
      entry.outcome == .skipped ? .no : .ok, title, subject: entry.title, device: model.otherDevice(entry.device))
  }

  private var title: String {
    switch entry.outcome {
    case .sent(let id): String(localized: "Sent · report \(id)")
    case .saved: String(localized: "Saved locally")
    case .skipped, nil: String(localized: "Not sent")
    }
  }
}

/// A report's bundle, as the system's save sheet writes it.
struct ZipDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.zip]
  let data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

/// A report the agent drafted, opened in Report a problem to change it before it goes.
struct ReportDraft: Identifiable, Hashable {
  let entryId: String
  let sessionId: String
  let description: String
  let context: ReportContext

  var id: String { entryId }
}

extension SessionModel {
  /// The host packs its logs of the last hour for a drafted report, naming this session.
  func packReport(_ entry: ProblemReportEntry) async throws -> DeviceReport {
    try await host.client.buildReport(
      description: ReportDraft.description(entry), range: .hour, extras: [], context: reportContext(entry))
  }

  func reportContext(_ entry: ProblemReportEntry) -> ReportContext {
    ReportContext(sessionId: id, agentId: session?.agentId, error: entry.error)
  }

  func editReport(_ entry: ProblemReportEntry) {
    reportDraft = ReportDraft(
      entryId: entry.id, sessionId: id, description: ReportDraft.description(entry), context: reportContext(entry))
  }
}

extension ReportDraft {
  /// The title over the agent's account, as the desktop's report dialog opens with it.
  static func description(_ entry: ProblemReportEntry) -> String { "\(entry.title)\n\n\(entry.details)" }
}
