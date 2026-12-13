import inkSheetsUrl from '../../../../resources/app-icons/ink-sheets.png'
import inkUrl from '../../../../resources/app-icons/ink.png'
import orangeFlatUrl from '../../../../resources/app-icons/orange-flat.png'
import origamiIndigoUrl from '../../../../resources/app-icons/origami-indigo.png'
import origamiInkUrl from '../../../../resources/app-icons/origami-ink.png'
import origamiKettuUrl from '../../../../resources/app-icons/origami-kettu.png'
import origamiNightUrl from '../../../../resources/app-icons/origami-night.png'
import origamiOrangeUrl from '../../../../resources/app-icons/origami-orange.png'
import origamiPaperUrl from '../../../../resources/app-icons/origami-paper.png'
import origamiRoseUrl from '../../../../resources/app-icons/origami-rose.png'
import origamiSageUrl from '../../../../resources/app-icons/origami-sage.png'
import origamiWarmUrl from '../../../../resources/app-icons/origami-warm.png'
import paperSheetsUrl from '../../../../resources/app-icons/paper-sheets.png'
import paperUrl from '../../../../resources/app-icons/paper.png'
import { productIcon } from './product'
import { DEFAULT_SETTINGS, normalizeAppIcon, type AppIcon } from '@shared/settings'

/** Packaged preview URL for each selectable desktop app icon. */
export const APP_ICON_URLS: Readonly<Record<AppIcon, string>> = {
  kettu: productIcon,
  ink: inkUrl,
  paper: paperUrl,
  'orange-flat': orangeFlatUrl,
  'ink-sheets': inkSheetsUrl,
  'paper-sheets': paperSheetsUrl,
  'origami-kettu': origamiKettuUrl,
  'origami-warm': origamiWarmUrl,
  'origami-orange': origamiOrangeUrl,
  'origami-ink': origamiInkUrl,
  'origami-paper': origamiPaperUrl,
  'origami-night': origamiNightUrl,
  'origami-sage': origamiSageUrl,
  'origami-indigo': origamiIndigoUrl,
  'origami-rose': origamiRoseUrl,
}

/** Resolves an icon id (or legacy `'default'`) to its preview URL, falling back to `kettu`. */
export function appIconUrl(icon: AppIcon | string | null | undefined): string {
  const normalized = normalizeAppIcon(icon) ?? DEFAULT_SETTINGS.appearance.appIcon
  return APP_ICON_URLS[normalized]
}
