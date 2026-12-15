import type { HomeRow } from './orca-mobile'

export type BotHostMeta = {
  id?: string
  name?: string
  offline?: boolean
}

export type BotChatEntry = {
  id: string
  title: string
  lastActivityAt: number
  age: string
  lastAsked: string
  lastSaid: string
  home: boolean
  closed: boolean
}

export type BotItemReply = {
  label: string
  detail: string
  recommended: boolean
}

export type BotItemDecision = {
  question: string
  multi: boolean
  replies: BotItemReply[]
}

export type BotItemQuestion = {
  eventId: string
  text: string
  gist: string
  decisions: BotItemDecision[]
}

export type BotItemEntry = {
  uid: string
  number: number
  title: string
  description: string
  status: string
  updatedAt: number
  createdAt?: number
  age: string
  needsYou: boolean
  chatId: string
  chatTitle?: string
  chatKind?: string
  assigneeName?: string
  othersLastEventId: string
  wait?: string
  snoozedUntil?: number | null
  doneMeans?: string
  closeNote?: string
  question?: BotItemQuestion
}

export type BotItemOpenAsk = {
  itemUid: string
  status: string
  askId: string
  body: string
  openIndices: number[]
  decisions: BotItemDecision[]
}

export type BotAccessRequestEntry = {
  requestId: string
  botId: string
  botName: string
  source: string
  person: string
  workspaceName: string
  createdAt: number
  age: string
}

export type BotItemActivityEvent = {
  id: string
  kind: string
  actorName: string
  summary: string
  text: string
  at: number
  age: string
}

export type BotItemDetailResult = {
  item: BotItemEntry
  openAsk: BotItemOpenAsk | null
  events: BotItemActivityEvent[]
}

export function botItemsFromReply(raw: object): BotItemEntry[]
export function botItemOpenAskFromShow(raw: object): BotItemOpenAsk | null
export function botItemDetailFromShow(raw: object): BotItemDetailResult | null
export function botAccessRequestsFromReply(raw: object): BotAccessRequestEntry[]
export function botChatsFromReply(raw: object): BotChatEntry[]
export type BotRowsExtras = {
  accessRequests?: object[]
  ownByBot?: Record<string, object>
}

export function botRows(
  result: object,
  workspaces?: object[],
  hostMeta?: BotHostMeta,
  extras?: BotRowsExtras
): HomeRow[]

export type ApprovalChoice = { label: string; send: string }
export type ApprovalCard = {
  dispatch?: string
  expires?: number
  itemId: string
  revision: number
  title: string
  detail: string
  inlineAllowed?: boolean
  options: ApprovalChoice[]
}
export type QuestionOption = {
  id: string
  label: string
  rawLabel: string
  description: string
  recommended: boolean
}
export type QuestionField = {
  id: string
  question: string
  header: string
  multiSelect: boolean
  freeTextSupported: boolean
  placeholder: string
  skippable: boolean
  options: QuestionOption[]
}
export type QuestionCard = {
  itemId: string
  revision: number
  question: string
  questions: QuestionField[]
}
export type PromptCards = {
  approvals: ApprovalCard[]
  questions: QuestionCard[]
}
export type QuickPickOption = {
  questionId: string
  optionId: string
  label: string
  recommended: boolean
}
export type ResolvedChatAsk = {
  kind: 'approval' | 'question'
  fence: number
  approval?: ApprovalCard
  question?: QuestionCard
  quickPicks?: QuickPickOption[]
}
export type QuestionAnswer = {
  questionId: string
  optionIds: string[]
  other?: string
  attachments?: string[]
}
export function approvalCards(page: object): ApprovalCard[]
export function questionCards(page: object): QuestionCard[]
export function promptCards(page: object): PromptCards
export function resolveChatAsk(items: object[], fence: number): ResolvedChatAsk | null
export function encodeQuestionReply(answers: QuestionAnswer[]): string
export function questionRequest(
  sessionId: string,
  fence: number,
  itemId: string,
  expectedRevision: number,
  answers: QuestionAnswer[],
  uuid: string,
  legacy?: boolean
): object
export function approvalRequest(
  sessionId: string,
  fence: number,
  itemId: string,
  expectedRevision: number,
  optionId: string,
  uuid: string,
  feedback?: string
): object

export const workerContract: number
export const workerCapability: string
export function workerParty(id: string): string
export type WorkerFrame = { type: string; card?: ApprovalCard }
export function workerFrame(raw: object): WorkerFrame
export const BOTS_ITEM_COMMENT_QUESTION_ID_RUNTIME_CAPABILITY: string
export const BOTS_ITEM_COMMENT_REQUEST_ID_RUNTIME_CAPABILITY: string
export const BOTS_ITEM_COMMENT_SKIPPED_RUNTIME_CAPABILITY: string
