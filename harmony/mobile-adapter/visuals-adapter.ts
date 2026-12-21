import { isMobileMethodUnavailableError } from '../../mobile/src/transport/rpc/mobile-method-unavailable'
import { NATIVE_CHAT_VISUAL_MAX_BYTES } from '../../src/shared/native-chat/visuals/native-chat-visual-directive'
import type { NativeChatVisualImageCall } from '../../src/shared/native-chat/visuals/native-chat-visual-image-loading'
import type { NativeChatVisualImageLabels } from '../../src/shared/native-chat/visuals/native-chat-visual-images'
import { createNativeChatVisualShownPages } from '../../src/shared/native-chat/visuals/native-chat-visual-shown-pages'

export type HarmonyVisualImageLabels = {
  notFound: string
  notAnImage: string
  tooLarge: string
  unavailable: string
}

export type HarmonyVisualRpcResponse = {
  ok: boolean
  result?: object
  errorCode?: string
  errorMessage?: string
}

export type HarmonyVisualRpcSource = {
  sourceKey: string
  sessionId: string
  request: (
    method: string,
    params: Record<string, object | string | number | boolean>,
    timeoutMs: number
  ) => Promise<HarmonyVisualRpcResponse>
}

export type HarmonyVisualReadyResult = {
  html: string
  revision: string
  hasLocalImages: boolean
  hasRetryableImageFailure: boolean
  staticLinks: string[]
}

export type HarmonyVisualReadResult = {
  kind: 'ready' | 'refused' | 'unreachable'
  html: string
  revision: string
  hasLocalImages: boolean
  hasRetryableImageFailure: boolean
  staticLinks: string[]
}

const VISUAL_READ_TIMEOUT_MS = 15_000
const MAX_CACHE_ENTRIES = 16
const MAX_CACHE_CHARS = 4 * 1024 * 1024
const MAX_SHOWN_CHARS = 24 * 1024 * 1024
const REVISION_PATTERN = /^[0-9a-f]{16,64}$/

type CachedRawVisual = {
  html: string
  revision: string
}

type RawVisualRead =
  | { kind: 'ready'; html: string; revision: string }
  | { kind: 'refused' }
  | { kind: 'unreachable' }

let activeImageLabels: NativeChatVisualImageLabels = {
  not_found: 'Image not found',
  not_an_image: 'Not an image file',
  too_large: 'Image too large',
  unavailable: 'Image unavailable'
}

const rawCache = new Map<string, CachedRawVisual>()
const shownPages = createNativeChatVisualShownPages<CachedRawVisual>(
  MAX_SHOWN_CHARS,
  () => activeImageLabels
)
const inFlightReads = new Map<string, Promise<HarmonyVisualReadResult>>()

function buildCacheKey(sourceKey: string, sessionId: string, file: string): string {
  return JSON.stringify([sourceKey, sessionId, file])
}

function rememberRawVisual(key: string, entry: CachedRawVisual): void {
  rawCache.delete(key)
  rawCache.set(key, entry)
  let chars = 0
  for (const value of rawCache.values()) {
    chars += value.html.length
  }
  for (const [oldKey, value] of rawCache) {
    if (rawCache.size <= MAX_CACHE_ENTRIES && chars <= MAX_CACHE_CHARS) {
      break
    }
    if (oldKey === key) {
      continue
    }
    rawCache.delete(oldKey)
    chars -= value.html.length
  }
}

function emptyResult(kind: 'refused' | 'unreachable'): HarmonyVisualReadResult {
  return {
    kind,
    html: '',
    revision: '',
    hasLocalImages: true,
    hasRetryableImageFailure: false,
    staticLinks: []
  }
}

function toReadyResult(page: {
  html: string
  revision: string
  hasLocalImages: boolean
  hasRetryableImageFailure: boolean
  staticLinks: ReadonlySet<string>
}): HarmonyVisualReadyResult {
  return {
    html: page.html,
    revision: page.revision,
    hasLocalImages: page.hasLocalImages,
    hasRetryableImageFailure: page.hasRetryableImageFailure,
    staticLinks: Array.from(page.staticLinks)
  }
}

export function peekCachedVisual(
  sourceKey: string,
  sessionId: string,
  file: string
): HarmonyVisualReadyResult | null {
  const cached = shownPages.peek(buildCacheKey(sourceKey, sessionId, file))
  return cached ? toReadyResult(cached) : null
}

function createImageCall(source: HarmonyVisualRpcSource): NativeChatVisualImageCall {
  return async (params) => {
    const rpcParams: Record<string, object | string | number | boolean> = {
      sessionId: source.sessionId,
      src: params.src
    }
    if (params.knownRevision !== undefined) {
      rpcParams.knownRevision = params.knownRevision
    }
    if (params.offset !== undefined) {
      rpcParams.offset = params.offset
    }
    if (params.maxBytes !== undefined) {
      rpcParams.maxBytes = params.maxBytes
    }
    let response: HarmonyVisualRpcResponse
    try {
      response = await source.request(
        'agentSession.readVisualImage',
        rpcParams,
        VISUAL_READ_TIMEOUT_MS
      )
    } catch {
      return 'unreachable'
    }
    if (!response.ok && isMobileMethodUnavailableError(response.errorCode, response.errorMessage)) {
      return 'unsupported'
    }
    if (!response.ok || !response.result || typeof response.result !== 'object') {
      return 'unreachable'
    }
    const raw = response.result as Record<string, unknown>
    if (raw.ok === false && typeof raw.error === 'string') {
      return { ok: false, error: raw.error }
    }
    if (
      raw.ok === true &&
      typeof raw.revision === 'string' &&
      REVISION_PATTERN.test(raw.revision)
    ) {
      if (raw.unchanged === true) {
        return { ok: true, revision: raw.revision, unchanged: true }
      }
      if (
        typeof raw.mimeType === 'string' &&
        typeof raw.sizeBytes === 'number' &&
        Number.isSafeInteger(raw.sizeBytes) &&
        raw.sizeBytes >= 0 &&
        typeof raw.offset === 'number' &&
        Number.isSafeInteger(raw.offset) &&
        raw.offset >= 0 &&
        typeof raw.base64 === 'string'
      ) {
        return {
          ok: true,
          revision: raw.revision,
          mimeType: raw.mimeType,
          sizeBytes: raw.sizeBytes,
          offset: raw.offset,
          base64: raw.base64
        }
      }
    }
    return 'unreachable'
  }
}

async function readRawVisualOnce(
  source: HarmonyVisualRpcSource,
  file: string,
  key: string,
  forceRefresh: boolean
): Promise<RawVisualRead> {
  const known = forceRefresh ? undefined : rawCache.get(key)
  const rpcParams: Record<string, object | string | number | boolean> = {
    sessionId: source.sessionId,
    file
  }
  if (known) {
    rpcParams.knownRevision = known.revision
  }
  let response: HarmonyVisualRpcResponse
  try {
    response = await source.request('agentSession.readVisual', rpcParams, VISUAL_READ_TIMEOUT_MS)
  } catch {
    return { kind: 'unreachable' }
  }
  if (!response.ok && isMobileMethodUnavailableError(response.errorCode, response.errorMessage)) {
    return { kind: 'refused' }
  }
  if (!response.ok || !response.result || typeof response.result !== 'object') {
    return { kind: 'unreachable' }
  }
  const raw = response.result as Record<string, unknown>
  if (raw.ok === false && typeof raw.error === 'string') {
    rawCache.delete(key)
    return { kind: 'refused' }
  }
  if (raw.ok === true && typeof raw.revision === 'string' && REVISION_PATTERN.test(raw.revision)) {
    if (typeof raw.html === 'string' && raw.html.length <= NATIVE_CHAT_VISUAL_MAX_BYTES) {
      const entry: CachedRawVisual = { html: raw.html, revision: raw.revision }
      rememberRawVisual(key, entry)
      return { kind: 'ready', html: entry.html, revision: entry.revision }
    }
    if (raw.unchanged === true && known && known.revision === raw.revision) {
      rememberRawVisual(key, known)
      return { kind: 'ready', html: known.html, revision: known.revision }
    }
  }
  rawCache.delete(key)
  return { kind: 'unreachable' }
}

export function readHarmonyVisual(
  source: HarmonyVisualRpcSource,
  file: string,
  labels: HarmonyVisualImageLabels,
  forceRefresh?: boolean
): Promise<HarmonyVisualReadResult> {
  activeImageLabels = {
    not_found: labels.notFound,
    not_an_image: labels.notAnImage,
    too_large: labels.tooLarge,
    unavailable: labels.unavailable
  }
  const key = buildCacheKey(source.sourceKey, source.sessionId, file)
  const chatKey = buildCacheKey(source.sourceKey, source.sessionId, '')
  const refresh = forceRefresh === true
  return shownPages.join(key, undefined, () => {
    const pending = inFlightReads.get(key)
    if (pending && !refresh) {
      return pending
    }
    const work = readRawVisualOnce(source, file, key, refresh)
      .then(async (rawRead): Promise<HarmonyVisualReadResult> => {
        if (rawRead.kind !== 'ready') {
          if (rawRead.kind === 'refused') {
            shownPages.forget(key)
          }
          return emptyResult(rawRead.kind)
        }
        const inlined = await shownPages.inline(
          key,
          chatKey,
          { html: rawRead.html, revision: rawRead.revision },
          createImageCall(source)
        )
        if (inlined === 'abandoned') {
          return emptyResult('unreachable')
        }
        const ready = toReadyResult(inlined)
        return {
          kind: 'ready',
          html: ready.html,
          revision: ready.revision,
          hasLocalImages: ready.hasLocalImages,
          hasRetryableImageFailure: ready.hasRetryableImageFailure,
          staticLinks: ready.staticLinks
        }
      })
      .finally(() => {
        if (inFlightReads.get(key) === work) {
          inFlightReads.delete(key)
        }
      })
    inFlightReads.set(key, work)
    return work
  })
}
