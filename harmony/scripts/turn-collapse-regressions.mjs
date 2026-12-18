import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript-api'

function loadEts(relativePath) {
  const src = readFileSync(new URL(relativePath, import.meta.url), 'utf8')
    .replace(/^import .*$/gm, '')
    .replace(/@ObservedV2\s*/g, '')
    .replace(/@Trace\s*/g, '')
  const out = ts.transpileModule(src, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }
  }).outputText
  const mod = { exports: {} }
  new Function('exports', 'module', out)(mod.exports, mod)
  return mod.exports
}

const { ChatTurnIndex } = loadEts('../entry/src/main/ets/application/chat-turn-index.ets')
const { buildCollapsedChatTimeline } = loadEts(
  '../entry/src/main/ets/features/session/chat-turn-collapse.ets'
)

// 1. ChatTurnIndex prefers userTurns over stale turnScope stamped before previous turn closed
const idx = new ChatTurnIndex()
idx.record('u2', { turnScope: { kind: 'turn', turnItemId: 't1' } }, { kind: 'user' })
idx.record(
  't2',
  {},
  {
    kind: 'turn',
    state: 'completed',
    turnId: 'turn-2',
    userItemId: 'u2',
    startedAt: 1000,
    completedAt: 5000
  }
)
assert.equal(idx.keyFor('u2', 'u2'), 't2', 'userTurns must beat stale turnScope')
assert.equal(idx.metadata.get('t2').hasExplicitDuration, false)
assert.equal(idx.metadata.get('t2').durationMs, 4000)

idx.record(
  't3',
  {},
  {
    kind: 'turn',
    state: 'completed',
    turnId: 'turn-3',
    userItemId: 'u3',
    startedAt: 1000,
    completedAt: 999_000,
    durationMs: 12_345
  }
)
assert.equal(idx.metadata.get('t3').hasExplicitDuration, true)
assert.equal(idx.metadata.get('t3').durationMs, 12_345)

// 2. Late rows with an earlier turnKey fold back before its final reply without poisoning duration
const rows = [
  { id: 'u1', role: 'user', text: 'Prompt 1', turnKey: 't1', timestampMs: 1000 },
  {
    id: 'a1-tool',
    role: 'assistant',
    text: '',
    tools: [
      {
        callId: 'c1',
        name: 'bash',
        state: 'done',
        summary: 'ls',
        isError: false,
        durationMs: 2000,
        output: '',
        inputDetail: ''
      }
    ],
    turnKey: 't1',
    timestampMs: 2000,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 301_000,
    turnRecordDurationMs: 300_000,
    turnHasExplicitDuration: false
  },
  {
    id: 'a1-reply',
    role: 'assistant',
    text: 'Answer 1',
    turnKey: 't1',
    timestampMs: 11_000,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 301_000,
    turnRecordDurationMs: 300_000,
    turnHasExplicitDuration: false
  },
  { id: 'u2', role: 'user', text: 'Prompt 2', turnKey: 't2', timestampMs: 301_000 },
  { id: 'late-sys', role: 'system', text: 'BG done', turnKey: 't1', timestampMs: 301_100 },
  {
    id: 'late-bg',
    role: 'assistant',
    text: '',
    backgroundTasks: [{ id: 'bg1', kind: 'command', label: 'cmd', state: 'completed', output: '' }],
    turnKey: 't1',
    timestampMs: 301_200
  },
  { id: 'a2-reply', role: 'assistant', text: 'Answer 2', turnKey: 't2', timestampMs: 305_000 }
]

const collapsed = buildCollapsedChatTimeline(rows, {
  isBotSession: false,
  isSessionWorking: false,
  expandedTurnKeys: new Set(),
  alwaysShowFullMessages: false
})
const summaries = collapsed.filter((entry) => entry.kind === 'turnSummary')
assert.equal(summaries.length, 1, 'no orphan turnSummary spawned under newer prompt')
assert.equal(summaries[0].turnKey, 't1')
assert.equal(summaries[0].durationMs, 10_000, 'idle wait between prompts is stripped from duration')

const expanded = buildCollapsedChatTimeline(rows, {
  isBotSession: false,
  isSessionWorking: false,
  expandedTurnKeys: new Set(['t1']),
  alwaysShowFullMessages: false
})
const t1RowIds = expanded
  .filter((entry) => entry.turnKey === 't1' && entry.kind === 'row')
  .map((entry) => entry.row.id)
assert.equal(t1RowIds.at(-1), 'a1-reply', 'late folded rows stay before final reply')

// 3. Long-running tool durations are preserved when capping idle gaps
const longToolRows = [
  { id: 'u1', role: 'user', text: 'Run build', turnKey: 't1', timestampMs: 1000 },
  {
    id: 'a1-tool',
    role: 'assistant',
    text: '',
    tools: [
      {
        callId: 'c1',
        name: 'bash',
        state: 'done',
        summary: 'build',
        isError: false,
        durationMs: 120_000,
        output: '',
        inputDetail: ''
      }
    ],
    turnKey: 't1',
    timestampMs: 11_000,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 131_000,
    turnRecordDurationMs: 130_000,
    turnHasExplicitDuration: false
  },
  {
    id: 'a1-reply',
    role: 'assistant',
    text: 'Build done',
    turnKey: 't1',
    timestampMs: 11_000,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 131_000,
    turnRecordDurationMs: 130_000,
    turnHasExplicitDuration: false
  },
  { id: 'u2', role: 'user', text: 'Thanks', turnKey: 't2', timestampMs: 132_000 },
  { id: 'a2-reply', role: 'assistant', text: 'Welcome', turnKey: 't2', timestampMs: 133_000 }
]
const longSummary = buildCollapsedChatTimeline(longToolRows, {
  isBotSession: false,
  isSessionWorking: false,
  expandedTurnKeys: new Set(),
  alwaysShowFullMessages: false
}).find((entry) => entry.kind === 'turnSummary' && entry.turnKey === 't1')
assert.equal(longSummary.durationMs, 120_000, 'measured toolSum is preserved')

// 4. Legitimate long turn finishing right before user replies is not capped
const legitLongRows = [
  { id: 'u1', role: 'user', text: 'Think deep', turnKey: 't1', timestampMs: 1000 },
  {
    id: 'a1-tool',
    role: 'assistant',
    text: '',
    tools: [
      {
        callId: 'c1',
        name: 'read',
        state: 'done',
        summary: 'x',
        isError: false,
        durationMs: 500,
        output: '',
        inputDetail: ''
      }
    ],
    turnKey: 't1',
    timestampMs: 2000,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 181_000,
    turnRecordDurationMs: 180_000,
    turnHasExplicitDuration: false
  },
  {
    id: 'a1-reply',
    role: 'assistant',
    text: 'Done after 3m',
    turnKey: 't1',
    timestampMs: 180_500,
    turnStartedAtMs: 1000,
    turnCompletedAtMs: 181_000,
    turnRecordDurationMs: 180_000,
    turnHasExplicitDuration: false
  },
  { id: 'u2', role: 'user', text: 'Nice', turnKey: 't2', timestampMs: 182_000 },
  { id: 'a2-reply', role: 'assistant', text: 'Sure', turnKey: 't2', timestampMs: 183_000 }
]
const legitSummary = buildCollapsedChatTimeline(legitLongRows, {
  isBotSession: false,
  isSessionWorking: false,
  expandedTurnKeys: new Set(),
  alwaysShowFullMessages: false
}).find((entry) => entry.kind === 'turnSummary' && entry.turnKey === 't1')
assert.equal(legitSummary.durationMs, 180_000, 'legitimate long turn duration is preserved')

console.log('Cross-turn orphan folding and duration invariants passed')
