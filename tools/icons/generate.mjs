// Writes the app's icons, the desktop's Hugeicons set, as custom SF Symbols in
// Kettu/Theme/Icons.xcassets, one symbolset per name in tools/icons/icons.json, their names for
// `Image(icon:)` and the debug gallery's list of them.
//
//   node tools/icons/generate.mjs <Kettu checkout>
//   node tools/icons/generate.mjs <Kettu checkout> --import <kit/icons.mjs>
//
// The Kettu checkout is the public code repository with its node_modules installed, where
// @hugeicons/core-free-icons lives. --import first adds every alias of the hi-fi kit's icon list
// to icons.json. To add an icon, add "name": "HugeiconsExportName" to icons.json and run it again;
// "name": { "icon": "HugeiconsExportName", "fill": true } draws it filled in.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../..')
const args = process.argv.slice(2)
const checkout = args[0]
if (!checkout) {
  console.error('usage: node tools/icons/generate.mjs <Kettu checkout> [--import <kit/icons.mjs>]')
  process.exit(1)
}
const listFile = join(here, 'icons.json')
const list = JSON.parse(readFileSync(listFile, 'utf8'))

const importAt = args.indexOf('--import')
if (importAt >= 0) {
  const { ICONS } = await import(pathToFileURL(resolve(args[importAt + 1])).href)
  Object.assign(list, ICONS)
  const sorted = Object.fromEntries(Object.entries(list).sort(([a], [b]) => a.localeCompare(b)))
  writeFileSync(listFile, JSON.stringify(sorted, null, 2) + '\n')
}

const huge = join(resolve(checkout), 'node_modules/@hugeicons/core-free-icons/dist/esm')
const icons = {}
for (const [name, entry] of Object.entries(list)) {
  // An entry is a Hugeicons export name, { "icon": name, "fill": true } for a filled variant,
  // or { "elements": [...] } for a bespoke 24x24 icon matching the kit's stroke geometry.
  let elements
  let fill = false
  if (typeof entry === 'object' && Array.isArray(entry.elements)) {
    elements = entry.elements
    fill = Boolean(entry.fill)
  } else {
    const exportName = typeof entry === 'string' ? entry : entry.icon
    fill = typeof entry === 'string' ? false : Boolean(entry.fill)
    const file = join(huge, exportName.endsWith('Icon') ? exportName : exportName + 'Icon') + '.js'
    ;({ default: elements } = await import(pathToFileURL(file).href))
  }
  icons[name] = elements.map(([tag, a]) => ({
    tag,
    d: a.d,
    cx: a.cx && Number(a.cx),
    cy: a.cy && Number(a.cy),
    r: a.r && Number(a.r),
    rx: a.rx && Number(a.rx),
    ry: a.ry && Number(a.ry),
    cap: a.strokeLinecap ?? 'butt',
    join: a.strokeLinejoin ?? 'miter',
    transform: a.transform,
    width: a.strokeWidth && Number(a.strokeWidth),
    fill,
  }))
}

// The gallery's list of every icon, so it shows what the catalog holds.
const camel = (n) => n.replace(/-([a-z0-9])/g, (_, c) => c.toUpperCase())
const names = Object.keys(list)
writeFileSync(
  join(root, 'Kettu/Common/KitGalleryIcons.swift'),
  `// Written by tools/icons/generate.mjs; do not edit.\n#if DEBUG\n  import SwiftUI\n\n  enum KitGalleryIcons {\n    static let all: [(String, ImageResource)] = [\n${names.map((n) => `      ("${n}", .${camel(n)}),`).join('\n')}\n    ]\n  }\n#endif\n`,
)

// The names behind each icon's ImageResource, so `Image(icon:)` can draw it as a decorative image.
writeFileSync(
  join(root, 'Kettu/Theme/IconNames.swift'),
  `// Written by tools/icons/generate.mjs; do not edit.\nimport SwiftUI\n\nextension ImageResource {\n  static let iconNames: [ImageResource: String] = [\n${names.map((n) => `    .${camel(n)}: "${n}",`).join('\n')}\n  ]\n}\n`,
)

const tmp = join(mkdtempSync(join(tmpdir(), 'kettu-icons-')), 'icons.json')
writeFileSync(tmp, JSON.stringify(icons))
execFileSync('swift', [join(here, 'symbols.swift'), tmp, join(root, 'Kettu/Theme/Icons.xcassets')], {
  stdio: 'inherit',
})
