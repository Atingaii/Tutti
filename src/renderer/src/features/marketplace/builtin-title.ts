import {
  communityName as rawName,
  communityDescription as rawDescription,
  type CommunityItem,
} from '@shared/market-community'
import { displayTitle } from '@shared/marketplace'
import { productName } from '@renderer/lib/product'
import { nativePluginLocaleText as localize, type NativePluginRecord } from '@shared/native-plugins'
import { tuttiCatalog, tuttiText } from '@shared/workspace-brand'

export function builtinSkillName(id: string): string {
  return productName === 'Tutti' ? id.replace(/^kettu-/, 'tutti-') : id
}

export function builtinSkillTitle(id: string): string {
  return displayTitle(builtinSkillName(id))
}

export function builtinDescription(copy: string): string {
  return productName === 'Tutti' ? tuttiText(copy) : copy
}

export function nativePluginLocaleText(manifest: NativePluginRecord['manifest'], locale: string) {
  const text = localize(manifest, locale)
  return productName === 'Tutti' && manifest.official ? tuttiCatalog(text) : text
}

type Publisher = Partial<Pick<CommunityItem, 'official' | 'handle'>>

export function workspacePublisher(item: Publisher): boolean {
  return (
    productName === 'Tutti' &&
    !!item.official &&
    (item.handle === 'kettu-labs' || item.handle === 'kettu')
  )
}

export function communityName(
  item: Parameters<typeof rawName>[0] & Publisher,
  locale: string,
): string {
  const name = rawName(item, locale)
  return workspacePublisher(item) ? tuttiText(name) : name
}

export function communityDescription(
  item: Parameters<typeof rawDescription>[0] & Publisher,
  locale: string,
): string | null {
  const text = rawDescription(item, locale)
  return text && workspacePublisher(item) ? tuttiText(text) : text
}
