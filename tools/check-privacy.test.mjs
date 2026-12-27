// node --test tools/check-privacy.test.mjs

import assert from 'node:assert/strict'
import { test } from 'node:test'

import {
  checkProject,
  checkTargetManifest,
  parsePrivacyManifest,
  resolveXcodeTargets,
  scanSwiftSource,
  stripSwiftCommentsAndStrings,
} from './check-privacy.mjs'

const manifest = (entries) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key>
  <false/>
  <key>NSPrivacyTrackingDomains</key>
  <array/>
  <key>NSPrivacyCollectedDataTypes</key>
  <array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
${entries
  .map(
    ({ type, reasons }) => `    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>${type}</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array>
${reasons.map((r) => `        <string>${r}</string>`).join('\n')}
      </array>
    </dict>`,
  )
  .join('\n')}
  </array>
</dict>
</plist>`

test('strips comments and string literals while keeping line numbers and interpolations', () => {
  const source = [
    '// ProcessInfo.processInfo.systemUptime',
    '/* outer /* inner UserDefaults.standard */ still comment */',
    'let note = "UserDefaults(suiteName: foo) systemUptime"',
    'let interpolated = "now: \\(ProcessInfo.processInfo.systemUptime)"',
    'let raw = #"CACurrentMediaTime() activeInputModes"#',
  ].join('\n')

  const stripped = stripSwiftCommentsAndStrings(source)
  assert.equal(stripped.split('\n').length, source.split('\n').length)

  const hits = scanSwiftSource(source, 'Sample.swift')
  assert.equal(hits.length, 1)
  assert.equal(hits[0].category, 'NSPrivacyAccessedAPICategorySystemBootTime')
  assert.equal(hits[0].line, 4)
})

test('detects all five required-reason API categories and distinguishes standard vs App Group UserDefaults', () => {
  const source = [
    'let t = ProcessInfo.processInfo.systemUptime',
    'let std = UserDefaults.standard.bool(forKey: "a")',
    'let grp = UserDefaults(suiteName: AppGroup.id)',
    'let vals = try url.resourceValues(forKeys: [.contentModificationDateKey])',
    'let free = try url.resourceValues(forKeys: [.volumeAvailableCapacityKey])',
    'let kb = UITextInputMode.activeInputModes',
    'private func stat(_ label: String) {}',
    'stat("CPU")',
  ].join('\n')

  const hits = scanSwiftSource(source, 'Audit.swift')
  const pairs = hits.map((h) => `${h.category}:${h.requiredReason ?? '*'}`)
  assert.deepEqual(pairs, [
    'NSPrivacyAccessedAPICategorySystemBootTime:*',
    'NSPrivacyAccessedAPICategoryUserDefaults:CA92.1',
    'NSPrivacyAccessedAPICategoryUserDefaults:1C8F.1',
    'NSPrivacyAccessedAPICategoryFileTimestamp:*',
    'NSPrivacyAccessedAPICategoryDiskSpace:*',
    'NSPrivacyAccessedAPICategoryActiveKeyboards:*',
  ])
})

test('parses valid manifests and rejects invalid categories, reasons, and duplicates', () => {
  const valid = parsePrivacyManifest(
    manifest([
      { type: 'NSPrivacyAccessedAPICategoryUserDefaults', reasons: ['CA92.1', '1C8F.1'] },
      { type: 'NSPrivacyAccessedAPICategorySystemBootTime', reasons: ['35F9.1'] },
    ]),
  )
  assert.deepEqual(valid.errors, [])
  assert.deepEqual([...valid.declared.get('NSPrivacyAccessedAPICategoryUserDefaults')], ['CA92.1', '1C8F.1'])

  const invalid = parsePrivacyManifest(
    manifest([
      { type: 'NSPrivacyAccessedAPICategorySystemBootTime', reasons: ['CA92.1', '35F9.1', '35F9.1'] },
      { type: 'NSPrivacyAccessedAPICategorySystemBootTime', reasons: ['35F9.1'] },
      { type: 'NSPrivacyAccessedAPICategoryBogus', reasons: ['0000.1'] },
    ]),
    'Bad/PrivacyInfo.xcprivacy',
  )
  assert.ok(invalid.errors.some((e) => e.includes('invalid reason code "CA92.1"')))
  assert.ok(invalid.errors.some((e) => e.includes('duplicate reason code "35F9.1"')))
  assert.ok(invalid.errors.some((e) => e.includes('duplicate NSPrivacyAccessedAPIType entry')))
  assert.ok(invalid.errors.some((e) => e.includes('unknown required-reason API category')))
})

test('flags missing categories and missing App Group UserDefaults reason 1C8F.1', () => {
  const parsed = parsePrivacyManifest(
    manifest([{ type: 'NSPrivacyAccessedAPICategoryUserDefaults', reasons: ['CA92.1'] }]),
    'App/PrivacyInfo.xcprivacy',
  )
  const hits = scanSwiftSource(
    [
      'let u = ProcessInfo.processInfo.systemUptime',
      'let d = UserDefaults(suiteName: AppGroup.id)',
    ].join('\n'),
    'App/File.swift',
  )
  const problems = checkTargetManifest({
    target: 'App',
    manifestPath: 'App/PrivacyInfo.xcprivacy',
    declared: parsed.declared,
    parseErrors: parsed.errors,
    hits,
  })
  assert.equal(problems.length, 2)
  assert.ok(problems.some((p) => p.includes('NSPrivacyAccessedAPICategorySystemBootTime') && p.includes('35F9.1')))
  assert.ok(problems.some((p) => p.includes('NSPrivacyAccessedAPICategoryUserDefaults') && p.includes('1C8F.1')))
})

test('resolves all four Xcode targets and their shared/package sources and passes on the repository', () => {
  const targets = resolveXcodeTargets(new URL('..', import.meta.url).pathname)
  assert.deepEqual(
    targets.map((t) => t.name).sort(),
    ['Kettu', 'KettuNotifications', 'KettuShare', 'KettuWidgets'],
  )
  for (const target of targets) {
    assert.ok(target.swiftFiles.some((f) => f.endsWith('/TokenUnit.swift')), `${target.name} links KettuKit`)
  }
  const byName = new Map(targets.map((t) => [t.name, t]))
  assert.ok(byName.get('KettuWidgets').swiftFiles.some((f) => f.endsWith('/LimitCards.swift')))
  assert.ok(byName.get('KettuShare').swiftFiles.some((f) => f.endsWith('/Palette.swift')))
  assert.ok(!byName.get('KettuNotifications').swiftFiles.some((f) => f.endsWith('/PlainText.swift')))
  assert.deepEqual(checkProject(), [])
})
