import type { Resource } from 'i18next'
import type { Locale } from '@shared/locale'
import { tuttiCatalog } from '@shared/workspace-brand'
import { productName } from './product'

// Both languages are bundled: together they are small, and loading one on demand would hold the
// first paint. Main, the hosts, the artifact type viewers and the menu bar panel translate their
// own namespaces.
const files = import.meta.glob<Record<string, unknown>>(
  ['@shared/locales/*/*.json', '!@shared/locales/*/{main,host,hosts,island,viewers,tray}.json'],
  { eager: true, import: 'default' },
)

function resources(): Resource {
  const out: Resource = {}
  for (const [path, messages] of Object.entries(files)) {
    const [, locale, ns] = /\/([^/]+)\/([^/]+)\.json$/.exec(path)!
    ;(out[locale!] ??= {})[ns!] = messages
  }
  return productName === 'Tutti' ? tuttiCatalog(out) : out
}

export const initialLocale: Locale = globalThis.window?.kettu?.systemLocale ?? 'en'
export const initialResources = resources()
export const loadLocale: ((locale: Locale) => Promise<Resource>) | undefined = undefined
