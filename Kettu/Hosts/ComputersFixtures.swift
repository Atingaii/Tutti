#if DEBUG
  import KettuKit
  import UIKit

  /// What a made-up computer answers about itself: its load, how it is reached, its storage,
  /// terminals, files, phones and tablets, remote access and its settings, which keep what a page
  /// changes. It says it does not know any other method, so a gallery can put it beside others.
  final class ComputerFixture: HostChannel {
    enum Kind { case macbook, box }

    /// The methods it answers, by prefix.
    static let prefixes = [
      "host.", "settings.", "remote.", "updates.", "storage.", "fs.", "terminals.", "remoteDesktop.", "sync.",
      "forwards.", "inbox.", "devices.", "sessions.discoverImportable", "sessions.importBatch", "computer.",
      "diagnostics.", "network.", "paths.",
    ]

    private let kind: Kind
    private let state: State
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    /// `like` answers the settings this one starts from, as the Marketplace's gallery has them.
    @MainActor init(_ kind: Kind, like: (any HostChannel)? = nil) {
      self.kind = kind
      state = State(kind, settings: ComputersGallery.answers()["settings.get"] ?? [:], like: like)
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.deviceName("Sam’s iPhone"))
      events.yield(.features([HostLoadProtocol.feature]))
      events.yield(.terminal(allowed: true))
      events.yield(
        .reach(
          kind == .macbook
            ? .direct(DirectAddress(host: "192.168.1.20", port: 51760))
            : .relay(origin: "https://relay.example", region: "Tokyo", regionNames: ["en": "Tokyo", "zh-CN": "东京"])))
      events.yield(.state(.connected))
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      if method.hasPrefix("settings.") { await state.start() }
      switch method {
      case "remoteDesktop.open":
        Task { [events] in
          try? await Task.sleep(for: .milliseconds(300))
          let picture = await DesktopPicture.jpeg()
          for seq in 1...600 {
            events.yield(
              .event([
                "type": "remoteDesktop.frame", "viewerId": "g-viewer", "kind": "jpeg", "seq": .int(seq),
                "width": 1512, "height": 982, "displayIndex": 0, "cursorIncluded": true, "data": .bytes(picture),
              ]))
            try? await Task.sleep(for: .milliseconds(seq < 4 ? 60 : 1000))
          }
        }
        return [
          "viewerId": "g-viewer", "mode": "control", "displays": await state.displays, "activeDisplayIndex": 0,
          "codec": "jpeg", "hardwareEncoder": true, "width": 1512, "height": 982,
        ]
      case let method where method.hasPrefix("remoteDesktop.") && method != "remoteDesktop.status":
        return .null
      case "host.load.watch":
        await state.watch { [events] load in events.yield(.event(["type": "host.load", "load": load])) }
        return ["load": await state.load()]
      case "host.load.unwatch":
        await state.unwatch()
        return .null
      case "remote.pair":
        let link = "https://kettu.sh/pair#gallery-0123456789abcdef"
        let expiresAt = Date(timeIntervalSinceNow: 270).timeIntervalSince1970 * 1000
        let pairing: JSONValue = ["state": "waiting", "link": .string(link), "expiresAt": .double(expiresAt)]
        events.yield(.event(["type": "remote.pairing", "event": ["codeId": 7, "pairing": pairing]]))
        return 7
      case "settings.update":
        let settings = await state.change(params["patch"] ?? [:])
        events.yield(.event(["type": "settings.changed", "settings": settings]))
        return settings
      case "terminals.input":
        if let id = params["id"]?.stringValue, let data = params["data"]?.stringValue {
          let shown = data == "\r" ? "\r\n" + Self.prompt : data
          events.yield(.event(["type": "terminal.data", "id": .string(id), "data": .string(shown)]))
        }
        return .null
      default:
        guard let answer = await state.answer(method, params) else {
          throw HostRequestError(code: "unknown_method", message: method)
        }
        return answer
      }
    }

    fileprivate nonisolated static let prompt = "\u{1b}[38;5;110m~/code\u{1b}[0m \u{1b}[32m❯\u{1b}[0m "
  }

  extension ComputerFixture {
    /// The parts a page changes.
    private actor State {
      private let kind: Kind
      private var settings: JSONValue
      private var like: (any HostChannel)?
      private var sync: JSONValue
      private var storage: [(id: String, bytes: Double, count: Int, cleanable: Bool)] = [
        ("threads", 9.9e9, 5_214, false), ("caches", 1.3e9, 9_204, true), ("staleUpdates", 0.52e9, 3, true),
        ("rotatedLogs", 0.18e9, 41, true), ("searchIndex", 0.1e9, 6, true),
      ]
      private var imported: Set<String> = []
      private var made = 0
      private var ended: Set<String> = []
      private var watching: Task<Void, Never>?
      private var tick = 0

      init(_ kind: Kind, settings base: JSONValue, like: (any HostChannel)?) {
        self.kind = kind
        self.like = like
        settings = base.merged([
          "remote": [
            "terminal": true, "officialRelay": true, "communityRelay": true, "relayMode": "auto", "discoverable": true,
            "allowUserForwards": true, "allowLanForwards": false, "preventSleep": "ac",
            "inbox": ["requireConfirm": false, "minFreeBytes": 1_000_000_000],
            "ownRelays": kind == .macbook
              ? [["id": "home", "name": "Home relay", "url": "https://relay.example.net", "enabled": true]] : [],
            "relayOrder": ["official", "own:home", "community"],
          ],
          "updates": ["automatic": "download", "channel": "stable"], "cloud": ["enabled": true],
          "diagnostics": ["verboseUntil": nil],
        ])
        let now = Date.now.timeIntervalSince1970 * 1000
        sync = [
          "enabled": true, "status": "idle", "plan": "pro", "cloudOff": false, "keyInitialized": true,
          "keyFingerprint": "4F2A 91C7 0BD3 E85A", "lastSyncAt": .double(now - 180_000), "vaultGeneration": 12,
          "objectCount": 164, "syncedDomainCount": 9, "usedBytes": 2_400_000, "quotaBytes": 1_000_000_000,
          "coreDomains": [:],
          "optionalDomains": ["botPersonas": true, "routines": true, "modelProviders": true, "sshBookmarks": false],
          "snapshots": [
            ["id": "s1", "createdAt": .double(now - 3 * 3_600_000), "itemCount": 164, "sizeBytes": 412_000],
            ["id": "s2", "createdAt": .double(now - 28 * 3_600_000), "itemCount": 161, "sizeBytes": 408_000],
            ["id": "s3", "createdAt": .double(now - 76 * 3_600_000), "itemCount": 158, "sizeBytes": 399_000],
          ],
          "backendId": "kettu",
          "availableBackends": [["id": "kettu", "name": "Kettu Cloud", "kind": "cloud", "requiresPro": true]],
          "relayPushEnabled": true, "autoTrustPairedKeyHandoff": true, "requireExecutableGate": false,
          "pendingApprovals": [],
          "conflicts": kind == .macbook
            ? [
              [
                "id": "c1", "domain": "memory", "itemId": "small-commits", "title": "Prefers small commits",
                "detectedAt": .double(now - 600_000), "localUpdatedAt": .double(now - 1_200_000),
                "remoteUpdatedAt": .double(now - 900_000), "localDeviceName": "MacBook Pro",
                "remoteDeviceName": "build-box", "localPreview": "One change in each commit, with the test beside it.",
                "remotePreview": "Small commits, squashed before the merge.",
              ]
            ] : [],
          "onlinePeers": [["hostId": "gallery-box", "name": "build-box", "platform": "linux"]],
        ]
      }

      // MARK: Load

      func watch(_ send: @escaping @Sendable (JSONValue) -> Void) {
        watching?.cancel()
        watching = Task {
          let until = Date.now.addingTimeInterval(HostLoadProtocol.lease)
          while !Task.isCancelled, Date.now < until {
            try? await Task.sleep(for: .seconds(HostLoadProtocol.read))
            guard !Task.isCancelled else { return }
            send(load())
          }
        }
      }

      func unwatch() {
        watching?.cancel()
        watching = nil
      }

      func load() -> JSONValue {
        tick += 1
        let mac = kind == .macbook
        let wave = sin(Double(tick) / 3) * 3 + cos(Double(tick) / 1.7) * 1.5
        let memory = mac ? 36.0 * 1_073_741_824 : 64.0 * 1_073_741_824
        return [
          "at": .double(Date.now.timeIntervalSince1970 * 1000),
          "cpu": ["percent": .double((mac ? 34 : 12) + (tick == 1 ? 0 : wave)), "cores": .int(mac ? 14 : 16)],
          "memory": [
            "used": .double(memory * ((mac ? 0.68 : 0.41) + (tick == 1 ? 0 : wave / 900))), "total": .double(memory),
            "state": "plenty",
          ],
          "disk": [
            "name": .string(mac ? "Macintosh HD" : "/"), "free": .double(mac ? 412e9 : 1_310e9),
            "total": .double(mac ? 994e9 : 1_920e9),
          ],
          "io": ["readPerSecond": .double(4.2e6 + wave * 2e5), "writePerSecond": .double(1.1e6)],
          "network": ["receivePerSecond": .double(8.4e5 + wave * 3e4), "sendPerSecond": .double(1.2e5)],
          "battery": mac ? ["percent": 82, "charging": true, "onBattery": false, "minutesLeft": 38] : .null,
          "power": ["systemWatts": .double(mac ? 24.6 : 61)], "container": false,
        ]
      }

      // MARK: What a page changes

      /// Takes over what the other gallery's settings say beyond these, once.
      func start() async {
        guard let like else { return }
        self.like = nil
        if let more = try? await like.request("settings.get", .null) { settings = more.merged(settings) }
      }

      func change(_ patch: JSONValue) -> JSONValue {
        settings = settings.merged(patch)
        return settings
      }

      func answer(_ method: String, _ params: JSONValue) -> JSONValue? {
        let now = Date.now.timeIntervalSince1970 * 1000
        let mac = kind == .macbook
        switch method {
        case "host.info":
          return [
            "name": .string(mac ? "MacBook Pro" : "build-box"), "version": "0.2.4",
            "system": .string(mac ? "macOS 26.1 (arm64)" : "Ubuntu 24.04 (x64)"), "sharing": .bool(mac),
            "updates": .bool(mac),
            "remoteUpdateFlow": .bool(mac), "remoteSwitch": .bool(mac), "remoteReset": true, "ownRelay": true,
            "dualRelay": true, "multiRelay": true, "relayMeasure": true, "computerUse": .bool(mac),
            "logsPath": .string(mac ? "/Users/me/Library/Logs/Kettu" : "/home/me/.kettu/logs"),
            "diagnostics": .bool(mac),
            "remoteDataControl": true, "configSync": true, "sshVault": true, "storage": true,
            "sessionImportV2": true,
          ]
        case "settings.get": return settings
        case "remote.status": return remote(now)
        case "remote.activity": return activity(now)
        case "remote.renameDevice", "remote.removeDevice", "remote.measureRelays", "remote.retryRelay",
          "remote.retryDirect", "remote.closePairing", "remote.reset":
          return .null
        case "updates.status", "updates.check", "updates.download", "updates.install", "updates.restart":
          if !mac {
            return [
              "current": "0.2.4", "mode": "install", "state": ["kind": "idle", "checkedAt": .double(now - 3_600_000)],
            ]
          }
          return [
            "current": "0.2.4", "mode": "install",
            "state": [
              "kind": "available", "version": "0.2.5", "mode": "install",
              "notes": ["en": ["Sessions open faster", "Storage shows what is safe to clear"]],
            ],
          ]
        case "storage.scan": return scan(now)
        case "storage.clean":
          var freed = 0.0
          if case .array(let ids)? = params["categories"] {
            let picked = Set(ids.compactMap(\.stringValue))
            for index in storage.indices where picked.contains(storage[index].id) && storage[index].cleanable {
              freed += storage[index].bytes
              storage[index].bytes = 0
              storage[index].count = 0
            }
          }
          return ["freedBytes": .double(freed), "items": [], "scan": scan(now)]
        case "sessions.discoverImportable": return found(now)
        case "sessions.importBatch":
          guard case .array(let items)? = params["items"] else { return nil }
          imported.formUnion(items.compactMap { $0["clientKey"]?.stringValue })
          return ["importedCount": .int(items.count), "failedCount": 0]
        case "fs.roots":
          return [
            "home": .string(home), "sep": "/",
            "roots": [
              ["label": "Home", "path": .string(home), "kind": "home"], ["label": "/", "path": "/", "kind": "root"],
            ],
          ]
        case "fs.listDir": return folder(params["path"]?.stringValue ?? home, now)
        case "terminals.list": return terminals(now)
        case "terminals.create":
          made += 1
          return shell("g-made-\(made)", title: "zsh", busy: false, now)
        case "terminals.attach":
          guard let id = params["id"]?.stringValue,
            ["g-shell", "g-dev", "g-top"].contains(id) || id.hasPrefix("g-made")
          else {
            return nil
          }
          let replay = params["id"]?.stringValue == "g-shell" ? Self.session : ComputerFixture.prompt
          return ["replay": .string(replay)]
        case "terminals.kill":
          if let id = params["id"]?.stringValue { ended.insert(id) }
          return .null
        case "terminals.resize", "terminals.ack": return .null
        case "remoteDesktop.status":
          return [
            "supported": true, "installed": .bool(mac), "enabled": true, "hardwareEncoder": true,
            "permissions": ["screenRecording": true, "accessibility": true], "permissionsReady": true, "viewerCount": 0,
            "displays": displays,
          ]
        case "devices.environment":
          return [
            "platform": .string(mac ? "darwin" : "linux"), "ios": .bool(mac), "iosStream": .bool(mac),
            "android": .bool(mac), "problems": [],
          ]
        case "devices.list": return mac ? phones : []
        case "devices.watchList", "devices.unwatchList": return .null
        case "devices.allowed": return []
        case "sync.status", "sync.now", "sync.setAutoTrustHandoff", "sync.setRequireExecutableGate", "sync.setBackend":
          return sync
        case "sync.setEnabled":
          sync = sync.merged(["enabled": params["enabled"] ?? false])
          return sync
        case "sync.setDomain":
          if let domain = params["domain"]?.stringValue {
            sync = sync.merged(["optionalDomains": .object([domain: params["enabled"] ?? false])])
          }
          return sync
        case "forwards.status":
          return [
            "enabled": true,
            "activeTunnels": [
              [
                "id": "t1", "deviceId": .string(ComputerFixture.phone), "deviceName": "Sam’s iPhone",
                "host": "127.0.0.1", "port": 5173, "via": "direct", "openedAt": .double(now - 720_000),
              ]
            ],
          ]
        case "forwards.listPorts":
          return [
            ["host": "127.0.0.1", "port": 5173, "process": "node"],
            ["host": "127.0.0.1", "port": 8080, "process": "python3"],
          ]
        case "forwards.disconnectAll":
          return ["enabled": true, "activeTunnels": []]
        case "inbox.status":
          return [
            "resolvedDir": .string("\(home)/Downloads/Kettu"),
            "defaultDir": .string("\(home)/Downloads/Kettu"),
            "isCustomDir": false,
            "freeBytes": 412_000_000_000,
            "requireConfirm": false,
            "canAsk": true,
            "minFreeBytes": 1_000_000_000,
            "activeTransfers": 0,
            "recent": [
              [
                "transferId": "r1", "filename": "grid-sketch.heic",
                "savedPath": .string("\(home)/Downloads/Kettu/grid-sketch.heic"),
                "sizeBytes": 2_400_000,
                "deviceId": .string(ComputerFixture.phone),
                "deviceName": "Sam’s iPhone",
                "receivedAt": .double(now - 5_400_000),
                "sha256Verified": true,
              ]
            ],
          ]
        default: return nil
        }
      }

      let displays: JSONValue = [
        [
          "id": 1, "index": 0, "name": "Built-in Display", "width": 3024, "height": 1964, "scaleFactor": 2,
          "primary": true,
        ],
        [
          "id": 2, "index": 1, "name": "Studio Display", "width": 5120, "height": 2880, "scaleFactor": 2,
          "primary": false,
        ],
      ]

      private var home: String { kind == .macbook ? "/Users/me" : "/home/me" }

      private func remote(_ now: Double) -> JSONValue {
        let mac = kind == .macbook
        let regions: JSONValue = [
          [
            "id": "tokyo", "url": "https://tokyo.relay.example", "name": "Tokyo", "names": ["zh-CN": "东京"], "rtt": 48,
            "group": "official", "connection": ["state": "connected"],
          ],
          [
            "id": "hongkong", "url": "https://hk.relay.example", "name": "Hong Kong", "names": ["zh-CN": "香港"],
            "rtt": 63, "group": "official", "connection": ["state": "idle"],
          ],
          [
            "id": "frankfurt", "url": "https://fra.relay.example", "name": "Frankfurt", "names": ["zh-CN": "法兰克福"],
            "rtt": 214, "group": "official", "connection": ["state": "idle"],
          ],
        ]
        return [
          "state": "on", "hostName": .string(mac ? "MacBook Pro" : "build-box"),
          "systemName": .string(mac ? "MacBook Pro" : "build-box"), "service": .bool(!mac),
          "account": "gallery-account",
          "devices": [
            [
              "id": .string(ComputerFixture.phone), "publicKey": "AAAA", "name": "Sam’s iPhone", "kind": "ios",
              "platform": "iOS 26.1",
              "model": "iPhone 17 Pro", "addedAt": .double(now - 40 * 86_400_000),
              "lastConnectedAt": .double(now - 60_000), "account": "gallery-account",
            ],
            [
              "id": "b1234567890abcdef0123456789abcde", "publicKey": "AAAB", "name": "iPad", "kind": "ios",
              "platform": "iPadOS 26.1", "model": "iPad Pro", "addedAt": .double(now - 21 * 86_400_000),
              "lastConnectedAt": .double(now - 26 * 3_600_000), "account": "gallery-account",
            ],
            [
              "id": "c234567890abcdef0123456789abcdef", "publicKey": "AAAC", "name": "Studio PC", "kind": "desktop",
              "platform": "Windows 11", "model": "", "addedAt": .double(now - 9 * 86_400_000),
              "lastConnectedAt": .double(now - 30 * 3_600_000), "account": "gallery-account",
            ],
          ],
          "online": [.string(ComputerFixture.phone)],
          "direct": [
            "state": "listening", "port": 51760,
            "addresses": [["host": .string(mac ? "192.168.1.20" : "10.0.0.8"), "port": 51760]],
          ],
          "relay": [
            "state": "on",
            "relays": [
              [
                "id": "tokyo", "url": "https://tokyo.relay.example", "name": "Tokyo", "names": ["zh-CN": "东京"],
                "rtt": 48, "group": "official", "connection": ["state": "connected"],
              ]
            ],
            "mode": "auto", "order": ["official", "own:home", "community"], "officialEnabled": true,
            "communityEnabled": false,
            "officialRelays": regions, "communityRelays": [], "available": regions,
            "ownRelays": mac
              ? [
                [
                  "id": "home", "name": nil, "url": "https://relay.example.net", "enabled": true, "pinned": false,
                  "version": "0.4.0", "rtt": 61, "web": false, "keyEnd": "a91c", "connection": ["state": "connected"],
                ]
              ] : [],
          ],
        ]
      }

      private func activity(_ now: Double) -> JSONValue {
        [
          ["at": .double(now - 60_000), "kind": "connected"],
          [
            "at": .double(now - 3_200_000), "kind": "session-created", "title": "Shorten GET /goals",
            "sessionId": "g-goals", "projectPath": "/Users/me/code/habit-tracker",
          ],
          ["at": .double(now - 7_900_000), "kind": "terminal-opened", "projectPath": "/Users/me/code/habit-tracker"],
          ["at": .double(now - 90_000_000), "kind": "connected"],
          ["at": .double(now - 91_000_000), "kind": "renamed", "from": "iPhone", "to": "Sam’s iPhone", "by": "device"],
          ["at": .double(now - 40 * 86_400_000), "kind": "paired"],
        ]
      }

      private func scan(_ now: Double) -> JSONValue {
        let total = storage.reduce(0) { $0 + $1.bytes }
        let safe = storage.reduce(0) { $0 + ($1.cleanable ? $1.bytes : 0) }
        return [
          "scannedAt": .double(now), "totalBytes": .double(total), "cleanableBytes": .double(safe),
          "categories": .array(
            storage.map {
              [
                "id": .string($0.id), "bytes": .double($0.bytes), "fileCount": .int($0.count),
                "protected": .bool(!$0.cleanable),
                "cleanable": .bool($0.cleanable), "rebuilds": .bool($0.id == "searchIndex"),
              ]
            }),
        ]
      }

      private func found(_ now: Double) -> JSONValue {
        let rows: [(String, String, String, Double, Int)] = [
          ("claude-code", "habit-tracker", "Add a streak badge to the grid", 0.2, 24),
          ("codex", "habit-tracker", "Fix the timezone in the weekly report", 1.1, 61),
          ("claude-code", "habit-tracker", "Why is the CSV export empty?", 2.3, 12),
          ("claude-code", "website", "Rewrite the pricing copy", 1.4, 33),
          ("codex", "website", "Move the blog to MDX", 3.2, 88),
          ("claude-code", "website", "Dark mode for the docs", 12, 47),
          ("codex", "dotfiles", "Clean up the zsh startup", 19, 9),
        ]
        let sessions: [JSONValue] = rows.enumerated().compactMap { index, row in
          let key = "\(row.0):\(index)"
          guard !imported.contains(key) else { return nil }
          return [
            "dedupeKey": .string(key), "harnessId": .string(row.0), "agentId": .string(row.0),
            "acpSessionId": .string("found-\(index)"),
            "title": .string(row.2),
            "updatedAt": .string(Date(timeIntervalSince1970: now / 1000 - row.3 * 86_400).ISO8601Format()),
            "messageCount": .int(row.4), "cwd": .string("\(home)/code/\(row.1)"),
            "attributedProjectPath": .string("\(home)/code/\(row.1)"),
            "tier": "native", "imported": false,
          ]
        }
        return [
          "sessions": .array(sessions), "total": .int(sessions.count), "nextCursor": nil,
          "projects": .array(
            ["habit-tracker", "website", "dotfiles"].map {
              ["path": .string("\(home)/code/\($0)"), "registered": .bool($0 != "dotfiles")]
            }),
        ]
      }

      private func folder(_ path: String, _ now: Double) -> JSONValue {
        let day = 86_400_000.0
        let entries: [(String, Int?, Double)] =
          switch path {
          case home:
            [
              ("code", nil, 0.1), ("Desktop", nil, 2), ("Documents", nil, 3), ("Downloads", nil, 0.4),
              ("Pictures", nil, 40),
            ]
          case "\(home)/code": [("dotfiles", nil, 19), ("habit-tracker", nil, 0.1), ("website", nil, 1)]
          case "\(home)/code/habit-tracker":
            [
              ("docs", nil, 6), ("src", nil, 0.1), ("test", nil, 0.2), ("README.md", 4_120, 1),
              ("package.json", 2_048, 4),
              ("grid-preview.png", 1_240_000, 5), ("pnpm-lock.yaml", 212_400, 6),
            ]
          case "\(home)/code/habit-tracker/src":
            [("api", nil, 0.1), ("cli.ts", 6_100, 0.1), ("report.ts", 9_800, 0.1), ("store.ts", 4_300, 3)]
          default: []
          }
        return [
          "path": .string(path), "parent": path == "/" ? nil : .string((path as NSString).deletingLastPathComponent),
          "truncated": false,
          "entries": .array(
            entries.map { name, size, age in
              [
                "name": .string(name), "path": .string("\(path)/\(name)"),
                "kind": .string(size == nil ? "dir" : "file"),
                "size": .int(size ?? 0), "mtimeMs": .double(now - age * day), "hidden": false, "readable": true,
                "writable": true,
              ]
            }),
        ]
      }

      private func terminals(_ now: Double) -> JSONValue {
        let shells = [
          shell("g-shell", title: "zsh", busy: false, now), shell("g-dev", title: "pnpm dev", busy: true, now),
          shell("g-top", title: "htop", busy: true, now),
        ]
        let more = made == 0 ? [] : (1...made).map { shell("g-made-\($0)", title: "zsh", busy: false, now) }
        return .array((shells + more).filter { !ended.contains($0["id"]?.stringValue ?? "") })
      }

      private func shell(_ id: String, title: String, busy: Bool, _ now: Double) -> JSONValue {
        [
          "id": .string(id), "projectPath": .string("\(home)/code"), "sessionId": nil, "shell": "zsh",
          "title": .string(title),
          "name": nil, "namedBy": nil, "busy": .bool(busy), "exitCode": nil, "createdAt": .double(now - 900_000),
          "owner": nil,
          "agentAllowed": false, "control": ["kind": "idle"], "waiting": nil,
        ]
      }

      private static let session: String = {
        let prompt = ComputerFixture.prompt
        return [
          "Last login: Mon Dec 21 09:36 on ttys004", "\(prompt)git -C habit-tracker status -sb",
          "## \u{1b}[32mfeat/report-json\u{1b}[0m...\u{1b}[31morigin/feat/report-json\u{1b}[0m",
          " \u{1b}[31mM\u{1b}[0m src/report.ts",
          " \u{1b}[31mM\u{1b}[0m src/cli.ts", " \u{1b}[32mA\u{1b}[0m test/report.test.ts", "\(prompt)df -h /",
          "Filesystem      Size   Used  Avail Capacity", "/dev/disk3s1s1  994Gi  582Gi  412Gi    59%", prompt,
        ].joined(separator: "\r\n")
      }()

      private let phones: JSONValue = [
        [
          "id": "android:GALLERY-PIXEL", "platform": "android", "kind": "physical", "name": "Pixel 10",
          "osVersion": "16", "model": "Pixel 10",
          "state": "connected", "connection": "usb", "sessionId": nil, "operator": nil, "problems": [], "input": true,
          "bootedByHost": false,
        ],
        [
          "id": "ios-sim:GALLERY-IPAD", "platform": "ios", "kind": "simulator", "name": "iPad Air", "osVersion": "26.1",
          "model": "iPad Air",
          "state": "shutdown", "connection": nil, "sessionId": nil, "operator": nil, "problems": [], "input": false,
          "bootedByHost": false,
        ],
        [
          "id": "avd:Pixel_9_API_36", "platform": "android", "kind": "emulator", "name": "Pixel 9", "osVersion": "16",
          "model": "Pixel 9",
          "state": "shutdown", "connection": nil, "sessionId": nil, "operator": nil, "problems": [], "input": false,
          "bootedByHost": false,
        ],
      ]
    }

    fileprivate nonisolated static let phone = "0123456789abcdef0123456789abcdef"
  }

  extension JSONValue {
    /// This object with the other's keys over it, objects joined at every depth.
    fileprivate nonisolated func merged(_ other: JSONValue) -> JSONValue {
      guard case .object(var mine) = self, case .object(let theirs) = other else { return other }
      for (key, value) in theirs { mine[key] = mine[key]?.merged(value) ?? value }
      return .object(mine)
    }
  }

  /// A made-up desktop: a menu bar, a window and a terminal over a wallpaper.
  @MainActor private enum DesktopPicture {
    static func jpeg() -> Data {
      let size = CGSize(width: 1512, height: 982)
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
        let colors = [
          UIColor(red: 0.2, green: 0.33, blue: 0.5, alpha: 1), UIColor(red: 0.83, green: 0.58, blue: 0.42, alpha: 1),
        ]
        if let gradient = CGGradient(colorsSpace: nil, colors: colors.map(\.cgColor) as CFArray, locations: nil) {
          context.cgContext.drawLinearGradient(
            gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
        UIColor.white.withAlphaComponent(0.75).setFill()
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: 34))
        text("Kettu   File   Edit   View", at: CGPoint(x: 24, y: 6), size: 18, color: .black)
        window(CGRect(x: 100, y: 110, width: 880, height: 600), .white)
        UIColor(white: 0.94, alpha: 1).setFill()
        context.fill(CGRect(x: 100, y: 160, width: 230, height: 550))
        window(CGRect(x: 760, y: 330, width: 640, height: 480), UIColor(white: 0.09, alpha: 1))
        let lines = ["$ pnpm test", "ok streak.test.ts (9)", "ok report.test.ts (14)", "running dates.test.ts"]
        for (index, line) in lines.enumerated() {
          text(line, at: CGPoint(x: 790, y: 400 + CGFloat(index) * 38), size: 22, color: .systemGreen)
        }
      }
    }

    private static func window(_ rect: CGRect, _ color: UIColor) {
      color.setFill()
      UIBezierPath(roundedRect: rect, cornerRadius: 22).fill()
      for (index, dot) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        dot.setFill()
        UIBezierPath(ovalIn: CGRect(x: rect.minX + 22 + CGFloat(index) * 26, y: rect.minY + 18, width: 15, height: 15))
          .fill()
      }
    }

    private static func text(_ words: String, at point: CGPoint, size: CGFloat, color: UIColor) {
      let font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
      (words as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    }
  }
#endif
