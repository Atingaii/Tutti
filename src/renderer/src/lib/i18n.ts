import { productName } from './product'
import i18next from 'i18next'
import { initReactI18next } from 'react-i18next'
import {
  addLocaleFormats,
  i18nOptions,
  resolveLocale,
  type LanguageSetting,
  type Locale,
} from '@shared/locale'
import { initialLocale, initialResources, loadLocale } from '@renderer/lib/locale-resources'

// Tests run without the preload.
export const systemLocale: Locale = globalThis.window?.kettu?.systemLocale ?? 'en'

const options = i18nOptions(initialLocale, initialResources, 'common')
void i18next.use(initReactI18next).init({
  ...options,
  interpolation: { ...options.interpolation, defaultVariables: { productName } },
})

addLocaleFormats(i18next)
export const i18n = i18next

/** The language the interface shows now. */
export function currentLocale(): Locale {
  return i18next.language as Locale
}

let requested = initialLocale
const loaded = new Set<Locale>([initialLocale])

/** Switches every `useTranslation` component, the Intl formats and `<html lang>`. */
export function applyLanguage(language: LanguageSetting): void {
  const locale = resolveLocale(language, systemLocale)
  requested = locale
  if (loadLocale && !loaded.has(locale)) {
    void loadLocale(locale)
      .then((resources) => {
        if (requested !== locale || loaded.has(locale)) return
        for (const [ns, messages] of Object.entries(resources[locale]!)) {
          i18next.addResourceBundle(locale, ns, messages)
        }
        loaded.add(locale)
        applyLanguage(locale)
      })
      .catch(() => {
        // Leave the current translations in place if the network drops during a switch.
      })
    return
  }
  // lang also picks the Han glyphs from the font stack.
  if (typeof document !== 'undefined') document.documentElement.lang = locale
  if (i18next.language !== locale) void i18next.changeLanguage(locale)
}
