import {
  nativeChatMessagesShareTranscriptRow,
  nativeChatSemanticRowId,
  type NativeChatMessage
} from '../../../../../shared/native-chat/native-chat-types'
import { agentSessionHostStatusBody } from '../../../../../shared/agent-session/view/agent-session-host-status-rows'
import { boundJournalKeyComponent } from '../../../../../shared/agent-session/journal/agent-session-journal-item-key'
import { HISTORY_PAGE_CONTENT_BUDGET_BYTES } from '../../../../native-chat/agent-session-wire/publication/history/agent-session-history-page-bounds'

function oversizedRow(message: NativeChatMessage): NativeChatMessage {
  const { text, presentation } = agentSessionHostStatusBody('history-item-too-large')
  return {
    id: boundJournalKeyComponent(nativeChatSemanticRowId(message)),
    role: 'system',
    blocks: [{ type: 'text', text, presentation }],
    timestamp: message.timestamp,
    source: message.source,
    ...(message.transcriptOrder !== undefined ? { transcriptOrder: message.transcriptOrder } : {}),
    ...(message.transcriptOffset !== undefined
      ? { transcriptOffset: message.transcriptOffset }
      : {})
  }
}

function groupBytes(group: readonly NativeChatMessage[]): number {
  let bytes = 0
  for (const message of group) {
    bytes += Buffer.byteLength(JSON.stringify(message)) + 1
    if (bytes > HISTORY_PAGE_CONTENT_BUDGET_BYTES) {
      break
    }
  }
  return bytes
}

function* rowGroups(messages: readonly NativeChatMessage[]): Generator<NativeChatMessage[]> {
  let start = 0
  for (let end = 1; end <= messages.length; end++) {
    if (
      end === messages.length ||
      !nativeChatMessagesShareTranscriptRow(messages[end - 1], messages[end])
    ) {
      yield messages.slice(start, end)
      start = end
    }
  }
}

export function boundNativeChatRpcPageByBytes(
  messages: readonly NativeChatMessage[],
  hasMore: boolean,
  beforeOffset: number,
  sanitize: (message: NativeChatMessage) => NativeChatMessage
): { messages: NativeChatMessage[]; hasMore: boolean; beforeOffset: number } {
  const selected: NativeChatMessage[] = []
  let bytes = 2
  let end = messages.length
  // Walk backwards so discarded history never needs sanitizing or serializing.
  while (end > 0) {
    let start = end - 1
    while (
      start > 0 &&
      nativeChatMessagesShareTranscriptRow(messages[start - 1], messages[start])
    ) {
      start--
    }
    const group = messages.slice(start, end).map(sanitize)
    const size = groupBytes(group)
    if (!selected.length && size > HISTORY_PAGE_CONTENT_BUDGET_BYTES) {
      selected.push(oversizedRow(group[0]))
      end = start
      break
    }
    if (bytes + size > HISTORY_PAGE_CONTENT_BUDGET_BYTES) {
      break
    }
    for (let i = group.length - 1; i >= 0; i--) {
      selected.push(group[i])
    }
    bytes += size
    end = start
  }
  selected.reverse()
  const dropped = end > 0
  const cursor = selected[0]?.transcriptOffset
  // A legacy projection has no row cursor: explicitly omit the page rather than skip unseen history.
  if (dropped && cursor === undefined) {
    return { messages: [oversizedRow(messages[0])], hasMore, beforeOffset }
  }
  return {
    messages: selected,
    hasMore: hasMore || dropped,
    beforeOffset: dropped ? (cursor ?? beforeOffset) : beforeOffset
  }
}

export function nativeChatRpcAppendBatches(
  messages: readonly NativeChatMessage[]
): NativeChatMessage[][] {
  const batches: NativeChatMessage[][] = []
  let batch: NativeChatMessage[] = []
  let bytes = 2
  for (const group of rowGroups(messages)) {
    const groupSize = groupBytes(group)
    const bounded = groupSize > HISTORY_PAGE_CONTENT_BUDGET_BYTES ? [oversizedRow(group[0])] : group
    const size = bounded === group ? groupSize : groupBytes(bounded)
    if (batch.length > 0 && bytes + size > HISTORY_PAGE_CONTENT_BUDGET_BYTES) {
      batches.push(batch)
      batch = []
      bytes = 2
    }
    batch.push(...bounded)
    bytes += size
  }
  if (batch.length > 0) {
    batches.push(batch)
  }
  return batches
}
