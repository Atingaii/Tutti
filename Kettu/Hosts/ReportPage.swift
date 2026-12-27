import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// Reporting a problem with a host: the host packs its own logs for what the user describes, the
/// user sees what is in the bundle, then sends it to Kettu with the host's sign-in or saves/shares
/// the file when this device or the computer keeps off Kettu's cloud. Nothing leaves the host
/// until then. A report an agent drafted opens with its words, and once sent or saved here its
/// card in the thread says so.
struct ReportPage: View {
  let host: HostModel
  var draft: ReportDraft?
  var recordedSpan: RecordedSpan?
  @Environment(AppModel.self) private var app
  @State private var text: String
  @State private var range: ReportRange
  @State private var extras: Set<ReportExtra>
  @State private var building = false
  @State private var report: DeviceReport?
  @State private var file: URL?
  @State private var sending = false
  @State private var sent: SubmittedReport?
  @State private var saving: ZipDocument?
  @State private var savedLocally = false
  @State private var failure: String?

  init(host: HostModel, draft: ReportDraft? = nil, recordedSpan: RecordedSpan? = nil) {
    self.host = host
    self.draft = draft
    self.recordedSpan = recordedSpan
    _text = State(initialValue: draft?.description ?? "")
    if let recordedSpan {
      _range = State(initialValue: .span(from: recordedSpan.from, to: recordedSpan.to))
      _extras = State(initialValue: [.verbose])
    } else {
      _range = State(initialValue: draft == nil ? .today : .hour)
      _extras = State(initialValue: [])
    }
  }

  private var description: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var saveOnly: Bool { app.localMode || !host.cloudEnabled }

  var body: some View {
    Form {
      if let sent {
        submitted(sent)
      } else if savedLocally {
        savedView
      } else if let report {
        bundle(report)
      } else {
        form
      }
    }
    .formPage(Text("Report a problem"))
    .task(id: host.state.isConnected) {
      if host.state.isConnected { await host.refreshCloudEnabled() }
    }
    .fileExporter(
      isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
      contentType: .zip, defaultFilename: "kettu-report"
    ) { result in
      if case .success = result {
        savedLocally = true
        if let draft {
          Task {
            try? await host.client.answerReport(draft.sessionId, entryId: draft.entryId, outcome: .saved)
          }
        }
      }
    }
    .failureAlert($failure, title: "Couldn't report the problem")
    .onDisappear {
      if let file { try? FileManager.default.removeItem(at: file) }
    }
  }

  // MARK: What happened

  @ViewBuilder private var form: some View {
    Section {
      TextField("What happened, and what you expected", text: $text, axis: .vertical)
        .lineLimit(4...10)
    } header: {
      Text("What happened")
    }
    Section {
      Segmented(selection: $range, options: rangeOptions) { option in
        switch option {
        case .span: Text("The recording")
        case .hour: Text("Last hour")
        case .today: Text("Today")
        case .twoDays: Text("Two days")
        }
      }
      .accessibilityLabel("Logs from")
      .formBareRow()
    } header: {
      Text("Logs from")
    } footer: {
      if case .span(let from, let to) = range {
        FormFootnoteMark {
          Text(verbatim: Self.spanSummary(from: from, to: to))
        }
      }
    }
    Section {
      extra(.titles, String(localized: "Session titles and project paths"))
      extra(.messages, String(localized: "Recent messages with agents"))
      extra(.verbose, String(localized: "Detailed records"))
      extra(.dumps, String(localized: "Crash dumps"))
    } header: {
      Text("Also include")
    } footer: {
      FormFootnoteMark {
        Text(
          "Messages, detailed records and crash dumps may hold prompts, code and keys. \(host.displayName) packs its own logs, and you see what is in them before anything is sent."
        )
      }
    }
    Section {
      Button {
        build()
      } label: {
        HStack(spacing: 8) {
          if building { ProgressView().controlSize(.small) }
          Text(building ? "Packing on \(host.displayName)…" : "Pack the logs")
        }
        .frame(maxWidth: .infinity)
      }
      .disabled(description.isEmpty || building || !host.state.isConnected)
    }
  }

  private var rangeOptions: [ReportRange] {
    if let recordedSpan {
      return [.span(from: recordedSpan.from, to: recordedSpan.to)] + ReportRange.namedCases
    }
    return ReportRange.namedCases
  }

  private static func spanSummary(from: Double, to: Double) -> String {
    let start = Date(timeIntervalSince1970: from / 1000).formatted(date: .omitted, time: .shortened)
    let end = Date(timeIntervalSince1970: to / 1000).formatted(date: .omitted, time: .shortened)
    return String(localized: "Recorded \(start) – \(end)")
  }

  private func extra(_ extra: ReportExtra, _ title: String) -> some View {
    Toggle(
      title,
      isOn: Binding(
        get: { extras.contains(extra) },
        set: { on in
          if on { extras.insert(extra) } else { extras.remove(extra) }
        }))
  }

  // MARK: The bundle

  @ViewBuilder private func bundle(_ report: DeviceReport) -> some View {
    Section {
      ForEach(report.files, id: \.path) { file in
        LabeledContent {
          Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
            .font(.footnote)
        } label: {
          Label {
            Text(verbatim: file.path).font(Typography.mono(13, relativeTo: .footnote)).lineLimit(1)
              .truncationMode(.middle)
          } icon: {
            Image(icon: .doc)
          }
        }
      }
    } header: {
      Text("In the bundle")
    } footer: {
      FormFootnoteMark {
        let size = ByteCountFormatter.string(fromByteCount: Int64(report.size), countStyle: .file)
        if saveOnly {
          Text("\(size) in all. Tutti cloud is off, so the report is only saved or shared locally.")
        } else {
          Text("\(size) in all. Sending uses \(host.displayName)'s Tutti account; sharing hands you the file.")
        }
      }
    }
    Section {
      if saveOnly {
        Button {
          saving = ZipDocument(data: report.zip)
        } label: {
          Label("Save locally", image: .arrowUp)
        }
      } else {
        Button {
          send(report)
        } label: {
          HStack(spacing: 8) {
            if sending { ProgressView().controlSize(.small) }
            Text("Send to Tutti")
          }
        }
        .disabled(sending)
      }
      if let file {
        ShareLink(item: file) {
          Label("Share the file", image: .share)
        }
      }
    }
  }

  private var savedView: some View {
    Section {
      VStack(spacing: 8) {
        Image(icon: .checkCircle).font(Typography.icon(34)).foregroundStyle(Palette.ok)
        Text("Saved locally").font(.headline)
        Text("Attach the saved file to an issue if you want to share it.")
          .font(Typography.facts).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
        if let file {
          ShareLink(item: file) {
            Label("Share the file", image: .share)
          }
          .buttonStyle(.secondary(.small))
          .padding(.top, 4)
        }
      }
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
    }
  }

  private func submitted(_ sent: SubmittedReport) -> some View {
    Section {
      VStack(spacing: 8) {
        Image(icon: .checkCircle).font(Typography.icon(34)).foregroundStyle(Palette.ok)
        Text("Sent as \(sent.id)").font(.headline)
        Text("Name this id in an issue so it can be found.")
          .font(Typography.facts).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
        HStack(spacing: 8) {
          Button {
            UIPasteboard.general.string = sent.id
          } label: {
            Label("Copy id", image: .copy)
          }
          if let issue = issueURL(sent) {
            Link(destination: issue) {
              HStack(spacing: 5) {
                Text("Open an issue")
                Image(icon: .external).font(Typography.icon(15))
              }
            }
          }
        }
        .buttonStyle(.secondary(.small))
        .padding(.top, 4)
      }
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
    }
  }

  // MARK: Actions

  private func build() {
    building = true
    Task {
      defer { building = false }
      do {
        let built = try await host.client.buildReport(
          description: description, range: range, extras: ReportExtra.allCases.filter(extras.contains),
          context: draft?.context)
        let url = FileManager.default.temporaryDirectory
          .appendingPathComponent("kettu-report-\(Date.now.formatted(.iso8601.year().month().day())).zip")
        try built.zip.write(to: url)
        file = url
        report = built
      } catch {
        failure = ReportWords.failure(error, host: host.displayName)
      }
    }
  }

  private func send(_ report: DeviceReport) {
    sending = true
    Task {
      defer { sending = false }
      do {
        let submitted = try await host.client.submitReport(report.ref)
        sent = submitted
        if let draft {
          try? await host.client.answerReport(
            draft.sessionId, entryId: draft.entryId, outcome: .sent(reportId: submitted.id))
        }
      } catch {
        failure = ReportWords.failure(error, host: host.displayName)
      }
    }
  }

  private func issueURL(_ sent: SubmittedReport) -> URL? {
    var parts = URLComponents(string: "https://github.com/Atingaii/Tutti/issues/new")
    parts?.queryItems = [
      URLQueryItem(name: "template", value: "bug.yml"), URLQueryItem(name: "version", value: sent.version),
      URLQueryItem(name: "os", value: sent.system), URLQueryItem(name: "logs", value: "Problem report \(sent.id)"),
    ]
    return parts?.url
  }
}

/// Why a report wasn't packed or sent, in words that say what to do instead.
enum ReportWords {
  static func failure(_ error: any Error, host: String) -> String {
    switch error {
    case let error as ReportNotBuilt:
      error.reason == "too_large"
        ? String(localized: "The bundle is too large. Pick a shorter range or fewer extras.")
        : String(localized: "\(host) couldn't pack its logs.")
    case let error as ReportNotSubmitted:
      switch error.reason {
      case "signed_out", "unauthorized":
        String(localized: "\(host) isn't signed in to a Tutti account. Share the file instead.")
      case "rate_limited": String(localized: "Too many reports for now. Try again later, or share the file.")
      case "too_large": String(localized: "The bundle is too large to send. Share the file instead.")
      case "network": String(localized: "\(host) couldn't reach Tutti. Try again, or share the file.")
      default: String(localized: "The report wasn't sent. Try again, or share the file.")
      }
    default: error.localizedDescription
    }
  }
}
