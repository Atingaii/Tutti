// 从桌面端 React Agent 标志自动生成 Android 端 Kotlin 矢量图层定义（AgentMarkArt.kt）
// 用法：node tools/agent-marks/generate.mjs <Kettu 仓库路径>
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../..')
const checkout = process.argv[2] && resolve(process.argv[2])
if (!checkout) {
  console.error('用法: node tools/agent-marks/generate.mjs <Kettu 仓库路径>')
  process.exit(1)
}
const marksDir = join(checkout, 'src/renderer/src/components/agents/marks')
const req = createRequire(join(checkout, 'package.json'))

const { createServer } = req('vite')
const server = await createServer({
  configFile: false,
  root: checkout,
  logLevel: 'error',
  appType: 'custom',
  server: { middlewareMode: true, hmr: false, ws: false },
  esbuild: { jsx: 'automatic' },
  optimizeDeps: { noDiscovery: true, include: [] },
})
const { AGENT_MARKS } = await server.ssrLoadModule(join(marksDir, 'index.ts'))
const { createElement } = req('react')
const { renderToStaticMarkup } = req('react-dom/server')
const render = (Body, viewBox, mono) =>
  renderToStaticMarkup(createElement('svg', { viewBox }, createElement(Body, { mono })))

const index = readFileSync(join(marksDir, 'index.ts'), 'utf8')
const files = Object.fromEntries([...index.matchAll(/import \* as (\w+) from '\.\/([\w-]+)'/g)].map((m) => [m[1], m[2]]))
const table = index.slice(index.indexOf('AGENT_MARKS'))
const harnessFile = {}
for (const m of table.matchAll(/^\s+(?:'([\w-]+)'|(\w+))(?:: (\w+))?,$/gm)) {
  const harness = m[1] ?? m[2]
  harnessFile[harness] = files[m[3] ?? m[2]]
}

const tokens = readFileSync(join(checkout, 'src/renderer/src/styles/tokens.css'), 'utf8')
function block(selector) {
  const start = tokens.indexOf(selector)
  let depth = 0
  for (let i = tokens.indexOf('{', start); i < tokens.length; i++) {
    if (tokens[i] === '{') depth++
    if (tokens[i] === '}' && --depth === 0) return tokens.slice(start, i)
  }
  throw new Error(`未闭合 ${selector}`)
}
const vars = (text) => Object.fromEntries([...text.matchAll(/(--brand-[\w-]+):\s*(#[0-9a-fA-F]{3,6});/g)].map((m) => [m[1], m[2]]))
const light = vars(block("[data-theme='light'] {"))
const dark = { ...light, ...vars(block("[data-theme='dark'] {")) }

const hex = (value) => {
  let h = value.slice(1)
  if (h.length === 3) h = [...h].map((c) => c + c).join('')
  return '0xFF' + h.toUpperCase()
}
const NAMED = { white: '#ffffff', black: '#000000' }

function color(value) {
  const v = value.match(/^var\((--[\w-]+)\)$/)
  if (v) return { light: hex(light[v[1]]), dark: hex(dark[v[1]]) }
  const named = NAMED[value] ?? value
  return { light: hex(named), dark: hex(named) }
}

function paint(value, defs) {
  if (value == null || value === 'none') return null
  if (value === 'currentColor') return { ink: true }
  const url = value.match(/^url\(#(.+)\)$/)
  if (url) return { gradient: defs.gradients[url[1]] }
  return { color: color(value) }
}

function unescape(text) {
  return text
    .replace(/&quot;/g, '"')
    .replace(/&#x27;/g, "'")
    .replace(/&#39;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&')
}

function parse(markup) {
  const rootNode = { name: '#root', attrs: {}, children: [] }
  const stack = [rootNode]
  const re = /<(\/?)([\w:-]+)((?:\s+[\w:-]+="[^"]*")*)\s*(\/?)>|([^<]+)/g
  for (const m of markup.matchAll(re)) {
    if (m[5] !== undefined) {
      stack.at(-1).children.push({ name: '#text', text: unescape(m[5]) })
      continue
    }
    if (m[1]) {
      stack.pop()
      continue
    }
    const attrs = Object.fromEntries([...m[3].matchAll(/([\w:-]+)="([^"]*)"/g)].map((a) => [a[1], unescape(a[2])]))
    const node = { name: m[2], attrs, children: [] }
    stack.at(-1).children.push(node)
    if (!m[4]) stack.push(node)
  }
  return rootNode.children[0]
}

const num = (v, fallback = 0) => {
  if (v == null || v === '') return fallback
  if (typeof v === 'string' && v.endsWith('%')) return parseFloat(v) / 100
  return parseFloat(v)
}

const IDENTITY = [1, 0, 0, 1, 0, 0]
const multiply = (m, n) => [
  m[0] * n[0] + m[2] * n[1],
  m[1] * n[0] + m[3] * n[1],
  m[0] * n[2] + m[2] * n[3],
  m[1] * n[2] + m[3] * n[3],
  m[0] * n[4] + m[2] * n[5] + m[4],
  m[1] * n[4] + m[3] * n[5] + m[5],
]

function transform(text) {
  let m = IDENTITY
  if (!text) return m
  for (const [, name, args] of text.matchAll(/(\w+)\s*\(([^)]*)\)/g)) {
    const a = args.split(/[\s,]+/).filter(Boolean).map(Number)
    let t
    if (name === 'matrix') t = a
    else if (name === 'translate') t = [1, 0, 0, 1, a[0], a[1] ?? 0]
    else if (name === 'scale') t = [a[0], 0, 0, a[1] ?? a[0], 0, 0]
    else if (name === 'rotate') {
      const r = (a[0] * Math.PI) / 180
      const rot = [Math.cos(r), Math.sin(r), -Math.sin(r), Math.cos(r), 0, 0]
      t = a.length > 1 ? multiply(multiply([1, 0, 0, 1, a[1], a[2]], rot), [1, 0, 0, 1, -a[1], -a[2]]) : rot
    } else {
      throw new Error(`未知变换 ${name}`)
    }
    m = multiply(m, t)
  }
  return m
}

function geometry(node) {
  const a = node.attrs
  const f = (v) => String(Math.round(v * 1e5) / 1e5)
  switch (node.name) {
    case 'path':
      return a.d
    case 'rect': {
      const x = num(a.x), y = num(a.y), w = num(a.width), h = num(a.height)
      let rx = a.rx != null ? num(a.rx) : a.ry != null ? num(a.ry) : 0
      let ry = a.ry != null ? num(a.ry) : rx
      rx = Math.min(rx, w / 2)
      ry = Math.min(ry, h / 2)
      if (!rx || !ry) return `M${f(x)} ${f(y)}H${f(x + w)}V${f(y + h)}H${f(x)}Z`
      return `M${f(x + rx)} ${f(y)}H${f(x + w - rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w)} ${f(y + ry)}V${f(y + h - ry)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w - rx)} ${f(y + h)}H${f(x + rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x)} ${f(y + h - ry)}V${f(y + ry)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + rx)} ${f(y)}Z`
    }
    case 'circle':
    case 'ellipse': {
      const cx = num(a.cx), cy = num(a.cy)
      const rx = node.name === 'circle' ? num(a.r) : num(a.rx)
      const ry = node.name === 'circle' ? num(a.r) : num(a.ry)
      return `M${f(cx - rx)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(cx + rx)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(cx - rx)} ${f(cy)}Z`
    }
    case 'line':
      return `M${f(num(a.x1))} ${f(num(a.y1))}L${f(num(a.x2))} ${f(num(a.y2))}`
    case 'polyline':
    case 'polygon': {
      const p = a.points.trim().split(/[\s,]+/).map(Number)
      let d = `M${f(p[0])} ${f(p[1])}`
      for (let i = 2; i < p.length; i += 2) d += `L${f(p[i])} ${f(p[i + 1])}`
      return node.name === 'polygon' ? d + 'Z' : d
    }
    default:
      return null
  }
}

const INHERITED = {
  fill: 'black',
  'fill-rule': 'nonzero',
  'fill-opacity': '1',
  stroke: 'none',
  'stroke-width': '1',
  'stroke-opacity': '1',
  'stroke-linecap': 'butt',
  'stroke-linejoin': 'miter',
  'stroke-miterlimit': '4',
  'stroke-dasharray': 'none',
  'paint-order': 'normal',
  'font-family': 'serif',
  'font-size': '16',
  'font-weight': '400',
  'font-style': 'normal',
  'text-anchor': 'start',
  'letter-spacing': '0',
}

function collectDefs(node, defs) {
  for (const child of node.children ?? []) {
    const a = child.attrs ?? {}
    if (child.name === 'linearGradient' || child.name === 'radialGradient') {
      const radial = child.name === 'radialGradient'
      defs.gradients[a.id] = {
        radial,
        objectBox: a.gradientUnits !== 'userSpaceOnUse',
        points: radial
          ? [num(a.cx, 0.5), num(a.cy, 0.5), num(a.r, 0.5)]
          : [num(a.x1, 0), num(a.y1, 0), num(a.x2, 1), num(a.y2, 0)],
        transform: transform(a.gradientTransform),
        stops: child.children
          .filter((s) => s.name === 'stop')
          .map((s) => ({
            offset: num(s.attrs.offset, 0),
            color: color(s.attrs['stop-color'] ?? 'black'),
            opacity: num(s.attrs['stop-opacity'], 1),
          })),
      }
    } else if (child.name === 'mask') {
      defs.masks[a.id] = child.children.map((c) => geometry(c)).filter(Boolean).join('')
    } else if (child.name === 'clipPath') {
      defs.clips[a.id] = child.children.map((c) => geometry(c)).filter(Boolean).join('')
    } else if (child.name === 'filter') {
      const blur = child.children.find((c) => c.name === 'feGaussianBlur')
      if (blur) defs.filters[a.id] = num(blur.attrs.stdDeviation)
    } else {
      collectDefs(child, defs)
    }
  }
}

function flatten(svg) {
  const defs = { gradients: {}, masks: {}, clips: {}, filters: {} }
  const texts = []
  collectDefs(svg, defs)
  const layers = []

  function walk(node, state, ctm, opacity, blur, clip) {
    if (
      node.name === 'defs' ||
      node.name === 'mask' ||
      node.name === 'clipPath' ||
      node.name === 'filter' ||
      node.name === '#text'
    ) {
      return
    }
    const a = node.attrs
    const own = { ...state }
    for (const key of Object.keys(INHERITED)) if (a[key] != null) own[key] = a[key]
    const style = a.style ? Object.fromEntries(a.style.split(';').filter(Boolean).map((s) => s.split(':').map((t) => t.trim()))) : {}
    for (const key of Object.keys(INHERITED)) if (style[key] != null) own[key] = style[key]
    const here = multiply(ctm, transform(a.transform))
    const alpha = opacity * num(a.opacity, 1)
    let shapeBlur = blur
    if (a.filter) {
      const id = a.filter.match(/^url\(#(.+)\)$/)[1]
      shapeBlur = defs.filters[id] * Math.sqrt(Math.abs(ctm[0] * ctm[3] - ctm[1] * ctm[2]))
    }
    let shapeClip = clip
    if (a.mask) {
      const id = a.mask.match(/^url\(#(.+)\)$/)[1]
      shapeClip = { d: defs.masks[id], m: ctm }
    }
    const clipPathRef = a['clip-path'] ?? a.clipPath ?? style['clip-path']
    if (clipPathRef) {
      const match = clipPathRef.match(/^url\(#(.+)\)$/)
      if (match && defs.clips[match[1]]) {
        shapeClip = { d: defs.clips[match[1]], m: here }
      }
    }
    if (node.name === 'svg' || node.name === 'g') {
      for (const child of node.children) walk(child, own, node.name === 'svg' ? ctm : here, alpha, shapeBlur, shapeClip)
      return
    }
    let d = geometry(node)
    if (node.name === 'text') {
      const text = node.children.filter((c) => c.name === '#text').map((c) => c.text).join('')
      const item = {
        text,
        x: num(a.x),
        y: num(a.y),
        family: own['font-family'],
        size: num(own['font-size']),
        weight: own['font-weight'],
        style: own['font-style'],
        anchor: own['text-anchor'],
        spacing: num(own['letter-spacing']),
      }
      texts.push(item)
      d = { text: item }
    }
    if (d == null) return
    const fill = node.name === 'line' ? null : paint(own.fill, defs)
    const stroke = paint(own.stroke, defs)
    const fillLayer = fill && {
      d,
      m: here,
      paint: fill,
      evenOdd: own['fill-rule'] === 'evenodd',
      opacity: alpha * num(own['fill-opacity'], 1),
      blur: shapeBlur,
      clip: shapeClip,
    }
    const strokeLayer = stroke && {
      d,
      m: here,
      paint: stroke,
      stroke: {
        width: num(own['stroke-width'], 1),
        cap: own['stroke-linecap'],
        join: own['stroke-linejoin'],
        dash: own['stroke-dasharray'] === 'none' ? [] : own['stroke-dasharray'].split(/[\s,]+/).map(Number),
      },
      opacity: alpha * num(own['stroke-opacity'], 1),
      blur: shapeBlur,
      clip: shapeClip,
    }
    const order = own['paint-order'].trim().startsWith('stroke') ? [strokeLayer, fillLayer] : [fillLayer, strokeLayer]
    for (const layer of order) if (layer) layers.push(layer)
  }
  walk(svg, { ...INHERITED }, IDENTITY, 1, 0, null)
  return { layers, texts }
}

const marks = {}
const allTexts = []
const done = new Map()
for (const [harness, module] of Object.entries(AGENT_MARKS)) {
  const file = harnessFile[harness]
  if (done.has(file)) {
    done.get(file).harnesses.push(harness)
    continue
  }
  const box = module.viewBox.trim().split(/[\s,]+/).map(Number)
  const colorRes = flatten(parse(render(module.Body, module.viewBox, false)))
  const monoRes = flatten(parse(render(module.Body, module.viewBox, true)))
  allTexts.push(...colorRes.texts, ...monoRes.texts)
  const entry = { file, harnesses: [harness], box, color: colorRes.layers, mono: monoRes.layers }
  marks[file] = entry
  done.set(file, entry)
}
await server.close()

// 复用 iOS 的 text.swift 把文字转为矢量路径
if (allTexts.length) {
  const dir = mkdtempSync(join(tmpdir(), 'kettu-marks-'))
  const input = join(dir, 'texts.json')
  writeFileSync(input, JSON.stringify(allTexts))
  const textSwift = resolve(root, '../../ios/tools/agent-marks/text.swift')
  const outlines = JSON.parse(execFileSync('swift', [textSwift, input], { encoding: 'utf8' }))
  allTexts.forEach((item, i) => (item.d = outlines[i]))
}

const n = (v) => {
  const r = Math.round(v * 1e4) / 1e4
  return (Object.is(r, -0) ? '0' : String(r)) + 'f'
}
const camel = (s) => s.replace(/-([a-z0-9])/g, (_, c) => c.toUpperCase())
const ktColor = (c, opacity = 1) => `MarkColor(${c.light}L, ${c.dark}L, ${n(opacity)})`
const affine = (m) => (m.every((v, i) => v === IDENTITY[i]) ? null : `floatArrayOf(${m.map(n).join(', ')})`)

function ktPaint(p) {
  if (p.ink) return 'MarkPaint.Ink'
  if (p.color) return `MarkPaint.Solid(${ktColor(p.color)})`
  const g = p.gradient
  const stops = g.stops.map((s) => `MarkStop(${ktColor(s.color, s.opacity)}, ${n(s.offset)})`).join(', ')
  const t = affine(g.transform)
  const args = [
    `stops = listOf(${stops})`,
    `radial = ${g.radial}`,
    `points = floatArrayOf(${g.points.map(n).join(', ')})`,
    `objectBox = ${g.objectBox}`,
  ]
  if (t) args.push(`transform = ${t}`)
  return `MarkPaint.Grad(MarkGradient(${args.join(', ')}))`
}

function ktLayers(layers, paths) {
  return layers.map((layer) => {
    const d = typeof layer.d === 'string' ? layer.d : layer.d.text.d
    if (!paths.has(d)) paths.set(d, `p${paths.size}`)
    const args = [`d = ${paths.get(d)}`, `paint = ${ktPaint(layer.paint)}`]
    const t = affine(layer.m)
    if (t) args.push(`transform = ${t}`)
    if (layer.evenOdd) args.push('evenOdd = true')
    if (layer.stroke) {
      const s = layer.stroke
      const dash = s.dash.length ? `, dash = floatArrayOf(${s.dash.map(n).join(', ')})` : ''
      args.push(`stroke = MarkStroke(width = ${n(s.width)}, cap = "${s.cap}", join = "${s.join}"${dash})`)
    }
    if (layer.opacity !== 1) args.push(`opacity = ${n(layer.opacity)}`)
    if (layer.blur) args.push(`blur = ${n(layer.blur)}`)
    if (layer.clip) {
      if (!paths.has(layer.clip.d)) paths.set(layer.clip.d, `p${paths.size}`)
      args.push(`clip = ${paths.get(layer.clip.d)}`)
      const ct = affine(layer.clip.m)
      if (ct) args.push(`clipTransform = ${ct}`)
    }
    return `MarkLayer(${args.join(', ')})`
  })
}

const entries = Object.values(marks).sort((a, b) => a.file.localeCompare(b.file))
let out = `// 由 tools/agent-marks/generate.mjs 从桌面端标志自动生成，请勿手动编辑。
package cn.sparkon.tutti.theme

object AgentMarkArt {
    /** 按 harness 名称查找对应的矢量标志定义。 */
    fun of(harness: String): MarkArt? = when (harness) {
`
for (const e of entries) {
  out += `        ${e.harnesses.map((h) => `"${h}"`).join(', ')} -> ${camel(e.file)}\n`
}
out += `        else -> null
    }

    /** 桌面端按顺序排列的全部支持标志的 harness 列表。 */
    val harnesses: List<String> = listOf(
${Object.keys(AGENT_MARKS).map((h) => `        "${h}",`).join('\n')}
    )
`

for (const e of entries) {
  const paths = new Map()
  const colorLayers = ktLayers(e.color, paths)
  const monoLayers = ktLayers(e.mono, paths)
  const [x, y, w, h] = e.box
  out += `\n    private val ${camel(e.file)}: MarkArt by lazy {\n`
  for (const [d, name] of paths) out += `        val ${name} = "${d.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"\n`
  out += `        MarkArt(\n`
  out += `            vbX = ${n(x)}, vbY = ${n(y)}, vbW = ${n(w)}, vbH = ${n(h)},\n`
  out += `            color = listOf(\n${colorLayers.map((l) => `                ${l},\n`).join('')}            ),\n`
  out += `            mono = listOf(\n${monoLayers.map((l) => `                ${l},\n`).join('')}            ),\n`
  out += `        )\n    }\n`
}
out += '}\n'

const target = join(root, 'app/src/main/kotlin/sh/kettu/android/theme/AgentMarkArt.kt')
writeFileSync(target, out)
console.log(`已生成 ${entries.length} 个 Agent 标志（覆盖 ${Object.keys(AGENT_MARKS).length} 个 harness）到 ${target}`)
