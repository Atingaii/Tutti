import CoreImage.CIFilterBuiltins
import KettuKit
import SwiftUI

extension PairedDevice {
  /// Its model and its system, as "iPhone 17 Pro · iOS 26.1".
  var platformLine: String {
    [model.isEmpty ? nil : model, systemLine].compactMap { $0 }.joined(separator: " · ")
  }

  /// Its system alone, as "iOS 26.1"; nil when it named none.
  var systemLine: String? {
    let system = DevicePlatform.name(platform)
    return system.isEmpty ? nil : system
  }
}

/// A device's shape, or its system's logo for a computer or a browser.
struct DeviceIcon: View {
  let device: PairedDevice
  var size: CGFloat = 18

  var body: some View {
    if device.kind == "ios" || device.kind == "android" || device.kind == "harmonyos" {
      icon(isTablet ? .tablet : .phone)
    } else if let system {
      HostIcon(HostInfo(id: device.id, name: device.name, kind: .desktop, system: system.name), size: size)
    } else {
      icon(device.kind == "web" ? .globe : .laptop)
    }
  }

  private func icon(_ icon: ImageResource) -> some View {
    Image(icon: icon).font(Typography.icon(size))
  }

  private var isTablet: Bool {
    if DevicePlatform.name(device.platform).lowercased().hasPrefix("ipados") { return true }
    return device.model.localizedCaseInsensitiveContains("ipad")
      || device.model.localizedCaseInsensitiveContains("tablet")
      || device.model.localizedCaseInsensitiveContains("matepad")
  }

  private var system: HostSystem? {
    HostSystem(device.platform) ?? HostSystem(device.model)
  }
}

// MARK: One device

/// A device that can reach a computer: when it was added and last here, what it did there lately,
/// its name, and removing it.
struct DevicePage: View {
  let host: HostModel
  let deviceId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var activity: [DeviceActivity]?
  @State private var renaming = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var device: PairedDevice? { host.admin.remote?.devices.first { $0.id == deviceId } }
  private var isThis: Bool { deviceId == app.deviceId }
  private var model: String { UIDevice.current.model }

  var body: some View {
    Form {
      if let device {
        facts(device)
        lately
        removal(device)
      } else if host.admin.remote != nil {
        Section { Text("This device was removed.").foregroundStyle(Palette.ink3) }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text(verbatim: device?.name ?? ""), subtitle: Text("Can reach \(host.displayName)"))
    .toolbar {
      if device != nil, host.isMine || isThis {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Rename") { renaming = true }.disabled(!host.state.isConnected)
        }
      }
    }
    .confirmation($confirm)
    .failureAlert($failure)
    .sheet(isPresented: $renaming) {
      NavigationStack {
        NameEditPage(
          title: String(localized: "Name"), initial: device?.name ?? "",
          note: String(localized: "\(host.displayName) and every device of yours show this name.")
        ) { name in
          try await host.client.renameDevice(deviceId, name: name)
        }
      }
    }
    .task(id: deviceId) { activity = (try? await host.client.deviceActivity(deviceId)) ?? activity ?? [] }
  }

  private func facts(_ device: PairedDevice) -> some View {
    Section {
      LabeledContent("Added", value: Self.day(device.addedAt))
      LabeledContent {
        if host.admin.remote?.online.contains(device.id) == true {
          HStack(spacing: 6) {
            ConnectionMark(signal: .online, size: 7)
            Text("Now")
          }
        } else if let last = device.lastConnectedAt {
          Text(verbatim: HostModel.seen(Date(timeIntervalSince1970: last / 1000)))
        } else {
          Text("Never")
        }
      } label: {
        Text("Last here")
      }
      if isThis, let way = host.reachName(app) { LabeledContent("Comes in by", value: way) }
      if !device.platformLine.isEmpty { LabeledContent("Device", value: device.platformLine) }
    }
  }

  private static func day(_ ms: Double) -> String {
    Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .omitted)
  }

  private var lately: some View {
    Section {
      if let activity {
        if activity.isEmpty { Text("Nothing in the last 30 days.").foregroundStyle(Palette.ink3) }
        ForEach(Array(activity.prefix(6).enumerated()), id: \.offset) { _, event in
          ActivityRow(event: event, host: host)
        }
        if activity.count > 6 {
          NavigationLink(value: AppRoute.manage(host.id, .activity(deviceId))) {
            LabeledContent("Everything") { Text(activity.count, format: .number) }
          }
        }
      } else {
        FormLoadingRow()
      }
    } header: {
      Text("Last 30 days")
    }
  }

  /// A newer computer lets a device remove only itself; the others go at the computer.
  @ViewBuilder private func removal(_ device: PairedDevice) -> some View {
    if isThis || (host.isMine && !host.admin.remoteIsLocal) {
      Section {
        Button(role: .destructive) {
          if isThis { askRemoveSelf(device) } else { askRemoveOther(device) }
        } label: {
          TwoLineLabel(
            title: Text(isThis ? "Remove this \(model)…" : "Remove this device…"),
            note: Text("Its key stops working at once"), icon: .unlink)
        }
        .labelStyle(DangerLabelStyle())
        .disabled(!host.state.isConnected)
      }
    } else if host.isMine {
      Section {
      } footer: {
        FormFootnoteMark { Text("Remove it at \(host.displayName) itself, in Settings, Remote access.") }
      }
    }
  }

  private func askRemoveSelf(_ device: PairedDevice) {
    confirm = Confirmation(
      title: String(localized: "Remove this \(model)?"),
      message: String(
        localized:
          "This \(model) will disconnect from \(host.displayName) right away and its saved sessions will be cleared. To use \(host.displayName) again, pair it from Settings › Remote access or with kettu pair."
      ),
      action: String(localized: "Remove")
    ) { removeDevice(device) }
  }

  private func askRemoveOther(_ device: PairedDevice) {
    confirm = Confirmation(
      title: String(localized: "Remove \(device.name)?"),
      message: String(
        localized:
          "\(device.name) will be cut off from \(host.displayName) right away and will need a new pairing code to reconnect."
      ),
      action: String(localized: "Remove")
    ) { removeDevice(device) }
  }

  private func removeDevice(_ device: PairedDevice) {
    Task {
      do {
        try await host.client.removeDevice(device.id)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A moment in a device's history: "9:14" today, "Sun" this week, else "Nov 2".
enum ActivityTime {
  static func text(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
    if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// One thing a device did: what, by session title or project, and when; never content.
private struct ActivityRow: View {
  let event: DeviceActivity
  let host: HostModel

  var body: some View {
    LabeledContent {
      Text(verbatim: ActivityTime.text(event.at))
    } label: {
      Label {
        Text(verbatim: text).lineLimit(1)
      } icon: {
        Image(icon: icon)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var title: String { event.title ?? String(localized: "New session") }
  private var project: String { event.projectPath.map(host.projectName) ?? "" }

  private var icon: ImageResource {
    switch event.kind {
    case "paired": .link
    case "connected": .plug
    case "renamed": .rename
    case "removed", "session-deleted": .trash
    case "session-created": .newSession
    case "session-archived": .archive
    default: .terminal
    }
  }

  private var text: String {
    switch event.kind {
    case "paired": String(localized: "Paired")
    case "connected": String(localized: "Connected")
    case "renamed": String(localized: "Renamed to \(event.to ?? "")")
    case "removed": String(localized: "Removed")
    case "session-created": String(localized: "Started \(title)")
    case "session-archived": String(localized: "Archived \(title)")
    case "session-deleted": String(localized: "Deleted \(title)")
    case "terminal-opened": String(localized: "Opened a terminal in \(project)")
    case "terminal-closed": String(localized: "Closed a terminal in \(project)")
    default: event.kind
    }
  }
}

/// Everything a device did in the last 30 days, newest first.
struct DeviceActivityPage: View {
  let host: HostModel
  let deviceId: String
  @State private var activity: [DeviceActivity]?

  var body: some View {
    Form {
      Section {
        if let activity {
          ForEach(Array(activity.enumerated()), id: \.offset) { _, event in
            ActivityRow(event: event, host: host)
          }
        } else {
          FormLoadingRow()
        }
      } footer: {
        FormFootnoteMark {
          Text("Kept for 30 days: connections, terminals, and sessions by their titles, never what was said or run.")
        }
      }
    }
    .formPage(Text("Last 30 days"), computer: host)
    .task { activity = try? await host.client.deviceActivity(deviceId) }
  }
}

// MARK: Adding a device

/// Opens a pairing code on the computer and shows it to scan, type or send, then asks before the
/// new device is let in. A computer that opens codes only on its own screen says how to there.
struct AddDevicePage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var opening = false
  @State private var hostOnly = false
  @State private var failure: String?
  @State private var shortCode: String?
  @State private var copiedCode = false
  @State private var deviceName = ""
  @State private var answering = false

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if hostOnly {
        hostOnlySection
      } else if let pairing = admin.pairing {
        switch pairing {
        case .waiting(let link, let expiresAt): waiting(link: link, expiresAt: expiresAt)
        case .confirm(let request, let code): confirmSection(request: request, code: code)
        case .added(let device):
          end(
            .checkCircle, Palette.success, Text("\(device.name) added"),
            Text("It can now connect to \(host.displayName).")
          ) {
            Button("Done") { dismiss() }.buttonStyle(.primary(.large, fill: true))
          }
        case .void(let reason):
          end(.alertCircle, Palette.ink3, Text(verbatim: voidMessage(reason)), nil) {
            Button("Open a new code") { Task { await openCode() } }.buttonStyle(.primary(.large, fill: true))
          }
        }
      } else if opening {
        Section { FormLoadingRow().padding(.top, 60).formBareRow() }
      } else {
        Section {
          Button("Open a new code") { Task { await openCode() } }
            .buttonStyle(.primary(.large, fill: true))
            .formBareRow()
        }
      }
    }
    .formPage(Text("Add a device"), computer: host)
    .failureAlert($failure)
    .task { await openCode() }
    .onChange(of: admin.pairing) { _, next in
      if case .waiting(let link, let expiresAt) = next {
        Task { await mintShortCodeIfAllowed(link: link, expiresAt: expiresAt) }
      } else if case .confirm(let request, _) = next {
        if deviceName.isEmpty { deviceName = request.name }
      }
    }
    .onDisappear {
      let codeToRevoke = shortCode
      shortCode = nil
      admin.closePairing()
      if let codeToRevoke {
        let base = app.account.services.account
        Task.detached { await ShortCodeMinter.revoke(code: codeToRevoke, base: base) }
      }
    }
  }

  /// A newer computer opens codes only on itself, so this says how to get one there.
  private var hostOnlySection: some View {
    Group {
      Section {
        lead(Text("For safety, a new device is added at \(host.displayName) itself."))
      }
      Section {
        step(1, Text("Open Tutti on \(host.displayName)"))
        step(2, Text("Go to Settings, Remote access, Add device"))
        step(3, Text("Scan the code it shows with the new device"))
      } footer: {
        FormFootnoteMark { Text("Without a screen, run kettu pair there.") }
      }
    }
  }

  private func step(_ number: Int, _ words: Text) -> some View {
    HStack(spacing: 13) {
      Text(number, format: .number)
        .font(Typography.scaled(13, .semibold, relativeTo: .footnote)).monospacedDigit()
        .foregroundStyle(Palette.primaryInk)
        .frame(width: 24, height: 24)
        .background(Palette.primaryInk.opacity(0.1), in: Circle())
      words
    }
  }

  private func lead(_ words: Text) -> some View {
    words.font(Typography.scaled(16, relativeTo: .callout))
      .lineSpacing(3)
      .foregroundStyle(Palette.ink2)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 16)
      .formBareRow()
  }

  private func waiting(link: String, expiresAt: Double) -> some View {
    Section {
      lead(
        shortCode == nil
          ? Text("Scan this with Tutti on the new device.")
          : Text("Scan this with Tutti on the new device, or type the code there."))
      VStack(spacing: 0) {
        QRCodeImage(text: link)
          .frame(width: 186, height: 186)
          .padding(20)
          .background(.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
          .hairlineCard(radius: 24)
        if let shortCode {
          Button {
            SensitiveClipboard.copy(shortCode)
            copiedCode = true
          } label: {
            Text(verbatim: shortCode)
              .font(Typography.mono(27, relativeTo: .title, weight: .medium))
              .tracking(3)
              .foregroundStyle(Palette.ink)
          }
          .buttonStyle(.plain)
          .accessibilityHint("Copies the code")
          .padding(.top, 20)
        }
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let left = Int(host.clock.secondsLeft(until: expiresAt, at: context.date))
          Text(
            copiedCode
              ? "Copied · clears in 60s"
              : "Works once, for \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))) more"
          )
          .monospacedDigit()
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.top, shortCode == nil ? 16 : 4)
        ShareLink(item: link) {
          Label("Send a link instead", image: .share)
        }
        .buttonStyle(.secondary(.large, fill: true))
        .padding(.top, 22)
      }
      .formBareRow()
      .sensoryFeedback(.success, trigger: copiedCode) { _, now in now }
    }
  }

  private func end<Buttons: View>(
    _ icon: ImageResource, _ tint: Color, _ title: Text, _ note: Text?, @ViewBuilder buttons: () -> Buttons
  ) -> some View {
    Section {
      VStack(spacing: 10) {
        Image(icon: icon).font(Typography.icon(38)).foregroundStyle(tint)
        title.font(Typography.scaled(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        if let note { note.foregroundStyle(Palette.ink3).multilineTextAlignment(.center) }
        buttons().padding(.top, 12)
      }
      .padding(.top, 48)
      .formBareRow()
    }
  }

  private func confirmSection(request: PairingRequest, code: String?) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          MarkTile(size: .regular) {
            Image(icon: request.kind == "ios" || request.kind == "android" ? .phone : .computer)
              .font(Typography.icon(20))
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: request.name)
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text(verbatim: [request.model, request.platform].filter { !$0.isEmpty }.joined(separator: " · "))
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }

        if let code {
          VStack(spacing: 4) {
            Text("Check that both screens show this code")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
            Text(verbatim: Self.spaced(code))
              .font(Typography.mono(28, relativeTo: .title, weight: .semibold))
              .tracking(3)
              .foregroundStyle(Palette.ink)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 10)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        TextField("Device name", text: $deviceName)
          .textFieldStyle(.roundedBorder)

        HStack(spacing: 10) {
          Button("Decline") {
            Task { await answer(add: false) }
          }
          .buttonStyle(KettuButtonStyle(kind: .deny, fill: true))
          .disabled(answering)

          Button("Allow") {
            Task { await answer(add: true) }
          }
          .buttonStyle(KettuButtonStyle(kind: .allow, fill: true))
          .disabled(answering || deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(.vertical, 6)
    } header: {
      Text("Confirm new device")
    } footer: {
      FormFootnoteMark {
        Text("Adding this device lets it access \(host.displayName) until you remove it.")
      }
    }
  }

  private func voidMessage(_ reason: String) -> String {
    switch reason {
    case "expired": String(localized: "This pairing code expired.")
    case "rejected": String(localized: "Pairing request declined.")
    case "attempts": String(localized: "Too many failed attempts; the code was closed.")
    default: String(localized: "This pairing code is no longer active.")
    }
  }

  private func openCode() async {
    opening = true
    hostOnly = false
    shortCode = nil
    copiedCode = false
    defer { opening = false }
    do {
      let ok = try await admin.openPairing()
      if !ok {
        failure = String(localized: "Turn on Remote access on \(host.displayName) first.")
      }
    } catch let error as HostRequestError where error.code == "forbidden" {
      hostOnly = true
    } catch {
      failure = error.localizedDescription
    }
  }

  private func answer(add: Bool) async {
    answering = true
    defer { answering = false }
    do {
      let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
      try await admin.answerPairing(add: add, name: trimmed.isEmpty ? "Device" : trimmed)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func mintShortCodeIfAllowed(link: String, expiresAt: Double) async {
    guard admin.settings?.cloudEnabled != false else { return }
    let base = app.account.services.account
    let minted = await ShortCodeMinter.mint(link: link, expiresAt: expiresAt, base: base)
    if let minted { shortCode = minted }
  }

  private static func spaced(_ code: String) -> String {
    guard code.count == 6 else { return code }
    let mid = code.index(code.startIndex, offsetBy: 3)
    return "\(code[..<mid]) \(code[mid...])"
  }
}

private enum ShortCodeMinter {
  static func mint(link: String, expiresAt: Double, base: URL) async -> String? {
    guard let url = URL(string: "/api/v1/pairing-codes", relativeTo: base) else { return nil }
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let payload: [String: Any] = ["link": link, "expiresAt": Int(expiresAt)]
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
    req.httpBody = body
    guard let (data, response) = try? await URLSession.shared.data(for: req),
      let http = response as? HTTPURLResponse,
      (200...299).contains(http.statusCode),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let raw = json["code"] as? String
    else { return nil }
    return ShortPairingCode.normalize(raw)
  }

  static func revoke(code: String, base: URL) async {
    guard let url = URL(string: "/api/v1/pairing-codes/revoke", relativeTo: base) else { return }
    var req = URLRequest(url: url, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONEncoder().encode(["code": code])
    _ = try? await URLSession.shared.data(for: req)
  }
}

/// A QR code drawn sharp at any size, always dark on white so scanners read it in dark mode too.
struct QRCodeImage: View {
  let text: String

  /// Reuse a single CIContext and cached UIImage per text to avoid re-creating the rendering pipeline.
  private static let context = CIContext()
  private static var cache: [String: UIImage] = [:]

  var body: some View {
    if let image = Self.image(text) {
      Image(uiImage: image).interpolation(.none).resizable().scaledToFit().accessibilityLabel("Pairing code")
    }
  }

  private static func image(_ text: String) -> UIImage? {
    if let cached = cache[text] { return cached }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage,
      let cgImage = context.createCGImage(output, from: output.extent)
    else { return nil }
    let image = UIImage(cgImage: cgImage)
    if cache.count > 16 { cache.removeAll(keepingCapacity: true) }
    cache[text] = image
    return image
  }
}
