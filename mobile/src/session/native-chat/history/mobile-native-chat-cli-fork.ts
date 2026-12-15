import { SquareTerminal } from 'lucide-react-native'
import type { ActionSheetAction } from '../../../components/sheets/ActionSheetModal'
import type { Translate } from '../../../i18n/mobile-i18n'
import type { MobileSessionController } from '../../use-mobile-session-controller'
import { canOfferMobileNativeChatCliFork } from './mobile-chat-fork-eligibility'

export { canOfferMobileNativeChatCliFork } from './mobile-chat-fork-eligibility'

export function getMobileNativeChatCliForkActions(args: {
  controller: Pick<MobileSessionController, 'client' | 'hostCapabilities' | 'handleCreateTerminal'>
  tab: { sessionId: string; agent: string } | null
  workspaceOnPairedHost: boolean
  t: Translate
}): ActionSheetAction[] {
  const { client, hostCapabilities, handleCreateTerminal } = args.controller
  const { tab } = args
  if (
    !client ||
    !tab ||
    !canOfferMobileNativeChatCliFork({
      agent: tab.agent,
      hostCapabilities,
      workspaceOnPairedHost: args.workspaceOnPairedHost
    })
  ) {
    return []
  }
  return [
    {
      id: 'continueInTerminal',
      // The desktop's word for the same move: the conversation goes on in a new terminal tab.
      label: args.t('session.nativeChatCliFork.continueInTerminal', 'Continue in terminal'),
      icon: SquareTerminal,
      onPress: () => {
        void handleCreateTerminal(undefined, {
          sourceChatFork: { sessionId: tab.sessionId, agent: tab.agent }
        })
      }
    }
  ]
}
