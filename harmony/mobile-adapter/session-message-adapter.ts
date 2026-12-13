import type {
  AgentSessionCancelResult,
  AgentSessionMutationResult,
  AgentSessionSendResult
} from '../../src/shared/agent-session/agent-session-wire'
import {
  AGENT_SESSION_ATTACHMENT_MAX_BYTES,
  agentSessionAttachmentAppends,
  base64DecodedByteLength
} from '../../src/shared/agent-session/agent-session-attachments'
import {
  createStructuredAgentSessionOperationId,
  structuredAgentSessionPayloadFingerprint
} from '../../src/shared/agent-session/lifecycle/operations/structured-agent-session-mutation'
import {
  type StructuredAgentSessionAttachment,
  structuredAgentSessionMessageSendMutation,
  structuredAgentSessionSendBody
} from '../../src/shared/agent-session/requests/structured-agent-session-send-mutation'
import { structuredAgentSessionSendEvidence } from '../../src/shared/agent-session/requests/structured-agent-session-send-evidence'

export { AGENT_SESSION_ATTACHMENT_MAX_BYTES, base64DecodedByteLength }
export { AGENT_SESSION_CONVERSATION_STOP_RUNTIME_CAPABILITY } from '../../src/shared/agent-session/lifecycle/stopping/agent-session-stop-capabilities'

export function attachmentUploadChunks(
  contentBase64: string
): { offset: number; contentBase64: string }[] {
  return [...agentSessionAttachmentAppends(contentBase64)]
}

export function messageRequest(
  sessionId: string,
  fence: number,
  text: string,
  uuid: string,
  attachments?: { path: string; previewUri: string }[]
) {
  const refs: StructuredAgentSessionAttachment[] = (attachments ?? []).map((item) => ({
    path: item.path,
    previewUri: item.previewUri
  }))
  return structuredAgentSessionMessageSendMutation({
    sessionId,
    expectedRuntimeFence: fence,
    clientOperationId: createStructuredAgentSessionOperationId(() => uuid),
    body: structuredAgentSessionSendBody(text, refs)
  })
}

export function messageOutcome(
  response:
    | { ok: true; result: AgentSessionMutationResult<AgentSessionSendResult> }
    | { ok: false; error?: { code?: string } }
) {
  const evidence = structuredAgentSessionSendEvidence(
    response.ok
      ? { kind: 'result', result: response.result }
      : { kind: 'thrown', rpcCode: response.error?.code, error: response.error }
  )
  return evidence.kind === 'recorded'
    ? 'accepted'
    : evidence.kind === 'not-recorded'
      ? 'rejected'
      : 'unknown'
}

const CANCEL_REJECTED_RPC_CODES: ReadonlySet<string> = new Set([
  'method_not_found',
  'method_not_supported',
  'invalid_argument',
  'unauthorized'
])

export function cancelRequest(sessionId: string, fence: number, uuid: string, turnId?: string) {
  const fields: Record<string, unknown> = turnId ? { turnId } : {}
  return {
    envelope: {
      sessionId,
      clientOperationId: createStructuredAgentSessionOperationId(() => uuid),
      expectedRuntimeFence: fence,
      payloadFingerprint: structuredAgentSessionPayloadFingerprint({
        method: 'agentSession.cancel',
        sessionId,
        fields
      })
    },
    ...fields
  }
}

export function cancelOutcome(
  response:
    | { ok: true; result: AgentSessionMutationResult<AgentSessionCancelResult> }
    | { ok: false; error?: { code?: string } }
): 'accepted' | 'rejected' | 'unknown' {
  if (!response.ok) {
    const code = response.error?.code
    return code !== undefined && CANCEL_REJECTED_RPC_CODES.has(code) ? 'rejected' : 'unknown'
  }
  const { result } = response
  if (result.ok) {
    return 'accepted'
  }
  return result.refusal.code === 'agent_session_operation_unknown' ? 'unknown' : 'rejected'
}
