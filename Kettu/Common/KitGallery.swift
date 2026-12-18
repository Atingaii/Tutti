#if DEBUG
  import KettuKit
  import SwiftUI

  /// Every shared part on one page, laid out like the hi-fi's Design language frame, to compare
  /// with it in light and dark. Debug builds only: launch with `-KettuGallery YES`.
  struct KitGallery: View {
    @State private var on = true
    @State private var off = false
    @State private var segment = 0
    @State private var glassSegment = 0
    @State private var chip = 0
    @State private var search = ""

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: "DESIGN LANGUAGE")
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            .tracking(1)
            .foregroundStyle(Palette.fox)
          Text(verbatim: "The kit's parts").font(Typography.pageTitle).padding(.top, 6)
          colors
          type
          icons
          agentMarks
          marks
          controls
          glass
          lists
          overlays
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
      }
      .background(Palette.desk.ignoresSafeArea())
      .foregroundStyle(Palette.ink, Palette.ink2, Palette.ink3)
      .tint(Palette.control)
      .toggleStyle(.soft)
    }

    private func heading(_ text: String) -> some View {
      Text(verbatim: text).font(Typography.scaled(20, .semibold, relativeTo: .title3)).padding(.top, 32).padding(
        .bottom, 12)
    }

    // MARK: Colors

    private var colors: some View {
      let swatches: [(String, Color)] = [
        ("app", Palette.app), ("desk", Palette.desk), ("subtle", Palette.subtle), ("ink", Palette.ink),
        ("ink2", Palette.ink2), ("faint", Palette.faint), ("inkFill", Palette.inkFill), ("control", Palette.control),
        ("fox", Palette.fox), ("ok", Palette.ok), ("limitWarn", Palette.limitWarn),
        ("dangerStrong", Palette.dangerStrong),
        ("violet", Palette.violet), ("ghMerged", Palette.ghMerged), ("ghOpen", Palette.ghOpen),
        ("ghClosed", Palette.ghClosed), ("primaryBg", Palette.primaryBg), ("attTint", Palette.attTint),
        ("successTint", Palette.successTint), ("warningTint", Palette.warningTint), ("dangerTint", Palette.dangerTint),
      ]
      return VStack(alignment: .leading, spacing: 0) {
        heading("Colors")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4), spacing: 12)
        {
          ForEach(swatches, id: \.0) { name, color in
            VStack(alignment: .leading, spacing: 4) {
              RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color)
                .overlay(
                  RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
                )
                .frame(height: 40)
              Text(verbatim: name).font(Typography.pill).foregroundStyle(Palette.ink3).lineLimit(1)
            }
          }
        }
      }
    }

    // MARK: Type

    private var type: some View {
      VStack(alignment: .leading, spacing: 10) {
        heading("Type")
        Text(verbatim: "What are we building, Amigoer?").font(Typography.prose(28, relativeTo: .title))
        Text(verbatim: "2 need you").font(Typography.pageTitle)
        Text(verbatim: "Good morning, Amigoer").font(Typography.hello)
        Text(verbatim: "JSON flag for habits report").font(Typography.navTitle)
        Text(verbatim: "The report command now takes --json.").font(Typography.body)
        Text(verbatim: "habit-tracker · feat/report-json · MacBook Pro").font(Typography.facts).foregroundStyle(
          Palette.ink3)
        Text(verbatim: "Running  2").font(Typography.section).foregroundStyle(Palette.ink3)
        Text(verbatim: "pnpm test --filter report").font(Typography.mono(15, relativeTo: .body))
      }
    }

    // MARK: Icons

    private var icons: some View {
      VStack(alignment: .leading, spacing: 0) {
        heading("Icons")
        let first: [ImageResource] = [
          .sessions, .artifacts, .routines, .usage, .board, .marketplace, .newSession, .settings, .terminal, .fileEdit,
          .branch, .pr, .sideChat, .flowchart, .shield, .speed,
        ]
        HStack(spacing: 0) {
          ForEach(Array(first.enumerated()), id: \.offset) { _, icon in
            Image(icon: icon).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(maxWidth: .infinity)
          }
        }
        .padding(.vertical, 12)
        .kitCard(padding: nil)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 14) {
          ForEach(KitGalleryIcons.all, id: \.0) { name, icon in
            VStack(spacing: 4) {
              Image(icon: icon).font(Typography.icon(22)).foregroundStyle(Palette.ink)
              Text(verbatim: name).font(.system(size: 9)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
          }
        }
        .padding(.top, 16)
        HStack(spacing: 12) {
          Label {
            Text(verbatim: "Text 13")
          } icon: {
            Image(icon: .folder)
          }.font(.footnote)
          Label {
            Text(verbatim: "Body 16")
          } icon: {
            Image(icon: .branch)
          }.font(.callout)
          Label {
            Text(verbatim: "Title 28")
          } icon: {
            Image(icon: .pr)
          }.font(.title)
        }
        .padding(.top, 16)
      }
    }

    // MARK: Agent marks

    /// Every harness's mark in full color and in one color.
    private var agentMarks: some View {
      VStack(alignment: .leading, spacing: 0) {
        heading("Agent marks")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 14) {
          ForEach(MarkArt.harnesses, id: \.self) { harness in
            VStack(spacing: 5) {
              HStack(spacing: 6) {
                AgentMark(harness, size: 22)
                AgentMark(harness, size: 22, mono: true).foregroundStyle(Palette.ink2)
              }
              Text(verbatim: harness).font(.system(size: 9)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
          }
        }
        .padding(.vertical, 14)
        .kitCard(padding: nil)
      }
    }

    // MARK: Status marks

    private var marks: some View {
      VStack(alignment: .leading, spacing: 0) {
        heading("Status marks")
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
          GridRow {
            DotMatrix(size: 14)
            Text(verbatim: "Running turn")
            WaitDot()
            Text(verbatim: "Waiting for you")
          }
          GridRow {
            HStack(spacing: 4) {
              PlanProgressRing(done: 2, total: 5)
              Text(verbatim: "3/5").font(Typography.facts).foregroundStyle(Palette.ink3)
            }
            Text(verbatim: "Plan progress")
            TaskRing(states: [.done, .done, .running, .needsYou, .notReached, .error], size: 20, line: 2.6)
            Text(verbatim: "Workflow task")
          }
          GridRow {
            HStack(spacing: 4) {
              LimitRing(percent: 34)
              LimitRing(percent: 72)
              LimitRing(percent: 93)
            }
            Text(verbatim: "Limit 70 / 90")
            HStack(spacing: 4) {
              ContextPie(share: 0.32)
              ContextPie(share: 0.6)
              ContextPie(share: 0.85)
              ContextPie(share: 0.97)
            }
            Text(verbatim: "Context")
          }
          GridRow {
            DoneCheck()
            Text(verbatim: "Done")
            CountBadge(count: 2)
            Text(verbatim: "Waiting count")
          }
          GridRow {
            HStack(spacing: 6) {
              ConnectionMark(signal: .online, size: 8)
              ConnectionMark(signal: .connecting, size: 8)
              ConnectionMark(signal: .reconnecting, size: 8)
              ConnectionMark(signal: .failed, size: 8)
              ConnectionMark(signal: .offline, size: 8)
            }
            Text(verbatim: "Connection")
            UnreadDot()
            Text(verbatim: "Unread")
          }
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        PlanRings(windows: Self.sampleWindows).padding(.top, 14)
      }
    }

    /// Two windows read from JSON, since a window has no public initializer.
    private static var sampleWindows: [CardWindow] {
      let json = Data(
        (#"[{"window":"seven_day","label":"Weekly","usedPercent":72,"state":"ok","observedAt":0},"#
          + #"{"window":"five_hour","label":"5-hour","usedPercent":34,"state":"ok","observedAt":0}]"#).utf8)
      let limits = (try? JSONDecoder().decode([PlanLimit].self, from: json)) ?? []
      return limits.cardWindows(now: 0)
    }

    // MARK: Controls

    private var controls: some View {
      VStack(alignment: .leading, spacing: 12) {
        heading("Controls")
        FlowRow {
          Button {
          } label: {
            Text(verbatim: "Allow once")
          }.buttonStyle(.primary)
          Button {
          } label: {
            Text(verbatim: "Always allow")
          }.buttonStyle(.secondary)
          Button {
          } label: {
            Text(verbatim: "Delete")
          }.buttonStyle(.danger)
          Button {
          } label: {
            Text(verbatim: "Continue")
          }.buttonStyle(.ink())
          Button {
          } label: {
            Text(verbatim: "Skip")
          }.buttonStyle(.ghost())
          Toggle(isOn: $on) { EmptyView() }.labelsHidden()
          Toggle(isOn: $off) { EmptyView() }.labelsHidden()
          Pill("Done", tone: .ok)
          Pill("Needs you", tone: .fox)
          Pill("Your step", tone: .warn)
          Pill("Failed", tone: .bad)
          Pill("Auto", tone: .violet)
          Pill("Merged", tone: .merged)
          Pill("Draft", outline: true)
          KindTag("Skill")
        }
        .padding(14)
        .kitCard(padding: nil)
        FlowRow {
          Button {
          } label: {
            Label {
              Text(verbatim: "Deny")
            } icon: {
              Image(icon: .close).foregroundStyle(Palette.dangerStrong)
            }
          }
          .buttonStyle(.secondary(.large))
          Button {
          } label: {
            Label {
              Text(verbatim: "Allow once")
            } icon: {
              Image(icon: .check)
            }
          }
          .buttonStyle(.primary(.large))
          Button {
          } label: {
            Label {
              Text(verbatim: "Retry")
            } icon: {
              Image(icon: .refresh)
            }
          }
          .buttonStyle(.quiet(.small, pill: true))
          DangerStop {}
          ActionPill(title: Text(verbatim: "Run again"), icon: .refresh) {}
        }
        .padding(14)
        .kitCard(padding: nil)
        Segmented(selection: $segment, options: [0, 1, 2]) { Text(verbatim: ["Low", "Medium", "High"][$0]) }
        HStack(spacing: 8) {
          ForEach(0..<3) { index in
            FilterChip(title: Text(verbatim: ["All", "Documents", "Slides"][index]), on: chip == index) { chip = index }
          }
        }
        HStack(spacing: 8) {
          Tile(icon: .terminal)
          Tile(icon: .check, tone: .ok)
          Tile(icon: .alert, tone: .fox)
          Tile(icon: .plan, tone: .blue, size: .small)
          Tile(icon: .auto, tone: .violet, size: .small)
          Tile(icon: .folder, size: .tiny, white: true)
        }
        Banner(tone: .warn, icon: .alert) { Text(verbatim: "Claude Code is at 92% of its week.") }
        SearchField(prompt: Text(verbatim: "Search"), text: $search)
      }
    }

    // MARK: Glass

    private var glass: some View {
      VStack(alignment: .leading, spacing: 12) {
        heading("On glass")
        HStack(spacing: 10) {
          Segmented(selection: $glassSegment, options: [0, 1, 2], glass: true) {
            Text(verbatim: ["Inbox", "Flow", "Timeline"][$0])
          }
          GlassButton(.search, label: "Search") {}
          GlassButton(.more, label: "More") {}
        }
        HStack(spacing: 10) {
          AccountAvatar(name: "Amigoer")
          GlassButton(prominent: true, action: {}) { Text(verbatim: "Create").padding(.horizontal, 16) }
        }
      }
      .padding(14)
      .background(
        LinearGradient(
          colors: [Palette.fox.opacity(0.25), Palette.control.opacity(0.2)], startPoint: .leading, endPoint: .trailing),
        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Lists and groups

    private var lists: some View {
      VStack(alignment: .leading, spacing: 0) {
        heading("Rows and groups")
        VStack(alignment: .leading, spacing: 0) {
          SectionTitle("Running", count: 2)
          Row(
            title: Text(verbatim: "Weekly habit grid view"), time: Text(verbatim: "4 min"),
            detail: Text(verbatim: "habits-web · feat/grid")
          ) {
            Bubble { AgentMark("codex", size: 18) }
          }
          Row(
            title: Text(verbatim: "JSON flag for habits report"), time: Text(verbatim: "9:38"), unread: true,
            detail: Text(verbatim: "habit-tracker · feat/report-json")
          ) {
            Bubble { AgentMark("claude-code", size: 18) }
          }
        }
        .padding(.bottom, 8)
        .background(Palette.app, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        VStack(spacing: 0) {
          formRow(.bell, "Notifications", "On")
          Divider().padding(.leading, 46)
          formRow(.face, "Face ID", "Off")
          Divider().padding(.leading, 46)
          HStack(spacing: 12) {
            Image(icon: .appearance).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
            Text(verbatim: "Hide tool calls")
            Spacer()
            Toggle(isOn: $on) { EmptyView() }.labelsHidden()
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 50)
        }
        .kitCard(padding: nil)
        .padding(.top, 16)
        AnswerDock {
          HStack(spacing: 8) {
            AgentMark("claude-code", size: 16)
            Text(verbatim: "Wants to run a command")
          }
        } content: {
          Text(verbatim: "pnpm test streak --watch=false")
            .font(Typography.mono(14, relativeTo: .callout))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        } actions: {
          DockActions {
            Button {
            } label: {
              Label {
                Text(verbatim: "Allow once")
              } icon: {
                Image(icon: .check)
              }
            }.buttonStyle(.dock(.primary))
          } others: {
            Button {
            } label: {
              Label {
                Text(verbatim: "Deny")
              } icon: {
                Image(icon: .close)
              }
            }.buttonStyle(.dock(.secondary))
            Button {
            } label: {
              Label {
                Text(verbatim: "Always allow")
              } icon: {
                Image(icon: .checkDouble)
              }
            }
            .buttonStyle(.dock(.secondary))
          }
        }
        .padding(.horizontal, -8)
        .padding(.top, 16)
      }
    }

    private func formRow(_ icon: ImageResource, _ title: String, _ value: String) -> some View {
      HStack(spacing: 12) {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
        Text(verbatim: title)
        Spacer()
        Text(verbatim: value).foregroundStyle(Palette.ink2)
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 50)
    }

    // MARK: Menus, sheets and toasts

    private var overlays: some View {
      VStack(alignment: .leading, spacing: 16) {
        heading("Menus, sheets and toasts")
        MenuCard {
          MenuRow(title: Text(verbatim: "All computers"), on: true) { Image(icon: .layers) }
          MenuRow(title: Text(verbatim: "MacBook Pro")) {
            HostIcon(HostInfo(id: "m", name: "m", kind: .laptop, system: "macos"), size: 18)
          }
          MenuRule()
          MenuRow(title: Text(verbatim: "Manage computers…")) { Image(icon: .computer) }
          MenuFoot(text: Text(verbatim: "3 computers"))
        }
        .frame(width: 280)
        VStack(spacing: 0) {
          SheetHeader(title: Text(verbatim: "Model"), note: Text(verbatim: "Claude Code · Max 5x")) {
            RoundIcon(icon: .close)
          }
          Text(verbatim: "Sheet content").foregroundStyle(Palette.ink3).frame(maxWidth: .infinity, minHeight: 60)
          SheetFooter(line: true) {
            Button {
            } label: {
              Text(verbatim: "Cancel")
            }.buttonStyle(.secondary(.large, fill: true))
            Button {
            } label: {
              Text(verbatim: "Done")
            }.buttonStyle(.primary(.large, fill: true))
          }
        }
        .kitCard(padding: nil, radius: 28)
        ToastPill(text: Text(verbatim: "Archived “Fix midnight streak reset”"), actionTitle: Text(verbatim: "Undo")) {}
          .padding(.horizontal, -24)
      }
    }
  }

  /// Wraps its children onto as many lines as they need.
  private struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
      return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      let rows = arrange(width: bounds.width, subviews: subviews)
      for (index, point) in rows.points.enumerated() {
        subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
      }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
      var points: [CGPoint] = []
      var x: CGFloat = 0
      var y: CGFloat = 0
      var line: CGFloat = 0
      var widest: CGFloat = 0
      for subview in subviews {
        let size = subview.sizeThatFits(.unspecified)
        if x > 0 && x + size.width > width {
          x = 0
          y += line + spacing
          line = 0
        }
        points.append(CGPoint(x: x, y: y + 0))
        x += size.width + spacing
        line = max(line, size.height)
        widest = max(widest, x)
      }
      return (points, widest, y + line)
    }
  }
#endif
