import KettuKit
import SwiftUI

/// Three-step Publish bottom sheet (`1 Choose › 2 Check › 3 Done`):
/// Choose an item or folder on the computer, review its checks and visibility, then publish.
struct MarketPublishFlowSheet: View {
  enum Step: Int { case choose = 1, check = 2, done = 3 }

  let model: MarketplaceModel
  let initialPath: String?
  let initialDraftId: String?

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var step: Step
  @State private var selectedPath: String?
  @State private var draftId: String?
  @State private var showingFolderBrowser = false

  @State private var plan: PublishPlan?
  @State private var checkError: String?
  @State private var checking = false

  @State private var visibility: ListingVisibility = .everyone
  @State private var notes = ""
  @State private var handle = ""
  @State private var publishing = false
  @State private var publishError: String?
  @State private var publishOutcome: DoneOutcome?

  private struct DoneOutcome {
    let name: String
    let version: String
    let held: Bool
  }

  private struct Candidate: Identifiable {
    let id: String
    let title: String
    let kind: String
    let path: String
    let slug: String
  }

  init(model: MarketplaceModel, initialPath: String? = nil, draftId: String? = nil) {
    self.model = model
    self.initialPath = initialPath
    self.initialDraftId = draftId
    _step = State(initialValue: initialPath == nil ? .choose : .check)
    _selectedPath = State(initialValue: initialPath)
    _draftId = State(initialValue: draftId)
  }

  private var host: HostModel { model.host }

  var body: some View {
    NavigationStack {
      Group {
        switch step {
        case .choose:
          chooseStep
        case .check:
          checkStep
        case .done:
          doneStep
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          SheetCloseButton()
        }
        ToolbarItem(placement: .principal) {
          stepHeader.modifier(TitleGround(color: Palette.desk))
        }
      }
      .sheet(isPresented: $showingFolderBrowser) {
        HostFolderBrowser(
          host: host,
          action: "Check",
          verb: "Checks",
          note: Text("Choose a folder with plugin.json, SKILL.md, workflow.yaml, or server.json."),
          mark: { listing in
            let names = Set(listing.entries.map(\.name))
            if names.contains("plugin.json") { return "Plugin" }
            if names.contains("SKILL.md") { return "Skill" }
            if names.contains("workflow.yaml") { return "Workflow" }
            if names.contains("server.json") { return "MCP server" }
            return nil
          },
          choose: { chosenPath in
            showingFolderBrowser = false
            beginCheck(path: chosenPath, draft: nil)
          })
      }
    }
    .task(id: selectedPath) {
      if step == .check, let path = selectedPath {
        await runCheck(path: path)
      }
    }
  }

  private var stepHeader: some View {
    VStack(spacing: 1) {
      Text("Publish")
        .font(Typography.navTitle)
        .foregroundStyle(Palette.ink)
      HStack(spacing: 4) {
        stepLabel(1, "Choose")
        Text(verbatim: "›").foregroundStyle(Palette.faint)
        stepLabel(2, "Check")
        Text(verbatim: "›").foregroundStyle(Palette.faint)
        stepLabel(3, "Done")
      }
      .font(Typography.scaled(11.5, relativeTo: .caption2))
    }
  }

  private func stepLabel(_ number: Int, _ name: LocalizedStringKey) -> some View {
    let active = step.rawValue == number
    let passed = step.rawValue > number
    return Text("\(number) \(Text(name))")
      .fontWeight(active ? .semibold : .regular)
      .foregroundStyle(active ? Palette.control : passed ? Palette.ink2 : Palette.faint)
  }

  // MARK: Step 1 — Choose

  private var chooseStep: some View {
    let candidates = localCandidates()
    return Form {
      if !candidates.isEmpty {
        Section {
          ForEach(candidates) { item in
            Button {
              beginCheck(path: item.path, draft: nil)
            } label: {
              HStack(spacing: 12) {
                MarketTile(art: .community(kind: item.kind, slug: item.slug, name: item.title), size: .discover)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: item.title)
                    .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  Text(verbatim: InstalledList.homeShort(item.path))
                    .font(Typography.mono(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
              }
              .padding(.vertical, 2)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        } header: {
          Text("On \(host.displayName)")
        }
      }

      Section {
        Button {
          showingFolderBrowser = true
        } label: {
          Label("Choose a folder on \(host.displayName)…", image: .folder)
        }
        Button {
          dismiss()
          model.askToPublish(app, prompt: PublishedSections.askPrompt, folder: nil)
        } label: {
          Label("Ask an agent to publish", image: .chat)
        }
      } header: {
        Text("Other ways")
      } footer: {
        Text(
          "Tutti checks a folder containing SKILL.md, plugin.json, workflow.yaml, or server.json before uploading anything."
        )
      }
    }
    .deskForm()
  }

  private func localCandidates() -> [Candidate] {
    var result: [Candidate] = []
    var seenPaths: Set<String> = []

    // Previously published folders on this computer.
    if let published = model.published {
      for listing in published.mine?.listings ?? [] {
        if let origin = published.origins[listing.id], seenPaths.insert(origin.path).inserted {
          result.append(
            Candidate(
              id: "origin:\(listing.id)", title: listing.name, kind: listing.kind, path: origin.path,
              slug: listing.slug))
        }
      }
    }

    // Local skills installed from disk folders.
    for skill in model.kept?.skills ?? [] where skill.source == "local" {
      if seenPaths.insert(skill.origin).inserted {
        result.append(
          Candidate(
            id: "skill:\(skill.id)", title: MarketText.title(skill.name), kind: "skill", path: skill.origin,
            slug: skill.name))
      }
    }

    // User or agent-created workflows on this computer.
    for entry in WorkflowLibrary.of(host).entries where entry.group == .yours {
      if let file = entry.file {
        let folder = (file as NSString).deletingLastPathComponent
        if seenPaths.insert(folder).inserted {
          result.append(
            Candidate(
              id: "wf:\(entry.id)", title: entry.shownName, kind: "workflow", path: folder, slug: entry.id))
        }
      }
    }

    return result
  }

  // MARK: Step 2 — Check

  private var checkStep: some View {
    Form {
      if checking {
        Section {
          HStack(spacing: 12) {
            DotMatrix(phase: .chase, size: 18, tint: Palette.control)
            Text("Checking \(InstalledList.homeShort(selectedPath ?? ""))…")
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
          }
          .padding(.vertical, 14)
        }
      } else if let checkError {
        Section {
          Banner(tone: .bad, icon: .alertCircle) {
            VStack(alignment: .leading, spacing: 4) {
              Text("Couldn't check this folder").fontWeight(.semibold)
              Text(verbatim: checkError)
            }
          }
          .formBareRow()
          Button("Try again") {
            if let path = selectedPath { Task { await runCheck(path: path) } }
          }
        }
      } else if let plan {
        if let ask = plan.ask {
          itemSummarySection(ask)
          descriptionAndNotesSection(ask)
          visibilitySection
          if model.published?.mine?.publisher == nil {
            handleSection(suggested: ask.suggestedPublisher)
          }
          checksSection(ask: ask, problems: plan.problems)
          if let publishError {
            Section {
              Text(verbatim: publishError)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.dangerStrong)
            }
          }
        } else {
          problemsOnlySection(plan.problems)
        }
      }
    }
    .deskForm()
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let plan, let ask = plan.ask {
        checkFooter(ask: ask, hasProblems: !plan.problems.isEmpty)
      }
    }
  }

  private func itemSummarySection(_ ask: MarketPublishEntry) -> some View {
    Section {
      HStack(spacing: 12) {
        MarketTile(art: .community(kind: ask.item.kind, slug: ask.item.slug, name: ask.item.name), size: .discover)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: ask.item.name)
            .font(Typography.scaled(16, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          HStack(spacing: 5) {
            Text(verbatim: kindName(ask.item.kind))
            if let version = ask.version {
              Text(verbatim: "·").foregroundStyle(Palette.faint)
              Text(verbatim: version).monospacedDigit()
            }
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          Text(verbatim: InstalledList.homeShort(selectedPath ?? ask.folder))
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .padding(.vertical, 3)
    }
  }

  private func descriptionAndNotesSection(_ ask: MarketPublishEntry) -> some View {
    Section {
      if !ask.item.description.isEmpty {
        Text(verbatim: ask.item.description)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
      TextField(String(localized: "Release notes (optional)"), text: $notes, axis: .vertical)
        .lineLimit(2...4)
    } header: {
      Text("What it does, in one line")
    }
  }

  private var visibilitySection: some View {
    Section {
      visibilityChoiceRow(
        title: Text("Everyone"),
        subtitle: String(localized: "Public in Discover after a quick review"),
        selected: visibility == .everyone
      ) {
        visibility = .everyone
      }
      visibilityChoiceRow(
        title: Text("Only you"),
        subtitle: String(localized: "Private to computers signed in to your account"),
        selected: visibility == .onlyMe
      ) {
        visibility = .onlyMe
      }
    } header: {
      Text("Who can find it")
    }
  }

  private func visibilityChoiceRow(title: Text, subtitle: String, selected: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          title
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(verbatim: subtitle)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check)
            .font(Typography.icon(17, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func handleSection(suggested: String?) -> some View {
    Section {
      HStack(spacing: 6) {
        Text(verbatim: "@").foregroundStyle(Palette.ink3)
        TextField(suggested ?? "publisher-name", text: $handle)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      }
    } header: {
      Text("Publisher handle")
    } footer: {
      Text("Shown on your listings and public publisher page.")
    }
  }

  private func checksSection(ask: MarketPublishEntry, problems: [MarketPublishEntry.Problem]) -> some View {
    Section {
      if problems.isEmpty {
        checkRow(ok: true, text: String(localized: "Manifest (\(ask.manifest ?? "valid"))"))
        checkRow(
          ok: true,
          text: String(
            localized:
              "\(ask.files.count) files · \(ByteCountFormatter.string(fromByteCount: Int64(ask.bytes), countStyle: .file))"
          ))
        checkRow(ok: true, text: String(localized: "No secrets detected in checked files"))
      } else {
        ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
          checkRow(
            ok: false,
            text: problem.path.map { "\($0): \(problem.message)" } ?? problem.message)
        }
        Button {
          openFixSession(problems: problems, name: ask.item.name)
        } label: {
          Label("Fix in a session", image: .chat)
            .foregroundStyle(Palette.control)
        }
      }
    } header: {
      Text("Checks")
    }
  }

  private func problemsOnlySection(_ problems: [MarketPublishEntry.Problem]) -> some View {
    Section {
      if problems.isEmpty {
        Text("No publishable SKILL.md, plugin.json, workflow.yaml, or server.json was found in this folder.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
      } else {
        ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
          checkRow(ok: false, text: problem.path.map { "\($0): \(problem.message)" } ?? problem.message)
        }
      }
      Button {
        openFixSession(problems: problems, name: (selectedPath as NSString?)?.lastPathComponent ?? "this folder")
      } label: {
        Label("Fix in a session", image: .chat)
      }
    } header: {
      Text("Checks")
    }
  }

  private func checkRow(ok: Bool, text: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(icon: ok ? .checkCircle : .alertCircle)
        .font(Typography.icon(16, .semibold))
        .foregroundStyle(ok ? Palette.online : Palette.dangerStrong)
        .padding(.top, 1)
      Text(verbatim: text)
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(ok ? Palette.ink : Palette.dangerStrong)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 2)
  }

  private func checkFooter(ask: MarketPublishEntry, hasProblems: Bool) -> some View {
    let needsHandle = model.published?.mine?.publisher == nil
    let handleValid = !needsHandle || !handle.trimmingCharacters(in: .whitespaces).isEmpty
    return VStack(spacing: 8) {
      Text(
        visibility == .everyone
          ? "Usually reviewed within a day. You'll see the result on your page."
          : "Private listings publish immediately for your computers."
      )
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .multilineTextAlignment(.center)

      MarketBlueCapsuleButton(
        title: Text("Publish"),
        busy: publishing,
        disabled: hasProblems || !handleValid
      ) {
        Task { await submitPublish(ask) }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(.bar)
  }

  // MARK: Step 3 — Done

  private var doneStep: some View {
    let outcome = publishOutcome
    return VStack(spacing: 18) {
      Spacer()
      Circle()
        .fill(outcome?.held == true ? Palette.warningTint : Palette.successTint)
        .frame(width: 76, height: 76)
        .overlay {
          Image(icon: outcome?.held == true ? .clock : .check)
            .font(Typography.icon(32, .bold))
            .foregroundStyle(outcome?.held == true ? Palette.warning : Palette.online)
        }

      VStack(spacing: 6) {
        Text(
          outcome?.held == true
            ? "Sent \(outcome?.name ?? "") for review"
            : "Published \(outcome?.name ?? "")"
        )
        .font(Typography.scaled(24, .bold, relativeTo: .title2))
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)

        Text(
          outcome?.held == true
            ? "Usually reviewed within a day. You can track status anytime on Your page."
            : "Version \(outcome?.version ?? "") is now live on your page."
        )
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
      }

      Spacer()

      MarketBlueCapsuleButton(title: Text("View on your page")) {
        dismiss()
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 16)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.desk)
  }

  // MARK: Actions

  private func beginCheck(path: String, draft: String?) {
    selectedPath = path
    draftId = draft
    plan = nil
    checkError = nil
    publishError = nil
    step = .check
    Task { await runCheck(path: path) }
  }

  private func runCheck(path: String) async {
    checking = true
    checkError = nil
    defer { checking = false }
    do {
      let read = try await host.client.checkFolder(path, draftId: draftId)
      plan = read
      if let ask = read.ask {
        visibility = ask.visibility == .onlyMe ? .onlyMe : .everyone
        notes = ask.notes ?? ""
        if handle.isEmpty, let suggested = ask.suggestedPublisher {
          handle = suggested
        }
      }
    } catch {
      checkError = error.localizedDescription
    }
  }

  private func submitPublish(_ ask: MarketPublishEntry) async {
    guard let path = selectedPath else { return }
    publishing = true
    publishError = nil
    defer { publishing = false }
    let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
    let sendHandle = model.published?.mine?.publisher == nil ? (trimmedHandle.isEmpty ? nil : trimmedHandle) : nil
    do {
      let result = try await host.client.publishFolder(
        path,
        draftId: draftId,
        visibility: visibility,
        notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
        handle: sendHandle)
      await model.loadPublished()
      publishOutcome = DoneOutcome(
        name: ask.item.name,
        version: result.held ?? ask.version ?? "",
        held: result.held != nil)
      step = .done
    } catch {
      publishError = error.localizedDescription
    }
  }

  private func openFixSession(problems: [MarketPublishEntry.Problem], name: String) {
    let details = problems.map { p in p.path.map { "\($0): \(p.message)" } ?? p.message }.joined(separator: "; ")
    let prompt =
      details.isEmpty
      ? String(localized: "Fix the publishing issues in \(name) so it passes Tutti Marketplace checks.")
      : String(localized: "Fix these publishing check issues in \(name): \(details)")
    dismiss()
    model.askToPublish(app, prompt: prompt, folder: selectedPath)
  }

  private func kindName(_ kind: String) -> String {
    switch kind {
    case "skill": String(localized: "Skill")
    case "workflow": String(localized: "Workflow")
    case "agent-plugin", "plugin": String(localized: "Plugin")
    default: String(localized: "MCP server")
    }
  }
}
