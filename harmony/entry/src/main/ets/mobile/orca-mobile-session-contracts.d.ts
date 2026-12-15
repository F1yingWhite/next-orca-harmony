import type { AdapterRpcClient } from './orca-mobile-contracts'
import type { ApprovalCard, QuestionCard } from './orca-mobile-prompts'

export type TerminalDocumentWritesHandle = {
  clear(): void
  flushNow(): void
  markInteractive(): void
  write(data: string): void
  ackParsed(ackId: number): void
  parseAck: { writeWithParseAck(data: string, onParsed: () => void): void }
}

export type TerminalFrameHeightRefitState = {
  frameHeight: number
  keyboardVisible: boolean
  pending: boolean
}

export type MobileAgentHistoryCard = {
  id: string
  agent: string
  agentLabel: string
  title: string
  forked: boolean
  lastMessage: string
  messageCount: number | null
  timeAgo: string
  isCurrentWorktree: boolean
}

export type MobileAgentHistorySection = {
  key: string
  label: string
  data: MobileAgentHistoryCard[]
}

export type NotificationDeliveryPreferences = {
  onlyWhenDesktopAway: boolean
  onlyWhenAgentNeedsInput: boolean
  sound: boolean
  suppressWhileViewing: boolean
}

export type PushNotificationIdentity = {
  notificationId: string
  notificationEpoch: string
  notificationSeq: number
}

export type MobileStructuredChatQueuePause = {
  reason: string
}

export type MobileStructuredChatPromptSuggestion = {
  id: string
  text: string
}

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
  queuePause?: MobileStructuredChatQueuePause | null
  nextQueuedMessageId?: string | null
  promptSuggestion?: MobileStructuredChatPromptSuggestion | null
  commandsVersion?: number
}

export type MobileNativeChatSnapshot = {
  messages: Record<string, object>[]
  hasMore: boolean
  status: string
  error?: string
}

export type MobileChatSubscriptionController = {
  loadEarlier(): Promise<boolean>
  reacquireHold?: () => void
  dispose(): void
}

export type MobileStructuredChatControllerArgs = {
  client: AdapterRpcClient
  sessionId: string
  capabilities?: string[]
  onUpdate: (snapshot: MobileStructuredChatSnapshot) => void
  onMethodNotFound: () => void
  onCommandsChanged?: () => void
  subscribeRetryNow?: (retryNow: () => void) => () => void
}

export type MobileNativeChatControllerArgs = {
  client: AdapterRpcClient
  agent: string
  sessionId: string
  transcriptPath?: string
  subscriptionNonce: string
  onUpdate: (snapshot: MobileNativeChatSnapshot) => void
  onMethodNotFound: () => void
}

export type OfficialE2eeV2Session = {
  readonly hello: object
  readonly isReady: boolean
  readonly transcriptHashB64: string
  acceptReady(ready: object): boolean
  openText(frameB64: string): string | null
  openBinary(frame: Uint8Array): Uint8Array | null
  sealText(plaintext: string): string
  sealBinary(plaintext: Uint8Array): Uint8Array
}

export type HarmonyE2eeV2SessionArgs = {
  desktopPublicKeyB64: string
  transport: 'direct' | 'relay'
  relayHostId?: string
  sealAes256Gcm?: (
    plaintext: Uint8Array,
    iv: Uint8Array,
    key: Uint8Array,
    aad: Uint8Array
  ) => Uint8Array
  openAes256Gcm?: (
    frame: Uint8Array,
    iv: Uint8Array,
    key: Uint8Array,
    aad: Uint8Array
  ) => Uint8Array | null
}

export type ParsedRelayHelloFrame = {
  ok: boolean
  code?: number
  credentialKind?: 'invite' | 'resume'
  leaseExpiresAt?: number
  e2eeHelloForwarded?: boolean
  acceptedCredentialVersion?: number
  acceptedAs?: 'current' | 'grace'
  resumeExpiresAt?: number
  graceExpiresAt?: number
}

export type MobileDictationAnchor = {
  readonly start: number
  readonly end: number
  readonly text: string
}

export type DictationInsertResult = {
  text: string
  caret: number
}
