import { expect, it } from 'vitest'
import { readCsvWorkbook, sheetCsv } from './artifact-sheet'

it('round-trips large CSV project files through export and write-back without truncation', () => {
  const row = '1,'.repeat(19) + '1\r\n'
  const csv = row.repeat(7500)
  const { book, cut } = readCsvWorkbook(csv, 'large')
  expect(cut).toBe(false)
  const sheet = book.sheets[0]!
  expect(sheetCsv(book, sheet)).toBe(csv)
  sheet.cells.A1 = 2
  expect(sheetCsv(book, sheet, 'project')).toBe('2' + csv.slice(1))
})
