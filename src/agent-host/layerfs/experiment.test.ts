import { describe, expect, it } from 'vitest'
import { JointFiles, preserved, type WriteTrace } from './experiment'
import type { Exec } from '../git/exec'

describe('the controlled LayerFS text protocol', () => {
  it('only accepts a merge that actually contains both independent edits', () => {
    const base = 'a\nmiddle\nb\n',
      mine = 'A\nmiddle\nb\n',
      theirs = 'a\nmiddle\nB\n'
    expect(preserved(base, mine, theirs, 'A\nmiddle\nB\n')).toBe(true)
    for (const result of [mine, theirs, null, '<<<<<<< mine\nmiddle\nB\n'])
      expect(preserved(base, mine, theirs, result)).toBe(false)
    expect(preserved(base, mine, 'other\nmiddle\nb\n', mine)).toBe(false)
    expect(preserved(null, 'first', 'second', 'first')).toBe(false)
    expect(preserved('a', 'b', 'a', 'b')).toBe(true)
  })

  it('rechecks parent, caller and actual bytes even after a successful CLI result', async () => {
    const base = 'a'.repeat(66),
      parent = 'b'.repeat(66),
      result = 'c'.repeat(66),
      path = '/api.txt'
    const initial = 'first\nunchanged\nlast\n',
      theirs = 'first\nunchanged\nLAST\n',
      mine = 'FIRST\nunchanged\nlast\n'
    const merged = 'FIRST\nunchanged\nLAST\n'
    for (const issue of [
      'none',
      'lost',
      'author',
      'parent',
      'overwritten',
      'hardlink',
      'markers',
    ]) {
      let message = '',
        called = 0
      const records: WriteTrace[] = []
      const exec: Exec = async (_binary, args, options) => {
        const commit = args[args.indexOf('--at') + 1]
        const branch = 'joint'
        const file = { path, inode: 1, type: 'file' }
        const payload = () => {
          switch (args[1]) {
            case 'list':
              return {
                commit,
                path: '/',
                items: issue === 'hardlink' ? [file, { ...file, path: '/also.txt' }] : [file],
                skipped_hidden: 0,
                next_cursor: null,
              }
            case 'stat':
              return { ...file, commit, size: 32 }
            case 'read':
              return {
                commit,
                path,
                binary: false,
                text:
                  commit === base
                    ? initial
                    : commit === parent
                      ? theirs
                      : issue === 'lost'
                        ? mine
                        : merged,
              }
            case 'write':
              called++
              expect(args).toContain('--unchanged-since')
              expect(args).not.toContain(mine)
              expect(options.input).toBe(mine)
              expect(options.env?.LAYERFS_CALLER).toBe('writer-a')
              message = args[args.indexOf('-m') + 1]!
              return {
                commit: result,
                parent,
                unchanged: false,
                merged: true,
                branch,
                overwritten: issue === 'overwritten' ? [path] : [],
                overwritten_count: null,
              }
            case 'get':
              return {
                commit: result,
                branch,
                parent: issue === 'parent' ? base : parent,
                message,
                caller: issue === 'author' ? 'writer-b' : 'writer-a',
                second_parent: null,
              }
            default:
              throw new Error('Unexpected operation')
          }
        }
        return {
          code: 0,
          failure: null,
          message: '',
          stderr: '',
          stdout: JSON.stringify(payload()),
        }
      }
      const adapter = new JointFiles(
        '/tmp/example',
        '/sample',
        exec,
        'tutti/experiment-' + '1'.repeat(32),
        'joint',
        'writer-a',
        async (event) => {
          records.push(event)
        },
      )
      const promise = adapter.write({ commit: base, files: new Map([[path, initial]]) }, [
        { path, text: issue === 'markers' ? '<<<<<<< A\n=======\n>>>>>>> B\n' : mine },
      ])
      if (issue === 'none') {
        expect(await promise).toMatchObject({
          state: 'committed',
          parent,
          commit: result,
          merged: true,
        })
        expect(records.map((r) => r.state)).toEqual(['pending', 'committed'])
      } else {
        await expect(promise).rejects.toThrow()
        expect(records.some((r) => r.state === 'committed')).toBe(false)
        if (issue === 'hardlink' || issue === 'markers') expect(called).toBe(0)
      }
    }
  })
})
