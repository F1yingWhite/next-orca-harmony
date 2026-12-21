export declare const VISUAL_MAX_PER_MESSAGE: number
export declare const VISUAL_MIN_HEIGHT: number
export declare const VISUAL_MAX_HEIGHT: number

export type HarmonyVisualDirective = {
  file: string
  title: string
}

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

export type HarmonyVisualHeightDecision = {
  kind: 'apply' | 'defer' | 'ignore'
  height: number
  retryInMs: number
}

export type HarmonyVisualHeightGovernor = {
  decide: (reportedHeight: number, nowMs: number) => HarmonyVisualHeightDecision
}

export declare function parseVisualDirectiveLine(rawLine: string): HarmonyVisualDirective | null
export declare function stripVisualDirectiveLines(text: string): string
export declare function stripPendingVisualDirectiveTail(text: string): string
export declare function isVisualCdnOriginAllowed(rawUrl: string): boolean
export declare function createVisualChannel(): string
export declare function buildVisualSandboxDocument(
  html: string,
  channel: string,
  isDark: boolean,
  allowExternalOrigins: boolean
): string
export declare function buildVisualThemePayload(isDark: boolean, channel: string): string
export declare function clampVisualHeight(height: number): number
export declare function createVisualHeightGovernor(): HarmonyVisualHeightGovernor
export declare function peekCachedVisual(
  sourceKey: string,
  sessionId: string,
  file: string
): HarmonyVisualReadyResult | null
export declare function readHarmonyVisual(
  source: HarmonyVisualRpcSource,
  file: string,
  labels: HarmonyVisualImageLabels,
  forceRefresh?: boolean
): Promise<HarmonyVisualReadResult>
