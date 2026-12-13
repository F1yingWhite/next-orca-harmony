import { AGC_BASE, agcRequest, fetchAuthHeaders } from './agc-auth.mjs'

export function extractTaskIdFromShareLink(shareLink) {
  if (typeof shareLink !== 'string' || !shareLink.trim()) {
    return null
  }
  try {
    const parsed = new URL(shareLink.trim())
    const taskId = parsed.searchParams.get('taskId')
    return taskId ? taskId.trim() : null
  } catch {
    return null
  }
}

function compareBigIntDesc(a, b) {
  try {
    const ba = BigInt(String(a ?? '0'))
    const bb = BigInt(String(b ?? '0'))
    if (bb > ba) {
      return 1
    }
    if (bb < ba) {
      return -1
    }
    return 0
  } catch {
    return String(b ?? '').localeCompare(String(a ?? ''))
  }
}

export function sortActiveTestVersions(versionList) {
  return (versionList ?? [])
    .filter((entry) => entry?.releaseType === 6 && entry?.state === 0 && entry?.versionId)
    .toSorted((a, b) => {
      const codeDiff =
        Number(b?.packageList?.[0]?.versionCode ?? 0) -
        Number(a?.packageList?.[0]?.versionCode ?? 0)
      if (codeDiff !== 0) {
        return codeDiff
      }
      const timeDiff = Number(b?.updateTime ?? 0) - Number(a?.updateTime ?? 0)
      if (timeDiff !== 0) {
        return timeDiff
      }
      return compareBigIntDesc(a.versionId, b.versionId)
    })
}

export async function listTestVersions(cfg, headers, pageSize = 50) {
  const listUrl = `${AGC_BASE}/api/publish/v3/version/brief-info/list`
  const listRes = await agcRequest(listUrl, {
    method: 'POST',
    headers: { ...headers, appId: cfg.appId },
    body: JSON.stringify({ releaseType: 6, pageNum: 1, pageSize })
  })
  return listRes?.versionList ?? []
}

export async function resolveActiveTaskId(cfg, headers, flags = {}) {
  const explicitTaskId = typeof flags['task-id'] === 'string' ? flags['task-id'].trim() : ''
  if (explicitTaskId) {
    return {
      taskId: explicitTaskId,
      source: 'flag',
      versionId: null,
      versionName: null,
      shareLink: null
    }
  }
  try {
    const versions = await listTestVersions(cfg, headers)
    const activeVersions = sortActiveTestVersions(versions)
    const latest = activeVersions[0]
    if (!latest?.versionId) {
      console.warn(
        `[agc] No active (state=0) HarmonyOS test version found; falling back to configured taskId (${cfg.taskId}).`
      )
      return {
        taskId: cfg.taskId,
        source: 'config-fallback',
        versionId: null,
        versionName: null,
        shareLink: null
      }
    }
    const versionId = String(latest.versionId)
    const infoUrl = `${AGC_BASE}/api/publish/v3/app-info?appId=${encodeURIComponent(cfg.appId)}&releaseType=6&versionId=${encodeURIComponent(versionId)}`
    const info = await agcRequest(infoUrl, { method: 'GET', headers })
    const shareLink =
      info?.appInfo?.shareLink ?? info?.openTestInfo?.testTaskInfo?.shareLink ?? null
    const taskId = extractTaskIdFromShareLink(shareLink)
    if (taskId) {
      return {
        taskId,
        source: 'agc-active-version',
        versionId,
        versionName: latest?.packageList?.[0]?.versionName ?? info?.appInfo?.versionNumber ?? null,
        shareLink
      }
    }
    console.warn(
      `[agc] Active test version ${versionId} did not return a shareLink with taskId; falling back to configured taskId (${cfg.taskId}).`
    )
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err)
    console.warn(
      `[agc] Failed to resolve active test version taskId (${msg}); falling back to configured taskId (${cfg.taskId}).`
    )
  }
  return {
    taskId: cfg.taskId,
    source: 'config-fallback',
    versionId: null,
    versionName: null,
    shareLink: null
  }
}

export async function handleStopOldTestVersions(cfg, flags, dryRun) {
  const keepVersionIdFlag =
    typeof flags['keep-version-id'] === 'string' ? flags['keep-version-id'].trim() : ''
  const stopUrl = `${AGC_BASE}/api/publish/v2/test/version/stop?appId=${encodeURIComponent(cfg.appId)}`
  if (dryRun && cfg.authMode === 'none') {
    console.log(`[dry-run] POST ${AGC_BASE}/api/publish/v3/version/brief-info/list (releaseType=6)`)
    console.log(
      `[dry-run] POST ${stopUrl} for each obsolete active (state=0) test version (keeping ${keepVersionIdFlag || 'latest active'})`
    )
    return { dryRun: true, stopUrl, keepVersionId: keepVersionIdFlag || null }
  }
  const headers = await fetchAuthHeaders(cfg)
  const versions = await listTestVersions(cfg, headers)
  const activeVersions = sortActiveTestVersions(versions)
  if (activeVersions.length === 0) {
    const out = { dryRun, kept: null, stopped: [] }
    console.log(JSON.stringify(out, null, 2))
    return out
  }
  const kept = keepVersionIdFlag
    ? activeVersions.find((entry) => String(entry.versionId) === keepVersionIdFlag)
    : activeVersions[0]
  if (!kept) {
    throw new Error(
      `--keep-version-id ${keepVersionIdFlag} is not an active (state=0) HarmonyOS test version.`
    )
  }
  const obsolete = activeVersions.filter(
    (entry) => String(entry.versionId) !== String(kept.versionId)
  )
  const describeVersion = (entry) => ({
    versionId: String(entry.versionId),
    versionName: entry?.packageList?.[0]?.versionName ?? null,
    versionCode: entry?.packageList?.[0]?.versionCode ?? null
  })
  if (dryRun) {
    for (const entry of obsolete) {
      console.log(
        `[dry-run] POST ${stopUrl} body=${JSON.stringify({ versionId: String(entry.versionId) })}`
      )
    }
    const out = {
      dryRun: true,
      kept: describeVersion(kept),
      wouldStop: obsolete.map(describeVersion)
    }
    console.log(JSON.stringify(out, null, 2))
    return out
  }
  const stopped = []
  for (const entry of obsolete) {
    const versionId = String(entry.versionId)
    const res = await agcRequest(stopUrl, {
      method: 'POST',
      headers,
      body: JSON.stringify({ versionId })
    })
    stopped.push({ ...describeVersion(entry), res })
  }
  const out = {
    dryRun: false,
    kept: describeVersion(kept),
    stopped
  }
  console.log(JSON.stringify(out, null, 2))
  return out
}
