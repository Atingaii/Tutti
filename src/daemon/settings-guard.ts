// Adapted from https://github.com/KettuAI/Kettu/blob/eb217083e/src/daemon/settings-guard.ts
import { JsonFileConflictError } from '../main/json-file'
import type { SettingsStore } from '../main/settings'
import { SettingsError } from '../main/settings-schema'
import { ControlError } from './control'

export async function requireWritableDaemonSettings(settings: SettingsStore): Promise<void> {
  if (settings.cannotSaveReason) throw new ControlError('unavailable', settings.cannotSaveReason)
  try {
    await settings.assertFileUnchanged()
  } catch (error) {
    throw settingsSaveError(error)
  }
}

export async function flushDaemonSettings(settings: SettingsStore): Promise<void> {
  try {
    await settings.flush({ throwOnError: true })
  } catch (error) {
    throw settingsSaveError(error)
  }
}

export function saveDaemonSettings(settings: SettingsStore, patch: unknown): Promise<void> {
  return changeDaemonSettings(settings, () => {
    settings.update(patch)
  })
}

export async function changeDaemonSettings<T>(
  settings: SettingsStore,
  change: () => T,
): Promise<T> {
  await requireWritableDaemonSettings(settings)
  let result: T
  try {
    result = change()
  } catch (error) {
    if (error instanceof SettingsError) throw new ControlError('invalid_params', error.message)
    throw error
  }
  await flushDaemonSettings(settings)
  return result
}

function settingsSaveError(error: unknown): ControlError {
  const message =
    error instanceof JsonFileConflictError
      ? `${error.message}. Restart the daemon if it is running, then retry.`
      : 'Could not save settings.json'
  return new ControlError('unavailable', message)
}
