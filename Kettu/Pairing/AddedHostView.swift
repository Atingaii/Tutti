import KettuKit
import SwiftUI
import UserNotifications

/// The page after a host adds this device: which host it is, from its welcome, this device's name
/// there, editable in place, and what it notifies about. Then, the first time, why notifications
/// are worth turning on, before iOS asks. In the onboarding it is a step of its own, which leaves
/// notifications to the onboarding's last step; in Local there are none.
struct AddedHostView: View {
  let host: HostModel
  var onboarding: OnboardingWay?
  let done: () -> Void
  @Environment(AppModel.self) private var app
  @State private var asking = false

  var body: some View {
    NavigationStack {
      AddedHostPage(host: host, onboarding: onboarding) {
        if onboarding == nil && !app.localMode && NotificationsModel.shared.authorization == .notDetermined {
          asking = true
        } else {
          done()
        }
      }
      .navigationDestination(isPresented: $asking) {
        NotificationsAskView(host: host, done: done)
      }
    }
    .task { await NotificationsModel.shared.refreshAuthorization() }
  }
}

private struct AddedHostPage: View {
  let host: HostModel
  let onboarding: OnboardingWay?
  let next: () -> Void
  @Environment(AppModel.self) private var app
  @State private var name: String
  @State private var failure: String?
  @FocusState private var editing: Bool

  init(host: HostModel, onboarding: OnboardingWay?, next: @escaping () -> Void) {
    self.host = host
    self.onboarding = onboarding
    self.next = next
    _name = State(initialValue: host.deviceName ?? "")
  }

  var body: some View {
    Group {
      if let onboarding { step(onboarding) } else { page }
    }
    .scrollDismissesKeyboard(.interactively)
    .toolbar(.hidden, for: .navigationBar)
    .onChange(of: editing) { if !editing { save() } }
    .alert(
      "Couldn't rename this device", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  /// The onboarding's step: the fox looking up at the computer, and this device's name on it.
  private func step(_ way: OnboardingWay) -> some View {
    GeometryReader { proxy in
      // While the name is edited the stage gives way, so the field stays above the keyboard, whose
      // height the bottom inset then holds.
      let full = onboardingStageHeight(330, in: proxy)
      let stage = editing ? (full * 0.4).rounded() : full
      ZStack(alignment: .top) {
        OnboardingInk.page
        OnboardingStage(design: 330) { AddedPicture(info: host.info) }
          .frame(height: stage)
          .frame(maxWidth: .infinity)
          .clipped()
        OnboardingContent(title: Text("\(host.info.name) is added"), lead: Text(verbatim: detail)) {
          VStack(alignment: .leading, spacing: 6) {
            Text("This \(UIDevice.current.model)'s name on \(host.info.name)")
              .font(.subheadline)
              .foregroundStyle(.secondary)
            HStack(spacing: 10) {
              Image(icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
                .font(Typography.icon(15))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
              nameField
              Image(icon: .edit).font(Typography.icon(14)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(OnboardingInk.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(OnboardingInk.edge, lineWidth: 0.5))
            if way == .local && !editing && !app.star.starred(app) {
              StarBlock().padding(.top, 12)
            }
            Text(
              "One-way connection: this \(UIDevice.current.model) can access \(host.info.name), not the other way around."
            )
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
          }
          .padding(.top, 22)
          .task { await app.star.refresh(app) }
        } actions: {
          Button(way == .local ? "Start using Tutti" : "Done") {
            save()
            next()
          }
          .buttonStyle(.primary(.large, fill: true))
        }
        .padding(.top, stage)
        .padding(.leading, proxy.safeAreaInsets.leading)
        .padding(.trailing, proxy.safeAreaInsets.trailing)
        .padding(.bottom, editing ? 0 : proxy.safeAreaInsets.bottom)
      }
      .ignoresSafeArea(.container)
      .animation(.easeInOut(duration: 0.3), value: editing)
    }
  }

  private var nameField: some View {
    TextField("Name", text: $name)
      .fontWeight(.medium)
      .focused($editing)
      .submitLabel(.done)
      .onSubmit(save)
  }

  private var page: some View {
    StartPage {
      VStack(alignment: .leading, spacing: 0) {
        StartCenterHead(title: Text("\(host.info.name) is added"), detail: Text(verbatim: detail)) {
          Bubble(size: 56) {
            HostIcon(host.info, size: 28).foregroundStyle(Palette.ink)
          }
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .check)
              .font(Typography.icon(13))
              .foregroundStyle(.white)
              .frame(width: Typography.iconSpace(20), height: Typography.iconSpace(20))
              .background(Palette.ok, in: Circle())
              .overlay(Circle().stroke(Palette.app, lineWidth: 2))
              .offset(x: 3, y: 3)
          }
        }
        .padding(.top, 44)

        Banner(tone: .blue, icon: .shieldCheck) {
          Text(
            "\(Text("One-way connection:").fontWeight(.semibold)) This \(UIDevice.current.model) can access \(host.info.name). \(host.info.name) does not gain access to this \(UIDevice.current.model)."
          )
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)

        SectionTitle(text: Text("This \(UIDevice.current.model) on \(host.info.name)"), count: nil) { EmptyView() }
        HStack(spacing: 12) {
          Bubble {
            Image(icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
              .font(Typography.icon(13))
              .foregroundStyle(.secondary)
          }
          .accessibilityHidden(true)
          nameField
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)

        if !app.localMode && HostNotificationChoices.offered(by: host) {
          SectionTitle("Notify me about")
          HostNotificationChoices(host: host)
          Text("Change these any time in the computer's page.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 10)
        }
      }
    } actions: {
      Button("Done") {
        save()
        next()
      }
      .buttonStyle(.primary(.large, fill: true))
    }
  }

  /// Renames this device on the host when the name changed; the host's answer is the name shown.
  private func save() {
    guard let cleaned = normalizedDeviceName(name), cleaned != host.deviceName else { return }
    Task {
      do {
        try await host.rename(cleaned)
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// "macOS 26.1 · Tutti 0.3.0 · direct" or "Official relay · Shanghai" (never raw official hostnames).
  private var detail: String {
    var parts: [String] = []
    if let system = host.info.system { parts.append(system) }
    if let version = host.info.version { parts.append("Kettu \(version)") }
    let main = app.account.services.relay
    switch host.reach {
    case .relay(let origin, _, _, true):
      parts.append(String(localized: "Own relay · \(OwnRelay.name(origin))"))
    case .relay(let origin, let region, let regionNames, false):
      if let label = app.account.regionStatus.regionLabel(
        origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
      {
        parts.append(String(localized: "Official relay · \(label)"))
      } else {
        parts.append(String(localized: "Official relay"))
      }
    case .direct: parts.append(String(localized: "Local network"))
    case .missed, nil: break
    }
    return parts.joined(separator: " · ")
  }
}

/// Asked once, right after the first computer is added: what a notification will look like, then
/// the iOS prompt. Not now still finishes adding the computer.
private struct NotificationsAskView: View {
  let host: HostModel
  let done: () -> Void
  @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 13

  var body: some View {
    StartPage {
      VStack(alignment: .leading, spacing: 0) {
        StartHead(
          title: Text("Know when you're needed"),
          detail: Text(
            "\(host.info.name) will tell this \(UIDevice.current.model) when an agent waits for your answer, finishes, or fails. Details stay end-to-end encrypted."
          )
        )
        .padding(.top, 44)
        preview
          .hairlineCard(radius: 18)
          .padding(.horizontal, 20)
          .padding(.top, 24)
          .accessibilityHidden(true)
      }
    } actions: {
      Button("Turn on notifications") {
        Task {
          await NotificationsModel.shared.requestAuthorization()
          done()
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      Button("Not now", action: done).buttonStyle(.secondary(.large, fill: true))
    }
    .toolbar(.hidden, for: .navigationBar)
  }

  /// A request as it will arrive, from this computer's latest session.
  private var preview: some View {
    let session = host.visibleSessions.max { $0.updatedAt < $1.updatedAt }
    return HStack(alignment: .top, spacing: 10) {
      AppIconChoice.current.preview
        .resizable()
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      VStack(alignment: .leading, spacing: 1) {
        HStack {
          Text(verbatim: "Kettu · \(host.info.name)").font(.system(size: size + 0.5, weight: .semibold))
          Spacer()
          Text("now").font(.system(size: size - 1)).foregroundStyle(.secondary)
        }
        Text(
          "\(session?.title ?? String(localized: "A session")) wants to run \(Text(verbatim: "npm test").font(Typography.code).foregroundStyle(Palette.codeInline))"
        )
        .font(.system(size: size))
        .foregroundStyle(.secondary)
        .lineLimit(2)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
  }
}

/// Renames this device on a host; the host's answer is the name shown everywhere.
struct DeviceNameView: View {
  let host: HostModel
  @State private var name: String
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  init(host: HostModel) {
    self.host = host
    _name = State(initialValue: host.deviceName ?? "")
  }

  private var canSave: Bool {
    guard let cleaned = normalizedDeviceName(name) else { return false }
    return cleaned != host.deviceName && !saving
  }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit { if canSave { save() } }
      } footer: {
        FormFootnoteMark {
          Text("\(host.info.name) shows this name in its device list.")
        }
      }
    }
    .formPage(Text("This \(UIDevice.current.model)'s name"))
    .toolbar(.visible, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(!canSave)
      }
    }
    .onAppear { focused = true }
    .alert(
      "Couldn't rename this device", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  private func save() {
    saving = true
    Task {
      defer { saving = false }
      do {
        try await host.rename(name)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
