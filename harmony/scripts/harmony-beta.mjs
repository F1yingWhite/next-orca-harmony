import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { join, basename } from 'node:path'
import { parseArgs } from 'node:util'
import { strict as assert } from 'node:assert'
import { snapshot, versions, git } from './release-status.mjs'
import * as releaseTools from './harmony-release.mjs'
import { handleUpload, handleInviteTestSubmit } from './agc-apptest.mjs'
import {
  HARMONY_DIR,
  buildWarecastGhEnv,
  computeFileDigest,
  readAppManifest,
  loadAgcConfig,
  detectGhUser
} from './deveco-toolchain.mjs'
import {
  AGC_TEST_DESC_MAX_LEN,
  extractAgcTestDesc,
  resolveReleaseNotes,
  truncateAgcTestDesc
} from './release-notes.mjs'

function matchVersion(data, rows) {
  const matches = rows.filter((v) =>
    v.packageList?.some(
      (p) => p.versionName === data.versionName || Number(p.versionCode) === data.versionCode
    )
  )
  if (matches.length > 1) {
    throw new Error('Ambiguous AppTest version')
  }
  const v = matches[0]
  if (!v) {
    return null
  }
  const pkg = v.packageList[0]
  if (
    v.packageList.length !== 1 ||
    pkg.versionName !== data.versionName ||
    Number(pkg.versionCode) !== data.versionCode ||
    !v.versionId ||
    !pkg.packageId
  ) {
    throw new Error('Verify AppTest package identity')
  }
  return v
}

function plan(data, rows, resume) {
  const v = matchVersion(data, rows)
  if (data.tag && data.tag !== data.head) {
    throw new Error('Tag points to a different commit')
  }
  const github = data.releases.find((r) => r.tagName === `v${data.versionName}`)
  if (github?.isDraft) {
    throw new Error('Inspect existing draft before recovery')
  }
  if (github && !data.tag) {
    throw new Error('Release missing tag')
  }
  const agc = v
    ? v.state === 7
      ? 'pending-confirmation'
      : [0, 3, 4, 12].includes(v.state)
        ? 'submitted'
        : 'inspect'
    : 'missing'
  const jobs = []
  if (!resume && !github && !data.tag && !v) {
    jobs.push('github', 'agc')
  }
  if (resume === 'github' && !github) {
    jobs.push('github')
  }
  if (resume === 'agc' && github && !v) {
    jobs.push('agc')
  }
  if (
    jobs.includes('agc') &&
    rows.some(
      (r) =>
        !r.packageList?.length ||
        r.packageList.some((p) => !p.versionCode || Number(p.versionCode) >= data.versionCode)
    )
  ) {
    throw new Error('Inspect unbound or newer AppTest packages')
  }
  return {
    github: github ? 'published' : data.tag ? 'tag-only' : 'missing',
    agc,
    state: v?.state,
    jobs
  }
}
function assertReady(data) {
  if (data.branch !== 'main' || data.dirty || data.head !== data.main) {
    throw new Error('Need clean main at remote main')
  }
  const tag = `v${data.versionName}`
  if (!/^v\d+\.\d+\.\d+$/.test(tag)) {
    throw new Error('Invalid release version')
  }
  if (git('tag', '-l', tag) && git('rev-parse', `${tag}^{commit}`) !== data.head) {
    throw new Error('Local tag conflict')
  }
  if (
    !/^((https:\/\/github\.com\/)|(git@github(?:\.com|-warecast):))warecast\/next-orca-harmony(\.git)?$/.test(
      git('remote', 'get-url', '--push', 'origin')
    )
  ) {
    throw new Error('Unexpected push target')
  }
  if (detectGhUser() !== 'warecast') {
    throw new Error('Check isolated gh identity')
  }
  resolveReleaseNotes({ versionName: data.versionName })
}
function checkArtifacts(saved, head, hap, app) {
  assert.deepEqual(saved, { head, hap, app }, 'Artifact or commit mismatch')
}
const manifestPath = join(HARMONY_DIR, 'build/beta-artifacts.json')
async function artifacts(data, resume) {
  if (!resume) {
    const result = await releaseTools.runHarmonyRelease([])
    writeFileSync(
      manifestPath,
      JSON.stringify({
        head: data.head,
        hap: result.hapDigest.sha256,
        app: result.appDigest.sha256
      })
    )
    return result
  }
  const saved = JSON.parse(readFileSync(manifestPath, 'utf8'))
  const signedAppPath = join(
    HARMONY_DIR,
    'build/outputs/default',
    `podpilot-${data.versionName}-release-signed.app`
  )
  const hapDigest = await computeFileDigest(releaseTools.UNSIGNED_HAP)
  const appDigest = await computeFileDigest(signedAppPath)
  checkArtifacts(saved, data.head, hapDigest.sha256, appDigest.sha256)
  return {
    manifest: readAppManifest(),
    unsignedHapPath: releaseTools.UNSIGNED_HAP,
    signedAppPath,
    hapDigest,
    appDigest
  }
}
function verifyGitHub(bundle) {
  const tag = `v${bundle.manifest.versionName}`
  const release = JSON.parse(
    execFileSync('gh', ['api', `repos/${releaseTools.GITHUB_REPO}/releases/tags/${tag}`], {
      env: buildWarecastGhEnv(),
      encoding: 'utf8'
    })
  )
  if (
    release.draft ||
    release.tag_name !== tag ||
    !release.assets.some(
      (a) =>
        a.name === basename(releaseTools.UNSIGNED_HAP) &&
        a.digest === `sha256:${bundle.hapDigest.sha256}`
    )
  ) {
    throw new Error('GitHub asset mismatch')
  }
}
async function dispatch(jobs, actions) {
  const results = await Promise.allSettled(jobs.map(async (job) => actions[job]()))
  return Object.fromEntries(
    jobs.map((job, i) => [
      job,
      results[i].status === 'fulfilled' ? results[i].value : 'failed-check-remote'
    ])
  )
}
async function main() {
  const { values: flags } = parseArgs({
    options: {
      publish: { type: 'boolean' },
      resume: { type: 'string' },
      simulate: { type: 'boolean' },
      status: { type: 'boolean' },
      'dry-run': { type: 'boolean' }
    }
  })
  if (flags.simulate && !flags.publish) {
    return simulate()
  }
  if (flags.publish && (flags.status || flags.simulate || flags['dry-run'])) {
    throw new Error('Conflicting publish flags')
  }
  if (flags.resume !== undefined && !['github', 'agc'].includes(flags.resume)) {
    throw new Error('Specify github or agc')
  }
  const data = snapshot()
  const rows = await versions()
  if (flags.status) {
    const current = matchVersion(data, rows)
    const release = data.releases.find((r) => r.tagName === `v${data.versionName}`)
    console.log({
      version: data.versionName,
      openIssues: data.issues.map((i) => i.number),
      tagAtHead: data.tag === data.head,
      github: release ? (release.isDraft ? 'draft' : 'published') : 'not-in-recent-releases',
      state: current?.state ?? null,
      pendingConfirmation: current?.state === 7
    })
    return
  }
  const decision = plan(data, rows, flags.resume)
  console.log({
    version: data.versionName,
    openIssues: data.issues.map((i) => i.number),
    ...decision
  })
  if (!flags.publish) {
    return
  }

  if (!decision.jobs.length) {
    throw new Error('No safe work to publish')
  }
  assertReady(data)
  const bundle = await artifacts(data, flags.resume)
  const fresh = snapshot()
  assertReady(fresh)
  assert.equal(fresh.head, data.head)
  assert.deepEqual(fresh.issues, data.issues, 'Issues changed during build')
  assert.deepEqual(plan(fresh, await versions(), flags.resume), decision)
  if (flags.resume === 'agc') {
    verifyGitHub(bundle)
  }
  const results = await dispatch(decision.jobs, {
    github: async () => {
      await releaseTools.publishGitHubRelease({ ...bundle, hapPath: bundle.unsignedHapPath })
      verifyGitHub(bundle)
      if (snapshot().tag !== data.head) {
        throw new Error('Published tag mismatch')
      }
      return 'verified'
    },
    agc: async () => {
      const cfg = loadAgcConfig()
      const { pkgId } = await handleUpload(cfg, { file: bundle.signedAppPath }, false)
      if (!pkgId) {
        throw new Error('Missing package')
      }
      const { versionId } = await handleInviteTestSubmit(cfg, { 'pkg-id': pkgId }, false)
      const actual = matchVersion(data, await versions())
      if (
        !actual ||
        String(actual.versionId) !== String(versionId) ||
        String(actual.packageList[0].packageId) !== String(pkgId) ||
        ![0, 3, 4, 12].includes(actual.state)
      ) {
        return 'pending-confirmation'
      }
      return 'verified'
    }
  })
  console.log(results)
  if (Object.values(results).some((r) => r !== 'verified')) {
    process.exitCode = 1
  }
}
async function simulate() {
  const data = { head: 'a', versionName: '1.0.0', versionCode: 1, releases: [] }
  const row = { versionId: 'v', packageList: [{ ...data, packageId: 'p' }], state: 7 }
  const released = { ...data, tag: 'a', releases: [{ tagName: 'v1.0.0' }] }
  const { jobs } = plan(data, [])
  assert.deepEqual(jobs, ['github', 'agc'])
  const results = await dispatch(jobs, {
    github: async () => {
      throw new Error('Simulated upload failure')
    },
    agc: async () => 'pending-confirmation'
  })
  assert.deepEqual(results, { github: 'failed-check-remote', agc: 'pending-confirmation' })
  assert.deepEqual(plan(data, [row], 'github').jobs, ['github'])
  assert.deepEqual(plan(released, [], 'agc').jobs, ['agc'])
  assert.equal(plan(released, [row]).agc, 'pending-confirmation')
  for (const state of [0, 3, 4, 7, 12]) {
    assert.deepEqual(plan(released, [{ ...row, state }], 'agc').jobs, [])
  }
  assert.throws(() => plan(data, [row, row]))
  assert.throws(() => plan({ ...data, versionCode: 2 }, [row]))
  assert.throws(() => plan({ ...data, tag: 'b' }, []))
  assert.throws(() => plan(data, [{}]))
  assert.throws(() => checkArtifacts({ head: 'a', hap: 'b', app: 'c' }, 'a', 'b', 'changed'))
  assert.throws(() => checkArtifacts({ head: 'a', hap: 'b', app: 'c' }, 'a', 'changed', 'c'))
  assert.throws(() =>
    plan({ ...released, releases: [{ tagName: 'v1.0.0', isDraft: true }] }, [], 'github')
  )
  const zhDesc = extractAgcTestDesc(
    {
      zhText:
        '- 新增自定义 Tailscale 服务器（Headscale）与一次性登录密钥支持：可在「设置 → Tailscale」配置。'
    },
    '0.1.22'
  )
  assert.equal(zhDesc, 'v0.1.22 新增自定义 Tailscale 服务器…')
  assert.ok(Array.from(zhDesc).length <= AGC_TEST_DESC_MAX_LEN)
  const enDesc = extractAgcTestDesc(
    { rawBody: '- Added custom Tailscale control server and Auth Key support' },
    '0.1.22'
  )
  assert.equal(enDesc, 'v0.1.22 Added custom…')
  assert.ok(Array.from(enDesc).length <= AGC_TEST_DESC_MAX_LEN)
  const emojiDesc = truncateAgcTestDesc(`v0.1.22 ${'🚀'.repeat(30)}`)
  assert.equal(Array.from(emojiDesc).length, AGC_TEST_DESC_MAX_LEN)
  assert.equal(emojiDesc.isWellFormed(), true)
  assert.equal(truncateAgcTestDesc('a'.repeat(AGC_TEST_DESC_MAX_LEN)), 'a'.repeat(30))
  assert.equal(
    truncateAgcTestDesc('v0.1.22 修复若干关键问题并优化整体使用体验并补充：详情见更新日志'),
    'v0.1.22 修复若干关键问题并优化整体使用体验并补充…'
  )
  console.log(
    'Offline simulation passed: partial failure, channel recovery, pending, duplicate, identity and testDesc guards'
  )
}
await main()
