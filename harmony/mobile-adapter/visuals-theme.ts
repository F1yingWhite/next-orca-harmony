import {
  NATIVE_CHAT_VISUAL_MAX_PER_MESSAGE,
  parseNativeChatVisualDirectiveLine,
  withoutNativeChatVisualDirectiveLines,
  withoutPendingNativeChatVisualDirectiveTail
} from '../../src/shared/native-chat/visuals/native-chat-visual-directive'
import { createNativeChatVisualHeightGovernor } from '../../src/shared/native-chat/visuals/native-chat-visual-height-governor'
import {
  buildNativeChatVisualDocument,
  clampNativeChatVisualHeight,
  NATIVE_CHAT_VISUAL_CDN_ORIGINS,
  NATIVE_CHAT_VISUAL_MAX_HEIGHT,
  NATIVE_CHAT_VISUAL_MIN_HEIGHT,
  nativeChatVisualThemeMessage,
  newNativeChatVisualChannel,
  type NativeChatVisualTheme
} from '../../src/shared/native-chat/visuals/native-chat-visual-shell'

export const VISUAL_MAX_PER_MESSAGE: number = NATIVE_CHAT_VISUAL_MAX_PER_MESSAGE
export const VISUAL_MIN_HEIGHT: number = NATIVE_CHAT_VISUAL_MIN_HEIGHT
export const VISUAL_MAX_HEIGHT: number = NATIVE_CHAT_VISUAL_MAX_HEIGHT

export type HarmonyVisualDirective = {
  file: string
  title: string
}

export type HarmonyVisualHeightDecision = {
  kind: 'apply' | 'defer' | 'ignore'
  height: number
  retryInMs: number
}

export type HarmonyVisualHeightGovernor = {
  decide: (reportedHeight: number, nowMs: number) => HarmonyVisualHeightDecision
}

const CDN_ORIGIN_SET: ReadonlySet<string> = new Set<string>(NATIVE_CHAT_VISUAL_CDN_ORIGINS)

function buildVisualTheme(isDark: boolean): NativeChatVisualTheme {
  if (isDark) {
    return {
      colorScheme: 'dark',
      tokens: {
        '--background': '#151515',
        '--foreground': '#fafafa',
        '--card': '#262626',
        '--card-foreground': '#fafafa',
        '--popover': '#262626',
        '--popover-foreground': '#fafafa',
        '--primary': '#e5e5e5',
        '--primary-foreground': '#0a0a0a',
        '--secondary': '#262626',
        '--secondary-foreground': '#fafafa',
        '--muted': '#262626',
        '--muted-foreground': '#acacac',
        '--accent': '#333336',
        '--accent-foreground': '#fafafa',
        '--destructive': '#ff6568',
        '--destructive-foreground': '#450a0a',
        '--border': 'rgba(255, 255, 255, 0.12)',
        '--input': '#52525b',
        '--ring': '#8f8f8f',
        '--radius': '10px',
        '--chart-1': '#8ec5ff',
        '--chart-2': '#2b7fff',
        '--chart-3': '#155dfc',
        '--chart-4': '#1447e6',
        '--chart-5': '#193cb8',
        '--font-sans': "'HarmonyOS Sans', -apple-system, system-ui, Roboto, sans-serif",
        '--font-mono': "'SF Mono', Menlo, Consolas, monospace"
      }
    }
  }
  return {
    colorScheme: 'light',
    tokens: {
      '--background': '#ffffff',
      '--foreground': '#0a0a0a',
      '--card': '#fafafa',
      '--card-foreground': '#0a0a0a',
      '--popover': '#ffffff',
      '--popover-foreground': '#0a0a0a',
      '--primary': '#171717',
      '--primary-foreground': '#ffffff',
      '--secondary': '#f5f5f5',
      '--secondary-foreground': '#0a0a0a',
      '--muted': '#f5f5f5',
      '--muted-foreground': '#525252',
      '--accent': '#efeff4',
      '--accent-foreground': '#0a0a0a',
      '--destructive': '#e40014',
      '--destructive-foreground': '#ffffff',
      '--border': '#e5e5e5',
      '--input': '#737373',
      '--ring': '#696969',
      '--radius': '10px',
      '--chart-1': '#8ec5ff',
      '--chart-2': '#2b7fff',
      '--chart-3': '#155dfc',
      '--chart-4': '#1447e6',
      '--chart-5': '#193cb8',
      '--font-sans': "'HarmonyOS Sans', -apple-system, system-ui, Roboto, sans-serif",
      '--font-mono': "'SF Mono', Menlo, Consolas, monospace"
    }
  }
}

export function parseVisualDirectiveLine(rawLine: string): HarmonyVisualDirective | null {
  const parsed = parseNativeChatVisualDirectiveLine(rawLine)
  if (!parsed) {
    return null
  }
  return { file: parsed.file, title: parsed.title ?? '' }
}

export function stripVisualDirectiveLines(text: string): string {
  return withoutNativeChatVisualDirectiveLines(text)
}

export function stripPendingVisualDirectiveTail(text: string): string {
  return withoutPendingNativeChatVisualDirectiveTail(text)
}

const CDN_HTTPS_HOST_PATTERN = /^https:\/\/([a-z0-9.-]+)(?::443)?(?:[/?#]|$)/i

export function isVisualCdnOriginAllowed(rawUrl: string): boolean {
  const match = CDN_HTTPS_HOST_PATTERN.exec(rawUrl)
  if (!match) {
    return false
  }
  return CDN_ORIGIN_SET.has(`https://${match[1].toLowerCase()}`)
}

export function createVisualChannel(): string {
  return newNativeChatVisualChannel()
}

export function buildVisualSandboxDocument(
  html: string,
  channel: string,
  isDark: boolean,
  allowExternalOrigins: boolean
): string {
  return buildNativeChatVisualDocument({
    html,
    channel,
    theme: buildVisualTheme(isDark),
    allowExternalOrigins
  })
}

export function buildVisualThemePayload(isDark: boolean, channel: string): string {
  return JSON.stringify(nativeChatVisualThemeMessage(buildVisualTheme(isDark), channel))
}

export function clampVisualHeight(height: number): number {
  return clampNativeChatVisualHeight(height)
}

export function createVisualHeightGovernor(): HarmonyVisualHeightGovernor {
  const governor = createNativeChatVisualHeightGovernor()
  return {
    decide: (reportedHeight: number, nowMs: number): HarmonyVisualHeightDecision => {
      const decision = governor.decide(reportedHeight, nowMs)
      if (decision.kind === 'apply') {
        return { kind: 'apply', height: decision.height, retryInMs: 0 }
      }
      if (decision.kind === 'defer') {
        return { kind: 'defer', height: 0, retryInMs: decision.retryInMs }
      }
      return { kind: 'ignore', height: 0, retryInMs: 0 }
    }
  }
}
