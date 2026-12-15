import { canOfferMobileNativeChatCliFork } from '../../mobile/src/session/native-chat/history/mobile-chat-fork-eligibility'
import {
  resolveMobileNativeChat,
  isMobileFolderNativeChatReadable
} from '../../mobile/src/session/native-chat/conversation/mobile-native-chat-eligibility'
import { resolveMobileTerminalChatContinuation } from '../../mobile/src/session/native-chat/history/mobile-terminal-chat-continuation-actions'
import { continueMobileTerminalInChat } from '../../mobile/src/session/mobile-terminal-chat-continuation'
import { translate } from '../../mobile/src/i18n/mobile-i18n'
import { getRepoIdFromWorktreeId } from '../../src/shared/worktree/id'
import { isNativeChatTranscriptLocalReadable } from '../../src/shared/native-chat/transcript/messages/native-chat-transcript-readability'
import { isFloatingWorkspaceId } from '../../src/shared/workspace/identity/floating-workspace-worktree'
import type { MobileSessionTab } from '../../mobile/src/session/tabs/mobile-session-tabs'
import type { PendingSessionSelection } from '../../mobile/src/session/tabs/pending-session-selection'
import type { RpcClient } from '../../mobile/src/transport/rpc/rpc-client-contract'
import type { UnvalidatedRpcRequestPort } from '../../mobile/src/transport/rpc/unvalidated-rpc-request-port'

export function canForkChatToTerminal(agent: string, hostCapabilities: string[]) {
  return canOfferMobileNativeChatCliFork({ agent, hostCapabilities, workspaceOnPairedHost: true })
}

export function terminalChatAction(
  tab: MobileSessionTab,
  capabilities: string[],
  readable: boolean
) {
  if (resolveMobileNativeChat(tab, readable)) {
    return 'toggle'
  }
  return resolveMobileTerminalChatContinuation({ tab, hostCapabilities: capabilities })
    ? 'continue'
    : ''
}

export async function terminalTranscriptReadable(
  request: UnvalidatedRpcRequestPort['sendRequest'],
  workspace: string
) {
  if (isFloatingWorkspaceId(workspace)) {
    return true
  }
  const folder = workspace.startsWith('folder:')
  const response = await request(folder ? 'folderWorkspace.list' : 'repo.list')
  if (!response.ok) {
    return false
  }
  if (folder) {
    return isMobileFolderNativeChatReadable(response.result, workspace)
  }
  const result = response.result
  if (
    !result ||
    typeof result !== 'object' ||
    !('repos' in result) ||
    !Array.isArray(result.repos)
  ) {
    return false
  }
  const repoId = getRepoIdFromWorktreeId(workspace)
  const repo = result.repos.find((item) => item?.id === repoId)
  return !!repo && isNativeChatTranscriptLocalReadable(repo.connectionId ?? null)
}

export async function continueTerminalChat(
  request: UnvalidatedRpcRequestPort['sendRequest'],
  workspace: string,
  tab: MobileSessionTab,
  capabilities: string[],
  current: () => boolean
) {
  const source = resolveMobileTerminalChatContinuation({ tab, hostCapabilities: capabilities })
  if (!source) {
    throw new Error(
      translate('harmony.session.conversationUnavailable', 'Conversation unavailable')
    )
  }
  const port: UnvalidatedRpcRequestPort = {
    sendRequest: (method, params) => {
      if (!current()) {
        throw new Error(translate('harmony.session.sessionChanged', 'Session changed'))
      }
      return request(method, params)
    }
  }
  const selection: { current: PendingSessionSelection | null } = { current: null }
  let failure = ''
  await continueMobileTerminalInChat(
    {
      // oxlint-disable-next-line typescript/consistent-type-assertions -- SAFETY: continuation calls the unary operation port exclusively; ArkUI owns tab reads and closes below.
      client: port as RpcClient,
      worktreeId: workspace,
      hostCapabilities: capabilities,
      pendingSelectionRef: selection,
      creatingTerminalRef: { current: null },
      sessionTabsRef: { current: [tab] },
      setCreating: () => {},
      fetchSessionTabs: async () => {},
      showToast: (toast) => {
        failure = typeof toast === 'string' ? toast : toast.message
      },
      handleCloseSessionTab: async () => {
        const inventory = await port.sendRequest('session.tabs.list', {
          worktree: `id:${workspace}`
        })
        const result = inventory.ok ? inventory.result : null
        if (
          !result ||
          typeof result !== 'object' ||
          !('tabs' in result) ||
          !Array.isArray(result.tabs) ||
          !result.tabs.some(
            (item) =>
              item?.id === tab.id &&
              item.terminal === source.terminal &&
              item.agentStatus?.providerSession?.id === source.providerSessionId
          )
        ) {
          failure = translate(
            'session.terminalChatContinuation.terminalChanged',
            'This terminal changed while Orca checked it. Try again.'
          )
          return false
        }
        const closed = await port.sendRequest('session.tabs.close', {
          worktree: `id:${workspace}`,
          tabId: tab.id,
          terminal: source.terminal,
          reason: 'user'
        })
        if (
          !closed.ok ||
          !closed.result ||
          typeof closed.result !== 'object' ||
          ('closed' in closed.result && closed.result.closed === false) ||
          ('refused' in closed.result && closed.result.refused === true)
        ) {
          const refusedText = translate('harmony.session.closeRefused', 'Close refused')
          failure = closed.ok ? refusedText : closed.error?.message || refusedText
          return false
        }
        return true
      }
    },
    source
  )
  if (failure) {
    throw new Error(failure)
  }
  if (selection.current?.kind !== 'launched' || !selection.current.surface.sessionId) {
    throw new Error(
      translate(
        'session.terminalChatContinuation.unconfirmed',
        "Orca couldn't confirm the chat opened. Check your tabs before trying again."
      )
    )
  }
  return selection.current.surface.sessionId
}
