import assert from 'node:assert/strict'
import { test } from 'node:test'
import { findMissingZh, zhKeysFromKotlin } from './check-zh.mjs'

const zh = zhKeysFromKotlin(
  '        m["Directory"] = "目录"\n' +
    '        m["Open"] = "打开"\n' +
    '        m["Close"] = "关闭"\n' +
    '        m["%lld open"] = "%lld 个未解决"\n' +
    '        m["First part. Second part."] = "第一部分。第二部分。"\n',
)

test('reports keys used in KettuStrings.t and KettuStrings.tf without Chinese text', () => {
  const src = [
    'val a = KettuStrings.t("Directory")',
    'val b = KettuStrings.t("Untranslated label")',
    'val c = KettuStrings.tf("%lld missing items", count)',
  ].join('\n')
  assert.deepEqual(findMissingZh(src, zh), [
    { line: 2, key: 'Untranslated label' },
    { line: 3, key: '%lld missing items' },
  ])
})

test('checks if/when branches and skips condition literals', () => {
  const src = [
    'val a = KettuStrings.t(if (mode == "raw") "Open" else "Missing branch")',
    'val b = KettuStrings.t(when (x) {',
    '  "k" -> "Close"',
    '  "k2" -> "Missing when"',
    '  else ->',
    '    "Open"',
    '})',
  ].join('\n')
  assert.deepEqual(findMissingZh(src, zh), [
    { line: 1, key: 'Missing branch' },
    { line: 4, key: 'Missing when' },
  ])
})

test('handles concatenated strings, comments, URLs inside strings, and dynamic templates', () => {
  const src = [
    '// KettuStrings.t("Commented out")',
    '/* KettuStrings.t("Block comment") */',
    'val ok = KettuStrings.t("First part. " + "Second part.")',
    'val dyn = KettuStrings.t("Dynamic $value")',
    'val url = KettuStrings.t("Visit https://example.com")',
  ].join('\n')
  assert.deepEqual(findMissingZh(src, zh), [{ line: 5, key: 'Visit https://example.com' }])
})
