import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("BotEditorAvatarState")
struct BotEditorAvatarStateTests {
  @Test func editingCustomImageAvatarWithoutChangingOmitsAvatarFromUpdate() throws {
    let customImage = BotAvatar.image(
      file: "avatars/bot-1.jpg",
      crop: BotAvatar.Crop(x: 0.1, y: -0.2, scale: 1.4)
    )
    let state = BotEditorAvatarState.editing(customImage)

    #expect(state.isEditing)
    #expect(state.originalAvatar == customImage)
    #expect(state.currentAvatar == customImage)
    #expect(state.selectedPreset == nil)
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)
    for preset in BotAvatarPreset.allPresets {
      #expect(!state.isPresetSelected(preset))
    }

    let changes = BotChanges(name: "Renamed Bot", avatar: state.avatarForUpdate)
    let encoded = try JSONValue(encoding: changes)
    #expect(encoded["name"] == .string("Renamed Bot"))
    #expect(encoded["avatar"] == nil)
  }

  @Test func editingMonogramAvatarWithoutChangingOmitsAvatarFromUpdate() throws {
    let monogram = BotAvatar.monogram(text: "KT", palette: .cyan)
    let state = BotEditorAvatarState.editing(monogram)

    #expect(state.isEditing)
    #expect(state.originalAvatar == monogram)
    #expect(state.currentAvatar == monogram)
    #expect(state.selectedPreset == nil)
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)
    for preset in BotAvatarPreset.allPresets {
      #expect(!state.isPresetSelected(preset))
    }

    let changes = BotChanges(name: "Monogram Bot", avatar: state.avatarForUpdate)
    let encoded = try JSONValue(encoding: changes)
    #expect(encoded["name"] == .string("Monogram Bot"))
    #expect(encoded["avatar"] == nil)
  }

  @Test func editingPackAvatarWithoutChangingOmitsAvatarFromUpdate() throws {
    let packAvatar = BotAvatar.pack(
      BotAvatar.Pack(
        packId: "linecraft",
        avatarId: "bot-head",
        mode: .tinted,
        palette: .indigo,
        file: "avatar-idle.svg",
        stateFiles: ["idle": "avatar-idle.svg", "working": "avatar-working.svg"],
        rigFile: "avatar-rig.json",
        rigAssets: ["avatar-rig-0.svg"]
      )
    )
    let state = BotEditorAvatarState.editing(packAvatar)

    #expect(state.isEditing)
    #expect(state.originalAvatar == packAvatar)
    #expect(state.currentAvatar == packAvatar)
    #expect(state.selectedPreset == nil)
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)
    for preset in BotAvatarPreset.allPresets {
      #expect(!state.isPresetSelected(preset))
    }

    let changes = BotChanges(name: "Renamed Pack Bot", description: "Updated role", avatar: state.avatarForUpdate)
    let encoded = try JSONValue(encoding: changes)
    #expect(encoded["name"] == .string("Renamed Pack Bot"))
    #expect(encoded["description"] == .string("Updated role"))
    #expect(encoded["avatar"] == nil)
  }

  @Test func editingCustomImageMonogramOrPackAndSelectingPresetUpdatesAvatarIncludingDefaultFox() throws {
    let customAvatars: [BotAvatar] = [
      .image(file: "custom.png", crop: nil),
      .monogram(text: "AB", palette: .plum),
      .pack(
        BotAvatar.Pack(
          packId: "linecraft",
          avatarId: "bot-head",
          mode: .tinted,
          palette: .indigo,
          file: "avatar-idle.svg",
          stateFiles: ["idle": "avatar-idle.svg"]
        )
      ),
    ]

    for original in customAvatars {
      // Explicitly choosing the default architect/fox tile must still emit an update.
      var pickFox = BotEditorAvatarState.editing(original)
      pickFox.selectPreset(.fox)
      #expect(pickFox.selectedPreset == .fox)
      #expect(pickFox.isPresetSelected(.fox))
      #expect(pickFox.hasChanged)
      #expect(pickFox.avatarForUpdate == .preset(preset: .fox, palette: .fox))

      let foxChanges = try JSONValue(encoding: BotChanges(name: "Updated", avatar: pickFox.avatarForUpdate))
      #expect(foxChanges["avatar"]?["kind"] == .string("preset"))
      #expect(foxChanges["avatar"]?["preset"] == .string("fox"))
      #expect(foxChanges["avatar"]?["palette"] == .string("fox"))

      // Choosing another preset emits that preset paired with its curated palette.
      var pickOwl = BotEditorAvatarState.editing(original)
      pickOwl.selectPreset(.owl)
      #expect(pickOwl.selectedPreset == .owl)
      #expect(pickOwl.isPresetSelected(.owl))
      #expect(!pickOwl.isPresetSelected(.fox))
      #expect(pickOwl.hasChanged)
      #expect(pickOwl.avatarForUpdate == .preset(preset: .owl, palette: .indigo))
    }
  }

  @Test func editingPresetAvatarPreservesUntouchedAndCustomPaletteAndDetectsChanges() {
    let standard = BotAvatar.preset(preset: .owl, palette: .indigo)
    var state = BotEditorAvatarState.editing(standard)

    #expect(state.selectedPreset == .owl)
    #expect(state.isPresetSelected(.owl))
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)

    state.selectPreset(.bear)
    #expect(state.selectedPreset == .bear)
    #expect(state.hasChanged)
    #expect(state.avatarForUpdate == .preset(preset: .bear, palette: .sage))

    // Selecting back the exact original preset + palette returns to unchanged.
    state.selectPreset(.owl)
    #expect(state.selectedPreset == .owl)
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)

    // Existing preset with a custom non-default palette stays untouched until explicitly replaced.
    let customPalettePreset = BotAvatar.preset(preset: .fox, palette: .rose)
    var customState = BotEditorAvatarState.editing(customPalettePreset)
    #expect(customState.selectedPreset == .fox)
    #expect(customState.avatarForUpdate == nil)

    customState.selectPreset(.fox)
    #expect(customState.hasChanged)
    #expect(customState.avatarForUpdate == .preset(preset: .fox, palette: .fox))
  }

  @Test func editingUnknownFuturePresetPreservesItUntilUserSelectsNewPreset() {
    let futureAvatar = BotAvatar.preset(preset: .other("dragon"), palette: .plum)
    var state = BotEditorAvatarState.editing(futureAvatar)

    #expect(state.selectedPreset == nil)
    #expect(!state.hasChanged)
    #expect(state.avatarForUpdate == nil)

    state.selectPreset(.whale)
    #expect(state.selectedPreset == .whale)
    #expect(state.hasChanged)
    #expect(state.avatarForUpdate == .preset(preset: .whale, palette: .plum))
  }

  @Test func creatingNewBotSupportsBlankTemplatesAndPresetSelection() {
    var blank = BotEditorAvatarState.creating()
    #expect(!blank.isEditing)
    #expect(blank.selectedPreset == .fox)
    #expect(blank.avatarForDraft == .preset(preset: .architect, palette: .fox))

    blank.selectPreset(.penguin)
    #expect(blank.selectedPreset == .penguin)
    #expect(blank.avatarForDraft == .preset(preset: .penguin, palette: .amber))

    blank.applyAvatar(.monogram(text: "RV", palette: .slate))
    #expect(blank.selectedPreset == nil)
    #expect(blank.avatarForDraft == .monogram(text: "RV", palette: .slate))

    blank.resetToDefault()
    #expect(blank.selectedPreset == .fox)
    #expect(blank.avatarForDraft == .preset(preset: .architect, palette: .fox))

    let seeded = BotEditorAvatarState.creating(initialAvatar: .preset(preset: .owl, palette: .indigo))
    #expect(!seeded.isEditing)
    #expect(seeded.selectedPreset == .owl)
    #expect(seeded.avatarForDraft == .preset(preset: .owl, palette: .indigo))
  }

  @Test func updateBotRPCWirePayloadOmitsAvatarWhenUnchangedAndSendsAvatarWhenSwitched() async throws {
    let recordedChanges = Mutex<[JSONValue]>([])
    let botResponse: JSONValue = [
      "id": "bot-custom",
      "name": "Custom Bot",
      "handle": "custom",
      "description": "",
      "avatar": ["kind": "image", "file": "avatar.jpg"],
      "agentId": "claude-code",
      "targets": [],
      "scope": ["level": "read", "web": false],
      "limits": ["maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null],
      "status": "idle",
      "needsYouCount": 0,
      "activeCount": 0,
      "todayCount": 0,
      "unread": false,
      "createdAt": 1,
      "updatedAt": 1,
    ]
    let channel = CapturingBotChannel { method, params in
      if method == "bots.update", let changes = params["changes"] {
        recordedChanges.withLock { $0.append(changes) }
      }
      return botResponse
    }
    let client = HostClient(channel: channel)

    // 1. Unchanged custom image avatar: wire payload must not contain "avatar".
    var imageState = BotEditorAvatarState.editing(.image(file: "avatar.jpg", crop: nil))
    _ = try await client.updateBot(
      "bot-custom",
      changes: BotChanges(name: "Renamed Custom", avatar: imageState.avatarForUpdate)
    )

    // 2. Unchanged monogram avatar: wire payload must not contain "avatar".
    let monogramState = BotEditorAvatarState.editing(.monogram(text: "AI", palette: .amber))
    _ = try await client.updateBot(
      "bot-custom",
      changes: BotChanges(name: "Renamed Monogram", avatar: monogramState.avatarForUpdate)
    )

    // 3. Actively switched from custom image to fox preset: wire payload sends preset avatar.
    imageState.selectPreset(.fox)
    _ = try await client.updateBot(
      "bot-custom",
      changes: BotChanges(name: "Switched Avatar", avatar: imageState.avatarForUpdate)
    )

    let sent = recordedChanges.withLock { $0 }
    #expect(sent.count == 3)
    #expect(sent[0]["name"] == .string("Renamed Custom"))
    #expect(sent[0]["avatar"] == nil)
    #expect(sent[1]["name"] == .string("Renamed Monogram"))
    #expect(sent[1]["avatar"] == nil)
    #expect(sent[2]["name"] == .string("Switched Avatar"))
    #expect(sent[2]["avatar"]?["kind"] == .string("preset"))
    #expect(sent[2]["avatar"]?["preset"] == .string("fox"))
    #expect(sent[2]["avatar"]?["palette"] == .string("fox"))
  }

  @Test func updateBotRPCPreservesPackAvatarWhenEditingOtherFields() async throws {
    let recordedChanges = Mutex<[JSONValue]>([])
    let packAvatarJSON: JSONValue = [
      "kind": "pack",
      "packId": "linecraft",
      "avatarId": "bot-head",
      "mode": "tinted",
      "palette": "indigo",
      "file": "avatar-idle.svg",
      "stateFiles": ["idle": "avatar-idle.svg", "working": "avatar-working.svg"],
      "rigFile": "avatar-rig.json",
      "rigAssets": ["avatar-rig-0.svg"],
    ]
    let botResponse: JSONValue = [
      "id": "bot-pack",
      "name": "Pack Bot",
      "handle": "packbot",
      "description": "Updated description",
      "avatar": packAvatarJSON,
      "agentId": "claude-code",
      "targets": [],
      "scope": ["level": "commands", "web": true],
      "limits": ["maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null],
      "status": "idle",
      "needsYouCount": 0,
      "activeCount": 0,
      "todayCount": 0,
      "unread": false,
      "createdAt": 1,
      "updatedAt": 2,
    ]
    let channel = CapturingBotChannel { method, params in
      if method == "bots.update", let changes = params["changes"] {
        recordedChanges.withLock { $0.append(changes) }
      }
      return botResponse
    }
    let client = HostClient(channel: channel)

    let initialBot = try botResponse.decode(as: BotView.self)
    let state = BotEditorAvatarState.editing(initialBot.avatar)
    #expect(state.avatarForUpdate == nil)

    let saved = try await client.updateBot(
      initialBot.id,
      changes: BotChanges(
        name: "Pack Bot",
        description: "Updated description",
        avatar: state.avatarForUpdate
      )
    )

    let sent = recordedChanges.withLock { $0 }
    #expect(sent.count == 1)
    #expect(sent[0]["name"] == .string("Pack Bot"))
    #expect(sent[0]["description"] == .string("Updated description"))
    #expect(sent[0]["avatar"] == nil)
    #expect(saved.avatar == initialBot.avatar)
    #expect(try JSONValue(encoding: saved.avatar) == packAvatarJSON)
  }
}

private struct CapturingBotChannel: HostChannel {
  let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
