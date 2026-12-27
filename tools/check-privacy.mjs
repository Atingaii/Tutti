// Checks every app and extension target's PrivacyInfo.xcprivacy against Apple's Required Reason
// API rules and the Swift sources compiled or linked into that target (including shared files and
// local Swift packages).
// Usage: node tools/check-privacy.mjs
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')

/** Official Apple Required Reason API categories and approved reason codes. */
export const ALLOWED_REASONS = {
  NSPrivacyAccessedAPICategoryFileTimestamp: new Set(['DDA9.1', 'C617.1', '3B52.1', '0A2A.1']),
  NSPrivacyAccessedAPICategorySystemBootTime: new Set(['35F9.1', '8FFB.1', '3D61.1']),
  NSPrivacyAccessedAPICategoryDiskSpace: new Set(['85F4.1', 'E174.1', '7D9E.1', 'B728.1']),
  NSPrivacyAccessedAPICategoryActiveKeyboards: new Set(['3EC4.1', '54BD.1']),
  NSPrivacyAccessedAPICategoryUserDefaults: new Set(['CA92.1', '1C8F.1', 'C56D.1', 'AC6B.1']),
}

const DETECTORS = [
  {
    category: 'NSPrivacyAccessedAPICategorySystemBootTime',
    requiredReason: null,
    suggestedReason: '35F9.1',
    patterns: [
      /\.systemUptime\b/g,
      /\b(?:mach_absolute_time|mach_continuous_time|CACurrentMediaTime)\s*\(/g,
    ],
  },
  {
    category: 'NSPrivacyAccessedAPICategoryUserDefaults',
    requiredReason: 'CA92.1',
    suggestedReason: 'CA92.1',
    patterns: [
      /\b(?:NS)?UserDefaults\.standard\b/g,
      /\b(?:NS)?UserDefaults\s*\(\s*\)/g,
      /:\s*(?:NS)?UserDefaults\s*=\s*\.standard\b/g,
      /@AppStorage\s*\((?![^)\n]*\bstore\s*:)/g,
    ],
  },
  {
    category: 'NSPrivacyAccessedAPICategoryUserDefaults',
    requiredReason: '1C8F.1',
    suggestedReason: '1C8F.1',
    patterns: [/\b(?:NS)?UserDefaults\s*\(\s*suiteName\s*:/g],
  },
  {
    category: 'NSPrivacyAccessedAPICategoryFileTimestamp',
    requiredReason: null,
    suggestedReason: 'C617.1',
    patterns: [
      /\.(?:contentModificationDateKey|creationDateKey)\b/g,
      /\bFileAttributeKey\.(?:modificationDate|creationDate)\b/g,
      /(?:\[|,)\s*\.(?:modificationDate|creationDate)\s*:/g,
      /\b(?:fileModificationDate|fileCreationDate|NSURLContentModificationDateKey|NSURLCreationDateKey|NSFileModificationDate|NSFileCreationDate)\b/g,
      /\b(?:getattrlist|getattrlistbulk|fgetattrlist|getattrlistat)\s*\(/g,
      /\bDarwin\.(?:stat|fstat|fstatat|lstat)\s*\(/g,
      /(?<!func\s)\b(?:stat|fstat|fstatat|lstat)\s*\([^)\n]*&/g,
    ],
  },
  {
    category: 'NSPrivacyAccessedAPICategoryDiskSpace',
    requiredReason: null,
    suggestedReason: 'E174.1',
    patterns: [
      /\b(?:volumeAvailableCapacityKey|volumeAvailableCapacityForImportantUsageKey|volumeAvailableCapacityForOpportunisticUsageKey|volumeTotalCapacityKey)\b/g,
      /\b(?:NSURLVolumeAvailableCapacityKey|NSURLVolumeAvailableCapacityForImportantUsageKey|NSURLVolumeAvailableCapacityForOpportunisticUsageKey|NSURLVolumeTotalCapacityKey)\b/g,
      /\b(?:NSFileSystemFreeSize|NSFileSystemSize)\b/g,
      /\bFileAttributeKey\.(?:systemFreeSize|systemSize)\b/g,
      /\b(?:statfs|statvfs|fstatfs|fstatvfs)\s*\(/g,
    ],
  },
  {
    category: 'NSPrivacyAccessedAPICategoryActiveKeyboards',
    requiredReason: null,
    suggestedReason: '3EC4.1',
    patterns: [/\bactiveInputModes\b/g],
  },
]

/**
 * Replaces Swift comments and string-literal interiors with spaces while keeping line breaks and
 * string interpolation expressions intact so line numbers stay exact.
 */
export function stripSwiftCommentsAndStrings(source) {
  const out = []
  const n = source.length
  let i = 0
  // Stack of open string frames when inside `\(...)` interpolations.
  const stringStack = []

  const pushSpaceOrNewline = (ch) => {
    out.push(ch === '\n' ? '\n' : ' ')
  }

  while (i < n) {
    const ch = source[i]
    const next = source[i + 1]

    // Resume an outer string literal when its `\(...)` interpolation closes.
    if (stringStack.length > 0) {
      const top = stringStack[stringStack.length - 1]
      if (ch === '(') {
        top.parenDepth += 1
        out.push(ch)
        i += 1
        continue
      }
      if (ch === ')') {
        if (top.parenDepth === 0) {
          stringStack.pop()
          out.push(' ')
          i += 1
          i = consumeStringBody(source, i, top.hashes, top.multiline, out, stringStack)
          continue
        }
        top.parenDepth -= 1
        out.push(ch)
        i += 1
        continue
      }
    }

    // Single-line comment.
    if (ch === '/' && next === '/') {
      while (i < n && source[i] !== '\n') {
        out.push(' ')
        i += 1
      }
      continue
    }

    // Nested block comment.
    if (ch === '/' && next === '*') {
      let depth = 1
      out.push(' ', ' ')
      i += 2
      while (i < n && depth > 0) {
        if (source[i] === '/' && source[i + 1] === '*') {
          depth += 1
          out.push(' ', ' ')
          i += 2
        } else if (source[i] === '*' && source[i + 1] === '/') {
          depth -= 1
          out.push(' ', ' ')
          i += 2
        } else {
          pushSpaceOrNewline(source[i])
          i += 1
        }
      }
      continue
    }

    // Raw or standard string literal: `#"..."#`, `"""..."""`, `"..."`.
    let hashes = 0
    if (ch === '#') {
      while (i + hashes < n && source[i + hashes] === '#') hashes += 1
    }
    if (source[i + hashes] === '"') {
      const multiline = source[i + hashes + 1] === '"' && source[i + hashes + 2] === '"'
      const delimLen = hashes + (multiline ? 3 : 1)
      for (let k = 0; k < delimLen; k += 1) out.push(' ')
      i += delimLen
      i = consumeStringBody(source, i, hashes, multiline, out, stringStack)
      continue
    }

    out.push(ch)
    i += 1
  }

  return out.join('')
}

function consumeStringBody(source, start, hashes, multiline, out, stringStack) {
  const n = source.length
  let i = start
  while (i < n) {
    const ch = source[i]
    // Escape sequence or string interpolation: `\...` or `\#...` for raw strings.
    if (ch === '\\') {
      let matchedHashes = 0
      while (matchedHashes < hashes && source[i + 1 + matchedHashes] === '#') matchedHashes += 1
      if (matchedHashes === hashes) {
        const after = source[i + 1 + hashes]
        if (after === '(') {
          for (let k = 0; k < 2 + hashes; k += 1) out.push(' ')
          stringStack.push({ hashes, multiline, parenDepth: 0 })
          return i + 2 + hashes
        }
        // Skip escaped character (e.g. `\"`, `\\`).
        const step = Math.min(n - i, 2 + hashes)
        for (let k = 0; k < step; k += 1) out.push(source[i + k] === '\n' ? '\n' : ' ')
        i += step
        continue
      }
    }

    // Closing delimiter.
    if (multiline) {
      if (ch === '"' && source[i + 1] === '"' && source[i + 2] === '"') {
        let closingHashes = 0
        while (closingHashes < hashes && source[i + 3 + closingHashes] === '#') closingHashes += 1
        if (closingHashes === hashes) {
          for (let k = 0; k < 3 + hashes; k += 1) out.push(' ')
          return i + 3 + hashes
        }
      }
    } else if (ch === '"') {
      let closingHashes = 0
      while (closingHashes < hashes && source[i + 1 + closingHashes] === '#') closingHashes += 1
      if (closingHashes === hashes) {
        for (let k = 0; k < 1 + hashes; k += 1) out.push(' ')
        return i + 1 + hashes
      }
    } else if (ch === '\n') {
      // Unterminated single-line string guard.
      out.push('\n')
      return i + 1
    }

    out.push(ch === '\n' ? '\n' : ' ')
    i += 1
  }
  return i
}

/** Scans a single Swift file's text and returns required-reason API hits with 1-based line numbers. */
export function scanSwiftSource(source, filePath = '<memory>') {
  const cleaned = stripSwiftCommentsAndStrings(source)
  const lineStarts = [0]
  for (let i = 0; i < cleaned.length; i += 1) {
    if (cleaned[i] === '\n') lineStarts.push(i + 1)
  }
  const lineOf = (offset) => {
    let lo = 0
    let hi = lineStarts.length - 1
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1
      if (lineStarts[mid] <= offset) lo = mid
      else hi = mid - 1
    }
    return lo + 1
  }

  const hits = []
  for (const detector of DETECTORS) {
    for (const pattern of detector.patterns) {
      pattern.lastIndex = 0
      for (const match of cleaned.matchAll(pattern)) {
        hits.push({
          category: detector.category,
          requiredReason: detector.requiredReason,
          suggestedReason: detector.suggestedReason,
          file: filePath,
          line: lineOf(match.index),
          snippet: match[0].trim(),
        })
      }
    }
  }
  return hits
}

/** Extracts the inner XML of a balanced `<tag>...</tag>` starting right after `<tag>` at [start]. */
function extractBalancedTag(xml, start, tag) {
  const tokenRe = new RegExp(`<(\\/)?${tag}\\b[^>]*?(/)?>`, 'g')
  tokenRe.lastIndex = start
  let depth = 1
  let match
  while ((match = tokenRe.exec(xml)) !== null) {
    if (match[2] === '/') continue
    depth += match[1] ? -1 : 1
    if (depth === 0) return xml.slice(start, match.index)
  }
  return null
}

/** Parses an XML PrivacyInfo.xcprivacy plist into declared categories and structural errors. */
export function parsePrivacyManifest(xml, path = 'PrivacyInfo.xcprivacy') {
  const errors = []
  const declared = new Map()

  const apiTypesStart = xml.match(/<key>\s*NSPrivacyAccessedAPITypes\s*<\/key>\s*(<array\s*\/>|<array>)/)
  if (!apiTypesStart) {
    errors.push(`${path}: missing NSPrivacyAccessedAPITypes array`)
    return { declared, errors }
  }

  const arrayBody =
    apiTypesStart[1].endsWith('/>')
      ? ''
      : extractBalancedTag(xml, apiTypesStart.index + apiTypesStart[0].length, 'array')
  if (arrayBody === null) {
    errors.push(`${path}: unterminated NSPrivacyAccessedAPITypes array`)
    return { declared, errors }
  }

  const dictMatches = [...arrayBody.matchAll(/<dict>([\s\S]*?)<\/dict>/g)]
  for (const [, dictBody] of dictMatches) {
    const typeMatch = dictBody.match(/<key>\s*NSPrivacyAccessedAPIType\s*<\/key>\s*<string>([^<]*)<\/string>/)
    const reasonsMatch = dictBody.match(
      /<key>\s*NSPrivacyAccessedAPITypeReasons\s*<\/key>\s*(?:<array\s*\/>|<array>([\s\S]*?)<\/array>)/,
    )
    if (!typeMatch) {
      errors.push(`${path}: an entry in NSPrivacyAccessedAPITypes is missing NSPrivacyAccessedAPIType`)
      continue
    }
    const category = typeMatch[1].trim()
    const allowed = ALLOWED_REASONS[category]
    if (!allowed) {
      errors.push(`${path}: unknown required-reason API category "${category}"`)
      continue
    }
    if (declared.has(category)) {
      errors.push(`${path}: duplicate NSPrivacyAccessedAPIType entry for ${category}`)
      continue
    }
    if (!reasonsMatch) {
      errors.push(`${path}: ${category} is missing NSPrivacyAccessedAPITypeReasons array`)
      declared.set(category, new Set())
      continue
    }
    const reasons = [...(reasonsMatch[1] ?? '').matchAll(/<string>([^<]*)<\/string>/g)].map((m) => m[1].trim())
    if (reasons.length === 0) {
      errors.push(`${path}: ${category} declares an empty NSPrivacyAccessedAPITypeReasons array`)
    }
    const seen = new Set()
    for (const reason of reasons) {
      if (!allowed.has(reason)) {
        errors.push(`${path}: invalid reason code "${reason}" for ${category}`)
      }
      if (seen.has(reason)) {
        errors.push(`${path}: duplicate reason code "${reason}" for ${category}`)
      }
      seen.add(reason)
    }
    declared.set(category, seen)
  }

  return { declared, errors }
}

/** Validates one target's parsed manifest against the API hits found in its source files. */
export function checkTargetManifest({ target, manifestPath, declared, parseErrors = [], hits }) {
  const problems = [...parseErrors]

  // Group hits by (category, requiredReason ?? '*') so UserDefaults CA92.1 vs 1C8F.1 are checked separately.
  const grouped = new Map()
  for (const hit of hits) {
    const key = `${hit.category}\0${hit.requiredReason ?? ''}`
    if (!grouped.has(key)) grouped.set(key, { ...hit, examples: [] })
    const bucket = grouped.get(key)
    const loc = `${hit.file}:${hit.line}`
    if (bucket.examples.length < 3 && !bucket.examples.includes(loc)) bucket.examples.push(loc)
  }

  for (const requirement of grouped.values()) {
    const reasons = declared.get(requirement.category)
    const sample = requirement.examples.join(', ')
    if (!reasons || reasons.size === 0) {
      problems.push(
        `${manifestPath} (${target}): missing ${requirement.category} (add reason ${requirement.suggestedReason}; used at ${sample})`,
      )
      continue
    }
    if (requirement.requiredReason && !reasons.has(requirement.requiredReason)) {
      problems.push(
        `${manifestPath} (${target}): ${requirement.category} is missing required reason ${requirement.requiredReason} (used at ${sample})`,
      )
    }
  }

  return problems
}

function listSwiftFiles(dir) {
  if (!existsSync(dir)) return []
  const files = []
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry)
    const st = statSync(full)
    if (st.isDirectory()) {
      files.push(...listSwiftFiles(full))
    } else if (entry.endsWith('.swift')) {
      files.push(full)
    }
  }
  return files.sort()
}

function parseSectionBlocks(pbxproj, sectionName) {
  const start = pbxproj.indexOf(`/* Begin ${sectionName} section */`)
  const end = pbxproj.indexOf(`/* End ${sectionName} section */`)
  if (start === -1 || end === -1) return new Map()
  const body = pbxproj.slice(start, end)
  const entries = new Map()
  const headerRe = /^\t\t([A-F0-9]+)(?:\s*\/\*[^*]*\*\/)?\s*=\s*\{/gm
  let match
  while ((match = headerRe.exec(body)) !== null) {
    const id = match[1]
    let depth = 1
    let i = match.index + match[0].length
    while (i < body.length && depth > 0) {
      if (body[i] === '{') depth += 1
      else if (body[i] === '}') depth -= 1
      i += 1
    }
    entries.set(id, body.slice(match.index + match[0].length, i - 1))
  }
  return entries
}

function parseListField(block, field) {
  const m = block.match(new RegExp(`\\b${field}\\s*=\\s*\\(([\\s\\S]*?)\\);`))
  if (!m) return []
  const withoutComments = m[1].replace(/\/\*[\s\S]*?\*\//g, '')
  return withoutComments
    .split(',')
    .map((item) => item.trim())
    .filter(Boolean)
    .map((item) => (item.startsWith('"') && item.endsWith('"') ? item.slice(1, -1) : item))
}

function parseScalarField(block, field) {
  const m = block.match(new RegExp(`\\b${field}\\s*=\\s*(?:"([^"]+)"|([^;\\s]+))`))
  return m ? (m[1] ?? m[2]) : null
}

/** Parses local SwiftPM target-to-target dependencies from Package.swift. */
function parseLocalPackageDependencies(packageSwift) {
  const deps = new Map()
  const targetRe = /\.target\s*\(([\s\S]*?)\n\s*\)/g
  for (const match of packageSwift.matchAll(targetRe)) {
    const block = match[1]
    const nameMatch = block.match(/name:\s*"([^"]+)"/)
    if (!nameMatch) continue
    const targetName = nameMatch[1]
    const listMatch = block.match(/dependencies:\s*\[([\s\S]*?)\]/)
    const localDeps = []
    if (listMatch) {
      // Match plain string literal target deps like `"KettuKit"`, skipping `.product(name: ...)`.
      const stripped = listMatch[1].replace(/\.product\s*\([^)]*\)/g, '')
      for (const str of stripped.matchAll(/"([^"]+)"/g)) localDeps.push(str[1])
    }
    deps.set(targetName, localDeps)
  }
  return deps
}

/** Resolves each native target in Kettu.xcodeproj to its PrivacyInfo.xcprivacy and Swift source files. */
export function resolveXcodeTargets(projectRoot) {
  const pbxprojPath = join(projectRoot, 'Kettu.xcodeproj', 'project.pbxproj')
  const pbxproj = readFileSync(pbxprojPath, 'utf8')

  const nativeTargets = parseSectionBlocks(pbxproj, 'PBXNativeTarget')
  const syncGroups = parseSectionBlocks(pbxproj, 'PBXFileSystemSynchronizedRootGroup')
  const exceptionSets = parseSectionBlocks(pbxproj, 'PBXFileSystemSynchronizedBuildFileExceptionSet')
  const pkgRefs = parseSectionBlocks(pbxproj, 'XCLocalSwiftPackageReference')
  const pkgDeps = parseSectionBlocks(pbxproj, 'XCSwiftPackageProductDependency')

  const localPackages = []
  for (const block of pkgRefs.values()) {
    const rel = parseScalarField(block, 'relativePath')
    if (!rel) continue
    const pkgDir = join(projectRoot, rel)
    const manifestPath = join(pkgDir, 'Package.swift')
    const targetDeps = existsSync(manifestPath)
      ? parseLocalPackageDependencies(readFileSync(manifestPath, 'utf8'))
      : new Map()
    localPackages.push({ dir: pkgDir, targetDeps })
  }

  const productNameById = new Map()
  for (const [id, block] of pkgDeps) {
    const product = parseScalarField(block, 'productName')
    if (product) productNameById.set(id, product)
  }

  const groupInfoById = new Map()
  for (const [id, block] of syncGroups) {
    groupInfoById.set(id, {
      path: parseScalarField(block, 'path'),
      exceptions: parseListField(block, 'exceptions'),
    })
  }

  const exceptionInfoById = new Map()
  for (const [id, block] of exceptionSets) {
    exceptionInfoById.set(id, {
      targetId: parseScalarField(block, 'target'),
      files: parseListField(block, 'membershipExceptions'),
    })
  }

  const targets = []
  for (const [targetId, block] of nativeTargets) {
    const name = parseScalarField(block, 'name')
    const ownGroupIds = new Set(parseListField(block, 'fileSystemSynchronizedGroups'))
    const depIds = parseListField(block, 'packageProductDependencies')

    const swiftFiles = new Set()
    let manifestRel = null
    let manifestExcluded = false

    for (const [groupId, group] of groupInfoById) {
      if (!group.path) continue
      const groupAbs = join(projectRoot, group.path)
      const targetExceptions = group.exceptions
        .map((id) => exceptionInfoById.get(id))
        .filter((ex) => ex && ex.targetId === targetId)
        .flatMap((ex) => ex.files)

      if (ownGroupIds.has(groupId)) {
        const excluded = new Set(targetExceptions)
        for (const fileAbs of listSwiftFiles(groupAbs)) {
          const relInGroup = relative(groupAbs, fileAbs).replaceAll('\\', '/')
          if (!excluded.has(relInGroup)) swiftFiles.add(fileAbs)
        }
        const candidate = join(groupAbs, 'PrivacyInfo.xcprivacy')
        if (existsSync(candidate)) {
          manifestRel = relative(projectRoot, candidate).replaceAll('\\', '/')
          if (excluded.has('PrivacyInfo.xcprivacy')) manifestExcluded = true
        }
      } else {
        // Exception sets on another target's synchronized group ADD those files to this target.
        for (const relInGroup of targetExceptions) {
          if (!relInGroup.endsWith('.swift')) continue
          const fileAbs = join(groupAbs, relInGroup)
          if (existsSync(fileAbs)) swiftFiles.add(fileAbs)
        }
      }
    }

    // Include Swift sources of linked local Swift package targets (and transitive local dependencies).
    const linkedProducts = depIds.map((id) => productNameById.get(id)).filter(Boolean)
    const visitedTargets = new Set()
    const queue = [...linkedProducts]
    while (queue.length > 0) {
      const pkgTarget = queue.shift()
      if (visitedTargets.has(pkgTarget)) continue
      visitedTargets.add(pkgTarget)
      for (const pkg of localPackages) {
        const targetDir = join(pkg.dir, 'Sources', pkgTarget)
        for (const fileAbs of listSwiftFiles(targetDir)) swiftFiles.add(fileAbs)
        for (const nextDep of pkg.targetDeps.get(pkgTarget) ?? []) queue.push(nextDep)
      }
    }

    targets.push({
      name,
      manifestPath: manifestRel,
      manifestExcluded,
      swiftFiles: [...swiftFiles].sort(),
    })
  }

  return targets
}

/** Runs the full privacy-manifest audit on an iOS project directory. */
export function checkProject(projectRoot = root) {
  const targets = resolveXcodeTargets(projectRoot)
  if (targets.length === 0) return ['Kettu.xcodeproj/project.pbxproj: no native targets found']

  const fileHitCache = new Map()
  const scanFile = (absPath) => {
    if (!fileHitCache.has(absPath)) {
      const rel = relative(projectRoot, absPath).replaceAll('\\', '/')
      fileHitCache.set(absPath, scanSwiftSource(readFileSync(absPath, 'utf8'), rel))
    }
    return fileHitCache.get(absPath)
  }

  const problems = []
  for (const target of targets) {
    if (!target.manifestPath) {
      problems.push(`${target.name}: missing PrivacyInfo.xcprivacy`)
      continue
    }
    if (target.manifestExcluded) {
      problems.push(`${target.manifestPath} (${target.name}): excluded from target membership`)
      continue
    }
    const xml = readFileSync(join(projectRoot, target.manifestPath), 'utf8')
    const { declared, errors } = parsePrivacyManifest(xml, target.manifestPath)
    const hits = target.swiftFiles.flatMap(scanFile)
    problems.push(
      ...checkTargetManifest({
        target: target.name,
        manifestPath: target.manifestPath,
        declared,
        parseErrors: errors,
        hits,
      }),
    )
  }
  return problems
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const problems = checkProject(root)
  for (const problem of problems) console.error(problem)
  if (problems.length > 0) process.exit(1)
  console.log('Every target PrivacyInfo.xcprivacy covers all detected required-reason APIs.')
}
