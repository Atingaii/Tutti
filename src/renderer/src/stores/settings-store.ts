import { personalPatch, savePreferences } from './account-preferences'
import { create } from 'zustand'
import { DEFAULT_SETTINGS, type SettingsFile, type SettingsPatch } from '@shared/settings'

export interface SettingsStore {
  settings: SettingsFile
  loaded: boolean
  readFailed?: boolean
  update(patch: SettingsPatch): Promise<void>
}

export const useSettingsStore = create<SettingsStore>()(() => ({
  settings: DEFAULT_SETTINGS,
  loaded: false,
  async update(patch) {
    if (patch.usage || patch.terminal || patch.general?.documentProjectFiles !== undefined) {
      await savePreferences(personalPatch(patch))
    }
    const settings = await window.tutti.settings.update(patch)
    useSettingsStore.setState({ settings })
  },
}))
