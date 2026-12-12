import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { basename, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { AGC_BASE, agcRequest, fetchAuthHeaders } from './agc-auth.mjs'
import {
  ROOT_DIR,
  loadAgcConfig,
  parseCliArgs,
  printDoctorReport,
  readAppManifest
} from './deveco-toolchain.mjs'
import { extractAgcNewFeatures, extractAgcTestDesc, resolveReleaseNotes } from './release-notes.mjs'

const README_PATH = resolve(ROOT_DIR, 'README.md')

export function syncInviteLinkInReadme({ taskId, code, expireDate }) {
  const raw = readFileSync(README_PATH, 'utf8')
  const inviteUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${taskId}&invitationCode=${code}`
  const linkPattern = new RegExp(
    `https://appgallery\\.huawei\\.com/link/invite-test-wap\\?taskId=${taskId}(?:&invitationCode=[A-Za-z0-9_-]+)?`,
    'g'
  )
  let next = raw.replace(linkPattern, inviteUrl)
  next = next.replace(/（邀请码 `[^`]+`/g, `（邀请码 \`${code}\``)
  if (expireDate) {
    next = next.replace(/邀请码有效期至 `[^`]+`/g, `邀请码有效期至 \`${expireDate}\``)
  }
  writeFileSync(README_PATH, next)
  return { readmePath: README_PATH, inviteUrl, changed: next !== raw }
}

async function handleUpload(cfg, flags, dryRun) {
  const filePath = typeof flags.file === 'string' ? resolve(flags.file) : ''
  if (!filePath || (!dryRun && !existsSync(filePath))) {
    throw new Error(`Missing --file <.app path>: ${filePath || '(empty)'}`)
  }
  const fileName = basename(filePath)
  const contentLength = existsSync(filePath) ? statSync(filePath).size : 0
  if (dryRun) {
    console.log(
      `[dry-run] GET ${AGC_BASE}/api/publish/v2/upload-url/for-obs?appId=${cfg.appId}&fileName=${fileName}&contentLength=${contentLength}`
    )
    console.log(`[dry-run] PUT <obs uploadUrl> (${fileName})`)
    console.log(
      `[dry-run] PUT ${AGC_BASE}/api/publish/v2/app-file-info?appId=${cfg.appId} (fileType=5)`
    )
    return { dryRun: true, fileName, contentLength, pkgId: '<DRY_RUN_PKG_ID>' }
  }
  const headers = await fetchAuthHeaders(cfg)
  const obsUrl = `${AGC_BASE}/api/publish/v2/upload-url/for-obs?appId=${encodeURIComponent(cfg.appId)}&fileName=${encodeURIComponent(fileName)}&contentLength=${contentLength}`
  const urlInfo = await agcRequest(obsUrl, { method: 'GET', headers })
  const uploadInfo = urlInfo?.urlInfo
  if (!uploadInfo?.url || !uploadInfo?.objectId) {
    throw new Error(`Unexpected OBS upload-url response: ${JSON.stringify(urlInfo)}`)
  }
  const fileBytes = readFileSync(filePath)
  const obsRes = await fetch(uploadInfo.url, {
    method: uploadInfo.method ?? 'PUT',
    headers: uploadInfo.headers ?? {},
    body: fileBytes
  })
  if (!obsRes.ok) {
    throw new Error(`OBS upload failed (${obsRes.status}): ${await obsRes.text()}`)
  }
  const bindRes = await agcRequest(
    `${AGC_BASE}/api/publish/v2/app-file-info?appId=${encodeURIComponent(cfg.appId)}`,
    {
      method: 'PUT',
      headers,
      body: JSON.stringify({
        fileType: 5,
        files: [{ fileName, fileDestUrl: uploadInfo.objectId }]
      })
    }
  )
  const pkgId = Array.isArray(bindRes?.pkgVersion) ? String(bindRes.pkgVersion[0] ?? '') : ''
  return { uploaded: true, fileName, pkgId, objectId: uploadInfo.objectId, bindRes }
}

async function syncAgcLanguageNewFeatures(cfg, headers, { zhNotes, enNotes, createEn }) {
  const langUrl = `${AGC_BASE}/api/publish/v2/app-language-info?appId=${encodeURIComponent(cfg.appId)}`
  const infoUrl = `${AGC_BASE}/api/publish/v2/app-info?appId=${encodeURIComponent(cfg.appId)}`
  const configuredLangs = new Set(['zh-CN'])

  try {
    const info = await agcRequest(infoUrl, { method: 'GET', headers })
    if (Array.isArray(info?.languages)) {
      for (const entry of info.languages) {
        if (typeof entry?.lang === 'string' && entry.lang.trim()) {
          configuredLangs.add(entry.lang.trim())
        }
      }
    }
  } catch (err) {
    console.warn(`[agc:submit] Warning: failed to inspect AGC languages: ${err?.message ?? err}`)
  }

  const results = []
  const updates = [{ lang: 'zh-CN', payload: { lang: 'zh-CN', newFeatures: zhNotes } }]
  if (configuredLangs.has('en-US')) {
    updates.push({ lang: 'en-US', payload: { lang: 'en-US', newFeatures: enNotes } })
  } else if (createEn) {
    updates.push({
      lang: 'en-US',
      payload: { lang: 'en-US', appName: 'PodPilot', newFeatures: enNotes }
    })
  } else {
    const note =
      'en-US not yet configured in AGC Console; skipped auto-creation to avoid incomplete store listing (pass --with-en after setting up en-US metadata)'
    console.log(`[agc:submit] ${note}`)
    results.push({ lang: 'en-US', status: 'skipped-not-configured', note })
  }

  for (const item of updates) {
    try {
      const res = await agcRequest(langUrl, {
        method: 'PUT',
        headers,
        body: JSON.stringify(item.payload)
      })
      results.push({ lang: item.lang, status: 'updated', ret: res?.ret ?? res })
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err)
      console.warn(`[agc:submit] Warning: failed to update ${item.lang} newFeatures: ${message}`)
      results.push({ lang: item.lang, status: 'failed', error: message })
    }
  }

  return results
}

async function agcWriteWithRetry(stepLabel, fn, maxAttempts = 12) {
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      return await fn()
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err)
      const isPendingScan =
        msg.includes('204144691') ||
        msg.includes('package state is abnormal') ||
        msg.includes('204144692') ||
        msg.includes('cfs not approved')
      if (!isPendingScan || attempt === maxAttempts) {
        throw err
      }
      console.log(
        `[agc:submit] AGC ${stepLabel} waiting for async package/CFS check (attempt ${attempt}/${maxAttempts}), retrying in 5s...`
      )
      await new Promise((resolveTimer) => setTimeout(resolveTimer, 5000))
    }
  }
}

async function handleInviteTestSubmit(cfg, flags, dryRun) {
  const pkgId = typeof flags['pkg-id'] === 'string' ? flags['pkg-id'] : ''
  if (!pkgId && !dryRun) {
    throw new Error('Missing --pkg-id <pkgVersion> from upload result.')
  }
  const manifest = readAppManifest()
  const notesFile =
    typeof flags['notes-file'] === 'string' ? resolve(flags['notes-file']) : undefined
  const inlineNotes = typeof flags.notes === 'string' ? flags.notes : undefined
  const resolvedNotes = resolveReleaseNotes({
    versionName: manifest.versionName,
    notesFile,
    inlineNotes,
    allowMissing: dryRun
  })
  const testDesc = (
    typeof flags.desc === 'string'
      ? flags.desc
      : extractAgcTestDesc(resolvedNotes, manifest.versionName, 50)
  ).slice(0, 50)
  const zhNotes = extractAgcNewFeatures(resolvedNotes, 500, 'zh')
  const enNotes = extractAgcNewFeatures(resolvedNotes, 500, 'en')
  const createEn = Boolean(flags['with-en'])
  const days = flags.days ? Number(flags.days) : 30
  const startTime = Date.now()
  const endTime = startTime + days * 24 * 60 * 60 * 1000
  const existingVersionId = typeof flags['version-id'] === 'string' ? flags['version-id'] : ''

  const versionUrl = `${AGC_BASE}/api/publish/v2/test/app/version?appId=${encodeURIComponent(cfg.appId)}`
  const langUrl = `${AGC_BASE}/api/publish/v2/app-language-info?appId=${encodeURIComponent(cfg.appId)}`
  const submitUrl = `${AGC_BASE}/api/publish/v2/test/app/version/submit?appId=${encodeURIComponent(cfg.appId)}`
  const createBody = { releaseType: 6, testType: 3, testDesc, onshelfSelfDetect: 1 }

  if (dryRun) {
    if (!existingVersionId) {
      console.log(`[dry-run] POST ${versionUrl} body=${JSON.stringify(createBody)}`)
    }
    console.log(
      `[dry-run] PUT ${versionUrl} body=${JSON.stringify({ versionId: existingVersionId || '<NEW_VERSION_ID>', pkgId: pkgId || '<PKG_ID>', groupId: cfg.testGroupId, startTime, endTime, testDesc })}`
    )
    console.log(
      `[dry-run] PUT ${langUrl} body=${JSON.stringify({ lang: 'zh-CN', newFeatures: zhNotes })}`
    )
    console.log(
      `[dry-run] PUT ${langUrl} (${createEn ? 'with --with-en' : 'if en-US exists in AGC'}) body=${JSON.stringify({ lang: 'en-US', ...(createEn ? { appName: 'PodPilot' } : {}), newFeatures: enNotes })}`
    )
    console.log(
      `[dry-run] POST ${submitUrl} body={"versionId":"${existingVersionId || '<NEW_VERSION_ID>'}"}`
    )
    return { dryRun: true, testDesc, pkgId, zhNotes, enNotes }
  }

  const headers = await fetchAuthHeaders(cfg)
  let versionId = existingVersionId
  if (!versionId) {
    const created = await agcRequest(versionUrl, {
      method: 'POST',
      headers,
      body: JSON.stringify(createBody)
    })
    versionId = String(created?.versionId ?? '')
    if (!versionId) {
      throw new Error(`Create test version did not return versionId: ${JSON.stringify(created)}`)
    }
    console.log(`[agc:submit] Created test versionId: ${versionId}`)
  }

  const updateBody = {
    versionId,
    pkgId,
    distCountryList: 'CN',
    openTestInfo: {
      startTime,
      endTime,
      testDesc,
      testTaskInfo: {
        groupInfos: [{ groupId: cfg.testGroupId, bind: 1 }],
        displayArea: '1',
        needShareLink: 1,
        needNotify: 1
      }
    }
  }
  const updateRes = await agcWriteWithRetry('bind package', () =>
    agcRequest(versionUrl, {
      method: 'PUT',
      headers,
      body: JSON.stringify(updateBody)
    })
  )
  const languageSync = await syncAgcLanguageNewFeatures(cfg, headers, {
    zhNotes,
    enNotes,
    createEn
  })
  const submitRes = await agcWriteWithRetry('submit review', () =>
    agcRequest(submitUrl, {
      method: 'POST',
      headers,
      body: JSON.stringify({ versionId })
    })
  )
  return { submitted: true, versionId, pkgId, testDesc, updateRes, languageSync, submitRes }
}

export async function runAgcCommand(argv = process.argv.slice(2)) {
  const { flags, positionals } = parseCliArgs(argv)
  const subcommand = positionals[0] ?? 'doctor'
  const dryRun = Boolean(flags['dry-run'])
  const cfg = loadAgcConfig()

  if (subcommand === 'doctor') {
    if (dryRun) {
      printDoctorReport()
      return { dryRun: true }
    }
    const headers = await fetchAuthHeaders(cfg)
    const infoUrl = `${AGC_BASE}/api/publish/v2/app-info?appId=${encodeURIComponent(cfg.appId)}`
    const info = await agcRequest(infoUrl, { method: 'GET', headers })
    console.log(
      JSON.stringify(
        {
          ok: true,
          authMode: cfg.authMode,
          appId: cfg.appId,
          testGroupId: cfg.testGroupId,
          releaseState: info?.appInfo?.releaseState ?? null
        },
        null,
        2
      )
    )
    return { ok: true }
  }

  if (subcommand === 'upload') {
    const out = await handleUpload(cfg, flags, dryRun)
    console.log(JSON.stringify(out, null, 2))
    return out
  }

  if (subcommand === 'submit') {
    const out = await handleInviteTestSubmit(cfg, flags, dryRun)
    console.log(JSON.stringify(out, null, 2))
    return out
  }

  if (subcommand === 'cancel') {
    const cancelUrl = `${AGC_BASE}/api/publish/v3/version/on-shelf/cancel`
    let versionId = typeof flags['version-id'] === 'string' ? flags['version-id'] : ''
    if (dryRun) {
      console.log(
        `[dry-run] PUT ${cancelUrl} (header appId=${cfg.appId}) body=${JSON.stringify({ versionId: versionId || '<TEST_REVIEW_VERSION_ID>' })}`
      )
      return { dryRun: true, url: cancelUrl, versionId }
    }
    const headers = { ...(await fetchAuthHeaders(cfg)), appId: cfg.appId }
    if (!versionId) {
      const listUrl = `${AGC_BASE}/api/publish/v3/version/brief-info/list`
      const listRes = await agcRequest(listUrl, {
        method: 'POST',
        headers,
        body: JSON.stringify({ releaseType: 6, pageNum: 1, pageSize: 20 })
      })
      const target = (listRes?.versionList ?? []).find(
        (entry) => entry?.releaseType === 6 && entry?.state === 4
      )
      versionId = String(target?.versionId ?? '')
      if (!versionId) {
        throw new Error(
          `No pending HarmonyOS test review (releaseType=6, state=4) found: ${JSON.stringify(listRes)}`
        )
      }
    }
    const res = await agcRequest(cancelUrl, {
      method: 'PUT',
      headers,
      body: JSON.stringify({ versionId })
    })
    const out = { cancelled: true, versionId, res }
    console.log(JSON.stringify(out, null, 2))
    return out
  }

  if (subcommand === 'status') {
    const url = `${AGC_BASE}/api/publish/v2/app-info?appId=${encodeURIComponent(cfg.appId)}`
    if (dryRun) {
      console.log(`[dry-run] GET ${url}`)
      return { dryRun: true, url }
    }
    const headers = await fetchAuthHeaders(cfg)
    const out = await agcRequest(url, { method: 'GET', headers })
    console.log(JSON.stringify(out, null, 2))
    return out
  }

  if (subcommand === 'invite-list') {
    const url = `${AGC_BASE}/api/app-test/v1/test-group/invitation-code?groupId=${encodeURIComponent(cfg.testGroupId)}`
    if (dryRun) {
      console.log(`[dry-run] GET ${url} (header appId=${cfg.appId})`)
      return { dryRun: true, url }
    }
    const headers = { ...(await fetchAuthHeaders(cfg)), appId: cfg.appId }
    const out = await agcRequest(url, { method: 'GET', headers })
    console.log(JSON.stringify(out, null, 2))
    return out
  }

  if (subcommand === 'invite-refresh') {
    const invitationCodeInviteLimit = flags.max ? Number(flags.max) : 10000
    const invitationCodeValidDays = flags.days ? Number(flags.days) : 30
    const syncReadme = Boolean(flags['sync-readme'])
    const url = `${AGC_BASE}/api/app-test/v1/invitation-code`
    const payload = {
      groupId: cfg.testGroupId,
      invitationCodeValidDays,
      invitationCodeInviteLimit
    }
    if (dryRun) {
      const sampleUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${cfg.taskId}&invitationCode=<NEW_CODE>`
      console.log(
        `[dry-run] POST ${url} (header appId=${cfg.appId}) body=${JSON.stringify(payload)}`
      )
      console.log(`[dry-run] resulting share URL pattern: ${sampleUrl}`)
      if (syncReadme) {
        console.log(`[dry-run] would update invite URLs in ${README_PATH}`)
      }
      return { dryRun: true, payload, sampleUrl, syncReadme }
    }
    const headers = { ...(await fetchAuthHeaders(cfg)), appId: cfg.appId }
    const out = await agcRequest(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(payload)
    })
    const code = out?.invitationCode ?? out?.code ?? out?.data?.invitationCode
    if (!code) {
      throw new Error(`AGC invitation-code response did not return code: ${JSON.stringify(out)}`)
    }
    const expireDate = out?.endTime
      ? new Date(Number(out.endTime)).toISOString().slice(0, 10)
      : undefined
    const inviteUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${cfg.taskId}&invitationCode=${code}`
    const readmeSync = syncReadme
      ? syncInviteLinkInReadme({ taskId: cfg.taskId, code, expireDate })
      : null
    const summary = { code, inviteUrl, expireDate, readmeSync }
    console.log(JSON.stringify(summary, null, 2))
    return summary
  }

  throw new Error(
    `Unknown agc subcommand "${subcommand}". Expected: doctor | upload | submit | cancel | status | invite-list | invite-refresh`
  )
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await runAgcCommand()
}
