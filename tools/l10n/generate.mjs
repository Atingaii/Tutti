// Generates KettuStrings.kt from iOS Localizable.xcstrings and Android's L10n overlay JSON files.
// Supports instant in-app switching between English and Simplified Chinese without restarting.
// The iOS texts are those of the commit in tools/l10n/ios-commit, so the result is the same everywhere;
// to take newer ones, put a newer commit there and run this again.
// Usage: node tools/l10n/generate.mjs [ios-repo-path] [--check]
//   --check writes nothing, and fails when KettuStrings.kt is not what the sources give.
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../..')

/** Locates the sibling or parent iOS repository across standard clones and git worktrees. */
function resolveIosRoot(explicitArg) {
  if (explicitArg) return resolve(explicitArg)
  const candidates = [join(root, '../ios'), join(root, '../../ios')]
  for (const dir of candidates) {
    if (existsSync(join(dir, 'Kettu/Resources/Localizable.xcstrings'))) {
      return dir
    }
  }
  throw new Error(`iOS repository not found. Pass it explicitly: node tools/l10n/generate.mjs <ios-repo-path>`)
}

const args = process.argv.slice(2)
const check = args.includes('--check')
const iosRoot = resolveIosRoot(args.find((arg) => !arg.startsWith('--')))
const iosCommit = readFileSync(join(here, 'ios-commit'), 'utf8').trim()

/** Reads a file of the iOS repository as of [iosCommit], whatever is checked out there. */
function readIos(path) {
  try {
    return execFileSync('git', ['-C', iosRoot, 'show', `${iosCommit}:${path}`], {
      encoding: 'utf8',
      maxBuffer: 256 * 1024 * 1024,
    })
  } catch {
    throw new Error(`${iosRoot} has no ${path} at ${iosCommit}. Fetch that commit of the iOS repository first.`)
  }
}

const sources = [
  'Kettu/Resources/Localizable.xcstrings',
  'Packages/KettuKit/Sources/KettuKit/Resources/Localizable.xcstrings',
]
const androidOverlayPath = join(here, 'android-zh-Hans.json')
const androidOverridesPath = join(here, 'android-overrides.json')
const androidEnPath = join(here, 'android-en.json')

const iosZhMap = new Map()
const zhMap = new Map()
const enOverridesMap = new Map()

for (const file of sources) {
  const data = JSON.parse(readIos(file))
  for (const [key, entry] of Object.entries(data.strings ?? {})) {
    const zhLoc = entry.localizations?.['zh-Hans']
    const zhVal = zhLoc?.stringUnit?.value ?? zhLoc?.variations?.plural?.other?.stringUnit?.value
    if (typeof zhVal === 'string' && zhVal.length > 0 && !iosZhMap.has(key)) {
      iosZhMap.set(key, zhVal)
      zhMap.set(key, zhVal)
    }

    const enVal = entry.localizations?.en?.stringUnit?.value
    if (
      typeof enVal === 'string' &&
      enVal.length > 0 &&
      enVal !== key &&
      !enVal.includes('%#@') &&
      !enOverridesMap.has(key)
    ) {
      enOverridesMap.set(key, enVal)
    }
  }
}

// Merge Android-only zh-Hans entries with a strict anti-collision guard against iOS keys.
if (existsSync(androidOverlayPath)) {
  const overlay = JSON.parse(readFileSync(androidOverlayPath, 'utf8'))
  const duplicateErrors = []
  const collisionErrors = []
  for (const [key, val] of Object.entries(overlay)) {
    if (typeof val !== 'string' || val.trim().length === 0) {
      throw new Error(`android-zh-Hans.json contains empty translation for key=${JSON.stringify(key)}`)
    }
    if (iosZhMap.has(key)) {
      const iosVal = iosZhMap.get(key)
      if (iosVal === val) {
        duplicateErrors.push(`  - ${JSON.stringify(key)} (exact duplicate of iOS ${JSON.stringify(iosVal)})`)
      } else {
        collisionErrors.push(
          `  - ${JSON.stringify(key)}: iOS=${JSON.stringify(iosVal)} vs android-zh-Hans.json=${JSON.stringify(val)}`
        )
      }
      continue
    }
    zhMap.set(key, val)
  }
  if (collisionErrors.length > 0 || duplicateErrors.length > 0) {
    const parts = []
    if (collisionErrors.length > 0) {
      parts.push(
        `android-zh-Hans.json collides with ${collisionErrors.length} existing iOS key(s). ` +
          `Move intentional overrides to tools/l10n/android-overrides.json or use a disambiguated key with tools/l10n/android-en.json:\n` +
          collisionErrors.join('\n')
      )
    }
    if (duplicateErrors.length > 0) {
      parts.push(
        `android-zh-Hans.json contains ${duplicateErrors.length} redundant duplicate(s) already in iOS Localizable.xcstrings. Remove them:\n` +
          duplicateErrors.join('\n')
      )
    }
    throw new Error(parts.join('\n\n'))
  }
}

// Apply explicit, reviewed Android overrides of existing iOS keys.
if (existsSync(androidOverridesPath)) {
  const overrides = JSON.parse(readFileSync(androidOverridesPath, 'utf8'))
  for (const [key, val] of Object.entries(overrides)) {
    if (typeof val !== 'string' || val.trim().length === 0) {
      throw new Error(`android-overrides.json contains empty translation for key=${JSON.stringify(key)}`)
    }
    if (!iosZhMap.has(key)) {
      throw new Error(
        `android-overrides.json key=${JSON.stringify(key)} does not exist in iOS Localizable.xcstrings; move it to android-zh-Hans.json`
      )
    }
    if (iosZhMap.get(key) === val) {
      throw new Error(
        `android-overrides.json key=${JSON.stringify(key)} matches iOS value=${JSON.stringify(val)}; remove the redundant override`
      )
    }
    zhMap.set(key, val)
  }
}

// Apply English display overrides for Android-only context-disambiguated keys.
if (existsSync(androidEnPath)) {
  const enOverlay = JSON.parse(readFileSync(androidEnPath, 'utf8'))
  for (const [key, val] of Object.entries(enOverlay)) {
    if (typeof val !== 'string' || val.trim().length === 0) {
      throw new Error(`android-en.json contains empty English value for key=${JSON.stringify(key)}`)
    }
    if (val === key) {
      throw new Error(`android-en.json key=${JSON.stringify(key)} equals its value; remove redundant entry`)
    }
    if (!zhMap.has(key)) {
      throw new Error(
        `android-en.json key=${JSON.stringify(key)} has no Simplified Chinese translation in iOS or android-zh-Hans.json`
      )
    }
    enOverridesMap.set(key, val)
  }
}

const esc = (s) =>
  s
    .replace(/\\/g, '\\\\')
    .replace(/"/g, '\\"')
    .replace(/\n/g, '\\n')
    .replace(/\r/g, '\\r')
    .replace(/\t/g, '\\t')
    .replace(/\$/g, '\\$')

const pairs = [...zhMap.entries()].sort(([a], [b]) => a.localeCompare(b))
const enOverridePairs = [...enOverridesMap.entries()].sort(([a], [b]) => a.localeCompare(b))
// Split into multiple helper functions to stay below the 64KB JVM method bytecode limit.
const CHUNK = 250
let out = `// Auto-generated by tools/l10n/generate.mjs from iOS Localizable.xcstrings and tools/l10n/android-*.json. Do not edit manually.
package cn.sparkon.tutti.app

import java.util.Locale

/**
 * Runtime English / Simplified Chinese localization dictionary aligned with iOS.
 * Recomposition picks up language changes immediately without restarting the Activity.
 */
object KettuStrings {
    @Volatile
    var currentLocale: String = "system"

    /** Returns true when Simplified Chinese is active. */
    fun isChinese(): Boolean = when (currentLocale) {
        "zh-CN", "zh-Hans", "zh" -> true
        "en" -> false
        else -> Locale.getDefault().language.startsWith("zh")
    }

    /** Translates a static string, resolving context-disambiguated keys and device-neutral wording. */
    fun t(en: String): String {
        val raw = if (isChinese()) zh[en] ?: enOverrides[en] ?: en else enOverrides[en] ?: en
        return raw.replace("kettu.sh", "tutti.sparkon.cn").replace("Kettu", "Tutti").replace("凯图", "Tutti").replace("this iPhone", "this device").replace("这台 iPhone", "这台设备")
    }

    /**
     * Translates and formats a template compatible with Apple/iOS placeholders (%@, %lld, inflection).
     * English for a count of one comes from [CountForms].
     */
    fun tf(en: String, vararg args: Any?): String {
        return formatAppleTemplate(
            template = (if (isChinese()) null else CountForms.template(en, args)) ?: t(en),
            locale = if (isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US,
            args = args,
        )
    }

    private val INFLECT_REGEX = Regex("""\\^\\[([^\\]]+)\\]\\(inflect:\\s*true\\)""")
    private val APPLE_STR_REGEX = Regex("""%(\\d+\\$)?@""")
    private val APPLE_INT_REGEX = Regex("""%(\\d+\\$)?(lld|ld|llu|lu)""")
    private val POSITIONAL_SPEC_REGEX = Regex("""%(\\d+)\\$[sd]""")
    private val SEQUENTIAL_SPEC_REGEX = Regex("""%[sd]""")
    private val INFLECT_ARG_REGEX = Regex("""%(?:(\\d+)\\$)?(?:lld|ld|llu|lu|d)""")

    /** Converts Apple format templates to Java/Kotlin String.format patterns safely. */
    internal fun formatAppleTemplate(template: String, locale: Locale, vararg args: Any?): String {
        val inflected = INFLECT_REGEX.replace(template) { m ->
            inflectEnglishPhrase(m.groupValues[1], args)
        }
        val pattern = APPLE_INT_REGEX.replace(
            APPLE_STR_REGEX.replace(inflected) { "%\${it.groupValues[1]}s" },
        ) { "%\${it.groupValues[1]}d" }
        return try {
            String.format(locale, pattern, *args)
        } catch (_: Throwable) {
            // Fall back to sequential substitution so raw format specifiers never leak to users.
            var seqIndex = 0
            val withPos = POSITIONAL_SPEC_REGEX.replace(pattern) { m ->
                val idx = (m.groupValues[1].toIntOrNull() ?: 1) - 1
                args.getOrNull(idx)?.toString() ?: ""
            }
            val withSeq = SEQUENTIAL_SPEC_REGEX.replace(withPos) {
                val value = args.getOrNull(seqIndex)?.toString() ?: ""
                seqIndex++
                value
            }
            withSeq.replace("%%", "%")
        }
    }

    /** Applies lightweight English pluralization for Swift ^[...](inflect: true) phrases. */
    private fun inflectEnglishPhrase(phrase: String, args: Array<out Any?>): String {
        val match = INFLECT_ARG_REGEX.find(phrase) ?: return phrase
        val argIdx = (match.groupValues[1].toIntOrNull()?.minus(1)) ?: 0
        val count = (args.getOrNull(argIdx) as? Number)?.toLong() ?: return phrase
        if (count == 1L) return phrase
        val lastSpace = phrase.lastIndexOf(' ')
        if (lastSpace < 0 || lastSpace == phrase.lastIndex) return phrase
        val prefix = phrase.substring(0, lastSpace + 1)
        val word = phrase.substring(lastSpace + 1)
        if (word.isEmpty() || !word.all { it.isLetter() || it == '-' }) return phrase
        val plural = when {
            word.endsWith("s") || word.endsWith("x") || word.endsWith("z") ||
                word.endsWith("ch") || word.endsWith("sh") -> "\${word}es"
            word.length > 1 && word.endsWith("y") && word[word.length - 2].lowercaseChar() !in "aeiou" ->
                word.dropLast(1) + "ies"
            else -> "\${word}s"
        }
        return prefix + plural
    }

    private val enOverrides: Map<String, String> by lazy {
        HashMap<String, String>(${enOverridePairs.length * 2}).apply {
`
for (const [k, v] of enOverridePairs) {
  out += `            this["${esc(k)}"] = "${esc(v)}"\n`
}
out += `        }
    }

    private val zh: Map<String, String> by lazy {
        HashMap<String, String>(${pairs.length * 2}).apply {
`

const chunks = Math.ceil(pairs.length / CHUNK)
for (let c = 0; c < chunks; c++) {
  out += `            fillChunk${c}(this)\n`
}
out += `        }
    }
`

for (let c = 0; c < chunks; c++) {
  const slice = pairs.slice(c * CHUNK, (c + 1) * CHUNK)
  out += `\n    private fun fillChunk${c}(m: MutableMap<String, String>) {\n`
  for (const [k, v] of slice) {
    out += `        m["${esc(k)}"] = "${esc(v)}"\n`
  }
  out += `    }\n`
}
out += `}\n`

const target = join(root, 'app/src/main/kotlin/sh/kettu/android/app/KettuStrings.kt')
out = out
  .replaceAll("github.com/KettuAI/Kettu", "github.com/Atingaii/Tutti")
  .replaceAll("kettu.sh/pair", "tutti.sparkon.cn/pair")
  .replaceAll("kettu.sh/download", "github.com/Atingaii/Tutti/releases/latest")
if (check) {
  // Compared without the order, which depends on the language data of the Node version. The chunk an
  // entry falls into follows from the order, so only the entries and what is around them count.
  const lines = (text) => text.split('\n').sort()
  const wanted = lines(out)
  const found = lines(readFileSync(target, 'utf8'))
  const wantedLines = new Set(wanted)
  const foundLines = new Set(found)
  const missing = wanted.filter((line) => !foundLines.has(line))
  const extra = found.filter((line) => !wantedLines.has(line))
  if (wanted.join('\n') !== found.join('\n')) {
    const shown = [...missing.map((line) => `  + ${line.trim()}`), ...extra.map((line) => `  - ${line.trim()}`)]
    throw new Error(
      `KettuStrings.kt is not what tools/l10n/generate.mjs gives. Put texts into tools/l10n/android-*.json and run it:\n` +
        shown.slice(0, 40).join('\n')
    )
  }
  console.log(`KettuStrings.kt matches: ${pairs.length} zh-Hans entries and ${enOverridePairs.length} enOverrides`)
} else {
  writeFileSync(target, out)
  console.log(
    `Generated ${pairs.length} zh-Hans entries and ${enOverridePairs.length} enOverrides in ${target}`
  )
}
