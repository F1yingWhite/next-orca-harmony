import {
  createOrcaSessionId,
  formatOrcaSessionAddress,
  isOrcaSessionId
} from '../../src/shared/agent-session/identity/orca-session-address'
import {
  createStructuredAgentSessionOperationId,
  structuredAgentSessionPayloadFingerprint
} from '../../src/shared/agent-session/lifecycle/operations/structured-agent-session-mutation'
import {
  agentSessionPromptQuestions,
  encodeAgentSessionQuestionAnswers,
  legacyAgentSessionSelectedOptionId,
  type AgentSessionQuestionAnswer
} from '../../src/shared/agent-session/requests/prompts/agent-session-question-answer'
import {
  isNewerApprovalSubject,
  isPlanApprovalSubject,
  isUrlApprovalSubject
} from '../../src/shared/agent-session/requests/prompts/agent-session-approval-subject'
import { nativeChatQuestionOptionLabel } from '../../src/shared/native-chat/input/questions/native-chat-question-option-label'
import { translate } from '../../mobile/src/i18n/mobile-i18n'
import { TERMINAL_ACCESSORY_KEY_DEFINITIONS } from '../../mobile/src/terminal/key-input/terminal-key-definitions'
import { MOBILE_AGENT_CATALOG } from '../../mobile/src/agents/mobile-agent-catalog'
import { structuredAgentSessionCreateParams } from '../../src/shared/agent-session/lifecycle/operations/structured-agent-session-create'
import { pendingStructuredSessionPrompts } from '../../src/shared/agent-session/view/structured-agent-session-message-projection'
import { chatApprovalFromJournal } from '../../src/shared/native-chat/input/native-chat-interactive-prompt'
import type {
  AgentJournalApprovalItem,
  AgentJournalQuestionItem,
  AgentJournalRenderItem
} from '../../src/shared/agent-session/journal/agent-session-journal-types'
import type { AgentSessionHistoryPage } from '../../src/shared/agent-session/agent-session-wire'
import { resolveMobileTerminalTabSmartKeys } from '../../mobile/src/session/tabs/mobile-terminal-tab-agent'
import { WorkerApprovalsFrame } from '../../src/shared/orchestration/orchestration-crew'
import { MOBILE_RELAY_HOST_ROWS_CHANGED_EVENT_RUNTIME_CAPABILITY } from '../../src/shared/remote-runtime/relay/mobile-desktop-relay-contract'
import {
  AGENT_SESSION_PENDING_SEND_RESULT_RUNTIME_CAPABILITY,
  AGENT_SESSION_TURN_ITEM_CAPABILITY,
  STRUCTURED_AGENT_SESSION_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_CLIENT_LAUNCH_MODE_CAPABILITY,
  CLAUDE_STRUCTURED_AGENT_SESSION_RUNTIME_CAPABILITY
} from '../../src/shared/agent-session/capabilities/agent-session-runtime-capabilities'
export { AGENT_SESSION_PHONE_RENAME_RUNTIME_CAPABILITY } from '../../src/shared/agent-session/capabilities/structured-agent-session-surface-capabilities'
import {
  AGENT_SESSION_COHERENT_MODEL_CATALOG_CAPABILITY,
  AGENT_SESSION_COMMANDS_ON_REQUEST_CAPABILITY,
  PI_STRUCTURED_DIALOGS_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_HOLD_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_REGISTERED_AGENTS_RUNTIME_CAPABILITY
} from '../../src/shared/agent-session/capabilities/structured-agent-session-surface-capabilities'
import { AGENT_STATUS_RESTORED_UNCONFIRMED_RUNTIME_CAPABILITY } from '../../src/shared/remote-runtime/protocol/session-tabs-runtime-capabilities'
import { AGENT_SESSION_CURRENT_REQUESTS_CLIENT_CAPABILITY } from '../../src/shared/agent-session/requests/agent-session-current-requests-capability'
import { AGENT_SESSION_OPTIONAL_MODEL_CLIENT_CAPABILITY } from '../../src/shared/agent-session/options/protocol/agent-session-optional-model-capability'

export const terminalKeys = TERMINAL_ACCESSORY_KEY_DEFINITIONS
export const chatAgents = MOBILE_AGENT_CATALOG
export const createChatParams = (
  w: string,
  a: (typeof chatAgents)[number]['id'],
  s: string,
  op: string
) =>
  structuredAgentSessionCreateParams({
    sessionId: createOrcaSessionId(() => s),
    worktree: `id:${w}`,
    agent: a,
    randomUuid: () => op
  })

const joinDetail = (...xs: (string | null | undefined)[]) => xs.filter(Boolean).join('\n')

function projectApproval(itemId: string, revision: number, body: AgentJournalApprovalItem) {
  const c = chatApprovalFromJournal(body)
  const s = c.subject
  const plan = s && 'text' in s ? s.text : ''
  const url = s && 'url' in s ? s.url : ''
  const ok = !s || (s.kind === 'plan' && !!plan.trim()) || (s.kind === 'url' && !!url)
  const inlineAllowed =
    ok &&
    c.options.length > 0 &&
    !isPlanApprovalSubject(s) &&
    !isUrlApprovalSubject(s) &&
    !isNewerApprovalSubject(s)
  return {
    itemId,
    revision,
    title: c.title,
    detail: joinDetail(
      c.displayName,
      c.toolName,
      c.description,
      c.decisionReason,
      c.blockedPath,
      c.detail,
      plan,
      url,
      body.matchedAskRule?.ruleContent
    ),
    inlineAllowed,
    options: ok ? c.options : []
  }
}

function projectQuestion(itemId: string, revision: number, body: AgentJournalQuestionItem) {
  const questions = agentSessionPromptQuestions(body).map((q) => ({
    id: q.id,
    question: q.question,
    header: q.header ?? '',
    multiSelect: q.multiSelect === true,
    freeTextSupported: Boolean(q.freeTextQuestionId),
    placeholder: q.freeTextInput?.placeholder ?? '',
    skippable: q.skippable === true,
    options: q.options.map((o) => {
      const p = nativeChatQuestionOptionLabel(o.label)
      return {
        id: o.id,
        label: p.shown,
        rawLabel: o.label,
        description: o.description ?? '',
        recommended: p.recommended
      }
    })
  }))
  return { itemId, revision, question: body.question || questions[0]?.question || '', questions }
}

export function promptCards(
  p: Pick<AgentSessionHistoryPage, 'items' | 'actionablePromptIds'> & {
    currentRequests?: AgentJournalRenderItem[]
  }
) {
  const items = pendingStructuredSessionPrompts({
    journalItems: p.items,
    currentRequests: p.currentRequests,
    actionablePromptIds: p.actionablePromptIds
  })
  return {
    approvals: items.flatMap((i) =>
      i.body.kind === 'approval' ? [projectApproval(i.itemId, i.revision, i.body)] : []
    ),
    questions: items.flatMap((i) =>
      i.body.kind === 'question' ? [projectQuestion(i.itemId, i.revision, i.body)] : []
    )
  }
}
export const approvalCards = (p: AgentSessionHistoryPage) => promptCards(p).approvals
export const questionCards = (p: AgentSessionHistoryPage) => promptCards(p).questions
export type ApprovalCard = ReturnType<typeof projectApproval>
export type QuestionCard = ReturnType<typeof projectQuestion>
export const encodeQuestionReply = (a: AgentSessionQuestionAnswer[]) =>
  encodeAgentSessionQuestionAnswers(a)

export function resolveChatAsk(items: AgentJournalRenderItem[], fence: number) {
  const list = pendingStructuredSessionPrompts({ journalItems: [], currentRequests: items })
  const a = list.find((i) => i.body.kind === 'approval')
  if (a && a.body.kind === 'approval') {
    return {
      kind: 'approval' as const,
      fence,
      approval: projectApproval(a.itemId, a.revision, a.body)
    }
  }
  const qi = list.find((i) => i.body.kind === 'question')
  if (!qi || qi.body.kind !== 'question') {
    return null
  }
  const q = projectQuestion(qi.itemId, qi.revision, qi.body)
  const only = q.questions[0]
  const opts = q.questions.length === 1 && only && !only.multiSelect ? only.options : []
  return {
    kind: 'question' as const,
    fence,
    question: q,
    quickPicks: opts.map((o) => ({
      questionId: only.id,
      optionId: o.id,
      label: o.label,
      recommended: o.recommended
    }))
  }
}

function respond(
  sid: string,
  f: number,
  method: string,
  fields: Record<string, unknown>,
  uuid: string
) {
  return {
    envelope: {
      sessionId: sid,
      expectedRuntimeFence: f,
      clientOperationId: createStructuredAgentSessionOperationId(() => uuid),
      payloadFingerprint: structuredAgentSessionPayloadFingerprint({
        method,
        sessionId: sid,
        fields
      })
    },
    ...fields
  }
}

export function questionRequest(
  sid: string,
  f: number,
  itemId: string,
  rev: number,
  answers: AgentSessionQuestionAnswer[],
  uuid: string,
  legacy = false
) {
  const opt = legacy
    ? legacyAgentSessionSelectedOptionId(
        { questions: answers.length > 1 ? [] : undefined },
        answers
      )
    : null
  return respond(
    sid,
    f,
    'agentSession.respondTo:question',
    opt !== null
      ? { itemId, expectedRevision: rev, optionId: opt }
      : { itemId, expectedRevision: rev, answers },
    uuid
  )
}

export const approvalRequest = (
  sid: string,
  f: number,
  itemId: string,
  rev: number,
  optionId: string,
  uuid: string,
  fb?: string
) =>
  respond(
    sid,
    f,
    'agentSession.respondTo:approval',
    { itemId, expectedRevision: rev, optionId, ...(fb?.trim() ? { feedback: fb.trim() } : {}) },
    uuid
  )

export { AGENT_SMART_KEY_STEP_MS as smartKeyDelay } from '../../src/shared/terminal/input/agent-smart-keys'
export const smartKeys = (
  tab: Parameters<typeof resolveMobileTerminalTabSmartKeys>[0],
  terminals: Parameters<typeof resolveMobileTerminalTabSmartKeys>[1] = []
) =>
  resolveMobileTerminalTabSmartKeys(tab, terminals)?.keys.map((k) => ({
    id: k.id,
    label: k.name ? `${translate(`session.smartKeys.${k.name}`, k.name)} ${k.combo}` : k.combo,
    writes: k.writes
  })) ?? []
export {
  ORCHESTRATION_CONTRACT_VERSION as workerContract,
  ORCHESTRATION_PAIRED_WORKER_APPROVALS_RUNTIME_CAPABILITY as workerCapability
} from '../../src/shared/orchestration/orchestration-runtime-capabilities'
export const workerParty = (id: string) => (isOrcaSessionId(id) ? formatOrcaSessionAddress(id) : '')
export function workerFrame(raw: unknown) {
  const f = WorkerApprovalsFrame.safeParse(raw)
  if (!f.success || f.data.type !== 'approval') {
    return { type: f.success ? f.data.type : 'invalid' }
  }
  const { approval: a, worker: w } = f.data.entry
  if (a.state !== 'open' || !a.allowedActions.length) {
    return { type: 'skip' }
  }
  return {
    type: 'approval',
    card: {
      itemId: a.approvalId,
      revision: 0,
      dispatch: a.worker.dispatchId,
      expires: a.expiresAt ? Date.parse(a.expiresAt) : 0,
      title: a.summary.title,
      detail: joinDetail(w.label, a.summary.tool, a.summary.detail, a.summary.reason),
      options: a.allowedActions.map((s) => ({
        send: s,
        label: s === 'allow' ? translate('common.allow', 'Allow') : translate('common.deny', 'Deny')
      }))
    }
  }
}

export const chatCapabilities = [
  AGENT_SESSION_COMMANDS_ON_REQUEST_CAPABILITY,
  AGENT_SESSION_COHERENT_MODEL_CATALOG_CAPABILITY,
  STRUCTURED_AGENT_SESSION_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_CLIENT_LAUNCH_MODE_CAPABILITY,
  CLAUDE_STRUCTURED_AGENT_SESSION_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_REGISTERED_AGENTS_RUNTIME_CAPABILITY,
  STRUCTURED_AGENT_SESSION_HOLD_RUNTIME_CAPABILITY,
  AGENT_SESSION_CURRENT_REQUESTS_CLIENT_CAPABILITY,
  AGENT_SESSION_PENDING_SEND_RESULT_RUNTIME_CAPABILITY,
  AGENT_SESSION_TURN_ITEM_CAPABILITY,
  PI_STRUCTURED_DIALOGS_RUNTIME_CAPABILITY,
  AGENT_SESSION_OPTIONAL_MODEL_CLIENT_CAPABILITY,
  AGENT_STATUS_RESTORED_UNCONFIRMED_RUNTIME_CAPABILITY,
  MOBILE_RELAY_HOST_ROWS_CHANGED_EVENT_RUNTIME_CAPABILITY
]
export * from './terminal-quick-commands-adapter'
