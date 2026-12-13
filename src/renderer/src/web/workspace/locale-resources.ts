import { isLocale, matchLocale, type Locale } from '@shared/locale'
import type { Resource } from 'i18next'
import { webBase } from '../base'

export async function loadLocale(locale: Locale): Promise<Resource> {
  const catalog =
    locale === 'zh-CN'
      ? await import('virtual:tutti-catalog/zh-CN')
      : await import('virtual:tutti-catalog/en')
  return catalog.default
}

const saved = webBase.settings.current().general.language
export const initialLocale = isLocale(saved) ? saved : matchLocale(navigator.languages)
// The renderer reads translated labels during module evaluation.
export const initialResources: Resource = {}
export const localeReady = loadLocale(initialLocale).then((resources) => {
  Object.assign(initialResources, resources)
})
