import { existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { HARMONY_DIR } from './deveco-toolchain.mjs'

export const CHANGELOG_PATH = resolve(HARMONY_DIR, 'CHANGELOG.md')

function extractSubSection(body, headingRegex) {
  const lines = body.split(/\r?\n/)
  const collected = []
  let active = false
  for (const line of lines) {
    if (/^###\s+/.test(line)) {
      if (active) {
        break
      }
      if (headingRegex.test(line)) {
        active = true
      }
      continue
    }
    if (active) {
      collected.push(line)
    }
  }
  return collected.join('\n').trim()
}

export function parseChangelogSections(markdown) {
  const sections = []
  const lines = markdown.split(/\r?\n/)
  let current = null

  for (const line of lines) {
    const headingMatch = /^##\s+\[([^\]]+)\](?:\s*-\s*(.+))?$/.exec(line.trim())
    if (headingMatch) {
      if (current) {
        const rawBody = current.lines.join('\n').trim()
        sections.push({
          version: current.version,
          date: current.date,
          rawBody,
          zhText: extractSubSection(rawBody, /^###\s+.*中文/i),
          enText: extractSubSection(rawBody, /^###\s+.*english/i)
        })
      }
      current = {
        version: headingMatch[1].trim(),
        date: (headingMatch[2] ?? '').trim(),
        lines: []
      }
      continue
    }
    if (current) {
      current.lines.push(line)
    }
  }

  if (current) {
    const rawBody = current.lines.join('\n').trim()
    sections.push({
      version: current.version,
      date: current.date,
      rawBody,
      zhText: extractSubSection(rawBody, /^###\s+.*中文/i),
      enText: extractSubSection(rawBody, /^###\s+.*english/i)
    })
  }
  return sections
}

export function findChangelogSection(markdown, versionName) {
  const sections = parseChangelogSections(markdown)
  const cleanTarget = String(versionName ?? '')
    .replace(/^v/i, '')
    .trim()
  return sections.find(
    (s) => s.version.replace(/^v/i, '').toLowerCase() === cleanTarget.toLowerCase()
  )
}

export function resolveReleaseNotes({ versionName, notesFile, inlineNotes, allowMissing = false }) {
  if (typeof inlineNotes === 'string' && inlineNotes.trim().length > 0) {
    const clean = inlineNotes.trim()
    return {
      source: 'inline',
      version: versionName,
      rawBody: clean,
      zhText: clean,
      enText: clean
    }
  }

  if (typeof notesFile === 'string' && notesFile.trim().length > 0) {
    const resolvedPath = resolve(notesFile)
    if (!existsSync(resolvedPath)) {
      throw new Error(`Release notes file not found: ${resolvedPath}`)
    }
    const content = readFileSync(resolvedPath, 'utf8').trim()
    if (!content) {
      throw new Error(`Release notes file is empty: ${resolvedPath}`)
    }
    const zh = extractSubSection(content, /^###\s+.*中文/i)
    const en = extractSubSection(content, /^###\s+.*english/i)
    return {
      source: resolvedPath,
      version: versionName,
      rawBody: content,
      zhText: zh || content,
      enText: en || content
    }
  }

  if (existsSync(CHANGELOG_PATH)) {
    const markdown = readFileSync(CHANGELOG_PATH, 'utf8')
    const matched = findChangelogSection(markdown, versionName)
    if (matched && matched.rawBody.length > 0) {
      return {
        source: CHANGELOG_PATH,
        version: matched.version,
        rawBody: matched.rawBody,
        zhText: matched.zhText || matched.rawBody,
        enText: matched.enText || matched.rawBody
      }
    }
    if (allowMissing) {
      const unreleased = findChangelogSection(markdown, 'Unreleased')
      if (unreleased && unreleased.rawBody.length > 0) {
        return {
          source: `${CHANGELOG_PATH}#Unreleased`,
          version: versionName,
          rawBody: unreleased.rawBody,
          zhText: unreleased.zhText || unreleased.rawBody,
          enText: unreleased.enText || unreleased.rawBody
        }
      }
    }
  }

  if (allowMissing) {
    const fallback = `PodPilot v${versionName} 邀请测试版本。`
    return {
      source: 'fallback',
      version: versionName,
      rawBody: fallback,
      zhText: fallback,
      enText: `PodPilot v${versionName} test release.`
    }
  }

  throw new Error(
    `Missing release notes for version "${versionName}". Add a "## [${versionName}]" section in ${CHANGELOG_PATH} or pass --notes-file / --notes.`
  )
}

export function extractAgcNewFeatures(resolved, maxLen = 500, locale = 'zh') {
  const raw = (
    locale === 'en'
      ? resolved.enText || resolved.rawBody || ''
      : resolved.zhText || resolved.rawBody || ''
  ).trim()
  const lines = raw
    .split(/\r?\n/)
    .map((line) => line.trim())
    .map((line) => {
      const h4 = /^####\s+(.+)$/.exec(line)
      if (!h4) {
        return line
      }
      const title = h4[1].trim()
      if (!title) {
        return ''
      }
      return title.startsWith('【') && title.endsWith('】') ? title : `【${title}】`
    })
    .filter((line) => line.length > 0 && !line.startsWith('#'))
  const normalized = lines.join('\n')
  if (normalized.length <= maxLen) {
    return normalized
  }
  const kept = []
  let usedLen = 0
  for (const line of lines) {
    const nextLen = usedLen + (kept.length > 0 ? 1 : 0) + line.length
    if (nextLen > maxLen - 1) {
      break
    }
    kept.push(line)
    usedLen = nextLen
  }
  if (kept.length > 0) {
    return `${kept.join('\n').trimEnd()}…`
  }
  return `${normalized.slice(0, Math.max(0, maxLen - 1)).trimEnd()}…`
}

// AGC Console enforces a 30-character form limit on versionDescription (testDesc).
export const AGC_TEST_DESC_MAX_LEN = 30

const TRAILING_PUNCTUATION_RE = /[\s,.;:!?#→，。；：！？、·•\-–—_/\\|([（【「『《<“‘+~]+$/u
const ASCII_WORD_CHAR_RE = /^[A-Za-z0-9]$/

export function truncateAgcTestDesc(text, maxLen = AGC_TEST_DESC_MAX_LEN) {
  const normalized = String(text ?? '')
    .replace(/\s+/g, ' ')
    .trim()
  if (!normalized || maxLen <= 0) {
    return ''
  }
  const chars = Array.from(normalized)
  if (chars.length <= maxLen) {
    return normalized
  }
  if (maxLen === 1) {
    return '…'
  }
  const budget = maxLen - 1
  let kept = chars.slice(0, budget)
  if (ASCII_WORD_CHAR_RE.test(kept.at(-1)) && ASCII_WORD_CHAR_RE.test(chars[budget])) {
    let wordStart = kept.length - 1
    while (wordStart > 0 && ASCII_WORD_CHAR_RE.test(kept[wordStart - 1])) {
      wordStart -= 1
    }
    if (wordStart >= Math.ceil(budget * 0.6)) {
      kept = kept.slice(0, wordStart)
    }
  }
  let head = kept.join('').replace(TRAILING_PUNCTUATION_RE, '')
  if (!head) {
    head = chars.slice(0, budget).join('').trimEnd()
  }
  return `${head}…`
}

export function extractAgcTestDesc(resolved, versionName, maxLen = AGC_TEST_DESC_MAX_LEN) {
  const fallback = truncateAgcTestDesc(`v${versionName} PodPilot Invite Test`, maxLen)
  const raw = (resolved?.zhText || resolved?.rawBody || '').trim()
  if (!raw) {
    return fallback
  }
  const firstBullet = raw
    .split(/\r?\n/)
    .map((line) => line.trim())
    .find((line) => line.length > 0 && !line.startsWith('#'))
  if (!firstBullet) {
    return fallback
  }
  const cleanBullet = firstBullet
    .replace(/^[-*+]\s+/, '')
    .replace(/\s+/g, ' ')
    .trim()
  if (!cleanBullet) {
    return fallback
  }
  return truncateAgcTestDesc(`v${versionName} ${cleanBullet}`, maxLen)
}

export function resolveAgcTestDesc(
  overrideDesc,
  resolved,
  versionName,
  maxLen = AGC_TEST_DESC_MAX_LEN
) {
  if (typeof overrideDesc === 'string' && overrideDesc.trim().length > 0) {
    return truncateAgcTestDesc(overrideDesc, maxLen)
  }
  return extractAgcTestDesc(resolved, versionName, maxLen)
}

export function formatGitHubReleaseNotes(resolved, manifest, hapDigest) {
  const mib = (hapDigest.size / (1024 * 1024)).toFixed(1)
  const zhBlock = resolved.zhText || resolved.rawBody
  const enBlock = resolved.enText || resolved.rawBody
  return `## PodPilot v${manifest.versionName} (HarmonyOS 6.0+ / API 20+)

### 中文更新说明
${zhBlock}

### English Release Notes
${enBlock}

### 安装包校验 / Checksum
- **Asset**: \`entry-default-unsigned.hap\` (\`versionCode: ${manifest.versionCode}\`, \`versionName: ${manifest.versionName}\`, \`phone\` & \`tablet\`, \`arm64-v8a\`, \`HarmonyOS 6.0.0(${manifest.compatibleApi})+\` / target API 26)
- **Size**: \`${hapDigest.size}\` bytes (~${mib} MiB)
- **SHA-256**: \`${hapDigest.sha256}\`
`
}
