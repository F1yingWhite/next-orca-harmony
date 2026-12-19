import assert from 'node:assert/strict'
import { BotItemResolutionGuard } from '../entry/src/main/ets/application/bot-item-resolution-guard.ts'

const guard = new BotItemResolutionGuard(15_000)

// 1. Same fingerprint within TTL stays suppressed so stale refresh responses do not resurrect answered items
guard.recordResolved('h1:b1:item-1', '1000|ev-1', 10_000)
assert.equal(guard.isStalePending('h1:b1:item-1', '1000|ev-1', 10_500), true)
assert.equal(guard.isStalePending('h1:b1:item-1', '1000|ev-1', 24_999), true)

// 2. A newer question version (updatedAt or othersLastEventId changed) bypasses suppression immediately
assert.equal(guard.isStalePending('h1:b1:item-1', '1005|ev-2', 11_000), false)
// And clearing on version change keeps subsequent reads clean
assert.equal(guard.isStalePending('h1:b1:item-1', '1000|ev-1', 11_100), false)

// 3. Entry expires cleanly after TTL
guard.recordResolved('h1:b1:item-2', '2000|ev-3', 50_000)
assert.equal(guard.isStalePending('h1:b1:item-2', '2000|ev-3', 64_999), true)
assert.equal(guard.isStalePending('h1:b1:item-2', '2000|ev-3', 65_000), false)

// 4. Independent items remain unaffected
guard.recordResolved('h1:b1:item-3', '3000|ev-4', 70_000)
assert.equal(guard.isStalePending('h1:b1:item-other', '3000|ev-4', 70_100), false)

console.log('Bot item resolution guard regressions passed')
