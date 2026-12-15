import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { basename, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { AGC_BASE, agcRequest, fetchAuthHeaders } from './agc-auth.mjs'
import {
  handleStopOldTestVersions,
  isInvitationCodeApiDisabledError,
  logDisabledInvitationCodeSummary,
  parseAgcShareLink,
  resolveActiveTaskId
} from './agc-test-versions.mjs'
import {
  ROOT_DIR,
  loadAgcConfig,
  parseCliArgs,
  printDoctorReport,
  readAppManifest
} from './deveco-toolchain.mjs'
import { extractAgcNewFeatures, extractAgcTestDesc, resolveReleaseNotes } from './release-notes.mjs'

const README_PATH = resolve(ROOT_DIR, 'README.md')

export function syncInviteLinkInReadme({ shareLink, taskId, code, expireDate }) {
  const raw = readFileSync(README_PATH, 'utf8')
  const parsedShare = shareLink ? parseAgcShareLink(shareLink) : null
  const linkPattern =
    /https:\/\/appgallery\.huawei\.com\/(?:link\/invite-test-wap\?taskId=[^&)\s"'`]+(?:&invitationCode=[^&)\s"'`]+)?|apptest\/join\/[^)\s"'`]+)/g
  let next = raw
  let inviteUrl
  if (parsedShare?.kind === 'apptest-join') {
    inviteUrl = parsedShare.url
    next = next.replace(linkPattern, inviteUrl)
    next = next.replace(/（邀请码[^）]*）/g, '')
  } else {
    inviteUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${taskId}&invitationCode=${code}`
    next = next.replace(linkPattern, inviteUrl)
    next = next.replace(/（邀请码 `[^`]+`/g, `（邀请码 \`${code}\``)
    if (expireDate) {
      next = next.replace(/邀请码有效期至 `[^`]+`/g, `邀请码有效期至 \`${expireDate}\``)
    }
  }
  writeFileSync(README_PATH, next)
  return { readmePath: README_PATH, inviteUrl, changed: next !== raw }
}

function finalizeInviteSummary({ resolvedTask, syncReadme, code, expireDate, extra = {} }) {
  if (resolvedTask.mode === 'apptest-join' && resolvedTask.shareLink) {
    const readmeSync = syncReadme
      ? syncInviteLinkInReadme({ shareLink: resolvedTask.shareLink })
      : null
    const summary = {
      mode: 'apptest-join',
      ...extra,
      joinId: resolvedTask.joinId,
      taskIdSource: resolvedTask.source,
      versionId: resolvedTask.versionId,
      versionName: resolvedTask.versionName,
      inviteUrl: resolvedTask.shareLink,
      readmeSync
    }
    console.log(JSON.stringify(summary, null, 2))
    return summary
  }
  const inviteUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${resolvedTask.taskId}&invitationCode=${code}`
  const readmeSync = syncReadme
    ? syncInviteLinkInReadme({ taskId: resolvedTask.taskId, code, expireDate })
    : null
  const summary = {
    code,
    taskId: resolvedTask.taskId,
    taskIdSource: resolvedTask.source,
    versionId: resolvedTask.versionId,
    versionName: resolvedTask.versionName,
    inviteUrl,
    expireDate,
    readmeSync
  }
  console.log(JSON.stringify(summary, null, 2))
  return summary
}

export async function handleUpload(cfg, flags, dryRun) {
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

const DEFAULT_APP_DESC = {
  'zh-CN':
    'PodPilot 是一款配合 Orca 桌面端使用的鸿蒙（HarmonyOS）配套客户端（社区开源项目），支持远程 AI 智能体协作、审批确认、工作区浏览与终端操作。',
  'en-US':
    'PodPilot is a HarmonyOS client for Orca Desktop (community open-source), supporting remote AI agent workflows, approvals, workspace browsing, and terminal sessions.'
}

const DEFAULT_BRIEF_INFO = {
  'zh-CN': '配合 Orca 桌面端使用的鸿蒙 AI 编程与终端协作客户端',
  'en-US': 'HarmonyOS client for Orca Desktop AI coding and terminal workflows'
}

function clampText(text, maxLen = 500) {
  const clean = String(text ?? '').trim()
  if (clean.length <= maxLen) {
    return clean
  }
  return `${clean.slice(0, Math.max(0, maxLen - 1)).trimEnd()}…`
}

export function buildAgcTestLanguageEntry({
  locale,
  existing,
  notes,
  versionName,
  fallbackAppName
}) {
  const existingDesc = typeof existing?.appDesc === 'string' ? existing.appDesc.trim() : ''
  if (existingDesc.length < 2) {
    console.warn(
      `[agc:submit] Warning: AGC app-info missing appDesc for ${locale}; falling back to default description.`
    )
  }
  const appDesc =
    existingDesc.length >= 2
      ? existingDesc
      : (DEFAULT_APP_DESC[locale] ?? DEFAULT_APP_DESC['zh-CN'])
  const existingName = typeof existing?.appName === 'string' ? existing.appName.trim() : ''
  const appName = existingName || fallbackAppName || ''
  const existingBrief = typeof existing?.briefInfo === 'string' ? existing.briefInfo.trim() : ''
  const briefInfo = existingBrief || (DEFAULT_BRIEF_INFO[locale] ?? DEFAULT_BRIEF_INFO['zh-CN'])

  let newFeatures = clampText(notes, 500)
  if (!newFeatures || newFeatures === appDesc || (briefInfo && newFeatures === briefInfo)) {
    const prefix = versionName ? `v${versionName}\n` : '更新说明\n'
    newFeatures = clampText(`${prefix}${newFeatures || '邀请测试版本更新。'}`, 500)
  }

  const entry = {
    language: locale,
    appDesc,
    newFeatures
  }
  if (appName) {
    entry.appName = appName
  }
  if (briefInfo) {
    entry.briefInfo = briefInfo
  }
  return entry
}

async function resolveTestVersionLanguages(
  cfg,
  headers,
  { versionName, zhNotes, enNotes, createEn }
) {
  const infoUrl = `${AGC_BASE}/api/publish/v2/app-info?appId=${encodeURIComponent(cfg.appId)}`
  const info = await agcRequest(infoUrl, { method: 'GET', headers })
  const byLocale = new Map()
  if (Array.isArray(info?.languages)) {
    for (const entry of info.languages) {
      const locale =
        typeof entry?.lang === 'string'
          ? entry.lang.trim()
          : typeof entry?.language === 'string'
            ? entry.language.trim()
            : ''
      if (locale) {
        byLocale.set(locale, entry)
      }
    }
  }

  const languages = [
    buildAgcTestLanguageEntry({
      locale: 'zh-CN',
      existing: byLocale.get('zh-CN'),
      notes: zhNotes,
      versionName
    })
  ]

  if (byLocale.has('en-US') || createEn) {
    languages.push(
      buildAgcTestLanguageEntry({
        locale: 'en-US',
        existing: byLocale.get('en-US'),
        notes: enNotes,
        versionName,
        fallbackAppName: 'PodPilot'
      })
    )
  } else {
    console.log(
      '[agc:submit] en-US not yet configured in AGC Console; skipped auto-creation to avoid incomplete store listing (pass --with-en after setting up en-US metadata)'
    )
  }

  return languages
}

async function agcWriteWithRetry(stepLabel, fn, maxAttempts = 24) {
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

export async function handleInviteTestSubmit(cfg, flags, dryRun) {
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
  const infoUrl = `${AGC_BASE}/api/publish/v2/app-info?appId=${encodeURIComponent(cfg.appId)}`
  const submitUrl = `${AGC_BASE}/api/publish/v2/test/app/version/submit?appId=${encodeURIComponent(cfg.appId)}`
  const createBody = { releaseType: 6, testType: 3, testDesc, onshelfSelfDetect: 1 }

  if (dryRun) {
    const dryLanguages = [
      { language: 'zh-CN', newFeatures: zhNotes, newFeaturesLength: zhNotes.length },
      ...(createEn
        ? [
            {
              language: 'en-US',
              appName: 'PodPilot',
              newFeatures: enNotes,
              newFeaturesLength: enNotes.length
            }
          ]
        : [])
    ]
    const dryUpdatePreview = {
      versionId: existingVersionId || '<NEW_VERSION_ID>',
      pkgId: pkgId || '<PKG_ID>',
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
      },
      languages: dryLanguages
    }
    if (!existingVersionId) {
      console.log(`[dry-run] POST ${versionUrl} body=${JSON.stringify(createBody)}`)
    }
    console.log(
      `[dry-run] GET ${infoUrl} (hydrate appDesc/appName/briefInfo for PUT /test/app/version languages)`
    )
    console.log(`[dry-run] PUT ${versionUrl} body=${JSON.stringify(dryUpdatePreview)}`)
    console.log(
      `[dry-run] POST ${submitUrl} body={"versionId":"${existingVersionId || '<NEW_VERSION_ID>'}"}`
    )
    return { dryRun: true, testDesc, pkgId, zhNotes, enNotes, languages: dryLanguages }
  }

  const headers = await fetchAuthHeaders(cfg)
  const languages = await resolveTestVersionLanguages(cfg, headers, {
    versionName: manifest.versionName,
    zhNotes,
    enNotes,
    createEn
  })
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
    console.log('[agc:submit] Created AppTest version')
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
    },
    languages
  }
  const updateRes = await agcWriteWithRetry('bind package', () =>
    agcRequest(versionUrl, {
      method: 'PUT',
      headers,
      body: JSON.stringify(updateBody)
    })
  )
  const submitRes = await agcWriteWithRetry('submit review', () =>
    agcRequest(submitUrl, {
      method: 'POST',
      headers,
      body: JSON.stringify({ versionId })
    })
  )
  let shareLink = null
  try {
    const versionInfoUrl = `${AGC_BASE}/api/publish/v3/app-info?appId=${encodeURIComponent(cfg.appId)}&releaseType=6&versionId=${encodeURIComponent(versionId)}`
    const versionInfo = await agcRequest(versionInfoUrl, { method: 'GET', headers })
    shareLink =
      versionInfo?.appInfo?.shareLink ?? versionInfo?.openTestInfo?.testTaskInfo?.shareLink ?? null
  } catch {
    shareLink = null
  }
  return { submitted: true, versionId, pkgId, shareLink, testDesc, languages, updateRes, submitRes }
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

  if (subcommand === 'stop-old') {
    return handleStopOldTestVersions(cfg, flags, dryRun)
  }

  if (subcommand === 'invite-sync') {
    const syncReadme = Boolean(flags['sync-readme'])
    const listUrl = `${AGC_BASE}/api/app-test/v1/test-group/invitation-code?groupId=${encodeURIComponent(cfg.testGroupId)}`
    if (dryRun) {
      const taskIdPreview =
        typeof flags['task-id'] === 'string' && flags['task-id'].trim()
          ? flags['task-id'].trim()
          : `<LATEST_ACTIVE_TASK_ID (fallback: ${cfg.taskId})>`
      console.log(
        `[dry-run] GET ${AGC_BASE}/api/publish/v3/app-info?appId=${cfg.appId}&releaseType=6&versionId=<LATEST_ACTIVE_VERSION_ID>`
      )
      console.log(`[dry-run] GET ${listUrl} (header appId=${cfg.appId})`)
      console.log(
        `[dry-run] resulting share URL pattern: https://appgallery.huawei.com/link/invite-test-wap?taskId=${taskIdPreview}&invitationCode=<ACTIVE_CODE>`
      )
      if (syncReadme) {
        console.log(`[dry-run] would update invite URLs in ${README_PATH}`)
      }
      return { dryRun: true, listUrl, syncReadme }
    }
    const baseHeaders = await fetchAuthHeaders(cfg)
    const resolvedTask = await resolveActiveTaskId(cfg, baseHeaders, flags)
    if (resolvedTask.mode === 'apptest-join' && resolvedTask.shareLink) {
      return finalizeInviteSummary({ resolvedTask, syncReadme })
    }
    let inviteRes
    try {
      inviteRes = await agcRequest(listUrl, {
        method: 'GET',
        headers: { ...baseHeaders, appId: cfg.appId }
      })
    } catch (err) {
      if (isInvitationCodeApiDisabledError(err)) {
        return logDisabledInvitationCodeSummary(resolvedTask)
      }
      throw err
    }
    const codes =
      inviteRes?.invitationCodes ??
      inviteRes?.invitationCodeList ??
      inviteRes?.data?.invitationCodes ??
      inviteRes?.data?.invitationCodeList ??
      []
    const activeCode = codes.find((entry) => entry?.status === 1) ?? codes[0]
    const code = activeCode?.invitationCode ?? activeCode?.code
    if (!code) {
      throw new Error(`No invitation code found in AGC invite-list: ${JSON.stringify(inviteRes)}`)
    }
    const expireDate = activeCode?.endTime
      ? new Date(Number(activeCode.endTime)).toISOString().slice(0, 10)
      : undefined
    return finalizeInviteSummary({ resolvedTask, syncReadme, code, expireDate })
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
      const taskIdPreview =
        typeof flags['task-id'] === 'string' && flags['task-id'].trim()
          ? flags['task-id'].trim()
          : cfg.taskId
      const sampleUrl = `https://appgallery.huawei.com/link/invite-test-wap?taskId=${taskIdPreview}&invitationCode=<NEW_CODE>`
      console.log(
        `[dry-run] POST ${url} (header appId=${cfg.appId}) body=${JSON.stringify(payload)}`
      )
      console.log(`[dry-run] resulting share URL pattern: ${sampleUrl}`)
      if (syncReadme) {
        console.log(`[dry-run] would update invite URLs in ${README_PATH}`)
      }
      return { dryRun: true, payload, sampleUrl, syncReadme }
    }
    const baseHeaders = await fetchAuthHeaders(cfg)
    const resolvedTask = await resolveActiveTaskId(cfg, baseHeaders, flags)
    if (resolvedTask.mode === 'apptest-join' && resolvedTask.shareLink) {
      return finalizeInviteSummary({
        resolvedTask,
        syncReadme,
        extra: { skippedCodeGeneration: true }
      })
    }
    const headers = { ...baseHeaders, appId: cfg.appId }
    let out
    try {
      out = await agcRequest(url, {
        method: 'POST',
        headers,
        body: JSON.stringify(payload)
      })
    } catch (err) {
      if (isInvitationCodeApiDisabledError(err)) {
        return logDisabledInvitationCodeSummary(resolvedTask)
      }
      throw err
    }
    const code = out?.invitationCode ?? out?.code ?? out?.data?.invitationCode
    if (!code) {
      throw new Error(`AGC invitation-code response did not return code: ${JSON.stringify(out)}`)
    }
    const expireDate = out?.endTime
      ? new Date(Number(out.endTime)).toISOString().slice(0, 10)
      : undefined
    return finalizeInviteSummary({ resolvedTask, syncReadme, code, expireDate })
  }

  throw new Error(
    `Unknown agc subcommand "${subcommand}". Expected: doctor | upload | submit | cancel | stop-old | status | invite-list | invite-sync | invite-refresh`
  )
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await runAgcCommand()
}
