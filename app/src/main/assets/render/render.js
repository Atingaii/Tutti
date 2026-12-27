'use strict'

// Draws a formula, a Mermaid diagram or an SVG picture into #stage for the app to take a
// snapshot of. Nothing here reaches the network: the page's CSP allows only its own files.

const MAX_STAGE_SIDE = 4096
const SENTINEL_MIN_WIDTH = 24
const SENTINEL_MIN_HEIGHT = 12
let activeRenderToken = 0

function ensureSentinel() {
  let node = document.getElementById('kettu-sentinel')
  if (!node) {
    node = document.createElement('div')
    node.id = 'kettu-sentinel'
    node.setAttribute('aria-hidden', 'true')
    document.body.insertBefore(node, document.body.firstChild)
  }
  return node
}

function stampSentinel(sentinelHex) {
  const node = ensureSentinel()
  node.style.backgroundColor =
    typeof sentinelHex === 'string' && /^#[0-9a-fA-F]{6}$/.test(sentinelHex)
      ? sentinelHex
      : 'transparent'
}

// Mermaid leaves what it measures, and what it fails on, in the page; only the stage and sentinel stay.
function stage(kind) {
  window.scrollTo(0, 0)
  for (const child of [...document.body.children]) {
    if (child.id !== 'stage' && child.id !== 'kettu-sentinel') child.remove()
  }
  stampSentinel(null)
  const element = document.getElementById('stage')
  element.className = kind
  element.removeAttribute('style')
  element.textContent = ''
  return element
}

function size(element) {
  const box = element.getBoundingClientRect()
  return {
    left: box.left,
    top: box.top,
    width: Math.ceil(box.width),
    height: Math.ceil(box.height),
  }
}

// KaTeX's fonts load only once a formula uses them, after it was measured with a fallback's
// narrower glyphs; all of them load first, from the app's own files.
let fontsLoaded = null

function loadFonts() {
  if (!fontsLoaded) {
    const faces = [...document.fonts]
    if (faces.length === 0) {
      return document.fonts.ready.then(() => {
        const readyFaces = [...document.fonts]
        if (readyFaces.length === 0) return null
        fontsLoaded ??= Promise.all(readyFaces.map((face) => face.load().catch(() => null)))
        return fontsLoaded
      })
    }
    fontsLoaded = Promise.all(faces.map((face) => face.load().catch(() => null)))
  }
  return fontsLoaded
}

// Begin preloading local KaTeX WOFF2 faces as soon as stylesheets finish loading so the first
// formula batch does not pay the full font decode latency synchronously.
window.addEventListener(
  'load',
  () => {
    void loadFonts()
  },
  { once: true },
)

// Commands that reach outside the formula stay off, and nothing can grow without bound.
const TEX = { throwOnError: true, trust: false, strict: 'ignore', output: 'html', maxSize: 20, maxExpand: 1000 }

window.kettuMath = async function (tex, display, color, fontSize, sentinelHex) {
  const token = ++activeRenderToken
  await loadFonts()
  if (token !== activeRenderToken) return { ok: false, stale: true, message: '', start: 0 }
  const element = stage(display ? 'display' : 'math')
  element.style.color = color
  element.style.fontSize = fontSize + 'px'
  try {
    katex.render(tex, element, { ...TEX, displayMode: display })
  } catch (error) {
    element.textContent = ''
    if (error instanceof katex.ParseError) {
      const start = Number.isInteger(error.position) ? error.position : tex.length
      return { ok: false, message: error.rawMessage || error.message, start }
    }
    return { ok: false, message: String(error), start: 0 }
  }
  window.scrollTo(0, 0)
  if (display) {
    const dims = size(element)
    stampSentinel(sentinelHex)
    return { ok: true, ...dims }
  }
  // A blank box on the baseline says where the text around an inline formula sits.
  const mark = document.createElement('span')
  mark.style.cssText = 'display:inline-block;width:0;height:0;vertical-align:baseline'
  element.appendChild(mark)
  const dims = size(element)
  const baseline = mark.getBoundingClientRect().top - dims.top
  stampSentinel(sentinelHex)
  return { ok: true, ...dims, baseline }
}

// Renders multiple inline/display formulas onto one shelf-packed off-screen sheet so Android can
// rasterize an entire batch in a single WebView paint/draw cycle and crop each formula natively.
window.kettuMathBatch = async function (items, maxWidth, maxHeight, sentinelHex) {
  const token = ++activeRenderToken
  await loadFonts()
  if (token !== activeRenderToken) return { ok: false, stale: true, items: [] }
  const list = Array.isArray(items) ? items : []
  const element = stage('math-batch')
  const limitW = Math.max(120, Math.floor(Number(maxWidth) || 760))
  const limitH = Math.max(120, Math.floor(Number(maxHeight) || 640))
  element.style.width = limitW + 'px'
  const stageTop = element.getBoundingClientRect().top

  const results = new Array(list.length)
  const mounted = []
  const frag = document.createDocumentFragment()

  for (let i = 0; i < list.length; i++) {
    const item = list[i]
    const tex = item && typeof item.t === 'string' ? item.t : ''
    const display = Boolean(item && item.d)
    const color = item && typeof item.c === 'string' ? item.c : ''
    const fontSize = Number(item && item.s) || 16

    const cell = document.createElement('div')
    cell.className = display ? 'math-batch-item display' : 'math-batch-item math'
    cell.style.color = color
    cell.style.fontSize = fontSize + 'px'
    try {
      katex.render(tex, cell, { ...TEX, displayMode: display })
    } catch (error) {
      if (error instanceof katex.ParseError) {
        const start = Number.isInteger(error.position) ? error.position : tex.length
        results[i] = { ok: false, message: error.rawMessage || error.message, start }
      } else {
        results[i] = { ok: false, message: String(error), start: 0 }
      }
      continue
    }
    let mark = null
    if (!display) {
      mark = document.createElement('span')
      mark.style.cssText = 'display:inline-block;width:0;height:0;vertical-align:baseline'
      cell.appendChild(mark)
    }
    frag.appendChild(cell)
    mounted.push({ index: i, cell, mark, display })
  }

  element.appendChild(frag)
  window.scrollTo(0, 0)

  // First layout pass: defer any oversized formula that alone cannot fit in the batch sheet so it
  // runs through the dedicated single-formula path (up to 4096 CSS px).
  const padAllowance = 12
  let removedAny = false
  const candidates = []
  for (let i = 0; i < mounted.length; i++) {
    const entry = mounted[i]
    const box = entry.cell.getBoundingClientRect()
    if (box.width > limitW - padAllowance || box.height > limitH - padAllowance) {
      entry.cell.remove()
      results[entry.index] = { deferred: true, oversized: true }
      removedAny = true
    } else {
      candidates.push({ entry, box })
    }
  }

  // Second pass: trim trailing formulas that exceed the sheet height budget (to pick up next batch).
  const kept = []
  let overflowed = false
  for (let i = 0; i < candidates.length; i++) {
    const entry = candidates[i].entry
    if (overflowed) {
      entry.cell.remove()
      results[entry.index] = { deferred: true, oversized: false }
      continue
    }
    const box = removedAny ? entry.cell.getBoundingClientRect() : candidates[i].box
    if (box.right > limitW) {
      entry.cell.remove()
      results[entry.index] = { deferred: true, oversized: true }
      removedAny = true
      continue
    }
    if (box.bottom - stageTop > limitH) {
      overflowed = true
      entry.cell.remove()
      results[entry.index] = { deferred: true, oversized: false }
      continue
    }
    kept.push(entry)
  }

  // Final authoritative bounding boxes after any DOM removals.
  window.scrollTo(0, 0)
  let usedWidth = 0
  let usedHeight = 0
  for (let i = 0; i < kept.length; i++) {
    const entry = kept[i]
    const box = entry.cell.getBoundingClientRect()
    const itemRes = {
      ok: true,
      left: box.left,
      top: box.top,
      width: box.width,
      height: box.height,
    }
    if (!entry.display && entry.mark) {
      itemRes.baseline = entry.mark.getBoundingClientRect().top - box.top
    }
    results[entry.index] = itemRes
    if (box.right > usedWidth) usedWidth = box.right
    if (box.bottom > usedHeight) usedHeight = box.bottom
  }

  if (kept.length > 0) {
    stampSentinel(sentinelHex)
  }
  return {
    ok: true,
    width: kept.length > 0 ? Math.max(SENTINEL_MIN_WIDTH, Math.ceil(usedWidth)) : 0,
    height: kept.length > 0 ? Math.max(SENTINEL_MIN_HEIGHT, Math.ceil(usedHeight)) : 0,
    items: results,
  }
}

let mermaidLoaded = null

function loadMermaid() {
  if (!mermaidLoaded) {
    mermaidLoaded = new Promise((resolve, reject) => {
      const script = document.createElement('script')
      script.src = 'mermaid.min.js'
      script.onload = resolve
      script.onerror = () => {
        mermaidLoaded = null
        script.remove()
        reject(new Error('Mermaid did not load'))
      }
      document.head.appendChild(script)
    })
  }
  return mermaidLoaded
}

// Whether an attribute or inline style value gives a concrete positive length (never a percentage).
function isLength(value) {
  return (
    typeof value === 'string' &&
    /^\s*(\d+\.?\d*|\.\d+)\s*(px|pt|pc|in|cm|mm|q|em|rem|ex|ch)?\s*$/i.test(value) &&
    parseFloat(value) > 0
  )
}

function isPercentageOrAuto(value) {
  return typeof value === 'string' && /^\s*(auto|(\d+\.?\d*|\.\d+)\s*%)\s*$/i.test(value)
}

function parseViewBox(svg) {
  const parts = (svg.getAttribute('viewBox') || '').trim().split(/[\s,]+/).map(Number)
  if (parts.length === 4 && parts.every(Number.isFinite) && parts[2] > 0 && parts[3] > 0) {
    return { width: parts[2], height: parts[3] }
  }
  return null
}

// Ensures the root <svg> carries concrete dimensions when rendered inside an auto-sized <img>:
// strips conflicting percentage/auto inline styles and falls back to viewBox or 300x150.
function sizeSvg(svg) {
  const style = svg.style
  const styleWidth = style && style.width ? style.width.trim() : ''
  const styleHeight = style && style.height ? style.height.trim() : ''
  if (style) {
    if (styleWidth && !isLength(styleWidth)) style.removeProperty('width')
    if (styleHeight && !isLength(styleHeight)) style.removeProperty('height')
    if (style.maxWidth && isPercentageOrAuto(style.maxWidth)) style.removeProperty('max-width')
    if (style.maxHeight && isPercentageOrAuto(style.maxHeight)) style.removeProperty('max-height')
    if (style.display === 'none') style.removeProperty('display')
    if (style.visibility === 'hidden') style.removeProperty('visibility')
    if (!svg.getAttribute('style') || !svg.getAttribute('style').trim()) {
      svg.removeAttribute('style')
    }
  }

  const rawW = svg.getAttribute('width')
  const rawH = svg.getAttribute('height')
  const validW = isLength(rawW) ? rawW.trim() : isLength(styleWidth) ? styleWidth : null
  const validH = isLength(rawH) ? rawH.trim() : isLength(styleHeight) ? styleHeight : null
  const box = parseViewBox(svg)

  if (validW && validH) {
    if (!isLength(rawW)) svg.setAttribute('width', validW)
    if (!isLength(rawH)) svg.setAttribute('height', validH)
    return
  }

  if (!validW && !validH) {
    svg.setAttribute('width', String(box ? box.width : 300))
    svg.setAttribute('height', String(box ? box.height : 150))
    return
  }

  const pxNumber = /^\s*(\d+\.?\d*|\.\d+)\s*(px)?\s*$/i
  if (validW && !validH) {
    if (!isLength(rawW)) svg.setAttribute('width', validW)
    const match = pxNumber.exec(validW)
    if (box && match) {
      const computed = Math.max(1, Math.round(((parseFloat(match[1]) * box.height) / box.width) * 100) / 100)
      svg.setAttribute('height', String(computed))
    } else if (box) {
      svg.removeAttribute('height')
    } else {
      svg.setAttribute('height', '150')
    }
  } else if (!validW && validH) {
    if (!isLength(rawH)) svg.setAttribute('height', validH)
    const match = pxNumber.exec(validH)
    if (box && match) {
      const computed = Math.max(1, Math.round(((parseFloat(match[1]) * box.width) / box.height) * 100) / 100)
      svg.setAttribute('width', String(computed))
    } else if (box) {
      svg.removeAttribute('width')
    } else {
      svg.setAttribute('width', '300')
    }
  }
}

let drawn = 0

window.kettuMermaid = async function (code, variables, sentinelHex) {
  const token = ++activeRenderToken
  await loadMermaid()
  if (token !== activeRenderToken) return { ok: false, stale: true, message: '' }
  mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    suppressErrorRendering: true,
    htmlLabels: false,
    theme: 'base',
    themeVariables: variables,
    themeCSS: '.node rect, .node polygon { rx: 8px; ry: 8px; } .cluster rect { rx: 10px; ry: 10px; stroke-dasharray: 4 3; }',
    flowchart: { htmlLabels: false, padding: 14, useMaxWidth: false },
  })
  let svg
  try {
    svg = (await mermaid.render('kettu-mermaid-' + ++drawn, code)).svg
  } catch (error) {
    if (token === activeRenderToken) stage('picture')
    return { ok: false, message: error && error.message ? error.message : String(error) }
  }
  if (token !== activeRenderToken) return { ok: false, stale: true, message: '' }
  // Prefer strict XML parsing; fall back to HTML parsing when labels include bare <br> tags.
  let root = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement
  if (!root || root.nodeName !== 'svg' || root.querySelector('parsererror')) {
    root = new DOMParser().parseFromString(svg, 'text/html').querySelector('svg')
  }
  if (!root || root.nodeName.toLowerCase() !== 'svg') return { ok: false, message: '' }
  const box = parseViewBox(root)
  if (box) {
    root.setAttribute('width', String(box.width))
    root.setAttribute('height', String(box.height))
    root.removeAttribute('style')
  } else {
    sizeSvg(root)
  }
  return picture(root, token, sentinelHex)
}

// The block's first <svg>: the HTML parser takes what agents write for a web page, which an
// image's strict XML parser rejects, and serializing gives it back as XML.
window.kettuSvg = async function (code, sentinelHex) {
  const token = ++activeRenderToken
  const svg = new DOMParser().parseFromString(code, 'text/html').querySelector('svg')
  if (!svg) return { ok: false, message: '' }
  sizeSvg(svg)
  return picture(svg, token, sentinelHex)
}

// As an image, none of the SVG's scripts run and nothing it references loads.
async function picture(svg, token, sentinelHex) {
  if (!svg.getAttribute('xmlns')) {
    svg.setAttribute('xmlns', 'http://www.w3.org/2000/svg')
  }
  let xml = new XMLSerializer().serializeToString(svg)
  if (xml.includes('xlink:') && !xml.includes('xmlns:xlink')) {
    svg.setAttribute('xmlns:xlink', 'http://www.w3.org/1999/xlink')
    xml = new XMLSerializer().serializeToString(svg)
  }
  const element = stage('picture')
  const image = new Image()
  image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(xml)
  try {
    await image.decode()
  } catch {
    return { ok: false, message: '' }
  }
  if (token !== activeRenderToken) return { ok: false, stale: true, message: '' }
  element.appendChild(image)
  window.scrollTo(0, 0)
  let dims = size(element)
  if (dims.width > MAX_STAGE_SIDE || dims.height > MAX_STAGE_SIDE) {
    const scale = Math.min(MAX_STAGE_SIDE / dims.width, MAX_STAGE_SIDE / dims.height)
    image.style.width = Math.max(1, Math.floor(dims.width * scale)) + 'px'
    image.style.height = Math.max(1, Math.floor(dims.height * scale)) + 'px'
    dims = size(element)
  }
  const title = svg.querySelector('title')
  stampSentinel(sentinelHex)
  return { ok: true, ...dims, title: title ? title.textContent.trim() : null }
}

// Waits until the WebView commits updated viewport bounds and completes layout/paint frames
// before capturing an off-screen snapshot, preventing right-side crops on wide diagrams.
window.kettuWaitForPaint = function (minWidth, minHeight) {
  return new Promise((resolve) => {
    const targetW = Math.max(1, Math.ceil(Number(minWidth) || 0))
    const targetH = Math.max(1, Math.ceil(Number(minHeight) || 0))
    const deadline = performance.now() + 800
    let finished = false
    let painting = false
    let pollTimer = null

    const cleanup = () => {
      window.removeEventListener('resize', check)
      if (window.visualViewport) {
        window.visualViewport.removeEventListener('resize', check)
      }
      if (pollTimer !== null) {
        clearTimeout(pollTimer)
        pollTimer = null
      }
    }

    const finish = (matched) => {
      if (finished) return
      finished = true
      cleanup()
      resolve({
        matched,
        width: window.innerWidth || document.documentElement.clientWidth || 0,
        height: window.innerHeight || document.documentElement.clientHeight || 0,
        scale: window.visualViewport ? window.visualViewport.scale : 1,
      })
    }

    const waitFrames = (matched) => {
      if (painting || finished) return
      painting = true
      cleanup()
      const element = document.getElementById('stage')
      if (element) void element.getBoundingClientRect()
      void document.body.offsetHeight
      // Bound rAF waiting in case frames are throttled on an off-screen WebView.
      const fallback = setTimeout(() => finish(matched), 120)
      requestAnimationFrame(() => {
        requestAnimationFrame(() => {
          clearTimeout(fallback)
          finish(matched)
        })
      })
    }

    const check = () => {
      if (finished || painting) return
      const vw = window.innerWidth || document.documentElement.clientWidth || 0
      const vh = window.innerHeight || document.documentElement.clientHeight || 0
      const scale = window.visualViewport ? window.visualViewport.scale : 1
      const sizeMatched = vw >= targetW - 1 && vh >= targetH - 1 && Math.abs(scale - 1) < 0.02
      if (sizeMatched) {
        waitFrames(true)
        return
      }
      if (performance.now() >= deadline) {
        waitFrames(false)
        return
      }
      pollTimer = setTimeout(check, 16)
    }

    window.addEventListener('resize', check)
    if (window.visualViewport) {
      window.visualViewport.addEventListener('resize', check)
    }
    check()
  })
}
