import KettuKit
import SwiftUI

/// Help, under You's About: the documentation, what is new in this app, reporting a problem and
/// starring Kettu. Keyboard shortcuts are left to the iPad, which takes a keyboard.
struct HelpView: View {
  private struct FaqItem: Identifiable {
    let id: Int
    let question: LocalizedStringResource
    let answer: LocalizedStringResource
  }

  private static let faqs: [FaqItem] = [
    FaqItem(
      id: 0,
      question: "How does this iPhone connect to my computer?",
      answer:
        "Over your local network when you're on the same Wi-Fi or VPN, and automatically over an end-to-end encrypted relay when you're away. Sessions, code and keys never leave your devices readable."
    ),
    FaqItem(
      id: 1,
      question: "Why is a computer showing as offline?",
      answer:
        "Tutti needs to stay running on the computer (as the desktop app or background daemon), and the computer needs to stay awake. Turn on Prevent idle sleep under the computer's Remote access settings to keep it reachable."
    ),
    FaqItem(
      id: 2,
      question: "Do I need a Tutti account to use Tutti on iPhone?",
      answer:
        "No. You can pair directly on your local network or through your own self-hosted relay without signing in. A Tutti account adds the official relay, push notifications and E2EE Cloud sync."
    ),
    FaqItem(
      id: 3,
      question: "Why didn't I get a push notification when an agent stopped?",
      answer:
        "Check that iOS notifications are allowed in You › Notifications, that the computer is signed in to your Tutti account, and whether Only while I'm away is hiding alerts while you're active at the computer."
    ),
    FaqItem(
      id: 4,
      question: "Can I add a headless Linux server or SSH host?",
      answer:
        "Yes. Tap Add a computer under Computers and choose Over SSH or install the Tutti daemon on your server, then pair using its QR code or 8-character short code."
    ),
  ]

  @Environment(AppModel.self) private var app
  @Environment(\.openURL) private var openURL
  @State private var expandedFaq: Set<Int> = [0]

  var body: some View {
    let phase = app.star.phase(app)
    Form {
      Section {
        ForEach(Self.faqs) { item in
          let isOpen = expandedFaq.contains(item.id)
          Button {
            withAnimation(.snappy(duration: 0.22)) {
              if isOpen { expandedFaq.remove(item.id) } else { expandedFaq.insert(item.id) }
            }
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.question)
                  .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .multilineTextAlignment(.leading)
                  .frame(maxWidth: .infinity, alignment: .leading)
                Image(icon: isOpen ? .chevronUp : .chevronDown)
                  .font(Typography.icon(13, .semibold))
                  .foregroundStyle(Palette.faint)
              }
              if isOpen {
                Text(item.answer)
                  .font(Typography.scaled(14, relativeTo: .subheadline))
                  .foregroundStyle(Palette.ink2)
                  .lineSpacing(2)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } header: {
        Text("Frequently asked questions")
      }

      Section {
        OutLink(title: Text("Docs"), icon: .book, value: Text(verbatim: "tutti.sparkon.cn"), url: app.account.docsURL)
        NavigationLink(value: AppRoute.you(.whatsNew)) {
          LabeledContent {
            Text(verbatim: AboutView.version)
          } label: {
            Label("What's new", image: .sparkles)
          }
        }
      } header: {
        Text("Documentation")
      }

      Section {
        NavigationLink(value: AppRoute.phoneReport(crash: false)) {
          TwoLineLabel(
            title: Text("Report a problem"),
            note: Text("Logs, crash reports or a computer's diagnostics"),
            icon: .bug)
        }
        Button {
          Task { await app.star.star(app) { openURL($0) } }
        } label: {
          LabeledContent {
            HStack(spacing: 6) {
              switch phase {
              case .idle: Text(verbatim: "KettuAI/Tutti")
              case .starring: ProgressView().controlSize(.small)
              case .starred: Text("Starred")
              }
              if app.star.via(app) == nil && phase == .idle {
                Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
              }
            }
          } label: {
            Label {
              Text("Star Tutti on GitHub").foregroundStyle(Palette.ink)
            } icon: {
              StarGlyph(on: phase == .starred, size: 19)
            }
          }
          .contentShape(Rectangle())
        }
        .disabled(phase != .idle)
      } header: {
        Text("Support")
      } footer: {
        FormFootnoteMark {
          Text(
            "Reports go to the Kettu team with your Kettu account, after you see what is in them. \(app.star.viaText(app))"
          )
        }
      }
    }
    .formPage(Text("Help"))
    .task(id: app.hosts.filter(\.state.isConnected).map(\.id)) { await app.star.refresh(app) }
  }
}

/// This app's release notes, one group per version, newest first and bundled with it; every
/// release on the website at the bottom.
struct WhatsNewView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Form {
      ForEach(WhatsNew.releases, id: \.version) { release in
        Section {
          VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
              HStack(alignment: .firstTextBaseline, spacing: 9) {
                Circle().fill(Palette.faint).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) {
                  $0.height + 3
                }
                Text(note).fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .lineSpacing(2)
          .formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 12, trailing: 14))
        } header: {
          Text(verbatim: release.version)
          Spacer(minLength: 8)
          Group {
            if release.version == AboutView.version {
              Text("\(release.date.formatted(.dateTime.month(.abbreviated).day())) · this version")
            } else {
              Text(release.date.formatted(.dateTime.month(.abbreviated).day()))
            }
          }
          .fontWeight(.regular)
        }
      }
      Section {
        OutLink(
          title: Text("Every release"), icon: .list, value: Text(verbatim: "tutti.sparkon.cn"),
          url: app.account.changelogURL)
      }
    }
    .formPage(Text("What's new"))
  }
}

/// The notes of the app's releases, newest first.
enum WhatsNew {
  struct Release {
    let version: String
    let date: Date
    let notes: [LocalizedStringResource]
  }

  static let releases: [Release] = [
    Release(
      version: "0.0.10", date: day(2026, 11, 23),
      notes: [
        "A new look on every screen, the same as the desktop's",
        "Requests are answered at the bottom of a session, or right on Home",
        "You: your account, your computers and this iPhone's settings, behind your picture",
        "The Overview, and pairing with a computer on the same Tutti account",
        "The Marketplace's community listings, and publishing your own",
        "Images, diagrams and formulas in replies",
        "Text size in Appearance, and the desktop's terms in Chinese",
      ]),
    Release(
      version: "0.0.9", date: day(2026, 11, 13),
      notes: [
        "A first launch in steps, from the account to notifications",
        "Pull requests and issues in replies show their state",
        "Artifacts filter by kind, agent and project, and pages open at desktop width",
        "Markdown files read rendered, with their source a tap away",
        "A tab for Routines",
        "Reply text is larger, and coming back to a computer no longer shows a drop",
      ]),
    Release(
      version: "0.0.8", date: day(2026, 11, 12),
      notes: [
        "Each step of connecting to a computer shows on its dot",
        "Home, sessions, settings, artifacts and usage redrawn in a native look",
        "Usage and the Marketplace redesigned",
      ]),
    Release(
      version: "0.0.6", date: day(2026, 11, 11),
      notes: [
        "The session page, the composer and its menus redesigned",
        "A computer's page and the pages under it redesigned",
        "The app icon and the fox back in fox orange",
      ]),
  ]

  private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
  }
}
