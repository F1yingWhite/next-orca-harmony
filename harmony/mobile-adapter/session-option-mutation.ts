import { agentSessionConversationCommandFields } from '../../src/shared/agent-session/conversation-context/agent-session-conversation-command'
import {
  createStructuredAgentSessionOperationId,
  structuredAgentSessionPayloadFingerprint
} from '../../src/shared/agent-session/lifecycle/operations/structured-agent-session-mutation'

export function setOptionRequest(
  sessionId: string,
  fence: number,
  key: string,
  value: string,
  uuid: string
) {
  return {
    envelope: {
      sessionId,
      clientOperationId: createStructuredAgentSessionOperationId(() => uuid),
      expectedRuntimeFence: fence,
      payloadFingerprint: structuredAgentSessionPayloadFingerprint({
        method: 'agentSession.setOption',
        sessionId,
        fields: { key, value }
      })
    },
    key,
    value
  }
}

export function conversationCommandRequest(
  sessionId: string,
  fence: number,
  command: 'clear' | 'compact',
  uuid: string
) {
  const fields = agentSessionConversationCommandFields(command)
  return {
    envelope: {
      sessionId,
      clientOperationId: createStructuredAgentSessionOperationId(() => uuid),
      expectedRuntimeFence: fence,
      payloadFingerprint: structuredAgentSessionPayloadFingerprint({
        method: 'agentSession.conversationCommand',
        sessionId,
        fields
      })
    },
    command
  }
}
