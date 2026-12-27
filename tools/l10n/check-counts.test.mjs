import assert from 'node:assert/strict'
import { test } from 'node:test'
import { findCounts, formKeys, literals } from './check-counts.mjs'

const forms = formKeys('mapOf(\n    "%lld files" to "%lld {file|files}",\n)')
const why = (source) => findCounts(source, forms).map((problem) => `${problem.line}: ${problem.why.split('"')[1]}`)

test('refuses a template with no form for one', () => {
  assert.deepEqual(why('KettuStrings.tf("%lld files", n)\nKettuStrings.tf("%lld new hosts", n)'), ['2: %lld new hosts'])
  assert.deepEqual(why(String.raw`tf("%1\$@ in %2\$lld files")`), [String.raw`1: %2\$lld files`])
  assert.deepEqual(why('tf("%lld people are here")'), ['1: %lld people are here'])
})

test('refuses a count put into a text by hand', () => {
  assert.deepEqual(why('"$count files"'), ['1: … files'])
  assert.deepEqual(why('"${list.count { it.ok }} open files"'), ['1: … open files'])
})

test('looks into the expressions of a text', () => {
  assert.deepEqual(why('"$name · ${tf("%lld hosts", n)}"'), ['1: %lld hosts'])
  assert.deepEqual(why('"$name · ${tf("%lld files", n)} · done"'), [])
})

test('lets everything else through', () => {
  for (const source of [
    '"%lld running"',
    '"Pull request #%lld updates with the push."',
    '"%lld of %lld"',
    '"$name is ready"',
    '"%lld {file|files}"',
    '// "$count files"',
    '/* "$count files" */',
    'val quote = \'"\'; "$count left"',
    'log("$bytes bytes") // not a count: a limit',
  ]) {
    assert.deepEqual(why(source), [], source)
  }
})

test('keeps the line of each text', () => {
  assert.deepEqual(literals('val a = """\n{\n"""\nval b = "x"').map((found) => found.line), [1, 4])
})
