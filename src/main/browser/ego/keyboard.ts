// Adapted from https://github.com/citrolabs/ego-lite/blob/aa6659cf86bb3e0e16625baa1d5785bbad0e38f5/package/ego-browser/src/driver/keyboard.ts
// Copyright (c) 2026 CitroLabs. MIT license in ./LICENSE.
const KEYS: Record<string, { vk: number; key: string; code: string; text: string }> = {
  Enter: { vk: 13, key: 'Enter', code: 'Enter', text: '\r' },
  Tab: { vk: 9, key: 'Tab', code: 'Tab', text: '\t' },
  Backspace: { vk: 8, key: 'Backspace', code: 'Backspace', text: '' },
  Escape: { vk: 27, key: 'Escape', code: 'Escape', text: '' },
  Delete: { vk: 46, key: 'Delete', code: 'Delete', text: '' },
  ' ': { vk: 32, key: ' ', code: 'Space', text: ' ' },
  ArrowLeft: { vk: 37, key: 'ArrowLeft', code: 'ArrowLeft', text: '' },
  ArrowUp: { vk: 38, key: 'ArrowUp', code: 'ArrowUp', text: '' },
  ArrowRight: { vk: 39, key: 'ArrowRight', code: 'ArrowRight', text: '' },
  ArrowDown: { vk: 40, key: 'ArrowDown', code: 'ArrowDown', text: '' },
  Home: { vk: 36, key: 'Home', code: 'Home', text: '' },
  End: { vk: 35, key: 'End', code: 'End', text: '' },
  PageUp: { vk: 33, key: 'PageUp', code: 'PageUp', text: '' },
  PageDown: { vk: 34, key: 'PageDown', code: 'PageDown', text: '' },
}

const PRINTABLE_CODE_RE = /^[A-Za-z0-9]$/
const ALT_MODIFIER = 1
const CTRL_MODIFIER = 2
const META_MODIFIER = 4
const SHIFT_MODIFIER = 8
const NON_TEXT_MODIFIERS = ALT_MODIFIER | CTRL_MODIFIER | META_MODIFIER
const INPUT_EVENT_DELAY_MS = 25

const MODIFIER_KEYS = [
  {
    bit: ALT_MODIFIER,
    key: 'Alt',
    code: 'AltLeft',
    windowsVirtualKeyCode: 18,
    location: 1,
  },
  {
    bit: CTRL_MODIFIER,
    key: 'Control',
    code: 'ControlLeft',
    windowsVirtualKeyCode: 17,
    location: 1,
  },
  {
    bit: META_MODIFIER,
    key: 'Meta',
    code: 'MetaLeft',
    windowsVirtualKeyCode: 91,
    location: 1,
  },
  {
    bit: SHIFT_MODIFIER,
    key: 'Shift',
    code: 'ShiftLeft',
    windowsVirtualKeyCode: 16,
    location: 1,
  },
] as const
export function keyDefinition(key: string) {
  const special = Object.hasOwn(KEYS, key) ? KEYS[key] : undefined
  if (special) {
    return special
  }
  if (key.length !== 1) {
    return { vk: 0, key, code: key, text: '' }
  }
  const vk = key.toUpperCase().codePointAt(0) ?? 0
  const code = PRINTABLE_CODE_RE.test(key)
    ? `${/[0-9]/.test(key) ? 'Digit' : 'Key'}${key.toUpperCase()}`
    : key
  return { vk, key, code, text: key }
}

function editingCommandsForKey(key: string, modifiers: number, platform: string) {
  const code = keyDefinition(key).code
  if (modifiers === 0 && key === 'Backspace') {
    return ['deleteBackward']
  }
  if (modifiers === 0 && key === 'Delete') {
    return ['deleteForward']
  }

  // Chromium does not infer macOS editing commands merely from the Meta bit.
  // These command names match Chromium's editor command registry and the
  // corresponding Playwright mappings.
  if (platform === 'darwin') {
    if (modifiers === META_MODIFIER) {
      const command = {
        KeyA: 'selectAll',
        KeyZ: 'undo',
      }[code]
      return command ? [command] : undefined
    }
    if (modifiers === (SHIFT_MODIFIER | META_MODIFIER) && code === 'KeyZ') {
      return ['redo']
    }
    return undefined
  }

  // Preserve select-all for the legacy numeric modifier API off macOS.
  if (modifiers === CTRL_MODIFIER && code === 'KeyA') {
    return ['selectAll']
  }
  return undefined
}

type Dispatch = (params: Record<string, unknown>) => Promise<unknown>
export async function pressKeyInPage(
  dispatch: Dispatch,
  stroke: {
    key: string
    code: string
    windowsVirtualKeyCode: number
    modifiers: number
    text?: string
  },
) {
  const { key, code, modifiers, windowsVirtualKeyCode } = stroke
  const emittedText = modifiers & NON_TEXT_MODIFIERS ? '' : stroke.text
  const commands = editingCommandsForKey(key, modifiers, process.platform)
  const base = {
    key,
    code,
    modifiers,
    windowsVirtualKeyCode,
    nativeVirtualKeyCode: windowsVirtualKeyCode,
  }
  let dispatchError: unknown
  let activeModifiers = 0
  const pressedModifiers = MODIFIER_KEYS.filter((modifier) => Boolean(modifiers & modifier.bit))
  let finalKeyDownAttempted = false
  try {
    for (const modifier of pressedModifiers) {
      activeModifiers |= modifier.bit
      await dispatch({
        type: 'rawKeyDown',
        key: modifier.key,
        code: modifier.code,
        modifiers: activeModifiers,
        windowsVirtualKeyCode: modifier.windowsVirtualKeyCode,
        location: modifier.location,
      })
    }

    finalKeyDownAttempted = true
    await dispatch({
      type: emittedText ? 'keyDown' : 'rawKeyDown',
      ...base,
      ...(emittedText ? { text: emittedText, unmodifiedText: emittedText } : {}),
      ...(commands ? { commands } : {}),
    })
    if (modifiers) await new Promise((resolve) => setTimeout(resolve, INPUT_EVENT_DELAY_MS))
    await dispatch({ type: 'keyUp', ...base })
    finalKeyDownAttempted = false
  } catch (error) {
    dispatchError = error
  } finally {
    // A timed-out send may still have reached Chromium. Release everything we
    // attempted to press so the page cannot inherit a stuck modifier state.
    if (finalKeyDownAttempted) {
      try {
        await dispatch({ type: 'keyUp', ...base })
      } catch (error) {
        dispatchError ||= error
      }
    }
    for (const modifier of [...pressedModifiers].reverse()) {
      activeModifiers &= ~modifier.bit
      try {
        await dispatch({
          type: 'keyUp',
          key: modifier.key,
          code: modifier.code,
          modifiers: activeModifiers,
          windowsVirtualKeyCode: modifier.windowsVirtualKeyCode,
          location: modifier.location,
        })
      } catch (error) {
        dispatchError ||= error
      }
    }
  }
  if (dispatchError) throw dispatchError
}
