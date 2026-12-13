import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import type { Plugin } from 'vite'

// Keep English fallback entries for missing translations, including plural variants.
function missing(source: unknown, translated: unknown): unknown {
  if (translated === undefined) return source
  if (!source || typeof source !== 'object' || !translated || typeof translated !== 'object') {
    return undefined
  }
  const out: Record<string, unknown> = {}
  for (const [key, value] of Object.entries(source)) {
    const fallback = missing(value, (translated as Record<string, unknown>)[key])
    if (fallback !== undefined) out[key] = fallback
  }
  return Object.keys(out).length ? out : undefined
}

export function workspaceCatalog(root: string, brand: (messages: unknown) => unknown): Plugin {
  const prefix = 'virtual:tutti-catalog/'
  return {
    name: 'tutti:workspace-catalog',
    resolveId(id) {
      if (id === prefix + 'en' || id === prefix + 'zh-CN') return '\0' + id
    },
    async load(id) {
      if (!id.startsWith('\0' + prefix)) return
      const locale = id.slice(prefix.length + 1)
      const files = (await readdir(join(root, 'en')))
        .filter(
          (file) =>
            file.endsWith('.json') && !/^(main|host|hosts|island|viewers|tray)\.json$/.test(file),
        )
        .sort()
      const read = async (language: string, file: string): Promise<unknown> => {
        const path = join(root, language, file)
        this.addWatchFile(path)
        return JSON.parse(await readFile(path, 'utf8'))
      }
      const en: Record<string, unknown> = {}
      const messages: Record<string, unknown> = {}
      for (const file of files) {
        const ns = file.slice(0, -5)
        const english = await read('en', file)
        if (locale === 'en') en[ns] = english
        else {
          messages[ns] = await read(locale, file)
          en[ns] = missing(english, messages[ns]) ?? {}
        }
      }
      const resources = locale === 'en' ? { en } : { en, [locale]: messages }
      return 'export default ' + JSON.stringify(brand(resources))
    },
  }
}
