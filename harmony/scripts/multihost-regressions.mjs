import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { transform } from 'esbuild'

// These ArkTS modules have only type imports and no platform dependencies.
async function loadArkTS(path) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}.ets`, import.meta.url), 'utf8')
  const { code } = await transform(source, { loader: 'ts', format: 'esm' })
  return import(`data:text/javascript;base64,${Buffer.from(code).toString('base64')}`)
}

const { workspaceCatalogs } = await loadArkTS('application/workspace-ownership')
const { CalmConnectionStateTracker, needsConnectionUpdate } = await loadArkTS(
  'transport/calm-connection-state'
)

const local = { id: 'local', raw: {} }
const remote = { id: 'shared', raw: {} }
const forwarded = { id: remote.id, raw: { executionHostId: 'runtime:a' } }
const server = { hostId: 'runtime:a', installationId: 'a', relay: 'ready' }
const hosts = ['desktop', 'other', 'direct']
const installations = new Map([['direct', 'a']])
const catalogs = new Map([
  ['desktop', [local]],
  ['direct', [remote]]
])
const servers = new Map([
  ['desktop', [server]],
  ['other', [server]]
])
const rows = new Map([
  ['desktop', [forwarded]],
  ['other', [forwarded]]
])
function select(online, direct = installations, snapshots = rows) {
  return workspaceCatalogs(hosts, online, direct, catalogs, servers, snapshots)
}
for (const order of [hosts, hosts.toReversed()]) {
  const both = select(order)
  assert.deepEqual(both.get('desktop'), [local])
  assert.deepEqual(both.get('direct'), [remote])
  assert.deepEqual(both.get('other'), [])
}
const offline = select(['desktop', 'other'])
assert.deepEqual(offline.get('desktop'), [local, forwarded])
assert.deepEqual(offline.get('other'), [])
assert.deepEqual(offline.get('direct'), [])
assert.deepEqual(select(['desktop'], installations, new Map()).get('direct'), [remote])
assert.deepEqual(select(hosts).get('direct'), [remote])
assert.deepEqual(select(hosts).get('desktop'), [local])
for (const identity of ['', 'different']) {
  const separate = select(hosts, new Map([['direct', identity]]))
  assert.deepEqual(separate.get('desktop'), [local, forwarded])
  assert.deepEqual(separate.get('direct'), [remote])
}
assert.deepEqual(select(hosts, new Map()).get('desktop'), [local, forwarded])
server.relay = 'unavailable'
assert.deepEqual(select(['desktop']).get('direct'), [remote])
assert.deepEqual(select(['desktop']).get('desktop'), [local])

let now = 10000
const tracker = new CalmConnectionStateTracker(
  { now: () => now, isBackground: () => false, getLastBackgroundResumeAt: () => null },
  () => {}
)
try {
  tracker.update('direct', 'connected')
  assert.equal(tracker.update('direct', 'connecting'), 'connected')
  now += 250
  const recovered = tracker.update('direct', 'connected')
  assert.equal(recovered, 'connected')
  assert.equal(needsConnectionUpdate(recovered, 'connecting', true), true)
  assert.equal(needsConnectionUpdate(recovered, 'connected', false), true)
  assert.equal(needsConnectionUpdate(recovered, 'connected', true), false)
  assert.equal(needsConnectionUpdate('disconnected', 'disconnected', true), true)
} finally {
  tracker.dispose()
}
console.log('Multi-host workspace ownership and reconnect state passed')

const { isWorkingActivityRow, widgetPriority } = await loadArkTS('application/activity-ranking')
for (const state of ['done', 'completed', 'idle', 'failed', 'cancelled']) {
  assert.equal(isWorkingActivityRow({ state, dot: 'working', unread: true }, false), false)
}
for (const state of ['working', 'monitoring', 'running', 'streaming']) {
  assert.equal(isWorkingActivityRow({ state, unread: true }, false), true)
  assert.equal(isWorkingActivityRow({ state, stale: true }, false), false)
  assert.equal(isWorkingActivityRow({ state, offline: true }, false), false)
  assert.equal(isWorkingActivityRow({ state, paused: true }, true), false)
}
const tones = ['done', 'done', 'done', 'done', 'running', 'attention', 'running']
assert.deepEqual(tones.sort((a, b) => widgetPriority(a) - widgetPriority(b)).slice(0, 4), [
  'attention',
  'running',
  'running',
  'done'
])

const {
  extractSessionIdFromPaneKey,
  collectRelayedResourcesFromRecord,
  pickWorkspaceExecutionHost
} = await loadArkTS('application/relayed-route-extract')
assert.equal(extractSessionIdFromPaneKey('structured-agent-session-abc-123'), 'abc-123')
assert.equal(extractSessionIdFromPaneKey('structured-agent-session-abc-123:main'), 'abc-123')
assert.equal(extractSessionIdFromPaneKey('agent-session:sess-9'), 'sess-9')
assert.equal(extractSessionIdFromPaneKey('chat:bot-42'), 'bot-42')
assert.equal(extractSessionIdFromPaneKey('tab-1:pane-1'), '')

const terminals = []
const sessions = []
const panes = []
collectRelayedResourcesFromRecord(
  {
    paneKey: 'structured-agent-session-ssh-sess-1',
    orcaSessionId: 'orca-root-1',
    address: 'agent-session:addr-2',
    terminal: 'term-7'
  },
  terminals,
  sessions,
  panes
)
assert.deepEqual(terminals, ['term-7'])
assert.deepEqual(panes, ['structured-agent-session-ssh-sess-1'])
assert.deepEqual(sessions, ['orca-root-1', 'ssh-sess-1', 'addr-2'])

assert.equal(
  pickWorkspaceExecutionHost('runtime:ssh-2', false, 'ws-2', 'ws-1', 'runtime:ssh-1'),
  'runtime:ssh-2'
)
assert.equal(pickWorkspaceExecutionHost('', true, 'ws-1', 'ws-1', 'runtime:ssh-1'), '')
assert.equal(
  pickWorkspaceExecutionHost('', false, 'ws-1', 'ws-1', 'runtime:ssh-1'),
  'runtime:ssh-1'
)
assert.equal(pickWorkspaceExecutionHost('', false, 'ws-local', 'ws-1', 'runtime:ssh-1'), '')
assert.equal(pickWorkspaceExecutionHost('', false, '', 'ws-1', 'runtime:ssh-1'), 'runtime:ssh-1')
