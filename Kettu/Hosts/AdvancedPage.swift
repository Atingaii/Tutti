import KettuKit
import SwiftUI

/// The rest of a computer's settings: its proxy, finding out what went wrong there, what it
/// publishes and hands its agents, and its name and place on this device.
struct AdvancedPage: View {
  let host: HostModel
  @State private var asking: ComputerAsk?
  @State private var failure: String?
  @State private var notice: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        Section {
          NavigationLink {
            ProxyPage(host: host, proxy: settings.proxy)
          } label: {
            LabeledContent {
              Text(verbatim: proxyValue(settings.proxy)).lineLimit(1)
            } label: {
              Label("Proxy", image: .globe)
            }
          }
        } header: {
          Text("Network")
        }
        HostDiagnosticsSections(
          host: host,
          settings: settings,
          onNotice: { message in
            withAnimation { notice = message }
          },
          onFailure: { failure = $0 }
        )
        Section {
          NavigationLink {
            SharingSettingsPage(host: host)
          } label: {
            LabeledContent {
              if let sharing { Text(verbatim: sharing).lineLimit(1) }
            } label: {
              Label("Sharing", image: .share)
            }
          }
          kettuTools(settings)
        } header: {
          Text("Tutti on this computer")
        }
        Section {
          Button {
            asking = ComputerAsk(host: host, kind: .rename)
          } label: {
            ChevronRow {
              Label("Name", image: .rename).foregroundStyle(Palette.ink)
              Spacer()
              Text(verbatim: admin.remote?.hostName ?? host.info.name).foregroundStyle(Palette.ink2).lineLimit(1)
            }
          }
          Button(role: .destructive) {
            asking = ComputerAsk(host: host, kind: .remove)
          } label: {
            Label("Remove from this \(UIDevice.current.model)…", image: .unlink)
          }
          .labelStyle(DangerLabelStyle())
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Advanced"), computer: host)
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
    .animation(.snappy, value: notice)
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .computerAsks($asking)
    .failureAlert($failure)
  }

  private func kettuTools(_ settings: HostSettings) -> some View {
    let agents = host.setUpAgents.map(\.id)
    let off = settings.mcp.kettu.off
    return Toggle(
      isOn: Binding(
        get: { !agents.allSatisfy(off.contains) || agents.isEmpty },
        set: { on in
          Task {
            do { try await admin.update(HostSettingsPatch().kettuServerOff(on ? [] : agents)) } catch {
              failure = error.localizedDescription
            }
          }
        })
    ) {
      TwoLineLabel(
        title: Text("Tutti tools"), note: Text("Plans, artifacts and sessions for agents"), icon: .plug)
    }
  }

  private var sharing: String? {
    if admin.details?.sharing == false { return String(localized: "Not on \(host.displayName)") }
    return admin.sharing?.auto.map { $0.enabled ? String(localized: "On") : String(localized: "Off") }
  }

  private func proxyValue(_ proxy: HostSettings.Proxy) -> String {
    switch proxy {
    case .environment: String(localized: "None")
    case .custom(let url, _): url
    }
  }
}
