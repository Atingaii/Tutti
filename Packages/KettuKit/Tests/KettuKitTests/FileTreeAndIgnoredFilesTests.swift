import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class RecordingFilesChannel: HostChannel {
  private let results: [String: JSONValue]
  private let recorded = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0 }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite("FileList decoding, listFolder RPC, and ignored FileTree")
struct FileTreeAndIgnoredFilesTests {
  @Test("Decodes legacy FileList payloads without folders or ignored arrays")
  func decodesLegacyFileList() throws {
    let json = Data(#"{"paths":["README.md","src/main.swift"],"truncated":false}"#.utf8)
    let list = try JSONDecoder().decode(FileList.self, from: json)
    #expect(list.paths == ["README.md", "src/main.swift"])
    #expect(list.folders.isEmpty)
    #expect(list.ignored.isEmpty)
    #expect(list.ignoredFolders.isEmpty)
    #expect(!list.hasIgnoredEntries)
    #expect(!list.truncated)
  }

  @Test("Decodes modern FileList payloads including folders, ignored, and ignoredFolders")
  func decodesModernFileList() throws {
    let json = Data(
      #"""
      {
        "paths": [],
        "folders": ["empty-dir"],
        "ignored": ["AGENTS.md", "package-lock.json"],
        "ignoredFolders": ["outputs", "dist"],
        "truncated": true
      }
      """#.utf8)
    let list = try JSONDecoder().decode(FileList.self, from: json)
    #expect(list.paths.isEmpty)
    #expect(list.folders == ["empty-dir"])
    #expect(list.ignored == ["AGENTS.md", "package-lock.json"])
    #expect(list.ignoredFolders == ["outputs", "dist"])
    #expect(list.hasIgnoredEntries)
    #expect(list.truncated)
  }

  @Test("Calls files.listFolder RPC and decodes FolderList")
  func callsListFolderRPC() async throws {
    let channel = RecordingFilesChannel([
      "files.listFolder": [
        "files": ["outputs/report.md"],
        "folders": ["outputs/nested"],
        "truncated": false,
      ]
    ])
    let client = HostClient(channel: channel)
    let folderList = try await client.listFolder("/repo", path: "outputs")
    #expect(folderList.files == ["outputs/report.md"])
    #expect(folderList.folders == ["outputs/nested"])
    #expect(!folderList.truncated)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "files.listFolder")
    #expect(channel.requests[0].params == ["projectPath": "/repo", "path": "outputs"])
  }

  @Test("Builds .gitignore=* project tree with dimmed ignored files and lazy folder expansion")
  func buildsAllIgnoredTreeWithLazyExpansion() {
    let hiddenTree = FileTree(paths: [])
    #expect(hiddenTree.rows(open: []).isEmpty)

    let reads: [String: FolderList] = [
      "outputs": FolderList(files: ["outputs/test.md"], folders: ["outputs/sub"], truncated: false),
      "outputs/sub": FolderList(files: ["outputs/sub/deep.txt"], folders: [], truncated: false),
      "stale": FolderList(files: ["stale/ghost.txt"], folders: [], truncated: false),
    ]
    let tree = FileTree(
      paths: [],
      folders: [],
      ignoredPaths: ["AGENTS.md", "package-lock.json"],
      ignoredFolders: ["outputs"],
      folderReads: reads,
      showHidden: true
    )

    #expect(tree.isLazyIgnoredFolder("outputs"))
    #expect(tree.isLazyIgnoredFolder("outputs/sub"))
    #expect(!tree.isLazyIgnoredFolder("stale"))

    let collapsedRows = tree.rows(open: [])
    #expect(collapsedRows.map(\.path) == ["outputs", "AGENTS.md", "package-lock.json"])
    #expect(collapsedRows.allSatisfy { $0.isIgnored })

    let expandedRows = tree.rows(open: ["outputs", "outputs/sub"])
    #expect(
      expandedRows.map(\.path) == [
        "outputs",
        "outputs/sub",
        "outputs/sub/deep.txt",
        "outputs/test.md",
        "AGENTS.md",
        "package-lock.json",
      ]
    )
    #expect(expandedRows.allSatisfy { $0.isIgnored })
    #expect(!tree.isIgnored("stale/ghost.txt"))
  }

  @Test("Dims only ignored entries and folders holding nothing non-ignored")
  func dimsOnlyIgnoredFoldersAndFiles() {
    let tree = FileTree(
      paths: ["src/app.swift"],
      folders: ["empty"],
      ignoredPaths: ["src/.env", "logs/debug.log"],
      ignoredFolders: ["src/build"],
      folderReads: [
        "src/build": FolderList(files: ["src/build/out.o"], folders: [], truncated: false)
      ],
      showHidden: true
    )

    let rows = tree.rows(open: ["src", "src/build", "logs"])
    let byPath = Dictionary(uniqueKeysWithValues: rows.map { ($0.path, $0) })

    #expect(byPath["empty"]?.isIgnored == false)
    #expect(byPath["src"]?.isIgnored == false)
    #expect(byPath["src/app.swift"]?.isIgnored == false)
    #expect(byPath["src/.env"]?.isIgnored == true)
    #expect(byPath["src/build"]?.isIgnored == true)
    #expect(byPath["src/build/out.o"]?.isIgnored == true)
    #expect(byPath["logs"]?.isIgnored == true)
    #expect(byPath["logs/debug.log"]?.isIgnored == true)
  }

  @Test("Filters hidden dotfiles across normal, ignored, and lazily loaded entries when showHidden is false")
  func filtersHiddenFilesWhenShowHiddenOff() {
    let tree = FileTree(
      paths: [".gitignore", "README.md"],
      folders: [".hidden-dir", "docs"],
      ignoredPaths: [".env", "notes.tmp"],
      ignoredFolders: [".cache", "outputs"],
      folderReads: [
        "outputs": FolderList(
          files: ["outputs/.DS_Store", "outputs/result.json"],
          folders: ["outputs/.internal", "outputs/public"],
          truncated: false
        )
      ],
      showHidden: false
    )

    let rows = tree.rows(open: ["outputs"])
    #expect(
      rows.map(\.path) == [
        "docs",
        "outputs",
        "outputs/public",
        "outputs/result.json",
        "notes.tmp",
        "README.md",
      ]
    )
  }
}
