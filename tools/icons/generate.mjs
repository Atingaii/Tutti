// 从 Kettu 桌面仓库的 @hugeicons/core-free-icons 生成 Android Compose 图标定义
// 用法：node tools/icons/generate.mjs <Kettu 仓库路径>
import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../..')
const checkout = process.argv[2]
if (!checkout) {
  console.error('用法: node tools/icons/generate.mjs <Kettu 仓库路径>')
  process.exit(1)
}

const list = JSON.parse(readFileSync(join(here, 'icons.json'), 'utf8'))
const huge = join(resolve(checkout), 'node_modules/@hugeicons/core-free-icons/dist/esm')

const f = (v) => {
  const r = Math.round(Number(v) * 1e4) / 1e4
  return Object.is(r, -0) ? '0' : String(r)
}

const enumName = (name) =>
  name
    .split('-')
    .map((p) => p.charAt(0).toUpperCase() + p.slice(1))
    .join('')

function elementToPath(tag, a) {
  if (tag === 'path' && a.d) return a.d
  if (tag === 'circle') {
    const cx = Number(a.cx ?? 0)
    const cy = Number(a.cy ?? 0)
    const r = Number(a.r ?? 0)
    return `M${f(cx - r)} ${f(cy)}A${f(r)} ${f(r)} 0 1 0 ${f(cx + r)} ${f(cy)}A${f(r)} ${f(r)} 0 1 0 ${f(cx - r)} ${f(cy)}Z`
  }
  if (tag === 'ellipse') {
    const cx = Number(a.cx ?? 0)
    const cy = Number(a.cy ?? 0)
    const rx = Number(a.rx ?? 0)
    const ry = Number(a.ry ?? 0)
    return `M${f(cx - rx)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(cx + rx)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(cx - rx)} ${f(cy)}Z`
  }
  if (tag === 'rect') {
    const x = Number(a.x ?? 0)
    const y = Number(a.y ?? 0)
    const w = Number(a.width ?? 0)
    const h = Number(a.height ?? 0)
    const rx = Math.min(Number(a.rx ?? a.ry ?? 0), w / 2)
    const ry = Math.min(Number(a.ry ?? rx), h / 2)
    if (!rx || !ry) return `M${f(x)} ${f(y)}H${f(x + w)}V${f(y + h)}H${f(x)}Z`
    return `M${f(x + rx)} ${f(y)}H${f(x + w - rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w)} ${f(y + ry)}V${f(y + h - ry)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w - rx)} ${f(y + h)}H${f(x + rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x)} ${f(y + h - ry)}V${f(y + ry)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + rx)} ${f(y)}Z`
  }
  if (tag === 'line') {
    return `M${f(a.x1 ?? 0)} ${f(a.y1 ?? 0)}L${f(a.x2 ?? 0)} ${f(a.y2 ?? 0)}`
  }
  if (tag === 'polyline' || tag === 'polygon') {
    const p = String(a.points ?? '').trim().split(/[\s,]+/).map(Number)
    if (p.length < 2) return null
    let d = `M${f(p[0])} ${f(p[1])}`
    for (let i = 2; i < p.length; i += 2) d += `L${f(p[i])} ${f(p[i + 1])}`
    return tag === 'polygon' ? `${d}Z` : d
  }
  return null
}

const entries = []
for (const [name, entry] of Object.entries(list)) {
  const exportName = typeof entry === 'string' ? entry : entry.icon
  const fill = typeof entry === 'string' ? false : Boolean(entry.fill)
  const file = join(huge, exportName.endsWith('Icon') ? exportName : `${exportName}Icon`) + '.js'
  const { default: elements } = await import(pathToFileURL(file).href)
  const paths = []
  for (const [tag, a] of elements) {
    const d = elementToPath(tag, a)
    if (!d) continue
    const width = a.strokeWidth ? Number(a.strokeWidth) : 1.8
    const cap = a.strokeLinecap ?? 'round'
    const joinStyle = a.strokeLinejoin ?? 'round'
    paths.push({ d, width, cap, join: joinStyle, fill })
  }
  entries.push({ name, id: enumName(name), paths })
}

const esc = (s) => s.replace(/\\/g, '\\\\').replace(/"/g, '\\"')

let out = `// 由 tools/icons/generate.mjs 从桌面端 Hugeicons 自动生成，请勿手动编辑。
package cn.sparkon.tutti.theme

/** 单条矢量路径数据，对应 24x24 视口中的 Hugeicons 元素。 */
data class IconPathData(
    val d: String,
    val strokeWidth: Float = 1.8f,
    val filled: Boolean = false,
)

/** Kettu 全量图标集合，与桌面端和 iOS 端 Hugeicons 保持 1:1 映射。 */
enum class KettuIcon(val key: String, val paths: List<IconPathData>) {
`

for (const e of entries) {
  const items = e.paths
    .map((p) => {
      const parts = [`"${esc(p.d)}"`]
      if (p.width !== 1.8) parts.push(`strokeWidth = ${p.width}f`)
      if (p.fill) parts.push(`filled = true`)
      return `IconPathData(${parts.join(', ')})`
    })
    .join(', ')
  out += `    ${e.id}("${e.name}", listOf(${items})),\n`
}

out += `;
    companion object {
        private val byKey = entries.associateBy { it.key }
        fun fromKey(key: String): KettuIcon? = byKey[key]
    }
}
`

const target = join(root, 'app/src/main/kotlin/sh/kettu/android/theme/KettuIcons.kt')
writeFileSync(target, out)
console.log(`已生成 ${entries.length} 个 Hugeicons 到 ${target}`)
