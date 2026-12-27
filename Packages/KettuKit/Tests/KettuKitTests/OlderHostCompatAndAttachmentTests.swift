import Foundation
import Testing

@testable import KettuKit

@Suite("Older-host response compatibility and conversation document links (#652)")
struct OlderHostCompatAndAttachmentTests {
  @Test("RemoteInboxSettings tolerates missing fields inside settings.get")
  func remoteInboxSettingsToleratesMissingFields() throws {
    let minimal = try JSONDecoder().decode(RemoteInboxSettings.self, from: Data(#"{"dir":"/tmp/drop"}"#.utf8))
    #expect(minimal.dir == "/tmp/drop")
    #expect(!minimal.requireConfirm)
    #expect(minimal.minFreeBytes == 512 * 1024 * 1024)

    let empty = try JSONDecoder().decode(RemoteInboxSettings.self, from: Data("{}".utf8))
    #expect(empty.dir == nil)
    #expect(!empty.requireConfirm)
  }

  @Test("HostConfigSyncState and nested sync types tolerate omitted fields from older hosts")
  func hostSyncStateToleratesMissingFields() throws {
    let minimalSync = Data(
      #"{"enabled":true,"status":"idle","keyInitialized":true,"availableBackends":[{"id":"own-relay","name":"Relay"}],"onlinePeers":[{"hostId":"h-1"}],"pendingApprovals":[{"id":"a-1","kind":"mcp_server","domain":"mcp","itemId":"srv"}],"conflicts":[{"id":"c-1","domain":"settings","itemId":"s","title":"Conflict"}],"snapshots":[{"id":"snap-1","createdAt":1700000000000}],"handoff":{"requestId":"r-1","direction":"incoming","peerDeviceId":"d-1","sasCode":"123456"}}"#
        .utf8)
    let state = try JSONDecoder().decode(HostConfigSyncState.self, from: minimalSync)
    #expect(state.enabled)
    #expect(state.status == "idle")
    #expect(!state.cloudOff)
    #expect(state.vaultGeneration == 0)
    #expect(state.syncedDomainCount == 0)
    #expect(state.availableBackends.first?.requiresPro == false)
    #expect(state.onlinePeers.first?.name == "")
    #expect(state.pendingApprovals.first?.status == "pending")
    #expect(state.conflicts.first?.localDeviceName == "")
    #expect(state.snapshots?.first?.itemCount == 0)
    #expect(state.handoff?.status == "pending")
  }

  @Test("FileList, FileContent, FileSearch, and HostFs types tolerate omitted fields from older hosts")
  func fileAndHostFsTypesTolerateMissingFields() throws {
    let list = try JSONDecoder().decode(FileList.self, from: Data(#"{"paths":["docs/spec.md"]}"#.utf8))
    #expect(list.paths == ["docs/spec.md"])
    #expect(!list.truncated)

    let preEditText = try JSONDecoder().decode(
      FileContent.self,
      from: Data(#"{"kind":"text","path":"docs/spec.md","text":"hello"}"#.utf8))
    #expect(preEditText == .text(path: "docs/spec.md", size: 5, text: "hello", version: "", editable: false))

    let search = try JSONDecoder().decode(
      FileSearch.self,
      from: Data(#"{"matches":[{"path":"docs/spec.md","line":1,"text":"hello"}]}"#.utf8))
    #expect(search.matches.count == 1)
    #expect(!search.truncated)

    let roots = try JSONDecoder().decode(HostFsRootsResult.self, from: Data(#"{"home":"/Users/me"}"#.utf8))
    #expect(roots.home == "/Users/me")
    #expect(roots.sep == "/")
    #expect(roots.roots.isEmpty)

    let dir = try JSONDecoder().decode(
      HostFsListDirResult.self,
      from: Data(
        #"{"path":"/Users/me/Docs","entries":[{"name":"spec.pdf","path":"/Users/me/Docs/spec.pdf","kind":"file"}]}"#
          .utf8))
    #expect(dir.entries.count == 1)
    #expect(dir.entries[0].readable)
    #expect(!dir.truncated)
  }

  @Test("ArtifactSummary, ArtifactContent, and HostDetails tolerate omitted fields")
  func artifactAndHostDetailsTolerateMissingFields() throws {
    let summary = try JSONDecoder().decode(
      ArtifactSummary.self,
      from: Data(#"{"id":"art_01","title":"Plan","project":"/repo","version":1}"#.utf8))
    #expect(summary.id == "art_01")
    #expect(!summary.scratch)
    #expect(summary.pages == 1)
    #expect(summary.editing.isEmpty)

    let content = try JSONDecoder().decode(
      ArtifactContent.self,
      from: Data(
        #"{"title":"Plan","version":1,"files":[{"path":"document.md","size":12,"type":"text/markdown"}],"type":{"name":"document","format":1}}"#
          .utf8))
    #expect(content.html.isEmpty)
    #expect(content.type?.name == "document")

    let details = try JSONDecoder().decode(
      HostDetails.self,
      from: Data(#"{"name":"Mac","version":"0.1.99","system":"macOS 27.0 (arm64)"}"#.utf8))
    #expect(details.name == "Mac")
    #expect(details.version == "0.1.99")
    #expect(!details.sharing)
    #expect(!details.updates)
  }

  @Test("LocalFileLink matches macOS /private/ symlinked project roots")
  func localFileLinkMatchesPrivatePrefixOnMacOS() {
    #expect(
      LocalFileLink.classify("/private/tmp/demo-repo/docs/spec.pdf", projectPath: "/tmp/demo-repo")
        == .projectFile(relativePath: "docs/spec.pdf", line: nil))
    #expect(
      LocalFileLink.classify("/tmp/demo-repo/docs/spec.pdf", projectPath: "/private/tmp/demo-repo")
        == .projectFile(relativePath: "docs/spec.pdf", line: nil))
    #expect(
      LocalFileLink.classify("/private/var/folders/repo/notes.md:12", projectPath: "/var/folders/repo")
        == .projectFile(relativePath: "notes.md", line: 12))
    // Must still enforce outside-project security boundaries.
    #expect(
      LocalFileLink.classify("/private/etc/passwd", projectPath: "/tmp/demo-repo")
        == .unreadable(path: "/private/etc/passwd", reason: .outsideProject))
  }

  @Test("LocalFileLink wraps spaced/CJK raw targets and classifies across worktree + project roots")
  func localFileLinkWrapsRawTargetsAndClassifiesMultiRoot() {
    let wrappedSpaced = LocalFileLink.wrap(target: "/Users/alice/My Docs/项目方案.pdf")
    #expect(wrappedSpaced?.scheme == LocalFileLink.scheme)
    #expect(wrappedSpaced.flatMap(LocalFileLink.unwrap) == "/Users/alice/My Docs/项目方案.pdf")
    #expect(LocalFileLink.wrap(target: "https://example.com/spec.pdf") == nil)

    let worktree = "/Users/alice/worktrees/app-wt"
    let mainRepo = "/Users/alice/dev/app"

    // File in worktree matches worktree root first.
    let inWorktree = LocalFileLink.classify(
      "/Users/alice/worktrees/app-wt/docs/spec.pdf", roots: [worktree, mainRepo])
    #expect(
      inWorktree
        == LocalFileLink.ResolvedAction(
          action: .projectFile(relativePath: "docs/spec.pdf", line: nil), matchedRoot: worktree))

    // File in main repo matches mainRepo root instead of failing as outsideProject.
    let inMain = LocalFileLink.classify(
      "/Users/alice/dev/app/docs/design.md:42", roots: [worktree, mainRepo])
    #expect(
      inMain
        == LocalFileLink.ResolvedAction(
          action: .projectFile(relativePath: "docs/design.md", line: 42), matchedRoot: mainRepo))

    // Empty roots (e.g. scratch session before folder resolves) still classify media/audio links.
    let emptyRootImage = LocalFileLink.classify("/Users/alice/Desktop/shot.png", roots: [])
    #expect(
      emptyRootImage
        == LocalFileLink.ResolvedAction(
          action: .media(path: "/Users/alice/Desktop/shot.png", kind: .image), matchedRoot: nil))

    // Traversal and outside-project boundaries remain enforced across multiple roots.
    #expect(
      LocalFileLink.classify("../../etc/passwd", roots: [worktree, mainRepo])
        == LocalFileLink.ResolvedAction(
          action: .unreadable(path: "../../etc/passwd", reason: .traversal), matchedRoot: nil))
    #expect(
      LocalFileLink.classify("/etc/passwd", roots: [worktree, mainRepo])
        == LocalFileLink.ResolvedAction(
          action: .unreadable(path: "/etc/passwd", reason: .outsideProject), matchedRoot: nil))
  }

  @Test("LocalFileLink.fileMentionTarget recognizes file chips and skips handles and non-file mentions")
  func fileMentionTargetParsing() {
    #expect(LocalFileLink.fileMentionTarget(for: "@docs/spec.pdf") == "docs/spec.pdf")
    #expect(LocalFileLink.fileMentionTarget(for: "@README.md") == "README.md")
    #expect(LocalFileLink.fileMentionTarget(for: "@src/App.swift:42") == "src/App.swift:42")
    #expect(LocalFileLink.fileMentionTarget(for: "@terminal:1") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "@device:ios-1") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "@page:tab-1") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "@docs/") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "@alice") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "@../etc/passwd") == nil)
    #expect(LocalFileLink.fileMentionTarget(for: "docs/spec.pdf") == nil)
  }

  @Test("AttachmentOpenPlan routes blob documents, project URIs, host URIs, folders, and rejects unsafe targets")
  func attachmentOpenPlanRouting() {
    let worktree = "/Users/alice/worktrees/app-wt"
    let mainRepo = "/Users/alice/dev/app"
    let roots = [worktree, mainRepo]

    // Image with blob stays in full-screen MediaViewer.
    let imgBlob = Attachment(id: "1", type: "image", name: "photo.png", mimeType: "image/png", blob: "sha256-img")
    #expect(
      AttachmentOpenPlan.resolve(imgBlob, sessionId: "s-1", roots: roots)
        == .imageBlob(sessionId: "s-1", hash: "sha256-img", name: "photo.png"))

    // Non-image document with blob (PDF/DOCX/MD/pasted text) routes to sessions.blob viewer instead of doing nothing.
    let pdfBlob = Attachment(
      id: "2", type: "file", name: "spec.pdf", mimeType: "application/pdf", blob: "sha256-pdf")
    #expect(
      AttachmentOpenPlan.resolve(pdfBlob, sessionId: "s-1", roots: roots)
        == .documentBlob(sessionId: "s-1", hash: "sha256-pdf", name: "spec.pdf", mimeType: "application/pdf"))

    // Project document referenced by URI inside main repo resolves against mainRepo root.
    let repoDoc = Attachment(
      id: "3", type: "file", name: "design.md", uri: "/Users/alice/dev/app/docs/design.md")
    #expect(
      AttachmentOpenPlan.resolve(repoDoc, sessionId: "s-1", roots: roots)
        == .projectFile(projectPath: mainRepo, relativePath: "docs/design.md", line: nil))

    // User-attached document outside the project root routes to DeliveredFileSheet (`file.read`).
    let desktopDoc = Attachment(
      id: "4", type: "file", name: "report.pdf", uri: "file:///Users/alice/Desktop/Q4%20report.pdf")
    #expect(
      AttachmentOpenPlan.resolve(desktopDoc, sessionId: "s-1", roots: roots)
        == .hostFile(path: "/Users/alice/Desktop/Q4 report.pdf", isFolder: false))

    // Folder attachment routes to host folder browser.
    let folder = Attachment(id: "5", type: "folder", name: "docs", uri: "docs/")
    #expect(
      AttachmentOpenPlan.resolve(folder, sessionId: "s-1", roots: roots)
        == .hostFile(path: "/Users/alice/worktrees/app-wt/docs", isFolder: true))

    // Image attached by URI without blob routes to media viewer.
    let imageURI = Attachment(
      id: "6", type: "image", name: "wireframe.png", uri: "/Users/alice/Desktop/wireframe.png")
    #expect(
      AttachmentOpenPlan.resolve(imageURI, sessionId: "s-1", roots: roots)
        == .mediaURI(projectPath: worktree, path: "/Users/alice/Desktop/wireframe.png", kind: .image))

    // Security & unavailable cases: traversal, remote file host, UNC, web URL, empty.
    let traversal = Attachment(id: "7", type: "file", name: "passwd", uri: "../../etc/passwd")
    #expect(AttachmentOpenPlan.resolve(traversal, sessionId: "s-1", roots: roots) == .unavailable(name: "passwd"))

    let remoteFile = Attachment(id: "8", type: "file", name: "x.pdf", uri: "file://evil.example/share/x.pdf")
    #expect(AttachmentOpenPlan.resolve(remoteFile, sessionId: "s-1", roots: roots) == .unavailable(name: "x.pdf"))

    let unc = Attachment(id: "9", type: "file", name: "x.pdf", uri: #"\\server\share\x.pdf"#)
    #expect(AttachmentOpenPlan.resolve(unc, sessionId: "s-1", roots: roots) == .unavailable(name: "x.pdf"))

    let empty = Attachment(id: "10", type: "file", name: "missing.pdf")
    #expect(AttachmentOpenPlan.resolve(empty, sessionId: "s-1", roots: roots) == .unavailable(name: "missing.pdf"))
  }

  @Test("Recorded v0.1.99 host payloads decode and unknown_method maps to update prompt")
  func recordedV0199FixturesAndUnknownMethod() throws {
    // Recorded Kettu v0.1.99 forwards.status & inbox.status shapes (including partial/omitted keys).
    let forwardsV0199 = Data(#"{"enabled":true,"activeTunnels":[]}"#.utf8)
    let forwards = try JSONDecoder().decode(UserForwardsStatus.self, from: forwardsV0199)
    #expect(forwards.enabled)
    #expect(forwards.activeTunnels.isEmpty)

    let inboxV0199 = Data(
      #"{"resolvedDir":"/Users/alice/Downloads/Kettu","defaultDir":"/Users/alice/Downloads/Kettu","isCustomDir":false,"freeBytes":1024000,"requireConfirm":false,"minFreeBytes":536870912,"activeTransfers":0,"recent":[]}"#
        .utf8)
    let inbox = try JSONDecoder().decode(HostInboxStatus.self, from: inboxV0199)
    #expect(inbox.resolvedDir == "/Users/alice/Downloads/Kettu")
    #expect(inbox.canAsk == nil)

    // Unknown method on older desktop (e.g. file.read / sessions.blob) maps to .unknownMethod -> update prompt.
    let err = HostRequestError(code: "unknown_method", message: "Unknown method: file.read")
    #expect(err.unknownMethod)
    #expect(err.failureDisplay == .unknownMethod)
  }
}
