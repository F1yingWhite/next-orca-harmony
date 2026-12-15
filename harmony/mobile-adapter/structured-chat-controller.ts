import type { RpcClient } from '../../mobile/src/transport/rpc/rpc-client-contract'
import { startStructuredAgentSessionLiveRead } from '../../src/shared/agent-session/view/live-read/structured-agent-session-live-read'
import {
  EMPTY_STRUCTURED_AGENT_SESSION,
  oldestStructuredAgentSessionCursor,
  reduceStructuredAgentSession,
  type StructuredAgentSessionAction,
  type StructuredAgentSessionState
} from '../../src/shared/agent-session/view/live-read/structured-agent-session-reducer'
import { structuredAgentSessionHolderId } from '../../src/shared/agent-session/view/structured-agent-session-holder'
import {
  AGENT_SESSION_HISTORY_MAX_LIMIT,
  type AgentSessionHistoryPage,
  type AgentSessionHistoryResult
} from '../../src/shared/agent-session/agent-session-wire'
import {
  AGENT_SESSION_LIVE_TEXT_VIEWER_RUNTIME_CAPABILITY,
  AGENT_SESSION_PROMPT_SUGGESTIONS_RUNTIME_CAPABILITY,
  AGENT_SESSION_SUBSCRIBE_INSTALLS_HOST_RUNTIME_CAPABILITY,
  AGENT_SESSION_TEXT_APPEND_RUNTIME_CAPABILITY,
  AGENT_SESSION_TOOL_OUTPUT_APPEND_RUNTIME_CAPABILITY
} from '../../src/shared/agent-session/capabilities/agent-session-runtime-capabilities'
import { agentSessionTextAppendRequest } from '../../src/shared/agent-session/view/live-read/agent-session-text-append'
import {
  agentSessionReadFailureRefusal,
  agentSessionReadRefusalText,
  callAgentSession
} from '../../mobile/src/session/native-chat/agent-session/mobile-structured-agent-session-rpc'
import { subscribeTranscriptAfterHold } from '../../mobile/src/session/native-chat/agent-session/mobile-structured-transcript-subscription'
import {
  buildStructuredChatSnapshot,
  describeReadError,
  isMethodNotFoundError,
  isPermanentReadRefusal,
  type MobileStructuredChatSnapshot
} from './structured-chat-helpers'

export { isMethodNotFoundError, type MobileStructuredChatSnapshot }

const STRUCTURED_COALESCE_MS = 48

export type MobileChatSubscriptionController = {
  loadEarlier(): Promise<boolean>
  reacquireHold?: () => void
  dispose(): void
}

export function createMobileStructuredChatController(args: {
  client: RpcClient
  sessionId: string
  capabilities?: string[]
  onUpdate: (snapshot: MobileStructuredChatSnapshot) => void
  onMethodNotFound: () => void
  onCommandsChanged?: () => void
  subscribeRetryNow?: (retryNow: () => void) => () => void
}): MobileChatSubscriptionController {
  const { client, sessionId, capabilities = [], onUpdate, onMethodNotFound } = args
  let state: StructuredAgentSessionState = EMPTY_STRUCTURED_AGENT_SESSION
  let ended = false
  let permanentFailure = false
  let fallbackTriggered = false
  let loadingEarlier = false
  let commandsVersion = 0
  let liveRead: { captureHistoryReadGuard: () => () => boolean; dispose: () => void } | null = null

  const emit = () => {
    if (ended) {
      return
    }
    onUpdate(buildStructuredChatSnapshot(state, commandsVersion))
  }

  const apply = (action: StructuredAgentSessionAction) => {
    state = reduceStructuredAgentSession(state, action, Date.now())
    emit()
  }

  const subscribeInstallsHost = capabilities.includes(
    AGENT_SESSION_SUBSCRIBE_INSTALLS_HOST_RUNTIME_CAPABILITY
  )
  const supportsPromptSuggestions = capabilities.includes(
    AGENT_SESSION_PROMPT_SUGGESTIONS_RUNTIME_CAPABILITY
  )
  const supportsLiveTextViewer = capabilities.includes(
    AGENT_SESSION_LIVE_TEXT_VIEWER_RUNTIME_CAPABILITY
  )
  const holderId = structuredAgentSessionHolderId('mobile-chat')
  let held: Promise<unknown> | null = null
  let triggerRetryNow: (() => void) | null = null
  const acquireHold = (): Promise<unknown> | null => {
    if (subscribeInstallsHost) {
      return null
    }
    const nextHold = callAgentSession(client, 'agentSession.hold', {
      sessionId,
      holderId
    })
    void nextHold.catch((err) => {
      console.warn(`[structured-chat] hold failed session=${sessionId} ${describeReadError(err)}`)
    })
    held = nextHold
    return nextHold
  }
  acquireHold()

  const appendRequest = agentSessionTextAppendRequest({
    textAppend: capabilities.includes(AGENT_SESSION_TEXT_APPEND_RUNTIME_CAPABILITY),
    toolOutputAppend: capabilities.includes(AGENT_SESSION_TOOL_OUTPUT_APPEND_RUNTIME_CAPABILITY)
  })

  liveRead = startStructuredAgentSessionLiveRead({
    applyRequests: apply,
    applyEvent: (event, options) => {
      const hasCommandsChanged = event.type !== 'end' && event.commandsChanged === true
      if (hasCommandsChanged) {
        commandsVersion += 1
      }
      apply({ type: 'event', event, ...options })
      if (hasCommandsChanged && !ended) {
        args.onCommandsChanged?.()
      }
    },
    applyError: (message, refusal) => {
      const notice = refusal ? agentSessionReadRefusalText(refusal) : message
      console.warn(
        `[structured-chat] read error session=${sessionId} notice="${notice}" raw="${message}" refusalCode=${refusal?.code ?? 'none'} reason=${refusal?.details?.reason ?? 'none'}`
      )
      if (state.epoch !== null && refusal === undefined) {
        return
      }
      apply(refusal ? { type: 'error', message: notice, refusal } : { type: 'error', message })
      if (isPermanentReadRefusal(refusal)) {
        permanentFailure = true
        liveRead?.dispose()
      }
    },
    getCursor: () => state.cursor,
    onContactLost: () => {},
    onHistoryReadInvalidated: () => {},
    readCurrentRequests: (request) =>
      callAgentSession(client, 'agentSession.currentRequests', request),
    sessionId,
    subscribe: async (params, onEvent, onError, onClose) => {
      return subscribeTranscriptAfterHold(client, held, () => ended)(
        params,
        onEvent,
        (err) => {
          console.warn(
            `[structured-chat] subscribe error session=${sessionId} ${describeReadError(err)}`
          )
          if (isMethodNotFoundError(err) && !fallbackTriggered) {
            fallbackTriggered = true
            ended = true
            liveRead?.dispose()
            onMethodNotFound()
            return
          }
          onError(err)
        },
        onClose
      )
    },
    coalesce: { ms: STRUCTURED_COALESCE_MS },
    textAppend: appendRequest ?? undefined,
    promptSuggestions: supportsPromptSuggestions,
    liveTextViewer: supportsLiveTextViewer
      ? {
          supported: true,
          shown: () => !ended,
          subscribeShown: () => () => {},
          setShown: (viewerId, shown, seq) =>
            callAgentSession(client, 'agentSession.liveTextShown', {
              sessionId,
              viewerId,
              shown,
              seq
            })
        }
      : undefined,
    subscribeRetryNow: (retryNow) => {
      triggerRetryNow = retryNow
      const unsubExternal = args.subscribeRetryNow ? args.subscribeRetryNow(retryNow) : () => {}
      return () => {
        if (triggerRetryNow === retryNow) {
          triggerRetryNow = null
        }
        unsubExternal()
      }
    }
  })
  if (permanentFailure) {
    liveRead.dispose()
  }

  return {
    loadEarlier: async () => {
      if (ended || loadingEarlier) {
        return false
      }
      const start = oldestStructuredAgentSessionCursor(state)
      if (!state.hasOlder || !start) {
        return false
      }
      loadingEarlier = true
      let cursor = start
      const heads = new Set([start.sequence])
      try {
        for (let attempt = 0; attempt < 3; attempt++) {
          if (ended) {
            return false
          }
          const result = await callAgentSession<AgentSessionHistoryResult>(
            client,
            'agentSession.history',
            { sessionId, direction: 'before', cursor, limit: AGENT_SESSION_HISTORY_MAX_LIMIT },
            15_000
          )
          if (ended) {
            return false
          }
          const head = oldestStructuredAgentSessionCursor(state)
          if (head && head.epoch === cursor.epoch && heads.has(head.sequence)) {
            apply({
              type: 'older-page',
              requestedCursor: cursor,
              page: result.page as AgentSessionHistoryPage
            })
            return true
          }
          if (!head) {
            return false
          }
          cursor = head
          heads.add(head.sequence)
        }
        return false
      } catch (err) {
        console.warn(
          `[structured-chat] loadEarlier failed session=${sessionId} ${describeReadError(err)}`
        )
        const refusal = agentSessionReadFailureRefusal(err)
        if (refusal) {
          apply({ type: 'error', message: agentSessionReadRefusalText(refusal), refusal })
        }
        return false
      } finally {
        loadingEarlier = false
      }
    },
    reacquireHold: () => {
      if (ended || permanentFailure) {
        return
      }
      acquireHold()
      triggerRetryNow?.()
    },
    dispose: () => {
      if (ended) {
        return
      }
      ended = true
      liveRead?.dispose()
      if (held === null) {
        return
      }
      void held
        .then(() =>
          callAgentSession(client, 'agentSession.release', { sessionId, holderId }, undefined, {
            failWhenDisconnected: true
          }).catch(() => undefined)
        )
        .catch(() => undefined)
    }
  }
}
