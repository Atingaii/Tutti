// Refuses keys passed to KettuStrings.t / KettuStrings.tf that have no Simplified Chinese text.
// Usage: node tools/l10n/check-zh.mjs
import { readFileSync, readdirSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const app = join(root, 'app/src/main/kotlin/sh/kettu/android')
const generated = join(app, 'app/KettuStrings.kt')
const formsFile = join(app, 'app/CountForms.kt')

function unescapeKotlin(raw) {
  let out = ''
  for (let i = 0; i < raw.length; i++) {
    if (raw[i] === '\\' && i + 1 < raw.length) {
      const next = raw[++i]
      if (next === 'u') {
        out += String.fromCharCode(parseInt(raw.slice(i + 1, i + 5), 16))
        i += 4
      } else if (next === 'n') out += '\n'
      else if (next === 'r') out += '\r'
      else if (next === 't') out += '\t'
      else if (next === 'b') out += '\b'
      else if (next === '\\') out += '\\'
      else if (next === '"') out += '"'
      else if (next === '$') out += '$'
      else if (next === "'") out += "'"
      else out += next
    } else {
      out += raw[i]
    }
  }
  return out
}

/** The keys that have a Simplified Chinese translation in KettuStrings.kt. */
export function zhKeysFromKotlin(source) {
  return new Set([...source.matchAll(/^ {8}m\["((?:[^"\\]|\\.)*)"\] = "/gm)].map((match) => unescapeKotlin(match[1])))
}

/**
 * Extracts static key literals passed as the first argument of `KettuStrings.t(...)` and
 * `KettuStrings.tf(...)`, including string concatenation (`"a" + "b"`) and `if` / `when` branches.
 */
export function extractStringKeys(source) {
  const found = []
  let at = 0
  let line = 1
  const step = (count = 1) => {
    for (; count > 0; count--) if (source[at++] === '\n') line++
  }
  const skipWsAndComments = () => {
    while (at < source.length) {
      if (/\s/.test(source[at])) {
        step()
      } else if (source.startsWith('//', at)) {
        while (at < source.length && source[at] !== '\n') step()
      } else if (source.startsWith('/*', at)) {
        step(2)
        while (at < source.length && !source.startsWith('*/', at)) step()
        step(2)
      } else {
        break
      }
    }
  }
  const readString = () => {
    const startLine = line
    if (source.startsWith('"""', at)) {
      step(3)
      let raw = ''
      let dynamic = false
      while (at < source.length && !source.startsWith('"""', at)) {
        if (source.startsWith('${', at) || /^\$[A-Za-z_]/.test(source.slice(at, at + 2))) dynamic = true
        raw += source[at]
        step()
      }
      step(3)
      return { line: startLine, key: dynamic ? null : raw }
    }
    step(1)
    let raw = ''
    let dynamic = false
    while (at < source.length && source[at] !== '"') {
      if (source[at] === '\\') {
        raw += source.slice(at, at + 2)
        step(2)
      } else if (source.startsWith('${', at)) {
        dynamic = true
        step(2)
        let depth = 1
        while (at < source.length && depth > 0) {
          if (source[at] === '{') depth++
          else if (source[at] === '}') depth--
          step()
        }
      } else if (/^\$[A-Za-z_]/.test(source.slice(at, at + 2))) {
        dynamic = true
        step()
      } else {
        raw += source[at]
        step()
      }
    }
    step(1)
    return { line: startLine, key: dynamic ? null : unescapeKotlin(raw) }
  }
  const readConcatString = () => {
    const first = readString()
    if (first.key === null) return first
    let combined = first.key
    while (true) {
      const saveAt = at
      const saveLine = line
      skipWsAndComments()
      if (source[at] === '+') {
        step(1)
        skipWsAndComments()
        if (source[at] === '"') {
          const next = readString()
          if (next.key !== null) {
            combined += next.key
            continue
          }
        }
        return { line: first.line, key: null }
      }
      at = saveAt
      line = saveLine
      break
    }
    return { line: first.line, key: combined }
  }
  const readFirstArg = () => {
    skipWsAndComments()
    if (/^en\s*=/.test(source.slice(at, at + 10))) {
      while (at < source.length && source[at] !== '=') step()
      step(1)
      skipWsAndComments()
    }
    if (source[at] === '"') {
      const s = readConcatString()
      if (s.key !== null) found.push(s)
      return
    }
    if (/^(if|when)\b/.test(source.slice(at, at + 8))) {
      const isWhen = source.startsWith('when', at)
      let paren = 0
      let brace = 0
      let inCondition = false
      let inWhenResult = !isWhen
      while (at < source.length) {
        skipWsAndComments()
        const ch = source[at]
        if (paren === 0 && brace === 0 && (ch === ',' || ch === ')')) break
        if (ch === '"') {
          const s = readConcatString()
          if (!inCondition && inWhenResult && s.key !== null) found.push(s)
          if (isWhen && brace === 1 && paren === 0) inWhenResult = false
        } else if (ch === "'") {
          step(source[at + 1] === '\\' ? 3 : 2)
          while (at < source.length && source[at] !== "'") step()
          step()
        } else if (isWhen && brace === 1 && paren === 0 && source.startsWith('->', at)) {
          inWhenResult = true
          step(2)
        } else if (isWhen && brace === 1 && paren === 0 && ch === ';') {
          inWhenResult = false
          step()
        } else if (ch === '(') {
          if (paren === 0 && brace === 0) inCondition = true
          paren++
          step()
        } else if (ch === ')') {
          paren--
          if (paren === 0) inCondition = false
          step()
        } else if (ch === '{') {
          brace++
          if (isWhen && brace === 1) inWhenResult = false
          step()
        } else if (ch === '}') {
          if (isWhen && brace === 2) inWhenResult = false
          brace--
          step()
        } else {
          step()
        }
      }
    }
  }

  while (at < source.length) {
    if (source.startsWith('//', at)) {
      while (at < source.length && source[at] !== '\n') step()
    } else if (source.startsWith('/*', at)) {
      step(2)
      while (at < source.length && !source.startsWith('*/', at)) step()
      step(2)
    } else if (source[at] === '"') {
      readString()
    } else if (source[at] === "'") {
      step(source[at + 1] === '\\' ? 3 : 2)
      while (at < source.length && source[at] !== "'") step()
      step()
    } else {
      const match = /^KettuStrings\.tf?\b/.exec(source.slice(at, at + 20))
      if (match && (at === 0 || !/[A-Za-z0-9_.]/.test(source[at - 1]))) {
        step(match[0].length)
        skipWsAndComments()
        if (source[at] === '(') {
          step(1)
          readFirstArg()
        }
      } else {
        step()
      }
    }
  }
  return found
}

/** Returns keys used in [source] that are missing from [zhKeys]. */
export function findMissingZh(source, zhKeys) {
  return extractStringKeys(source).filter(({ key }) => !zhKeys.has(key))
}

function kotlinFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name)
    if (entry.isDirectory()) return kotlinFiles(path)
    return entry.name.endsWith('.kt') && path !== generated && path !== formsFile ? [path] : []
  })
}

/** Checks every Kotlin source file under `app/src/main/kotlin/sh/kettu/android` against [zhKeys]. */
export function checkMissingZhInRepo(zhKeys) {
  return kotlinFiles(app).flatMap((path) =>
    findMissingZh(readFileSync(path, 'utf8'), zhKeys).map(({ line, key }) => ({
      file: relative(root, path),
      line,
      key,
    })),
  )
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const zhKeys = zhKeysFromKotlin(readFileSync(generated, 'utf8'))
  const missing = checkMissingZhInRepo(zhKeys)
  if (missing.length > 0) {
    console.error(`Found ${missing.length} KettuStrings key usage(s) without a Simplified Chinese translation:`)
    for (const item of missing) {
      console.error(`  ${item.file}:${item.line}: ${JSON.stringify(item.key)}`)
    }
    process.exit(1)
  }
  console.log(`Every KettuStrings key has a Simplified Chinese translation (${zhKeys.size} keys).`)
}
