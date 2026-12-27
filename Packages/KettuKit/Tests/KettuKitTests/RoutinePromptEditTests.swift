import Testing

@testable import KettuKit

@Suite("RoutinePromptEdit")
struct RoutinePromptEditTests {
  @Test("Does not save when untouched even if remote changed")
  func untouchedWithRemoteChange() {
    var edit = RoutinePromptEdit(prompt: "old")
    #expect(edit.commit(remote: "new", canSync: true) == nil)
    #expect(edit.text == "new")
    #expect(edit.base == "new")
  }

  @Test("Syncs remote change when unfocused and untouched")
  func syncsWhenUnfocusedAndUntouched() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.sync(remote: "new", focused: false)
    #expect(edit.text == "new")
    #expect(edit.base == "new")
  }

  @Test("Does not replace text while focused")
  func preservesTextWhileFocused() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.sync(remote: "new", focused: true)
    #expect(edit.text == "old")
    #expect(edit.base == "old")

    // Leaving focus without editing adopts the newer remote prompt without saving.
    #expect(edit.commit(remote: "new", canSync: true) == nil)
    #expect(edit.text == "new")
    #expect(edit.base == "new")
  }

  @Test("Does not clobber unsaved user edits on remote change")
  func keepsUserEditOverRemoteChange() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "mine"
    edit.sync(remote: "new", focused: false)
    #expect(edit.text == "mine")
    #expect(edit.base == "old")

    #expect(edit.commit(remote: "new", canSync: true)?.prompt == "mine")
    #expect(edit.base == "mine")
  }

  @Test("Does not revert to stale remote while save is in flight")
  func keepsSavedTextWhileInFlight() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "edited"
    #expect(edit.commit(remote: "old", canSync: true)?.prompt == "edited")
    #expect(edit.text == "edited")
    #expect(edit.base == "edited")

    // Leaving before the server replies does not re-send or roll back to stale text.
    #expect(edit.commit(remote: "old", canSync: false) == nil)
    #expect(edit.text == "edited")
    #expect(edit.base == "edited")
  }

  @Test("Handles editing again after Done and reverting to original text")
  func editAfterDoneAndRevert() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    let first = edit.commit(remote: "old", canSync: true)
    #expect(first?.prompt == "first")

    edit.text = "second"
    let second = edit.commit(remote: "first", canSync: true)
    #expect(second?.prompt == "second")

    // Reverting to the original text while the prior save is still in flight still saves it.
    edit.text = "old"
    #expect(edit.commit(remote: "old", canSync: false)?.prompt == "old")
  }

  @Test("Restores current remote prompt when cleared to whitespace")
  func restoresRemoteWhenCleared() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "   \n  "
    #expect(edit.commit(remote: "new", canSync: true) == nil)
    #expect(edit.text == "new")
    #expect(edit.base == "new")
  }

  @Test("Keeps edited text, ignores remote updates, and retries after a failed save")
  func keepsTextAndRetriesAfterFailure() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "edited"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected save attempt")
      return
    }

    edit.failed(id: first.id)
    #expect(edit.text == "edited")
    #expect(edit.base == "old")

    // Remote changes must not overwrite text that failed to save.
    edit.sync(remote: "remote", focused: false)
    #expect(edit.text == "edited")
    #expect(edit.base == "old")

    // Leaving retries sending the unsaved text instead of dropping it.
    let retry = edit.commit(remote: "remote", canSync: true)
    #expect(retry?.prompt == "edited")
    #expect(retry?.id != first.id)
  }

  @Test("Late failure of an earlier save does not disturb a newer save")
  func lateFailureDoesNotDisturbNewerSave() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected first save attempt")
      return
    }

    edit.text = "second"
    guard let second = edit.commit(remote: "old", canSync: false) else {
      Issue.record("Expected second save attempt")
      return
    }

    edit.failed(id: first.id)
    #expect(edit.base == "second")
    #expect(edit.commit(remote: "old", canSync: false) == nil)

    edit.succeeded(id: second.id, prompt: "second")
    #expect(edit.commit(remote: "second", canSync: true) == nil)
    #expect(edit.text == "second")
  }

  @Test("Second save failing after first succeeds restores base to the first confirmed prompt")
  func secondFailureRestoresConfirmedBase() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected first save attempt")
      return
    }

    edit.text = "second"
    guard let second = edit.commit(remote: "old", canSync: false) else {
      Issue.record("Expected second save attempt")
      return
    }

    edit.succeeded(id: first.id, prompt: "first")
    edit.failed(id: second.id)
    #expect(edit.base == "first")
    #expect(edit.text == "second")

    edit.sync(remote: "first", focused: false)
    #expect(edit.text == "second")
    #expect(edit.commit(remote: "first", canSync: true)?.prompt == "second")
  }

  @Test("Second save failing before first fails still treats text as unsaved against original base")
  func outOfOrderFailuresKeepOriginalConfirmedBase() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected first save attempt")
      return
    }

    edit.text = "second"
    guard let second = edit.commit(remote: "old", canSync: false) else {
      Issue.record("Expected second save attempt")
      return
    }

    edit.failed(id: second.id)
    edit.failed(id: first.id)
    #expect(edit.base == "old")

    edit.text = "first"
    #expect(edit.commit(remote: "old", canSync: true)?.prompt == "first")
  }

  @Test("Late failure after a newer save already succeeded does not undo the confirmed save")
  func lateFailureAfterNewerSuccessIsIgnored() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected first save attempt")
      return
    }

    edit.text = "second"
    guard let second = edit.commit(remote: "old", canSync: false) else {
      Issue.record("Expected second save attempt")
      return
    }

    edit.succeeded(id: second.id, prompt: "second")
    edit.failed(id: first.id)
    #expect(edit.base == "second")
    #expect(edit.text == "second")
    #expect(edit.commit(remote: "second", canSync: true) == nil)
  }

  @Test("Late success of an earlier save is ignored and does not update the shared store")
  func lateSuccessOfEarlierSaveIsIgnored() {
    var edit = RoutinePromptEdit(prompt: "old")
    edit.text = "first"
    guard let first = edit.commit(remote: "old", canSync: true) else {
      Issue.record("Expected first save attempt")
      return
    }

    edit.text = "second"
    guard let second = edit.commit(remote: "old", canSync: false) else {
      Issue.record("Expected second save attempt")
      return
    }

    let acceptedSecond = edit.succeeded(id: second.id, prompt: "second")
    let acceptedFirst = edit.succeeded(id: first.id, prompt: "first")
    #expect(acceptedSecond)
    #expect(!acceptedFirst)
    #expect(edit.base == "second")
    #expect(edit.text == "second")

    // Because the store was not overwritten with "first", subsequent sync keeps "second".
    edit.sync(remote: "second", focused: false)
    #expect(edit.text == "second")
    #expect(edit.commit(remote: "second", canSync: true) == nil)
  }
}
