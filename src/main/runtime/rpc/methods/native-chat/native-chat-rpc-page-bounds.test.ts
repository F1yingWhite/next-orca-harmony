import { expect, it } from 'vitest'
import type { NativeChatMessage } from '../../../../../shared/native-chat/native-chat-types'
import {
  boundNativeChatRpcPageByBytes,
  nativeChatRpcAppendBatches
} from './native-chat-rpc-page-bounds'

it('keeps split provider rows whole and resumes before the first retained offset after clipping', () => {
  const message = (id: string, transcriptOffset: number): NativeChatMessage => ({
    id,
    transcriptOffset,
    role: 'assistant',
    source: 'transcript',
    timestamp: null,
    blocks: [{ type: 'text', text: '中'.repeat(260000) }]
  })
  const rows = [message('a', 1), message('b', 2), message('c', 2), message('d', 3)]
  const page = boundNativeChatRpcPageByBytes(rows, false, 1, (row) =>
    row.id === 'd' ? { ...row, blocks: [] } : row
  )
  expect(page.messages.map((row) => row.id)).toEqual(['b', 'c', 'd'])
  expect(page.messages[2].blocks).toEqual([])
  expect(page.beforeOffset).toBe(2)
  expect(page.hasMore).toBe(true)
  expect(nativeChatRpcAppendBatches(rows).map((batch) => batch.map((row) => row.id))).toEqual([
    ['a'],
    ['b', 'c'],
    ['d']
  ])
})
