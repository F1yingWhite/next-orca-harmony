import type { AiVaultSession } from '../../src/shared/ai-vault/contracts/ai-vault-types'
import { translate } from '../../mobile/src/i18n/mobile-i18n'
import type { RpcClient } from '../../mobile/src/transport/rpc/rpc-client-contract'
import type { UnvalidatedRpcRequestPort } from '../../mobile/src/transport/rpc/unvalidated-rpc-request-port'
import { prepareMobileHistoryResumeTarget } from '../../mobile/src/agent-history/mobile-history-resume-target-preparation'
import { prepareMobileAiVaultSessionResume } from '../../mobile/src/agent-history/ai-vault-resume-preparation'
import {
  buildMobileAiVaultResumeLaunch,
  readMobileAiVaultResumeHost,
  readMobileRuntimeTerminalWindowsShell,
  resumeAiVaultSessionInTerminal
} from '../../mobile/src/agent-history/ai-vault-resume-launch'

export async function resumeTerminalHistory(
  request: UnvalidatedRpcRequestPort['sendRequest'],
  workspace: string,
  session: AiVaultSession,
  mutationId: string,
  current: () => boolean,
  worktrees: Parameters<typeof prepareMobileHistoryResumeTarget>[0]['worktrees'] = []
) {
  const assertCurrentOwner = () => {
    if (!current()) {
      throw new Error(translate('harmony.session.sessionChanged', 'Session changed'))
    }
  }
  const port: UnvalidatedRpcRequestPort = {
    sendRequest: (method, params) => {
      assertCurrentOwner()
      return request(method, params)
    }
  }
  const response = await port.sendRequest('status.get')
  if (!response.ok) {
    throw new Error(response.error.message)
  }
  const host = readMobileAiVaultResumeHost(response.result)
  // The resume metadata reader calls only unary sendRequest operations on its client.
  const target = await prepareMobileHistoryResumeTarget({
    client: port as RpcClient,
    session,
    worktreeId: workspace,
    worktrees,
    hostPlatform: host.platform,
    assertCurrentOwner,
    unknownPlatformMessage: () =>
      translate('harmony.session.unknownWorkspacePlatform', 'Unknown workspace platform')
  })
  if (target.status !== 'ready') {
    throw new Error(target.message)
  }
  if (target.target.worktreeId !== workspace) {
    throw new Error(
      translate(
        'harmony.session.openOwningWorkspaceToResume',
        'Open the owning workspace to resume this session'
      )
    )
  }
  const prepared = await prepareMobileAiVaultSessionResume(port, session)
  const launch = buildMobileAiVaultResumeLaunch({
    session: prepared,
    workspacePlatform: target.platform,
    settings: target.settings,
    hostTerminalWindowsShell: readMobileRuntimeTerminalWindowsShell(response.result)
  })
  const tab = await resumeAiVaultSessionInTerminal(
    port,
    workspace,
    { ...launch, clientMutationId: mutationId, hostCapabilities: host.capabilities },
    assertCurrentOwner
  )
  return tab.id
}
