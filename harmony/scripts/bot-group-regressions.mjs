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

const {
  parseBotGroupsListReply,
  parseBotGroupReadReply,
  parseBotGroupMessageRecord,
  applyGroupRepliesToMessages,
  extractTurnRepliesFromHistoryPage,
  mergeBotGroupEarlierMessages,
  hasRunningGroupTurn,
  extractGroupMentionCandidates,
  insertGroupMention,
  formatGroupLatestPreview,
  validateBotGroupDraft,
  buildReplyModePayload
} = loadEts('../entry/src/main/ets/application/bot-group-service.ets')

// 1. parseBotGroupsListReply orders by sidebarOrder then latest timestamp and tags executionHostId
const groups = parseBotGroupsListReply(
  {
    groups: [
      {
        id: 'g-late',
        name: 'Release Triage',
        revision: 2,
        createdAt: 1000,
        replyMode: { kind: 'mentions' },
        members: [{ botId: 'bot-a', sessionId: 'sess-a' }],
        remoteMembers: [],
        threads: [],
        sidebarOrder: 2,
        latest: { authorName: 'Bot A', text: 'Done deploying', at: 5000 }
      },
      {
        id: 'g-first',
        name: 'Daily Standup',
        revision: 3,
        createdAt: 900,
        replyMode: { kind: 'all' },
        members: [{ botId: 'bot-a', sessionId: 'sess-a' }],
        remoteMembers: [{ environmentId: 'env1', botId: 'rbot', name: 'Remote Reviewer' }],
        threads: [{ id: 'th-1', createdAt: 1200, title: 'Infra', members: [] }],
        sidebarOrder: 0
      }
    ]
  },
  'host-1',
  'ssh-exec-1'
)
assert.equal(groups.length, 2)
assert.equal(groups[0].id, 'g-first')
assert.equal(groups[0].executionHostId, 'ssh-exec-1')
assert.equal(groups[0].threads[0].title, 'Infra')
assert.equal(groups[1].replyModeKind, 'mentions')
assert.equal(formatGroupLatestPreview(groups[1], 'You'), 'Bot A: Done deploying')
assert.equal(
  formatGroupLatestPreview(
    { ...groups[1], latest: { authorName: '', text: '  hello  world ', at: 6000 } },
    'You'
  ),
  'You: hello world'
)

// 2. parseBotGroupReadReply + applyGroupRepliesToMessages hydrates stripped turn replies
const readRes = parseBotGroupReadReply(
  {
    group: {
      id: 'g-first',
      name: 'Daily Standup',
      revision: 4,
      replyMode: { kind: 'all' },
      members: [{ botId: 'bot-a', sessionId: 'sess-a' }],
      remoteMembers: [],
      threads: []
    },
    messages: [
      {
        id: 'm-2',
        groupId: 'g-first',
        threadId: '',
        sequence: 2,
        authorKind: 'owner',
        authorId: 'owner',
        authorName: 'Owner',
        text: 'Status check?',
        createdAt: 2000,
        turns: [
          {
            operationId: 'op-done',
            botId: 'bot-a',
            botName: 'Bot A',
            sessionId: 'sess-a',
            answer: ''
          }
        ],
        remoteAsks: []
      }
    ],
    replyCursor: 7,
    hasEarlier: true
  },
  'host-1',
  'host-1'
)
assert.equal(readRes.hasEarlier, true)
assert.equal(readRes.replyCursor, 7)
assert.equal(hasRunningGroupTurn(readRes.messages), true)

const repliesRead = parseBotGroupReadReply(
  {
    messages: [],
    replies: [
      {
        order: { sequence: 2, id: 7 },
        turn: {
          operationId: 'op-done',
          botId: 'bot-a',
          sessionId: 'sess-a',
          reply: 'All systems nominal.',
          answer: 'All systems nominal.',
          error: '',
          revoked: false
        }
      }
    ],
    replyCursor: 7,
    hasEarlier: false
  },
  'host-1',
  'host-1'
)
applyGroupRepliesToMessages(readRes.messages, repliesRead.replies)
assert.equal(readRes.messages[0].turns[0].reply, 'All systems nominal.')
assert.equal(hasRunningGroupTurn(readRes.messages), false)

// 3. extractTurnRepliesFromHistoryPage resolves live streaming turn via orca:<opId> itemId
const liveMap = extractTurnRepliesFromHistoryPage(
  {
    submissions: [{ clientMessageId: 'op-live', providerItemId: 'prov-1' }],
    items: [
      {
        itemId: 'orca:op-live',
        turnScope: { kind: 'turn', turnItemId: 'turn-live' },
        body: { kind: 'userMessage' }
      },
      {
        itemId: 'turn-live',
        body: { kind: 'turn', state: 'running', userItemId: 'orca:op-live' }
      },
      {
        itemId: 'msg-live',
        turnScope: { kind: 'turn', turnItemId: 'turn-live' },
        body: {
          kind: 'message',
          message: {
            role: 'assistant',
            blocks: [{ kind: 'text', text: 'Streaming progress...' }]
          }
        }
      }
    ]
  },
  ['op-live']
)
assert.equal(liveMap.get('op-live').running, true)
assert.equal(liveMap.get('op-live').text, 'Streaming progress...')

// 4. mergeBotGroupEarlierMessages deduplicates and preserves sequence order
const merged = mergeBotGroupEarlierMessages(
  [{ ...readRes.messages[0], id: 'm-1', sequence: 1 }, readRes.messages[0]],
  [readRes.messages[0]]
)
assert.deepEqual(
  merged.map((m) => m.id),
  ['m-1', 'm-2']
)

// 5. extractGroupMentionCandidates & insertGroupMention handle partial @tokens and @everyone
const botNames = new Map([['bot-a', 'Alpha Bot']])
assert.deepEqual(extractGroupMentionCandidates(groups[0], 'rem', botNames), ['Remote Reviewer'])
assert.deepEqual(extractGroupMentionCandidates(groups[0], 'every', botNames), ['everyone'])
assert.ok(extractGroupMentionCandidates(groups[0], '', botNames).includes('everyone'))
assert.equal(insertGroupMention('Please check @al', 'Alpha Bot'), 'Please check @Alpha Bot ')
assert.equal(insertGroupMention('Hi', 'Remote Reviewer'), 'Hi @Remote Reviewer ')

// 6. parseBotGroupMessageRecord parses attached images & Phase 2 draft/replyMode helpers
const imgMsg = parseBotGroupMessageRecord({
  id: 'm-img',
  groupId: 'g-first',
  threadId: '',
  sequence: 9,
  author: { kind: 'owner' },
  text: '',
  images: [{ path: '/tmp/shot.png', name: 'shot.png', bytes: 2048 }],
  createdAt: 9000,
  turns: [],
  remoteAsks: []
})
assert.equal(imgMsg.images.length, 1)
assert.deepEqual(imgMsg.images[0], { path: '/tmp/shot.png', name: 'shot.png', bytes: 2048 })
assert.equal(validateBotGroupDraft('My Group', ['bot-a']), true)
assert.equal(validateBotGroupDraft('   ', ['bot-a']), false)
assert.equal(validateBotGroupDraft('My Group', []), false)
assert.deepEqual(buildReplyModePayload('all', ''), { kind: 'all' })
assert.deepEqual(buildReplyModePayload('mentions', ''), { kind: 'mentions' })
assert.deepEqual(buildReplyModePayload('bot', 'bot-a'), { kind: 'bot', botId: 'bot-a' })

console.log('Bot group regressions passed')
