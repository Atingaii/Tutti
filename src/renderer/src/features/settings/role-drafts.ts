import type { RoleDraft } from '@shared/agent-host'
import type { MarketRoleItem } from '@shared/marketplace'
import { isRoleSlug } from '@shared/plugins'
import { loadKettuRoles } from '@renderer/stores/tutti-roles'
import type { HostScope } from '@renderer/stores/host-scope'
import type { RoleTemplateDraft } from '@renderer/stores/marketplace'
import type { TemplateChoice } from '../bots/use-bot-template'

export const blank: RoleDraft = {
  slug: '',
  title: '',
  description: '',
  suggests: {},
  needs: { skills: [], mcp: [] },
  body: '',
}
export type Editor = Pick<RoleTemplateDraft, 'kind' | 'initial'> & { kept?: RoleTemplateDraft }

export function forgetDraft(scope: HostScope, kept?: RoleTemplateDraft) {
  if (!kept) return
  scope.useMarketplaceStore.setState((s) => ({
    roleDrafts: s.roleDrafts.filter((r) => r !== kept),
  }))
}

export function freeSlug(source: string, roles: MarketRoleItem[]) {
  const taken = new Set(
    roles.filter((r) => r.origin === 'user').map((r) => r.name.split(':').pop()!.toLowerCase()),
  )
  const stem = (isRoleSlug(source) ? source : 'custom-role').slice(0, 54).replace(/[._-]+$/, '')
  if (!taken.has(stem.toLowerCase())) return stem
  let index = 2
  while (taken.has(stem.toLowerCase() + '-' + index)) index++
  return stem + '-' + index
}

export async function refreshRoles(scope: HostScope) {
  await Promise.all([
    scope.useMarketplaceStore.getState().loadCommandsAndRoles(),
    loadKettuRoles(scope.hostId, { refresh: true }),
  ])
}

export interface TemplateFromBot {
  name: string
  handle: string
  body: string
}

export function newTemplate(
  scope: HostScope,
  roles: MarketRoleItem[],
  choice: TemplateChoice,
): Editor {
  if (choice.kind === 'saved') {
    const source = choice.source
    const enabled = scope.useSettingsStore.getState().settings.marketplace
    const included = (kind: 'skills' | 'mcp') =>
      source.needs[kind].filter((name) =>
        enabled[kind].some((tool) => tool.on && tool.name === name),
      )
    const needs = { skills: included('skills'), mcp: included('mcp') }
    return {
      kind: 'copy',
      initial: {
        ...source,
        needs,
        version: undefined,
        slug: freeSlug(source.slug, roles),
      },
    }
  }

  const initial =
    choice.kind === 'example'
      ? {
          ...blank,
          slug: freeSlug(choice.spec.id, roles),
          title: choice.title,
          description: choice.description,
          body: choice.body,
        }
      : { ...blank, slug: freeSlug('custom-role', roles) }
  return { kind: 'new', initial }
}
