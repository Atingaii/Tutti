import { describe, expect, it } from 'vitest'
import { galleryItemsOf, galleryPathOf, parseReplyCard } from '.'

describe('galleryPathOf', () => {
  it('unwraps markdown image/link destinations and inline code without corrupting parentheses in paths', () => {
    expect(galleryPathOf('/Users/me/shots/sidebar-light.png')).toBe(
      '/Users/me/shots/sidebar-light.png',
    )
    expect(galleryPathOf('`/Users/me/My Shots/sidebar (1).png`')).toBe(
      '/Users/me/My Shots/sidebar (1).png',
    )
    expect(galleryPathOf('![Light](/Users/me/light.png)')).toBe('/Users/me/light.png')
    expect(galleryPathOf('[Light](</Users/me/My Shots/light (1).png>)')).toBe(
      '/Users/me/My Shots/light (1).png',
    )
    expect(galleryPathOf('[External](https://example.com/pic.png "Title")')).toBe(
      'https://example.com/pic.png',
    )
  })
})

describe('galleryItemsOf', () => {
  it('preserves consecutive numeric filenames in streamed and complete galleries', () => {
    const source = '| File | Caption |\n|---|---|\n| 1.png | First |\n| 2.png | Second |\n'
    for (const done of [false, true]) {
      expect(
        galleryItemsOf(parseReplyCard('gallery', done ? source : source + '| 3.p', done)),
      ).toEqual([
        { path: '1.png', caption: 'First', detail: '' },
        { path: '2.png', caption: 'Second', detail: '' },
      ])
    }
    expect(
      parseReplyCard('choice', '| Option |\n|---|\n| 1. Red |\n| 2. Blue |', true).rows,
    ).toEqual([['Red'], ['Blue']])
  })

  it('extracts path, caption and joined details for gallery cards only', () => {
    const card = parseReplyCard(
      'gallery',
      [
        'title: Sidebar',
        '| File | Caption | Size |',
        '|---|---|---|',
        '| /tmp/a.png | Light mode | 272x820 |',
        '|   | Empty path skipped | |',
        '| ![Dark](/tmp/b.png) | Dark mode | |',
      ].join('\n'),
      true,
    )
    expect(galleryItemsOf(card)).toEqual([
      { path: '/tmp/a.png', caption: 'Light mode', detail: '272x820' },
      { path: '/tmp/b.png', caption: 'Dark mode', detail: '' },
    ])

    const nonGallery = parseReplyCard(
      'table',
      '| File | Caption |\n|---|---|\n| /tmp/a.png | x |',
      true,
    )
    expect(galleryItemsOf(nonGallery)).toEqual([])
  })
})
