import ImageIO
import KettuKit
import OSLog
import PhotosUI
import SwiftUI

/// Reporting a problem from this iPhone: what happened (auto-drafted or redrafted by an online
/// computer's agent), up to 4 screenshots, this iPhone's logs/crash/performance reports, selected
/// computers' logs with configurable time range (`1 hour` / `Today` / `2 days`), and a pre-send
/// review step that supports both sending to Kettu and exporting/sharing locally.
struct PhoneReportPage: View {
  struct ScreenshotItem: Identifiable {
    let id = UUID()
    let data: Data
    let kind: String
    let thumb: UIImage?
  }

  private static let maxScreenshots = 4

  /// Opened from the notice after a crash, so its report is ticked.
  var crash = false
  @Environment(AppModel.self) private var app
  @State private var text = ""
  /// The draft a computer wrote, and who wrote it on which computer, while it stands unedited.
  @State private var draft: (text: String, agent: String?, host: String)?
  @State private var redrafting = false
  /// The computers asked for a draft, each once.
  @State private var asked: Set<String> = []
  @State private var withLog = true
  @State private var withCrash: Bool
  @State private var withMetrics = true
  @State private var computers: Set<String> = []
  @State private var computerRange: ReportRange = .today
  @State private var pickedItems: [PhotosPickerItem] = []
  @State private var screenshots: [ScreenshotItem] = []
  @State private var packing = false
  /// What goes once packed, for the user to look over.
  @State private var bundle: PhoneBundle?
  @State private var packed: [(host: HostModel, report: DeviceReport)] = []
  @State private var sending = false
  @State private var sent: String?
  @State private var failure: String?
  @State private var shared: URL?

  init(crash: Bool = false) {
    self.crash = crash
    _withCrash = State(initialValue: crash || CrashReports.shared.notice)
  }

  private var description: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var crashes: [URL] { CrashReports.shared.files }
  @State private var metrics = MetricReports.shared.files
  private var online: [HostModel] { app.hosts.filter(\.state.isConnected) }
  private var device: String { UIDevice.current.model }
  private var hasSelectedComputers: Bool { online.contains { computers.contains($0.id) } }

  var body: some View {
    Form {
      if let sent {
        done(sent)
      } else if let bundle {
        review(bundle)
      } else {
        form
      }
    }
    .formPage(Text("Report a problem"))
    .toolbar {
      if sent == nil && bundle == nil {
        ToolbarItem(placement: .confirmationAction) {
          if packing {
            ProgressView()
          } else {
            Button("Review", action: pack).disabled(description.isEmpty)
          }
        }
      }
    }
    .failureAlert($failure, title: "Couldn't report the problem")
    .onAppear { if crash { CrashReports.shared.closeNotice() } }
    .task(id: online.map(\.id)) { await drafting(force: false) }
    .task(id: withCrash) {
      // Signed out, the crash report can still be shared by hand.
      guard withCrash, !app.account.isSignedIn, !crashes.isEmpty else { return }
      shared = try? PhoneBundle.make(device: deviceFacts, log: false, crashes: crashes, screenshots: []).zip
    }
    .onChange(of: pickedItems) { _, items in
      guard !items.isEmpty else { return }
      Task { await loadScreenshots(items) }
    }
    .onDisappear {
      if let shared { try? FileManager.default.removeItem(at: shared) }
      bundle?.discard()
    }
  }

  // MARK: What happened

  @ViewBuilder private var form: some View {
    Section {
      TextField("What happened, and what you expected", text: $text, axis: .vertical)
        .font(Typography.scaled(16, relativeTo: .callout))
        .lineSpacing(5)
        .lineLimit(4...12)
        .formRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
    } header: {
      HStack {
        Text("What happened")
        Spacer(minLength: 8)
        if !online.isEmpty {
          Button {
            Task { await drafting(force: true) }
          } label: {
            HStack(spacing: 4) {
              if redrafting {
                ProgressView().controlSize(.mini)
              } else {
                Image(icon: .sparkles).font(Typography.icon(13))
              }
              Text("Draft again")
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
          .disabled(redrafting)
        }
      }
    } footer: {
      if let draft, draft.text == text {
        FormFootnoteMark {
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(icon: .sparkles).font(Typography.icon(13))
            if let agent = draft.agent {
              Text("Drafted by \(agent) on \(draft.host) from what it saw lately. Edit it freely.")
            } else {
              Text("Drafted on \(draft.host) from what it saw lately. Edit it freely.")
            }
          }
        }
      }
    }

    Section {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(screenshots) { item in
            ZStack(alignment: .topTrailing) {
              Group {
                if let img = item.thumb {
                  Image(uiImage: img).resizable().scaledToFill()
                } else {
                  Palette.subtle.overlay(Image(icon: .image).foregroundStyle(Palette.ink3))
                }
              }
              .frame(width: 82, height: 82)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.5)
              )

              Button {
                withAnimation(.snappy) {
                  screenshots.removeAll { $0.id == item.id }
                }
              } label: {
                Image(icon: .close)
                  .font(Typography.icon(11, .bold))
                  .foregroundStyle(.white)
                  .frame(width: 22, height: 22)
                  .background(Color.black.opacity(0.65), in: Circle())
              }
              .buttonStyle(.plain)
              .padding(4)
              .accessibilityLabel("Remove screenshot")
            }
          }

          if screenshots.count < Self.maxScreenshots {
            PhotosPicker(
              selection: $pickedItems,
              maxSelectionCount: Self.maxScreenshots - screenshots.count,
              matching: .images
            ) {
              VStack(spacing: 4) {
                Image(icon: .plus).font(Typography.icon(20, .medium)).foregroundStyle(Palette.primaryInk)
                Text("Add")
                  .font(Typography.scaled(12, .medium, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
              }
              .frame(width: 82, height: 82)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
              )
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 6)
      }
    } header: {
      HStack {
        Text("Screenshots")
        Spacer()
        Text(
          LocalizedStringResource(
            "Report screenshots count",
            defaultValue: "\(screenshots.count) of \(Self.maxScreenshots)"
          )
        )
        .fontWeight(.regular)
        .monospacedDigit()
      }
    }

    Section {
      Toggle(isOn: $withLog) {
        TwoLineLabel(
          title: Text("This \(device)'s log"), note: Text("Connections, requests and errors"),
          icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
      }
      if !crashes.isEmpty {
        Toggle(isOn: $withCrash) {
          TwoLineLabel(
            title: Text("This \(device)'s crash report"), note: Text("Where Tutti stopped, from iOS"), icon: .alert)
        }
      }
      if !metrics.isEmpty {
        Toggle(isOn: $withMetrics) {
          TwoLineLabel(
            title: Text("This \(device)'s performance reports"),
            note: Text("Launch times, hangs and memory exits, from iOS"), icon: .speed)
        }
      }
      ForEach(online) { host in
        Toggle(
          isOn: Binding(
            get: { computers.contains(host.id) },
            set: { on in if on { computers.insert(host.id) } else { computers.remove(host.id) } })
        ) {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text("\(host.displayName)'s log")
              Text("\(host.displayName) packs it itself").font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          } icon: {
            HostIcon(host.info, size: 19, relativeTo: .callout)
          }
        }
      }
      if hasSelectedComputers {
        VStack(alignment: .leading, spacing: 8) {
          Text("Computer log time range")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          Segmented(selection: $computerRange, options: ReportRange.namedCases, small: true) { range in
            Text(verbatim: rangeLabel(range))
          }
        }
        .padding(.vertical, 4)
      }
    } header: {
      Text("Attached")
    } footer: {
      FormFootnoteMark {
        Text(
          "Logs hold no messages, code or keys, and you see what is in them before anything is sent. Reports go to the Tutti team with your Tutti account, or you can export and share locally."
        )
        if !app.account.isSignedIn {
          Text("Sign in to Tutti under You to send directly, or tap Review to export and share locally.")
        }
      }
    }

    if !app.account.isSignedIn && withCrash && !crashes.isEmpty, let shared {
      Section {
        ShareLink(item: shared) {
          Label("Share the crash report", image: .share)
        }
      }
    }
  }

  // MARK: What goes (Pre-send Review + Export & Share)

  @ViewBuilder private func review(_ bundle: PhoneBundle) -> some View {
    Section {
      ForEach(bundle.files, id: \.name) { file($0.name, size: $0.size) }
    } header: {
      Text("From this \(device)")
    } footer: {
      FormFootnoteMark {
        Text("\(StoredPart.bytes(bundle.size)) in all, ready to send or export.")
      }
    }
    ForEach(packed, id: \.host.id) { item in
      Section {
        ForEach(item.report.files, id: \.path) { file($0.path, size: Int64($0.size)) }
      } header: {
        Text("From \(item.host.displayName)")
      } footer: {
        FormFootnoteMark {
          Text(
            "\(StoredPart.bytes(Int64(item.report.size))) in all, sent with \(item.host.displayName)'s Kettu account."
          )
        }
      }
    }
    Section {
      VStack(spacing: 10) {
        if app.account.isSignedIn {
          Button {
            send(bundle)
          } label: {
            HStack(spacing: 8) {
              if sending { ProgressView().controlSize(.small).tint(Palette.primaryInk) }
              Text("Send to Tutti")
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(sending)
        }

        ShareLink(item: bundle.zip) {
          HStack(spacing: 8) {
            Image(icon: .share).font(Typography.icon(15))
            Text("Export & share")
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(app.account.isSignedIn ? .secondary(.large, fill: true) : .primary(.large, fill: true))
        .disabled(sending)

        Button("Back") {
          bundle.discard()
          self.bundle = nil
          packed = []
        }
        .buttonStyle(.ghost(.large, fill: true))
        .disabled(sending)
      }
      .padding(.vertical, 2)
      .formBareRow()
    } footer: {
      if !app.account.isSignedIn {
        FormFootnoteMark {
          Text("Sign in under You to send directly to Tutti, or export and share the diagnostic archive yourself.")
        }
      }
    }
  }

  private func file(_ name: String, size: Int64) -> some View {
    LabeledContent {
      Text(verbatim: StoredPart.bytes(size)).font(Typography.facts)
    } label: {
      Label {
        Text(verbatim: name).font(Typography.mono(13, relativeTo: .footnote)).lineLimit(1).truncationMode(.middle)
      } icon: {
        Image(icon: .doc)
      }
    }
  }

  private func done(_ id: String) -> some View {
    Section {
      VStack(spacing: 8) {
        Image(icon: .checkCircle).font(Typography.icon(34)).foregroundStyle(Palette.ok)
        Text("Sent as \(id)").font(.headline)
        Text("Name this id in an issue so it can be found.")
          .font(.subheadline).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
        Button {
          UIPasteboard.general.string = id
        } label: {
          Label("Copy id", image: .copy)
        }
        .buttonStyle(.secondary(.small, pill: true))
        .padding(.top, 4)
      }
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
    }
  }

  // MARK: Actions

  private func rangeLabel(_ range: ReportRange) -> String {
    switch range {
    case .hour: String(localized: "Last hour")
    case .today: String(localized: "Today")
    case .twoDays: String(localized: "2 days")
    case .span: String(localized: "Custom")
    }
  }

  /// Asks a computer for a draft from what it saw; when `force` is false the user's own words win,
  /// and when `force` is true (Draft again) it requests a fresh draft from the preferred online computer.
  private func drafting(force: Bool) async {
    if !force {
      guard text.isEmpty, draft == nil else { return }
    }
    let chosen = app.hostFilter.flatMap { app.host($0) }.flatMap { $0.state.isConnected ? $0 : nil }
    let host: HostModel? =
      if force {
        chosen ?? online.first
      } else {
        chosen ?? online.first(where: { !asked.contains($0.id) })
      }
    guard let host else { return }
    if !force && asked.contains(host.id) { return }
    asked.insert(host.id)
    if force { redrafting = true }
    defer { if force { redrafting = false } }
    guard
      let answer = try? await host.client.draftReport(
        origin: crash ? .crash : nil, sessionId: nil, agentId: nil, error: nil,
        language: app.language.localization),
      let written = answer.draft?.trimmingCharacters(in: .whitespacesAndNewlines), !written.isEmpty
    else { return }
    if !force && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    text = written
    draft = (written, answer.agent, host.displayName)
  }

  private func loadScreenshots(_ items: [PhotosPickerItem]) async {
    defer { pickedItems = [] }
    let remaining = max(0, Self.maxScreenshots - screenshots.count)
    guard remaining > 0 else { return }
    for item in items.prefix(remaining) {
      do {
        let kind = item.supportedContentTypes.first?.preferredFilenameExtension ?? "png"
        if let data = try await item.loadTransferable(type: Data.self) {
          let thumb = await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 180,
                ] as CFDictionary)
            else { return UIImage(data: data) }
            return UIImage(cgImage: cg)
          }.value
          screenshots.append(ScreenshotItem(data: data, kind: kind, thumb: thumb))
        }
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// Packs this iPhone's part and each chosen computer's, for the user to look over.
  private func pack() {
    packing = true
    let facts = deviceFacts
    let includeLog = withLog
    let crashFiles = withCrash ? crashes : []
    let metricFiles = withMetrics ? metrics : []
    let shotList = screenshots.map { (data: $0.data, kind: $0.kind) }
    let chosenRange = computerRange
    Task {
      defer { packing = false }
      let made: PhoneBundle
      do {
        made = try await Task.detached(priority: .userInitiated) {
          try PhoneBundle.make(
            device: facts, log: includeLog, crashes: crashFiles, metrics: metricFiles, screenshots: shotList)
        }.value
      } catch {
        failure = error.localizedDescription
        return
      }
      var found: [(HostModel, DeviceReport)] = []
      for host in online where computers.contains(host.id) {
        do {
          found.append(
            (host, try await host.client.buildReport(description: description, range: chosenRange, extras: [])))
        } catch {
          made.discard()
          failure = ReportWords.failure(error, host: host.displayName)
          return
        }
      }
      packed = found
      bundle = made
    }
  }

  private func send(_ bundle: PhoneBundle) {
    sending = true
    Task {
      defer { sending = false }
      var lines: [String] = []
      for item in packed {
        do {
          let submitted = try await item.host.client.submitReport(item.report.ref)
          lines.append("Logs from \(item.host.displayName): \(submitted.id)")
        } catch {
          failure = ReportWords.failure(error, host: item.host.displayName)
          return
        }
      }
      do {
        let zipURL = bundle.zip
        let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: zipURL) }.value
        let full = ([description] + (lines.isEmpty ? [] : [lines.joined(separator: "\n")])).joined(separator: "\n\n")
        sent = try await app.account.submitReport(bundle: data, description: full)
        if withCrash { CrashReports.shared.sent() }
        bundle.discard()
        self.bundle = nil
      } catch {
        failure = Self.failure(error)
      }
    }
  }

  private var deviceFacts: [String: String] {
    [
      "app": AboutView.versionAndBuild, "system": UIDevice.current.canonicalPlatform,
      "model": UIDevice.current.model, "computers": app.hosts.compactMap(\.info.version).joined(separator: ", "),
    ]
  }

  private static func failure(_ error: any Error) -> String {
    switch error {
    case let error as AccountServiceError:
      switch error.code {
      case "rate_limited": String(localized: "Too many reports for now. Try again later.")
      case "report_too_large": String(localized: "The bundle is too large to send.")
      default: String(localized: "The report wasn't sent. Try again.")
      }
    case is AccountNotSignedIn:
      String(localized: "Sign in to Kettu under You to send a report from this \(UIDevice.current.model).")
    case is AccountNetworkError: String(localized: "Couldn't reach Tutti. Try again.")
    default: error.localizedDescription
    }
  }
}

/// This iPhone's part of a report, zipped by the system as for an upload: its app, system and
/// model, this run's log, the crash and performance reports and up to 4 screenshots when chosen.
struct PhoneBundle {
  let zip: URL
  let files: [(name: String, size: Int64)]

  var size: Int64 { files.reduce(0) { $0 + $1.size } }

  nonisolated static func make(
    device: [String: String], log: Bool, crashes: [URL], metrics: [URL] = [],
    screenshots: [(data: Data, kind: String)] = []
  ) throws -> PhoneBundle {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appending(
      path: "kettu-report-\(UUID().uuidString)", directoryHint: .isDirectory)
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: folder) }
    try JSONSerialization.data(withJSONObject: device, options: [.prettyPrinted, .sortedKeys])
      .write(to: folder.appending(path: "device.json"))
    if log {
      try Data(PhoneLog.text().utf8).write(to: folder.appending(path: "log.txt"))
      if let container = AppGroup.container,
        let diag = AppGroupFile.pushDiagnostics(in: container).read(),
        !diag.entries.isEmpty
      {
        try Data(diag.formattedText().utf8).write(to: folder.appending(path: "push-diagnostics.txt"))
      }
    }
    for crash in crashes { try manager.copyItem(at: crash, to: folder.appending(path: crash.lastPathComponent)) }
    for report in metrics { try manager.copyItem(at: report, to: folder.appending(path: report.lastPathComponent)) }
    for (index, shot) in screenshots.enumerated() {
      let fileName = screenshots.count == 1 ? "screenshot.\(shot.kind)" : "screenshot-\(index + 1).\(shot.kind)"
      try shot.data.write(to: folder.appending(path: fileName))
    }
    let names = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let files = names.map { url in
      (url.lastPathComponent, Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
    }
    var zipped: URL?
    var failure: NSError?
    var copyError: (any Error)?
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { url in
      let out = manager.temporaryDirectory.appending(
        path: "kettu-report-\(Date.now.formatted(.iso8601.year().month().day()))-\(UUID().uuidString.prefix(6)).zip")
      do {
        try manager.copyItem(at: url, to: out)
        zipped = out
      } catch {
        copyError = error
      }
    }
    if let failure { throw failure }
    if let copyError { throw copyError }
    guard let zipped else { throw CocoaError(.fileWriteUnknown) }
    return PhoneBundle(zip: zipped, files: files)
  }

  func discard() { try? FileManager.default.removeItem(at: zip) }
}

/// This run's records of Kettu's own log, one line each. What the app marks private stays
/// redacted, as iOS reads it back.
enum PhoneLog {
  nonisolated static let subsystem = "cn.sparkon.tutti.ios"

  nonisolated static func text() throws -> String {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let entries = try store.getEntries(matching: NSPredicate(format: "subsystem == %@", subsystem))
    return entries.compactMap { $0 as? OSLogEntryLog }
      .map { "\($0.date.ISO8601Format()) \(level($0.level)) \($0.category): \($0.composedMessage)" }
      .joined(separator: "\n")
  }

  private nonisolated static func level(_ level: OSLogEntryLog.Level) -> String {
    switch level {
    case .debug: "debug"
    case .info: "info"
    case .notice: "notice"
    case .error: "error"
    case .fault: "fault"
    default: "log"
    }
  }
}
