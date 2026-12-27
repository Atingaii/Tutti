// Writes Kettu/Theme/AgentMarkArt.swift, the agents' marks as the desktop draws them: each mark's
// SVG, rendered from its React component in full color and in one color, flattened into layers of
// path data with their transforms, paints, strokes, opacity, blur and clip, for AgentMark to draw
// as vectors. Text in a mark is turned into outlines with the Mac's fonts by text.swift.
//
//   node tools/agent-marks/generate.mjs <Kettu checkout>
//
// The Kettu checkout is the public code repository with its node_modules installed. Run it again
// after the desktop adds or changes a mark.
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
  console.error('usage: node tools/agent-marks/generate.mjs <Kettu checkout>')
  process.exit(1)
}
const marksDir = join(checkout, 'src/renderer/src/components/agents/marks')
const req = createRequire(join(checkout, 'package.json'))

// MARK: The marks, rendered to SVG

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

// Which file each harness's mark comes from, so harnesses that share one share its art.
const index = readFileSync(join(marksDir, 'index.ts'), 'utf8')
const files = Object.fromEntries([...index.matchAll(/import \* as (\w+) from '\.\/([\w-]+)'/g)].map((m) => [m[1], m[2]]))
const table = index.slice(index.indexOf('AGENT_MARKS'))
const harnessFile = {}
for (const m of table.matchAll(/^\s+(?:'([\w-]+)'|(\w+))(?:: (\w+))?,$/gm)) {
  const harness = m[1] ?? m[2]
  harnessFile[harness] = files[m[3] ?? m[2]]
}
for (const harness of Object.keys(AGENT_MARKS)) {
  if (!harnessFile[harness]) throw new Error(`No file found for ${harness}`)
}

// MARK: The brand colors, light and dark

const tokens = readFileSync(join(checkout, 'src/renderer/src/styles/tokens.css'), 'utf8')
function block(selector) {
  const start = tokens.indexOf(selector)
  if (start < 0) throw new Error(`tokens.css has no ${selector}`)
  let depth = 0
  for (let i = tokens.indexOf('{', start); i < tokens.length; i++) {
    if (tokens[i] === '{') depth++
    if (tokens[i] === '}' && --depth === 0) return tokens.slice(start, i)
  }
  throw new Error(`Unclosed ${selector}`)
}
const vars = (text) => Object.fromEntries([...text.matchAll(/(--brand-[\w-]+):\s*(#[0-9a-fA-F]{3,6});/g)].map((m) => [m[1], m[2]]))
const light = vars(block("[data-theme='light'] {"))
const dark = { ...light, ...vars(block("[data-theme='dark'] {")) }

const hex = (value) => {
  let h = value.slice(1)
  if (h.length === 3) h = [...h].map((c) => c + c).join('')
  return '0x' + h.toUpperCase()
}
const NAMED = { white: '#ffffff', black: '#000000' }

/** A paint as Swift: `.ink`, a color, or a gradient; nil for none. */
function paint(value, defs, warn) {
  if (value == null || value === 'none') return null
  if (value === 'currentColor') return { ink: true }
  const url = value.match(/^url\(#(.+)\)$/)
  if (url) {
    const gradient = defs.gradients[url[1]]
    if (!gradient) throw new Error(`No gradient ${url[1]}`)
    return { gradient }
  }
  return { color: color(value, warn) }
}

function color(value, warn) {
  const v = value.match(/^var\((--[\w-]+)\)$/)
  if (v) {
    if (!light[v[1]]) throw new Error(`No brand color ${v[1]}`)
    return { light: hex(light[v[1]]), dark: hex(dark[v[1]]) }
  }
  const named = NAMED[value] ?? value
  if (!/^#[0-9a-fA-F]{3,6}$/.test(named)) throw new Error(`Unknown color ${value}`)
  if (warn && !value.startsWith('#') && !NAMED[value]) warn(`color ${value}`)
  return { light: hex(named), dark: hex(named) }
}

// MARK: SVG markup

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

function unescape(text) {
  return text
    .replace(/&quot;/g, '"')
    .replace(/&#x27;/g, "'")
    .replace(/&#39;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&')
}

const num = (v, fallback = 0) => {
  if (v == null || v === '') return fallback
  if (typeof v === 'string' && v.endsWith('%')) return parseFloat(v) / 100
  return parseFloat(v)
}

// MARK: Transforms, as [a, b, c, d, e, f] in SVG's order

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
    switch (name) {
      case 'matrix':
        t = a
        break
      case 'translate':
        t = [1, 0, 0, 1, a[0], a[1] ?? 0]
        break
      case 'scale':
        t = [a[0], 0, 0, a[1] ?? a[0], 0, 0]
        break
      case 'rotate': {
        const r = (a[0] * Math.PI) / 180
        const rot = [Math.cos(r), Math.sin(r), -Math.sin(r), Math.cos(r), 0, 0]
        t = a.length > 1 ? multiply(multiply([1, 0, 0, 1, a[1], a[2]], rot), [1, 0, 0, 1, -a[1], -a[2]]) : rot
        break
      }
      default:
        throw new Error(`Unknown transform ${name}`)
    }
    m = multiply(m, t)
  }
  return m
}

// MARK: Shapes as path data

function geometry(node) {
  const a = node.attrs
  // Rounded, so the noise of adding floats stays out of the path data.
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
      return (
        `M${f(x + rx)} ${f(y)}H${f(x + w - rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w)} ${f(y + ry)}V${f(y + h - ry)}` +
        `A${f(rx)} ${f(ry)} 0 0 1 ${f(x + w - rx)} ${f(y + h)}H${f(x + rx)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x)} ${f(y + h - ry)}` +
        `V${f(y + ry)}A${f(rx)} ${f(ry)} 0 0 1 ${f(x + rx)} ${f(y)}Z`
      )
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

// MARK: Flattening into layers

/** The SVG properties a child takes from its parent. */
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

function flatten(svg, mark) {
  const defs = { gradients: {}, masks: {}, clips: {}, filters: {} }
  const texts = []
  collectDefs(svg, defs)
  const layers = []
  const warn = (message) => console.warn(`${mark}: ${message}`)

  function walk(node, state, ctm, opacity, blur, clip) {
    if (
      node.name === 'defs' ||
      node.name === 'mask' ||
      node.name === 'clipPath' ||
      node.name === 'filter' ||
      node.name === '#text'
    ) return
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
      const sigma = defs.filters[id]
      if (sigma == null) throw new Error(`${mark}: filter ${id} is not one blur`)
      // The blur is in the user space of the element that names the filter, before its own transform.
      shapeBlur = sigma * Math.sqrt(Math.abs(ctm[0] * ctm[3] - ctm[1] * ctm[2]))
    }
    let shapeClip = clip
    if (a.mask) {
      const id = a.mask.match(/^url\(#(.+)\)$/)[1]
      const mask = defs.masks[id]
      if (!mask) throw new Error(`${mark}: mask ${id}`)
      if (shapeClip) throw new Error(`${mark}: nested masks`)
      shapeClip = { d: mask, m: ctm }
    }
    const clipPathRef = a['clip-path'] ?? a.clipPath ?? style['clip-path']
    if (clipPathRef) {
      const id = clipPathRef.match(/^url\(#(.+)\)$/)[1]
      const clipPath = defs.clips[id]
      if (!clipPath) throw new Error(`${mark}: clip-path ${id}`)
      if (shapeClip) throw new Error(`${mark}: nested clip paths`)
      shapeClip = { d: clipPath, m: here }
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
    if (d == null) throw new Error(`${mark}: cannot draw <${node.name}>`)
    // A line has no inside to fill.
    const fill = node.name === 'line' ? null : paint(own.fill, defs, warn)
    if (fill && a.fill == null && state.fill === INHERITED.fill && own.fill === 'black') warn(`<${node.name}> fills in the default black`)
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
        miter: num(own['stroke-miterlimit'], 4),
        dash: own['stroke-dasharray'] === 'none' ? [] : own['stroke-dasharray'].split(/[\s,]+/).map(Number),
      },
      opacity: alpha * num(own['stroke-opacity'], 1),
      blur: shapeBlur,
      clip: shapeClip,
    }
    if (fill && stroke && alpha < 1) warn('fill and stroke share an opacity, drawn as two layers')
    const order = own['paint-order'].trim().startsWith('stroke') ? [strokeLayer, fillLayer] : [fillLayer, strokeLayer]
    for (const layer of order) if (layer) layers.push(layer)
  }

  walk(svg, { ...INHERITED }, IDENTITY, 1, 0, null)
  return { layers, texts }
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
      if (radial && (a.fx != null || a.fy != null)) throw new Error('A focal point is not drawn')
    } else if (child.name === 'mask' || child.name === 'clipPath') {
      // An alpha mask or clip path of opaque shapes clips to their outline.
      const paths = child.children.map((c) => geometry(c))
      if (paths.some((p) => p == null) || child.children.some((c) => c.attrs.transform || c.attrs.opacity)) {
        throw new Error(`${child.name} ${a.id} is not plain shapes`)
      }
      if (child.name === 'mask') defs.masks[a.id] = paths.join('')
      else defs.clips[a.id] = paths.join('')
    } else if (child.name === 'filter') {
      const blurs = child.children.filter((c) => c.name === 'feGaussianBlur')
      if (blurs.length !== 1 || child.children.length !== 1) throw new Error(`Filter ${a.id} is not one blur`)
      defs.filters[a.id] = num(blurs[0].attrs.stdDeviation)
    } else {
      collectDefs(child, defs)
    }
  }
}

// MARK: Rendering every mark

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
  const color = flatten(parse(render(module.Body, module.viewBox, false)), harness)
  const mono = flatten(parse(render(module.Body, module.viewBox, true)), harness)
  allTexts.push(...color.texts, ...mono.texts)
  const source = readFileSync(join(marksDir, `${file}.tsx`), 'utf8')
  const notes = source
    .split('\n')
    .filter((line) => line.startsWith('//'))
    .map((line) => line.replace(/^\/\/\s?/, ''))
  const entry = { file, harnesses: [harness], box, color: color.layers, mono: mono.layers, notes }
  marks[file] = entry
  done.set(file, entry)
}
await server.close()

// Text becomes outlines in the fonts the desktop names.
if (allTexts.length) {
  const dir = mkdtempSync(join(tmpdir(), 'kettu-marks-'))
  const input = join(dir, 'texts.json')
  writeFileSync(input, JSON.stringify(allTexts))
  const outlines = JSON.parse(execFileSync('swift', [join(here, 'text.swift'), input], { encoding: 'utf8' }))
  allTexts.forEach((item, i) => (item.d = outlines[i]))
}

// MARK: Swift

const n = (v) => {
  const r = Math.round(v * 1e5) / 1e5
  return Object.is(r, -0) ? '0' : String(r)
}
const camel = (s) => s.replace(/-([a-z0-9])/g, (_, c) => c.toUpperCase())
const swiftColor = (c, opacity = 1) => {
  const base = c.light === c.dark ? `Color(hex: ${c.light})` : `Color(light: ${c.light}, dark: ${c.dark})`
  return opacity === 1 ? base : `${base}.opacity(${n(opacity)})`
}
const affine = (m) =>
  m.every((v, i) => v === IDENTITY[i]) ? null : `CGAffineTransform(${m.map(n).join(', ')})`

function swiftPaint(p) {
  if (p.ink) return '.ink'
  if (p.color) return `.color(${swiftColor(p.color)})`
  const g = p.gradient
  const stops = g.stops.map((s) => `Gradient.Stop(color: ${swiftColor(s.color, s.opacity)}, location: ${n(s.offset)})`)
  const args = [
    `stops: [${stops.join(', ')}]`,
    `radial: ${g.radial}`,
    `points: [${g.points.map(n).join(', ')}]`,
  ]
  if (g.objectBox) args.push('objectBox: true')
  const t = affine(g.transform)
  if (t) args.push(`transform: ${t}`)
  return `.gradient(MarkGradient(${args.join(', ')}))`
}

function swiftLayers(layers, paths) {
  return layers.map((layer) => {
    const d = typeof layer.d === 'string' ? layer.d : layer.d.text.d
    if (!paths.has(d)) paths.set(d, `p${paths.size}`)
    const args = [paths.get(d)]
    const t = affine(layer.m)
    if (t) args.push(`transform: ${t}`)
    args.push(`paint: ${swiftPaint(layer.paint)}`)
    if (layer.evenOdd) args.push('evenOdd: true')
    if (layer.stroke) {
      const s = layer.stroke
      const parts = [`lineWidth: ${n(s.width)}`]
      if (s.cap !== 'butt') parts.push(`lineCap: .${s.cap}`)
      if (s.join !== 'miter') parts.push(`lineJoin: .${s.join}`)
      if (s.miter !== 10 && s.join === 'miter') parts.push(`miterLimit: ${n(s.miter)}`)
      if (s.dash.length) parts.push(`dash: [${s.dash.map(n).join(', ')}]`)
      args.push(`stroke: StrokeStyle(${parts.join(', ')})`)
    }
    if (layer.opacity !== 1) args.push(`opacity: ${n(layer.opacity)}`)
    if (layer.blur) args.push(`blur: ${n(layer.blur)}`)
    if (layer.clip) {
      if (!paths.has(layer.clip.d)) paths.set(layer.clip.d, `p${paths.size}`)
      args.push(`clip: ${paths.get(layer.clip.d)}`)
      const ct = affine(layer.clip.m)
      if (ct) args.push(`clipTransform: ${ct}`)
    }
    return `MarkLayer(${args.join(', ')})`
  })
}

const entries = Object.values(marks).sort((a, b) => a.file.localeCompare(b.file))
let out = `// Written by tools/agent-marks/generate.mjs from the desktop's marks; do not edit.
import SwiftUI

extension MarkArt {
  /// The art of a harness's mark, or nil for a harness the desktop has no mark for.
  static func of(_ harness: String) -> MarkArt? {
    switch harness {
`
for (const entry of entries) {
  out += `    case ${entry.harnesses.map((h) => `"${h}"`).join(', ')}: ${camel(entry.file)}\n`
}
out += `    default: nil
    }
  }

  /// Every harness with a mark, in the desktop's order.
  static let harnesses = [
${Object.keys(AGENT_MARKS).map((h) => `    "${h}",`).join('\n')}
  ]
`
for (const entry of entries) {
  const paths = new Map()
  const color = swiftLayers(entry.color, paths)
  const mono = swiftLayers(entry.mono, paths)
  const [x, y, w, h] = entry.box
  out += '\n'
  for (const note of entry.notes) out += `  // ${note}\n`
  out += `  private static let ${camel(entry.file)}: MarkArt = {\n`
  for (const [d, name] of paths) out += `    let ${name} = "${d}"\n`
  out += `    return MarkArt(\n`
  out += `      viewBox: CGRect(x: ${n(x)}, y: ${n(y)}, width: ${n(w)}, height: ${n(h)}),\n`
  out += `      color: [\n${color.map((l) => `        ${l},\n`).join('')}      ],\n`
  out += `      mono: [\n${mono.map((l) => `        ${l},\n`).join('')}      ])\n`
  out += `  }()\n`
}
out += '}\n'
const target = join(root, 'Kettu/Theme/AgentMarkArt.swift')
writeFileSync(target, out)
execFileSync('swift', ['format', '-i', target], { stdio: 'inherit' })
console.log(`Wrote ${entries.length} marks for ${Object.keys(AGENT_MARKS).length} harnesses`)
