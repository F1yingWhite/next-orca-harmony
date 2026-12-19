import { smartKeys, terminalKeyProfile } from '../mobile-adapter/session-controls.ts'
import { strict as assert } from 'node:assert'
function tab(agentType, state, extra = {}, title = agentType) {
  return { type: 'terminal', title, terminal: 'test', agentStatus: { agentType, state, ...extra } }
}
const keys = (...args) => smartKeys(tab(...args))
const agy = (state) => keys('antigravity', state)
assert.deepEqual(
  agy('working').map((k) => k.writes),
  [['\x1b'], [], ['\x1bs']]
)
assert.deepEqual(
  agy('done').map((k) => k.id),
  ['agy-btw', 'agy-board']
)
for (const state of ['blocked', 'waiting']) {
  assert.deepEqual(
    agy(state).map((k) => k.writes),
    [['\x1b[A'], ['\x1b[B'], ['\t'], ['\r']]
  )
}
assert.deepEqual(smartKeys(tab('antigravity', 'done', {}, 'zsh')), [])
assert.deepEqual(smartKeys({ type: 'terminal', title: 'agy', terminal: 'test' }), [])
assert.equal(
  terminalKeyProfile({
    type: 'terminal',
    terminal: 'test',
    title: 'x',
    launchAgent: 'antigravity'
  }),
  'antigravity'
)
const answer = keys('codex', 'waiting', {
  toolName: 'request_user_input_async',
  interactivePrompt: JSON.stringify({ questions: [{ title: 'test', options: ['A', 'B'] }] })
})
assert.deepEqual(
  answer.map((k) => k.id),
  ['answer', 'option1', 'option2', 'enter', 'skip']
)
assert.equal(answer[0].primary, true)
assert.deepEqual(answer[0].writes, ['\x1b[1;2D'])
assert.deepEqual(keys('codex', 'working').find((k) => k.id === 'edit').writes, answer[0].writes)
for (const noAlways of [true, false]) {
  assert.equal(
    keys('claude', 'blocked', {
      interactivePrompt: JSON.stringify({ approval: { tool: 'test', noAlways } })
    }).some((k) => k.id === 'always'),
    !noAlways
  )
}
import { phoneKey } from '../mobile-adapter/terminal-adapter.ts'
for (const [k, expected] of Object.entries({
  ctrlC: '\x03',
  tab: '\t',
  escape: '\x1b',
  arrowLeft: '\x1b[D',
  arrowRight: '\x1b[C',
  arrowUp: '\x1b[A',
  arrowDown: '\x1b[B',
  enter: '\r'
})) {
  assert.equal(phoneKey(k).bytes, expected)
}
for (let n = 1; n <= 26; n++) {
  const letter = String.fromCharCode(96 + n)
  assert.equal(phoneKey(letter, true, false).bytes, String.fromCharCode(n))
  assert.equal(phoneKey(letter, false, true).bytes, `\x1b${letter}`)
}
console.log('60 key encodings passed')
import {
  formatQuotedPrompt,
  composerReceipt
} from '../entry/src/main/ets/features/composer/quote-state.ts'
assert.equal(
  formatQuotedPrompt({ text: ' A\r\n\r\nB ', sourceLabel: '' }, ' C '),
  '> A\n>\n> B\n\nC'
)
for (const [accepted, sameSession, sameQuote, sameDraft, expected] of [
  [false, true, true, true, [false, false, false]],
  [true, false, true, true, [false, false, false]],
  [true, true, false, true, [true, false, true]],
  [true, true, true, false, [true, true, false]],
  [true, true, true, true, [true, true, true]]
]) {
  const result = composerReceipt(accepted, sameSession, sameQuote, true, sameDraft)
  assert.deepEqual([result.accepted, result.clearQuote, result.clearDraft], expected)
}
assert.equal(composerReceipt(true, true, true, false, true).clearDraft, false)
console.log('Agent prompt routing and quote receipt invariants passed')

await import('./multihost-regressions.mjs')
await import('./markdown-regressions.mjs')
await import('./turn-collapse-regressions.mjs')
await import('./bot-group-regressions.mjs')
await import('./bot-item-guard-regressions.mjs')
await import('./feed-context-and-bot-chats-regressions.mjs')
