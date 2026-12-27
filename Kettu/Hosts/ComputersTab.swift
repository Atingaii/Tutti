import KettuKit
import SwiftUI

/// Which computer the Computers tab shows, kept across launches: a host's id, or every one.
enum ComputerChoice {
  static let key = "computersTab.chosen"
  static let all = "all"

  /// The computer to show; nil for All. The first one until something was chosen.
  static func host(_ choice: String, in hosts: [HostModel]) -> HostModel? {
    if hosts.count == 1 { return hosts.first }
    if choice == all { return nil }
    return hosts.first { $0.id == choice } ?? hosts.first
  }
}

/// The Computers tab: a chip per computer with the chosen one's page right under them, and All,
/// which lists every computer. A single computer needs no chips: the page carries its name.
struct ComputersTab: View {
  @Environment(AppModel.self) private var app
  @AppStorage(ComputerChoice.key) private var choice = ""
  @State private var discovery = ComputerDiscovery()
  @State private var asking: ComputerAsk?

  var body: some View {
    let hosts = app.hosts
    let chosen = ComputerChoice.host(choice, in: hosts)
    Form {
      Section {
        TabTitle(title(only: hosts.count == 1 ? chosen : nil)) {
          Button {
            app.open(.addComputer)
          } label: {
            TitlePill(Text("Add"), icon: .plus)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Add a computer")
        }
        .padding(.horizontal, -16)
        // The form starts its first section a little lower than the other tabs' pages.
        .padding(.top, -10)
        .formBareRow()
        if hosts.count > 1 {
          ComputerChips(
            hosts: hosts, chosen: chosen?.id, asking: $asking,
            choose: { id in choice = id ?? ComputerChoice.all },
            reorder: { source, target in
              withAnimation(.snappy(duration: 0.2)) { app.moveHost(source, to: target) }
            }
          )
          .padding(.horizontal, -16)
          .padding(.top, 4)
          // The list of computers starts a card of its own, with a gap over it already.
          .padding(.bottom, chosen == nil ? -10 : 12)
          .formBareRow()
        }
        if let issue = app.knownHostsIssue {
          KnownHostsNotice(issue: issue).padding(.top, 4).padding(.bottom, 12).formBareRow()
        }
        if !app.pairingRequests.dismissedCards.isEmpty {
          PendingPairingBanner().padding(.bottom, 12).formBareRow()
        }
        if let chosen { ComputerStatusRows(host: chosen, asking: $asking) }
      }
      if let chosen {
        ComputerSections(host: chosen, asking: $asking)
      } else {
        AllComputersSections(discovery: discovery, asking: $asking) { choice = $0 }
      }
    }
    .deskForm()
    .contentMargins(.top, 0, for: .scrollContent)
    .refreshable {
      if let chosen {
        chosen.admin.read()
        await chosen.refreshRemoteDesktopStatus()
      } else {
        await discovery.read(app)
      }
    }
    .tabTopBar()
    .computerAsks($asking)
    .pairsComputers(discovery)
  }

  private func title(only host: HostModel?) -> Text {
    guard let host else { return Text("Computers") }
    return Text("\(Text(Image(host: host.info, size: 24)).baselineOffset(-2)) \(Text(verbatim: host.displayName))")
  }
}

/// The computers as chips in one row that scrolls: All, then each with its system's mark and state.
struct ComputerChips: View {
  let hosts: [HostModel]
  /// Nil while All is chosen.
  let chosen: String?
  @Binding var asking: ComputerAsk?
  let choose: (String?) -> Void
  let reorder: (String, String) -> Void
  @Environment(AppModel.self) private var app
  @State private var draggingHost: String?

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          Button {
            choose(nil)
          } label: {
            ComputerChip(on: chosen == nil) {
              Image(icon: .grid).font(Typography.icon(16))
              Text("All")
            }
          }
          .id("all")
          .accessibilityAddTraits(chosen == nil ? .isSelected : [])
          ForEach(hosts) { host in
            let on = host.id == chosen
            let signal = host.signal
            let away = signal == .offline || signal == .failed
            ComputerChip(on: on, away: away) {
              HostIcon(host.info, size: 17, relativeTo: .subheadline)
              Text(verbatim: host.displayName)
              if on || !away { ConnectionMark(signal: signal, size: 7) }
            }
            .opacity(draggingHost == host.id ? 0.5 : 1)
            .overlay {
              DirectDragReorder(
                scope: "computers.chips",
                id: host.id,
                enabled: hosts.count > 1,
                cornerRadius: 14,
                onDragging: { active in
                  withAnimation(.snappy(duration: 0.2)) {
                    if active {
                      draggingHost = host.id
                    } else if draggingHost == host.id {
                      draggingHost = nil
                    }
                  }
                },
                onTap: { choose(host.id) },
                contextMenu: { chipMenu(host) }
              ) { source in
                reorder(source, host.id)
              }
            }
            .id(host.id)
            .accessibilityElement(children: .combine)
            .accessibilityValue(away ? Text("Offline") : Text("Online"))
            .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction { choose(host.id) }
            .accessibilityActions {
              if let index = hosts.firstIndex(where: { $0.id == host.id }) {
                if index > 0 {
                  Button("Move left") { reorder(host.id, hosts[index - 1].id) }
                }
                if index < hosts.count - 1 {
                  Button("Move right") { reorder(host.id, hosts[index + 1].id) }
                }
              }
            }
          }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled()
      .contentMargins(.horizontal, 16, for: .scrollContent)
      .onChange(of: chosen, initial: true) { old, new in
        guard let new else { return }
        if old == new { proxy.scrollTo(new) } else { withAnimation(.snappy) { proxy.scrollTo(new, anchor: .center) } }
      }
    }
  }

  private func chipMenu(_ host: HostModel) -> UIMenu {
    let actions = host.wholeActions(app: app, ask: { asking = $0 }).map { action in
      UIAction(
        title: action.name,
        image: UIImage(resource: action.icon),
        attributes: action.danger ? .destructive : []
      ) { _ in action.run() }
    }
    return UIMenu(children: actions)
  }
}

/// One chip's look: white with the card's ring, and the blue ring once chosen.
private struct ComputerChip<Content: View>: View {
  let on: Bool
  var away = false
  @ViewBuilder let content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    HStack(spacing: 8) { content }
      .font(Typography.scaled(15, on ? .semibold : .medium, relativeTo: .subheadline))
      .lineLimit(1)
      .foregroundStyle(on ? Palette.ink : away ? Palette.faint : Palette.ink2)
      .padding(.leading, 11)
      .padding(.trailing, 13)
      .frame(minHeight: 44)
      .contentShape(shape)
      .raised(.card, in: shape)
      .overlay { if on { shape.strokeBorder(Palette.control, lineWidth: 1.5) } }
  }
}
