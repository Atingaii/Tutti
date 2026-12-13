import { create } from 'zustand'
import {
  isAccountPreferences,
  type AccountPreferences,
  isAccountSidebar,
  type AccountSidebar,
} from '@shared/remote/workspace'
import type { SettingsFile, SettingsPatch } from '@shared/settings'
import type { WorkspaceSnapshot } from '@renderer/web/workspace/api'

interface Profile {
  account: string
  session: string
  primary: string | null
  machines: string[]
  sidebarLayout?: AccountSidebar
  preferences: AccountPreferences
}

export const useProfile = create(() => ({ profile: null as Profile | null, incomplete: false }))
let writes = 0
let generation = 0
export function preferenceGeneration(): number {
  return generation
}

export function receiveProfile(snapshot: WorkspaceSnapshot, primary: string | null): void {
  const previous = useProfile.getState().profile
  const stale =
    previous?.session === snapshot.sessionId &&
    (writes > 0 || (snapshot.preferenceGeneration ?? 0) < generation)
  const profile: Profile = {
    account: snapshot.account.id,
    session: snapshot.sessionId,
    primary,
    machines: snapshot.machines.map((m) => m.id),
    sidebarLayout: stale ? previous.sidebarLayout : snapshot.sidebarLayout,
    preferences: stale ? previous.preferences : (snapshot.preferences ?? {}),
  }
  if (JSON.stringify(previous) !== JSON.stringify(profile)) useProfile.setState({ profile })
}

let pending = Promise.resolve()
export async function savePreferences(patch: AccountPreferences): Promise<void> {
  const session = useProfile.getState().profile?.session
  if (!session || !Object.keys(patch).length) return
  writes++
  const save = pending
    .then(async () => {
      const { workspaceWrite } = await import('@renderer/web/workspace/api')
      const result = await workspaceWrite('/preferences', 'PUT', patch, session)
      const preferences: unknown = await result.json()
      if (!isAccountPreferences(preferences)) throw new Error('Invalid account preferences')
      const current = useProfile.getState().profile
      if (current?.session === session)
        useProfile.setState({ profile: { ...current, preferences } })
    })
    .finally(() => {
      writes--
      generation++
    })
  pending = save.catch(() => {})
  return save
}

export function saveSidebar(patch: AccountSidebar): Promise<void> {
  const session = useProfile.getState().profile?.session
  if (!session || !isAccountSidebar(patch)) return Promise.resolve()
  writes++
  const save = pending
    .then(async () => {
      const { workspaceWrite } = await import('@renderer/web/workspace/api')
      if (useProfile.getState().profile?.session !== session) return
      const response = await workspaceWrite('/sidebar', 'PUT', patch, session)
      const sidebarLayout: unknown = await response.json()
      if (!isAccountSidebar(sidebarLayout)) throw new Error('Invalid sidebar order')
      const current = useProfile.getState().profile
      if (current?.session === session)
        useProfile.setState({ profile: { ...current, sidebarLayout } })
    })
    .finally(() => {
      writes--
      generation++
    })
  pending = save.catch(() => {})
  return save
}

const display = ['sidebar', 'indicators', 'tokenUnit', 'limits'] as const
const terminal = ['fontSize', 'fontFamily', 'ctrlCopyPaste'] as const
export function personalPatch(patch: SettingsPatch): AccountPreferences {
  const result: AccountPreferences = {}
  for (const key of terminal) {
    const value = patch.terminal?.[key]
    if (value !== undefined) Object.assign(result, { [key]: value })
  }
  for (const key of display) {
    const value = patch.usage?.[key]
    if (value !== undefined) Object.assign(result, { [key]: value })
  }
  if (patch.general?.documentProjectFiles !== undefined)
    result.documentProjectFiles = patch.general.documentProjectFiles
  return result
}

export function clientPatch(settings: SettingsFile, prefs: AccountPreferences): SettingsPatch {
  const patch: SettingsPatch = {}
  for (const key of terminal) {
    if (prefs[key] !== undefined && prefs[key] !== (settings.terminal[key] ?? null))
      patch.terminal = { ...patch.terminal, [key]: prefs[key] }
  }
  for (const key of display) {
    if (
      prefs[key] !== undefined &&
      JSON.stringify(prefs[key]) !== JSON.stringify(settings.usage[key])
    )
      patch.usage = { ...patch.usage, [key]: prefs[key] }
  }
  return patch
}
