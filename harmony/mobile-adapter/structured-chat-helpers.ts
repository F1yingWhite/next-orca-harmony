import type { AgentSessionRefusalReference } from '../../src/shared/agent-session/failures/agent-session-wire-refusals'
import { agentSessionReadFailureRefusal } from '../../mobile/src/session/native-chat/agent-session/mobile-structured-agent-session-rpc'
import {
  agentSessionHasOlderTranscript,
  agentSessionTranscriptRows
} from '../../src/shared/agent-session/conversation-context/agent-session-context-clear'
import { runningStructuredAgentSessionTurnId } from '../../src/shared/agent-session/view/structured-agent-session-live-turn'
import type { StructuredAgentSessionState } from '../../src/shared/agent-session/view/live-read/structured-agent-session-reducer'
import { promptCards, type ApprovalCard, type QuestionCard } from './session-controls'

export type MobileStructuredChatSnapshot = {
  items: Record<string, object>[]
  fence: number
  hasOlder: boolean
  runningTurnId: string | null
  approvals: ApprovalCard[]
  questions: QuestionCard[]
  status: string
  error?: string
  queuedMessages?: Record<string, object>[]
  queuePause?: { reason: string } | null
  nextQueuedMessageId?: string | null
  promptSuggestion?: { id: string; text: string } | null
  commandsVersion?: number
}

export function isPermanentReadRefusal(refusal: AgentSessionRefusalReference | undefined): boolean {
  const reason = refusal?.details?.reason
  return (
    (refusal?.code === 'structured_agent_session_unsupported' &&
      (reason === undefined ||
        reason === 'clientCapabilityMissing' ||
        reason === 'hostDisabled' ||
        reason === 'hostUnsupported')) ||
    (refusal?.code === 'agent_session_identity_required' && reason === 'recordMissing') ||
    (refusal?.code === 'agent_session_journal_unreadable' &&
      (reason === 'journalCorrupt' || reason === 'journalWrittenByNewerOrca'))
  )
}

export function describeReadError(error: unknown): string {
  const refusal = agentSessionReadFailureRefusal(error)
  const parts: string[] = []
  if (refusal) {
    parts.push(`refusalCode=${refusal.code}`)
    if (refusal.details?.reason) {
      parts.push(`reason=${refusal.details.reason}`)
    }
  }
  if (error && typeof error === 'object') {
    const code = 'code' in error && typeof error.code === 'string' ? error.code : ''
    const message = 'message' in error && typeof error.message === 'string' ? error.message : ''
    if (code) {
      parts.push(`${error instanceof Error ? 'rpcCode' : 'code'}=${code}`)
    }
    if (message) {
      parts.push(`message=${message}`)
    }
  } else if (error !== undefined) {
    parts.push(`raw=${String(error)}`)
  }
  return parts.join(' ') || 'unknown'
}

export function isMethodNotFoundError(error: unknown): boolean {
  if (!error || typeof error !== 'object') {
    return typeof error === 'string' && error.includes('method_not_found')
  }
  const rec = error as {
    code?: unknown
    message?: unknown
    error?: { code?: unknown; message?: unknown }
  }
  if (rec.code === 'method_not_found' || rec.error?.code === 'method_not_found') {
    return true
  }
  const msg = String(rec.message ?? rec.error?.message ?? '')
  return msg.includes('method_not_found') || msg.toLowerCase().includes('unknown method')
}

export function buildStructuredChatSnapshot(
  state: StructuredAgentSessionState,
  commandsVersion: number
): MobileStructuredChatSnapshot {
  const visibleItems = [...agentSessionTranscriptRows(state.items)]
  const hasOlder = agentSessionHasOlderTranscript(visibleItems, state.hasOlder)
  const prompts = promptCards({
    items: visibleItems,
    currentRequests: state.currentRequests,
    actionablePromptIds: state.actionablePromptIds
  })
  return {
    items: visibleItems as unknown as Record<string, object>[],
    fence: state.fence ?? -1,
    hasOlder,
    runningTurnId: runningStructuredAgentSessionTurnId(state),
    approvals: prompts.approvals,
    questions: prompts.questions,
    status: state.status,
    error: state.error,
    queuedMessages:
      state.queuedMessages === undefined
        ? undefined
        : ((state.queuedMessages ?? []) as unknown as Record<string, object>[]),
    queuePause: state.queuePause ? { reason: state.queuePause.reason } : null,
    nextQueuedMessageId: state.nextQueuedMessageId ?? null,
    promptSuggestion: state.promptSuggestion
      ? { id: state.promptSuggestion.id, text: state.promptSuggestion.text }
      : null,
    commandsVersion
  }
}
