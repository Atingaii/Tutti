import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class DrivesStubChannel: HostChannel, Sendable {
  struct State {
    var requests: [(method: String, params: JSONValue)] = []
    var response: JSONValue
  }

  private let state: Mutex<State>

  init(response: JSONValue) {
    self.state = Mutex(State(response: response))
  }

  var requests: [(method: String, params: JSONValue)] {
    state.withLock { $0.requests }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    state.withLock {
      $0.requests.append((method, params))
      return $0.response
    }
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite struct HostFolderPathTests {
  @Test func detectsPlatformFromSystemAndFallbackPath() {
    #expect(HostFolderPlatform.detect(system: "macOS 26.1 (arm64)") == .macOS)
    #expect(HostFolderPlatform.detect(system: "darwin") == .macOS)
    #expect(HostFolderPlatform.detect(system: "Windows 11") == .windows)
    #expect(HostFolderPlatform.detect(system: "win32") == .windows)
    #expect(HostFolderPlatform.detect(system: "Linux 6.8") == .linux)
    #expect(HostFolderPlatform.detect(system: "Ubuntu 24.04.1 LTS") == .linux)
    #expect(HostFolderPlatform.detect(system: nil, samplePath: #"C:\Users\sam"#) == .windows)
    #expect(HostFolderPlatform.detect(system: nil, samplePath: "/Users/sam") == .linux)
  }

  @Test func macOSParentNavigationAndBreadcrumbsCoverRootAndMountedVolumes() {
    #expect(HostFolderPath.parent(of: "/Users/sam/Dev", platform: .macOS) == "/Users/sam")
    #expect(HostFolderPath.parent(of: "/Users/sam", platform: .macOS) == "/Users")
    #expect(HostFolderPath.parent(of: "/Users", platform: .macOS) == "/")
    #expect(HostFolderPath.parent(of: "/", platform: .macOS) == nil)

    #expect(HostFolderPath.parent(of: "/Volumes/ExternalSSD/Repo", platform: .macOS) == "/Volumes/ExternalSSD")
    #expect(HostFolderPath.parent(of: "/Volumes/ExternalSSD", platform: .macOS) == "/Volumes")
    #expect(HostFolderPath.parent(of: "/Volumes", platform: .macOS) == "/")

    let trail = HostFolderPath.crumbs(of: "/Volumes/ExternalSSD/Repo", platform: .macOS)
    #expect(trail.map(\.path) == ["/", "/Volumes", "/Volumes/ExternalSSD", "/Volumes/ExternalSSD/Repo"])
    #expect(trail.map(\.name) == ["/", "Volumes", "ExternalSSD", "Repo"])

    #expect(HostFolderPath.isMountedVolumePath("/Volumes", platform: .macOS))
    #expect(HostFolderPath.isMountedVolumePath("/Volumes/ExternalSSD", platform: .macOS))
    #expect(!HostFolderPath.isMountedVolumePath("/Users/sam", platform: .macOS))
    #expect(!HostFolderPath.isMountedVolumePath("/Volumes/ExternalSSD", platform: .linux))
  }

  @Test func windowsNavigationClimbsPastDriveRootIntoDrivesWhenSupported() {
    #expect(HostFolderPath.parent(of: #"C:\Users\sam"#, platform: .windows, supportsDrives: true) == #"C:\Users"#)
    #expect(HostFolderPath.parent(of: #"C:\Users"#, platform: .windows, supportsDrives: true) == #"C:\"#)
    #expect(
      HostFolderPath.parent(of: #"C:\"#, platform: .windows, supportsDrives: true) == HostFolderPath.drivesSentinel
    )
    #expect(
      HostFolderPath.parent(of: HostFolderPath.drivesSentinel, platform: .windows, supportsDrives: true) == nil
    )

    // Older Windows hosts without `paths.drives` stop at the drive root.
    #expect(HostFolderPath.parent(of: #"C:\"#, platform: .windows, supportsDrives: false) == nil)

    let trail = HostFolderPath.crumbs(of: #"D:\Work\app"#, platform: .windows, supportsDrives: true)
    #expect(trail.map(\.path) == [HostFolderPath.drivesSentinel, #"D:\"#, #"D:\Work"#, #"D:\Work\app"#])
    #expect(trail.first?.isDrivesPlace == true)

    // UNC network shares terminate at their share root and do not insert the local drives sentinel.
    #expect(
      HostFolderPath.parent(of: #"\\nas\projects\repo"#, platform: .windows, supportsDrives: true)
        == #"\\nas\projects\"#
    )
    #expect(HostFolderPath.parent(of: #"\\nas\projects\"#, platform: .windows, supportsDrives: true) == nil)
  }

  @Test func shortcutsExposePlatformSpecificVolumeAndDriveEntries() {
    let macShortcuts = HostFolderPath.shortcuts(
      platform: .macOS,
      homePath: "/Users/sam",
      currentFolder: "/Users/sam/Dev",
      drives: nil,
      supportsDrives: false
    )
    #expect(
      macShortcuts == [
        HostFolderShortcut(path: "/Users/sam", kind: .home),
        HostFolderShortcut(path: "/Volumes", kind: .volumes),
        HostFolderShortcut(path: "/", kind: .root),
      ]
    )

    let winShortcuts = HostFolderPath.shortcuts(
      platform: .windows,
      homePath: #"C:\Users\sam"#,
      currentFolder: #"C:\Users\sam"#,
      drives: [#"C:\"#, #"D:\"#, #"E:\"#],
      supportsDrives: true
    )
    #expect(
      winShortcuts == [
        HostFolderShortcut(path: #"C:\Users\sam"#, kind: .home),
        HostFolderShortcut(path: HostFolderPath.drivesSentinel, kind: .drives),
        HostFolderShortcut(path: #"C:\"#, kind: .drive(#"C:\"#)),
        HostFolderShortcut(path: #"D:\"#, kind: .drive(#"D:\"#)),
        HostFolderShortcut(path: #"E:\"#, kind: .drive(#"E:\"#)),
      ]
    )

    let legacyWinShortcuts = HostFolderPath.shortcuts(
      platform: .windows,
      homePath: #"C:\Users\sam"#,
      currentFolder: #"C:\Users\sam"#,
      drives: nil,
      supportsDrives: false
    )
    #expect(
      legacyWinShortcuts == [
        HostFolderShortcut(path: #"C:\Users\sam"#, kind: .home),
        HostFolderShortcut(path: #"C:\"#, kind: .drive(#"C:\"#)),
      ]
    )

    let linuxShortcuts = HostFolderPath.shortcuts(
      platform: .linux,
      homePath: "/home/sam",
      currentFolder: "/home/sam",
      drives: nil,
      supportsDrives: false
    )
    #expect(
      linuxShortcuts == [
        HostFolderShortcut(path: "/home/sam", kind: .home),
        HostFolderShortcut(path: "/", kind: .root),
      ]
    )
  }

  @Test func unreadableCompletionDetectionDistinguishesEmptyReadableFolderFromDeniedVolume() {
    let readableEmpty = PathCompletion(
      folder: "/Volumes/Work",
      entries: [],
      exact: PathCompletion.Exact(kind: "folder", executable: false)
    )
    let unreadable = PathCompletion(folder: "/Volumes/Private", entries: [], exact: nil)
    #expect(!HostFolderPath.isUnreadable(readableEmpty))
    #expect(HostFolderPath.isUnreadable(unreadable))
  }

  @Test func hostClientListDrivesAndHostDetailsDrivesCapability() async throws {
    let channel = DrivesStubChannel(response: .array([.string(#"C:\"#), .string(#"D:\"#)]))
    let client = HostClient(channel: channel)
    let drives = try await client.listDrives()

    #expect(drives == [#"C:\"#, #"D:\"#])
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "paths.drives")
    #expect(channel.requests[0].params == .null)

    let details = try JSONDecoder().decode(
      HostDetails.self,
      from: Data(
        #"{"name":"Workstation","version":"0.1.39","system":"Windows 11","sharing":true,"updates":true,"remoteSwitch":true,"remoteReset":true,"drives":true}"#
          .utf8)
    )
    #expect(details.drives == true)
  }
}
