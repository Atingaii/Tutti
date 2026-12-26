import { useMemo, type CSSProperties } from 'react'
import { ArrowDown02Icon, ArrowUp02Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { listOf, mapChartNumbers, toNumber, type ReplyCard } from '@shared/reply-cards'
import { GlideList } from '@renderer/components/glide-list'
import { useCard } from './card-context'
import { px } from './measure'
import { CardText, Icon, More, StateCell, WaitRows } from './parts'
import { comparableValues } from './quantities'
import { columnKinds } from './readers'
import { showNumber } from './series'

export function ChartTable({ card }: { card: ReplyCard }) {
  const show = showNumber(card)
  const rows = mapChartNumbers(card, (cell) => show(toNumber(cell)))
  return <DataTable card={{ ...card, rows }} plain />
}

/** The card's table: sorted by a press on a column's name, with states and bars drawn in it. */
export function DataTable({ card, plain = false }: { card: ReplyCard; plain?: boolean }) {
  const { t, i18n } = useTranslation('session')
  const { memory, remember, measure } = useCard()
  const kinds = useMemo(() => columnKinds(card, plain ? [] : listOf(card.set.bar)), [card, plain])
  const { sort = null } = memory
  const sortColumn = sort?.column
  const values = useMemo(
    () =>
      kinds.map((kind, i) =>
        kind === 'bar' || (kind === 'number' && i === sortColumn)
          ? comparableValues(card.rows.map((row) => row[i] ?? ''))
          : null,
      ),
    [card.rows, kinds, sortColumn],
  )
  const rows = useMemo(() => {
    const numbered = card.rows.map((row, i) => ({ row, i }))
    if (!sort) return numbered
    const { column, descending } = sort
    const numbers = values[column]
    return numbered.sort((a, b) => {
      const [x, y] = [a.row[column] ?? '', b.row[column] ?? '']
      const order = numbers
        ? (numbers[a.i] || 0) - (numbers[b.i] || 0)
        : x.localeCompare(y, i18n.language, { numeric: true })
      return descending ? -order : order
    })
  }, [card.rows, sort, values, i18n.language])
  const raw =
    plain && card.raw !== null ? (
      <div className="rc-text whitespace-pre-wrap [overflow-wrap:anywhere]" data-selectable="">
        {card.type === 'draft' ? card.raw : <code>{card.raw}</code>}
      </div>
    ) : null
  if (!card.head) {
    if (raw) return raw
    return card.done ? (
      <p className="rc-text">{card.set.images}</p>
    ) : (
      <WaitRows count={3} height={40} />
    )
  }

  const press = (column: number) =>
    remember({
      sort:
        sort?.column !== column
          ? { column, descending: false }
          : sort.descending
            ? null
            : { column, descending: true },
    })
  const fold = plain ? 0 : Number(card.set.fold) || 0
  const folds = fold > 0 && card.rows.length > fold
  const shown = folds && !memory.all ? rows.slice(0, fold) : rows
  const drawnKinds = kinds.map((kind, i) => (kind === 'bar' && !values[i] ? 'number' : kind))
  const tops = drawnKinds.map((kind, i) =>
    kind === 'bar' ? Math.max(...values[i]!.map((value) => Math.abs(value) || 0)) || 1 : 1,
  )
  const widths = drawnKinds.map((kind, i) =>
    kind === 'bar' ? Math.ceil(Math.max(...card.rows.map((row) => measure(row[i] ?? '')))) + 2 : 0,
  )
  const short = Math.max(...card.rows.map((row) => measure(row[0] ?? '', 13, 500)), 0) <= 132

  return (
    <>
      {raw}
      <GlideList rows=".rc-table-row" glideClassName="rc-table-glide" className="rc-table-box">
        <table className="rc-table" data-short={short || undefined}>
          <thead>
            <tr>
              {card.head.map((name, i) => (
                <th
                  key={i}
                  data-kind={drawnKinds[i]}
                  aria-sort={
                    sort?.column === i ? (sort.descending ? 'descending' : 'ascending') : undefined
                  }
                >
                  <button
                    type="button"
                    aria-label={name ? undefined : t('cards.sortColumn', { column: i + 1 })}
                    disabled={!card.done}
                    onClick={() => press(i)}
                  >
                    {name}
                    <Icon
                      icon={sort?.column === i && sort.descending ? ArrowDown02Icon : ArrowUp02Icon}
                      size={12}
                    />
                  </button>
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {shown.map(({ row, i }) => (
              <tr key={i} className="rc-table-row">
                {card.head!.map((_, c) => {
                  const cell = row[c] ?? ''
                  return (
                    <td key={c} data-kind={drawnKinds[c]}>
                      {drawnKinds[c] === 'state' ? (
                        <StateCell text={cell} />
                      ) : drawnKinds[c] === 'bar' ? (
                        <span
                          className="rc-cell-bar"
                          style={{ '--rc-value': px(widths[c]!) } as CSSProperties}
                        >
                          <span>{cell}</span>
                          <i>
                            <u
                              style={{
                                width: `${((Math.abs(values[c]![i]!) || 0) / tops[c]!) * 100}%`,
                              }}
                            />
                          </i>
                        </span>
                      ) : (
                        <CardText>{cell}</CardText>
                      )}
                    </td>
                  )
                })}
              </tr>
            ))}
          </tbody>
        </table>
        {!card.done && <WaitRows count={Math.max(0, 2 - card.rows.length)} height={40} />}
      </GlideList>
      {folds && card.done && (
        <More
          open={memory.all === true}
          more={t('cards.moreRows', { count: card.rows.length - fold })}
          onToggle={() => remember({ all: !memory.all })}
        />
      )}
    </>
  )
}
