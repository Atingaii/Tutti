// Adapted from https://github.com/KettuAI/Kettu/blob/eb217083e/src/daemon/settings-guard.ts
import type { SettingsStore } from '../main/settings'
import { SettingsError } from '../main/settings-schema'
import { ControlError } from './control'

export function requireWritableDaemonSettings(settings: SettingsStore): void {
  if (settings.cannotSaveReason) throw new ControlError('unavailable', settings.cannotSaveReason)
}

export async function flushDaemonSettings(settings: SettingsStore): Promise<void> {
  try {
    await settings.flush({ throwOnError: true })
  } catch {
    throw new ControlError('unavailable', 'Could not save settings.json')
  }
}

export async function saveDaemonSettings(settings: SettingsStore, patch: unknown): Promise<void> {
  requireWritableDaemonSettings(settings)
  try {
    settings.update(patch)
  } catch (error) {
    if (error instanceof SettingsError) throw new ControlError('invalid_params', error.message)
    throw error
  }
  await flushDaemonSettings(settings)
}
