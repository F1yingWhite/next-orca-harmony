import { build } from 'esbuild'
import { terminalDocument } from './terminal-document.mjs'
import { generateHarmonyI18n } from '../i18n/generate-i18n.mjs'
import { dirname, resolve, relative } from 'node:path'
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdirSync } from 'node:fs'
import {
  CHANGELOG_PATH,
  findChangelogSection,
  parseChangelogSections
} from '../scripts/release-notes.mjs'
import { createElement } from 'react'
import {
  Columns2,
  CopyX,
  Eraser,
  History,
  MessageSquare,
  Monitor,
  Pencil,
  Smartphone,
  SquareChevronRight,
  Timer,
  X,
  SlidersHorizontal,
  Settings,
  ChevronLeft,
  ChevronRight,
  ListTodo,
  Bell,
  Folder,
  GitBranch,
  GitPullRequest,
  Pin,
  Laptop,
  Plus,
  Terminal,
  CircleUserRound
} from 'lucide-react'
import { renderToStaticMarkup } from 'react-dom/server'

const here = import.meta.dirname
const root = resolve(here, '../..')
const main = resolve(here, '../entry/src/main')
function write(path, content) {
  mkdirSync(dirname(path), { recursive: true })
  if (!existsSync(path) || readFileSync(path, 'utf8') !== content) {
    writeFileSync(path, content)
  }
}
const mascotDir = resolve(root, 'mobile/assets/bot-mascots')
const mascotResources = []
for (const file of readdirSync(mascotDir)
  .filter((name) => name.endsWith('.webp'))
  .sort()) {
  const id = file.slice(0, -5)
  const name = `bot_${id.toLowerCase()}`
  const dest = resolve(main, 'resources/base/media', `${name}.webp`)
  const bytes = readFileSync(resolve(mascotDir, file))
  mkdirSync(dirname(dest), { recursive: true })
  if (!existsSync(dest) || !bytes.equals(readFileSync(dest))) {
    writeFileSync(dest, bytes)
  }
  mascotResources.push(`  '${id}': $r('app.media.${name}')`)
}
write(
  resolve(main, 'ets/mobile/bot-mascots.ets'),
  `export const BOT_MASCOTS: Record<string, Resource> = {\n${mascotResources.join(',\n')}\n};\n`
)
const adapter = {
  name: 'harmony-platform',
  setup(b) {
    b.onResolve({ filter: /^lucide-react-native$/ }, () => ({
      path: resolve(root, 'node_modules/lucide-react/dist/esm/lucide-react.js')
    }))
    b.onResolve({ filter: /^expo-crypto$/ }, () => ({ path: 'crypto', namespace: 'harmony' }))
    b.onLoad({ filter: /^crypto$/, namespace: 'harmony' }, () => ({
      contents:
        "import cryptoFramework from '@ohos.security.cryptoFramework';export const getRandomBytes=n=>cryptoFramework.createRandom().generateRandomSync(n).data"
    }))
    b.onResolve({ filter: /^react-native$/ }, () => ({
      path: 'react-native',
      namespace: 'harmony-stub'
    }))
    b.onResolve({ filter: /^react$/ }, () => ({ path: 'react', namespace: 'harmony-stub' }))
    b.onResolve({ filter: /^expo-secure-store$/ }, () => ({
      path: 'expo-secure-store',
      namespace: 'harmony-stub'
    }))
    b.onResolve({ filter: /^expo-haptics$/ }, () => ({
      path: 'expo-haptics',
      namespace: 'harmony-stub'
    }))
    b.onResolve({ filter: /^@react-native-async-storage\/async-storage$/ }, () => ({
      path: 'async-storage',
      namespace: 'harmony-stub'
    }))
    b.onResolve({ filter: /^@tanstack\/react-query$/ }, () => ({
      path: 'tanstack-react-query',
      namespace: 'harmony-stub'
    }))
    b.onResolve({ filter: /^@tanstack\/query-persist-client-core$/ }, () => ({
      path: 'tanstack-query-persist-client-core',
      namespace: 'harmony-stub'
    }))
    b.onLoad({ filter: /.*/, namespace: 'harmony-stub' }, (a) => ({
      contents:
        a.path === 'react'
          ? 'export const useCallback=fn=>fn;export const useEffect=()=>{};export const useMemo=fn=>fn();export const useRef=v=>({current:v});export const useState=v=>[typeof v==="function"?v():v,()=>{}];export const useSyncExternalStore=(_s,g)=>g();export const createContext=d=>({Provider:()=>null});export const useContext=()=>({});export const forwardRef=fn=>fn;export const createElement=()=>null;export const Fragment=Symbol("Fragment");export const useId=()=>"";export default {useCallback,useEffect,useMemo,useRef,useState,useSyncExternalStore,createContext,useContext,forwardRef,createElement,Fragment,useId};'
          : a.path === 'react-native'
            ? "export const Platform={OS:'harmony',select:o=>o.default??o.android??o.ios};export const AppState={currentState:'active',addEventListener:()=>({remove(){}})};"
            : a.path === 'expo-secure-store'
              ? "export const WHEN_UNLOCKED_THIS_DEVICE_ONLY='WHEN_UNLOCKED_THIS_DEVICE_ONLY';export const getItemAsync=async()=>null;export const setItemAsync=async(k)=>{throw new Error('expo-secure-store.setItemAsync is unsupported on HarmonyOS (key='+String(k)+')');};export const deleteItemAsync=async(k)=>{throw new Error('expo-secure-store.deleteItemAsync is unsupported on HarmonyOS (key='+String(k)+')');};"
              : a.path === 'expo-haptics'
                ? "const emitHaptic=(kind,value)=>{const fn=globalThis.__orcaHarmonyHaptics;if(typeof fn==='function'){try{fn(kind,value);}catch{}}};export const ImpactFeedbackStyle={Light:'Light',Medium:'Medium',Heavy:'Heavy'};export const NotificationFeedbackType={Success:'Success',Warning:'Warning',Error:'Error'};export const AndroidHaptics={Long_Press:'Long_Press',Gesture_Start:'Gesture_Start',Gesture_End:'Gesture_End',Confirm:'Confirm',Reject:'Reject',Clock_Tick:'Clock_Tick',Segment_Tick:'Segment_Tick',Segment_Frequent_Tick:'Segment_Frequent_Tick'};export const impactAsync=async(style)=>{emitHaptic('impact',style);};export const selectionAsync=async()=>{emitHaptic('selection','selection');};export const notificationAsync=async(type)=>{emitHaptic('notification',type);};export const performAndroidHapticsAsync=async(type)=>{emitHaptic('android',type);};"
                : a.path === 'tanstack-react-query'
                  ? 'export const hashKey=key=>JSON.stringify(key);export const replaceEqualDeep=(_a,b)=>b;'
                  : a.path === 'tanstack-query-persist-client-core'
                    ? 'export const experimental_createQueryPersister=()=>({persisterFn:(fn)=>fn,persistQuery:async()=>{},restoreQuery:async()=>undefined,removePersistedQuery:async()=>{}});'
                    : "const s={getItem:async()=>null,setItem:async(k)=>{throw new Error('AsyncStorage.setItem is unsupported on HarmonyOS (key='+String(k)+')');},removeItem:async(k)=>{throw new Error('AsyncStorage.removeItem is unsupported on HarmonyOS (key='+String(k)+')');}};export default s;"
    }))
    b.onResolve({ filter: /^@ohos\./ }, (a) => ({ path: a.path, external: true }))
    b.onResolve({ filter: /^\.\/locale-catalog-imports$/ }, (a) =>
      a.importer.replaceAll('\\', '/').endsWith('/mobile/src/i18n/mobile-i18n.ts')
        ? { path: resolve(here, 'locale-catalog.ts') }
        : undefined
    )
  }
}
const runtime = await build({
  metafile: true,
  entryPoints: [resolve(here, 'mobile.ts')],
  bundle: true,
  format: 'esm',
  target: 'es2021',
  platform: 'browser',
  legalComments: 'inline',
  write: false,
  plugins: [adapter],
  define: { 'process.env.NODE_ENV': '"production"' },
  inject: [resolve(here, 'harmony-globals.js')]
})
write(resolve(main, 'ets/mobile/orca-mobile.js'), runtime.outputFiles[0].text)

// Evaluate the shipped icon components and theme at build time. Only their static resources enter the HAP.
const assets = await build({
  metafile: true,
  stdin: {
    contents:
      "export {ClaudeIcon, MiniMaxIcon, OpenAIIcon} from './mobile/src/components/icons/AgentIcons'; export {HOME_TAB_ICONS} from './mobile/src/home/tabs/home-tab-icons'; export {HOME_TABS} from './mobile/src/home/tabs/home-tabs'; export {paletteForScheme,type as typography,layout} from './mobile/src/theme/mobile-theme';",
    resolveDir: root
  },
  tsconfigRaw: { compilerOptions: { jsx: 'react' } },
  jsx: 'transform',
  jsxFactory: 'createElement',
  bundle: true,
  write: false,
  format: 'esm',
  plugins: [
    {
      name: 'build-time-elements',
      setup(b) {
        b.onResolve({ filter: /^\.\/locale-catalog-imports$/ }, (a) =>
          a.importer.replaceAll('\\', '/').endsWith('/mobile/src/i18n/mobile-i18n.ts')
            ? { path: resolve(here, 'locale-catalog.ts') }
            : undefined
        )
        b.onResolve({ filter: /use-mobile-color-scheme$/ }, () => ({
          path: 'palette',
          namespace: 'static'
        }))
        b.onResolve({ filter: /^(react|react-native-svg|react-native-reanimated)$/ }, (a) => ({
          path: a.path,
          namespace: 'static'
        }))
        b.onLoad({ filter: /.*/, namespace: 'static' }, (a) => ({
          contents:
            a.path === 'react'
              ? "export const useId=()=>'static';"
              : a.path === 'react-native-svg'
                ? "export default 'svg';export const Path='path',Ellipse='ellipse',Defs='defs',LinearGradient='linearGradient',Stop='stop';"
                : a.path === 'palette'
                  ? 'export const useMobileColors=()=>globalThis.__orcaIconColors;'
                  : 'export const Easing={bezier(){}};'
        }))
      }
    }
  ]
})
const source = assets.outputFiles[0].text
globalThis.__orcaCreateElement = createElement
const reactBinding =
  'const createElement=globalThis.__orcaCreateElement, React={createElement,Fragment:Symbol.for("react.fragment")};'
const moduleUrl = Buffer.from([reactBinding, source].join('\n')).toString('base64')
const {
  ClaudeIcon,
  MiniMaxIcon,
  OpenAIIcon,
  HOME_TAB_ICONS,
  HOME_TABS,
  paletteForScheme,
  typography,
  layout
} = await import(`data:text/javascript;base64,${moduleUrl}`)
const agentAssets = await build({
  metafile: true,
  entryPoints: [resolve(root, 'mobile/src/components/icons/mobile-agent-icon-assets.ts')],
  bundle: true,
  format: 'esm',
  write: false,
  outdir: 'icons',
  assetNames: '[name]',
  loader: { '.png': 'file' }
})
const assetSource = agentAssets.outputFiles.find((file) => file.path.endsWith('.js')).text
const { MOBILE_AGENT_ICON_ASSETS } = await import(
  `data:text/javascript;base64,${Buffer.from(assetSource).toString('base64')}`
)
const agentMap = {
  codex: 'agent_codex',
  claude: 'agent_claude',
  'claude-agent-teams': 'agent_claude'
}
for (const [id, file] of Object.entries(MOBILE_AGENT_ICON_ASSETS)) {
  const name = `agent_${file.split('/').pop().slice(0, -4).replaceAll('-', '_')}`
  const dest = resolve(main, 'resources/base/media', `${name}.png`)
  const bytes = readFileSync(resolve(root, 'src/shared/agent-icons', file))
  if (!existsSync(dest) || !bytes.equals(readFileSync(dest))) {
    writeFileSync(dest, bytes)
  }
  agentMap[id] = name
}
agentMap.deepseek = agentMap.dsb = agentMap.dsh
agentMap['opencode-go'] = agentMap.opencode
agentMap.minimax = 'agent_minimax'
agentMap['claude-code'] = agentMap.claude
agentMap.claudecode = agentMap.claude
agentMap['codex-cli'] = agentMap.codex
agentMap.openai = agentMap.codex
agentMap['gemini-cli'] = agentMap.gemini
agentMap['opencode-cli'] = agentMap.opencode
agentMap['github-copilot'] = agentMap.copilot
agentMap['cursor-agent'] = agentMap.cursor
write(
  resolve(main, 'ets/mobile/agent-icons.ets'),
  `export const AGENT_ICONS: Record<string, Resource> = {\n${Object.entries(agentMap)
    .map(([id, name]) => `  '${id}': $r('app.media.${name}')`)
    .join(
      ',\n'
    )}\n};\n\nexport function resolveAgentIcon(agentOrProvider: string): Resource | undefined {\n  const raw = agentOrProvider.trim().toLowerCase();\n  if (!raw) {\n    return undefined;\n  }\n  const direct = AGENT_ICONS[raw];\n  if (direct) {\n    return direct;\n  }\n  const normalized = raw.replace(/[\\s_]+/g, '-');\n  const byNormalized = AGENT_ICONS[normalized];\n  if (byNormalized) {\n    return byNormalized;\n  }\n  const strippedDigits = normalized.replace(/\\d+$/, '');\n  if (AGENT_ICONS[strippedDigits]) {\n    return AGENT_ICONS[strippedDigits];\n  }\n  const strippedSuffix = strippedDigits.replace(/-(cli|code|agent)$/, '');\n  return AGENT_ICONS[strippedSuffix];\n}\n`
)
for (const [dir, scheme] of [
  ['base', 'light'],
  ['dark', 'dark']
]) {
  const palette = paletteForScheme(scheme)
  globalThis.__orcaIconColors = palette
  for (const [name, component] of [
    ['codex', OpenAIIcon],
    ['claude', ClaudeIcon],
    ['minimax', MiniMaxIcon]
  ]) {
    const svg = renderToStaticMarkup(createElement(component, { size: 16 })).replace(
      '<svg ',
      '<svg xmlns="http://www.w3.org/2000/svg" '
    )
    write(resolve(main, `resources/${dir}/media/agent_${name}.svg`), `${svg}\n`)
  }
  for (const id of HOME_TABS) {
    for (const active of [false, true]) {
      const svg = renderToStaticMarkup(
        createElement(HOME_TAB_ICONS[id], {
          size: 24,
          color: active ? palette.textPrimary : palette.textMuted,
          active
        })
      ).replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" ')
      write(
        resolve(main, `resources/${dir}/media/tab_${id}${active ? '_selected' : ''}.svg`),
        `${svg}\n`
      )
    }
  }
  for (const [id, icon] of Object.entries({
    columns: Columns2,
    copyx: CopyX,
    erase: Eraser,
    history: History,
    chat: MessageSquare,
    desktop: Monitor,
    rename: Pencil,
    phone: Smartphone,
    quick: SquareChevronRight,
    timer: Timer,
    close: X,
    bell: Bell,
    folder: Folder,
    branch: GitBranch,
    pr: GitPullRequest,
    pin: Pin,
    filter: SlidersHorizontal,
    settings: Settings,
    back: ChevronLeft,
    next: ChevronRight,
    tasks: ListTodo,
    laptop: Laptop,
    plus: Plus,
    terminal: Terminal,
    bot: CircleUserRound
  })) {
    const svg = renderToStaticMarkup(
      createElement(icon, { size: 24, color: palette.textPrimary, strokeWidth: 1.6 })
    )
    write(resolve(main, `resources/${dir}/media/orca_${id}.svg`), `${svg}\n`)
  }
}
const dimensions = Object.entries(typography).flatMap(([key, style]) =>
  style.fontSize
    ? [
        { name: `orca_${key.toLowerCase()}_size`, value: `${style.fontSize}fp` },
        { name: `orca_${key.toLowerCase()}_line`, value: `${style.lineHeight}fp` }
      ]
    : []
)
dimensions.push({ name: 'orca_screen_inset', value: `${layout.screenInset}vp` })
write(
  resolve(main, 'resources/base/element/orca_dimensions.json'),
  `${JSON.stringify({ float: dimensions }, null, 2)}\n`
)
delete globalThis.__orcaCreateElement
const HARMONY_SCHEME_COLORS = {
  light: {
    start_window_background: '#1D5274',
    orca_accent: '#EFEFF4',
    orca_pressed: '#14000000',
    orca_selected: '#1A225BE3',
    orca_scrim: '#47000000',
    orca_button_primary_bg: '#225BE3',
    orca_button_primary_fg: '#FFFFFF',
    orca_button_secondary_bg: '#EFEFF4',
    orca_button_secondary_fg: '#0A0A0A',
    orca_dpad_surface: '#E8F4F6FA',
    orca_dpad_key_bg: '#1A0A0A0A',
    orca_shadow_floating: '#26000000',
    orca_shadow_fab: '#38000000',
    orca_answer_card_surface: '#FFFFFF',
    orca_answer_card_border: '#380A0A0A',
    orca_answer_card_inset: '#F5F5F5',
    orca_answer_card_row: '#ECECEC',
    orca_answer_card_text_secondary: '#404040',
    orca_answer_card_destructive_text: '#C10012',
    orca_glass_surface: '#CCFFFFFF',
    orca_glass_sheet: '#D9F5F5F7',
    orca_luminous_border: '#66FFFFFF',
    orca_glow_blue: '#33225BE3',
    orca_glow_question: '#33D97706',
    orca_glow_destructive: '#33C10012'
  },
  dark: {
    start_window_background: '#0F2C40',
    orca_accent: '#333336',
    orca_pressed: '#1FFFFFFF',
    orca_selected: '#2E3276F2',
    orca_scrim: '#66000000',
    orca_input_border: '#52525B',
    orca_merge_green: '#22C55E',
    orca_button_primary_bg: '#3276F2',
    orca_button_primary_fg: '#FFFFFF',
    orca_button_secondary_bg: '#2C2C2E',
    orca_button_secondary_fg: '#FAFAFA',
    orca_dpad_surface: '#D91E222A',
    orca_dpad_key_bg: '#33FFFFFF',
    orca_shadow_floating: '#52000000',
    orca_shadow_fab: '#66000000',
    orca_answer_card_surface: '#2E2E2E',
    orca_answer_card_border: '#4D4D4D',
    orca_answer_card_inset: '#1F1F1F',
    orca_answer_card_row: '#3C3C3C',
    orca_answer_card_text_secondary: '#CDCDCD',
    orca_answer_card_destructive_text: '#FF8080',
    orca_glass_surface: '#B8202024',
    orca_glass_sheet: '#CC1C1C1F',
    orca_luminous_border: '#38FFFFFF',
    orca_glow_blue: '#4D3276F2',
    orca_glow_question: '#4DF59E0B',
    orca_glow_destructive: '#4DFF5555'
  }
}
for (const [dir, scheme] of [
  ['base', 'light'],
  ['dark', 'dark']
]) {
  const palette = paletteForScheme(scheme)
  const overrides = HARMONY_SCHEME_COLORS[scheme]
  const mapping = {
    start_window_background: 'bgBase',
    orca_grouped: 'groupedPage',
    orca_background: 'bgBase',
    orca_foreground: 'textPrimary',
    orca_card: 'sheetGroup',
    orca_blue: 'accentBlue',
    orca_green: 'statusGreen',
    orca_working: 'agentWorking',
    orca_done: 'agentDone',
    orca_question: 'agentQuestion',
    orca_panel: 'bgPanel',
    orca_primary: 'surfaceBright',
    orca_primary_foreground: 'bgBase',
    orca_muted: 'textSecondary',
    orca_accent: 'bgRaised',
    orca_border: 'borderSubtle',
    orca_destructive: 'statusRed',
    orca_terminal: 'terminalBg',
    orca_terminal_foreground: null,
    orca_surface_raised: 'bgRaised',
    orca_sheet_surface: 'sheetSurface',
    orca_sheet_group: 'sheetGroup',
    orca_separator: 'separator',
    orca_translucent_fill: 'translucentFill',
    orca_input_border: 'inputBorder',
    orca_floating_border: 'floatingCardBorder',
    orca_chat_canvas: 'chatCanvas',
    orca_chat_panel: 'chatPanel',
    orca_chat_user_surface: 'chatUserSurface',
    orca_chat_user_border: 'chatUserBorder',
    orca_composer_surface: 'composerSurface',
    orca_composer_border: 'composerBorder',
    orca_composer_control: 'composerControl',
    orca_text_tertiary: 'textMuted',
    orca_question_text: 'agentQuestionText',
    orca_question_tint: 'agentQuestionTint',
    orca_on_question: 'onAgentQuestion',
    orca_on_destructive: 'onStatusRed',
    orca_merge_green: 'mergeGreen',
    orca_status_purple: 'statusPurple',
    orca_skill_token: 'skillToken',
    orca_skill_token_bg: 'skillTokenSurface',
    orca_git_added: 'gitDecorationAdded',
    orca_git_deleted: 'gitDecorationDeleted',
    orca_git_modified: 'gitDecorationModified',
    orca_diff_added_bg: 'diffAddedBg',
    orca_diff_deleted_bg: 'diffDeletedBg',
    orca_diff_added_sign: 'diffAddedSign',
    orca_diff_deleted_sign: 'diffDeletedSign',
    orca_diff_fold_bg: 'diffFoldBg',
    orca_diff_fold_text: 'diffFoldText'
  }
  const color = Object.entries(mapping).map(([name, key]) => {
    let value = overrides[name] ?? (key ? palette[key] : '#F0F0F0')
    const rgba = /^rgba\((\d+), (\d+), (\d+), ([\d.]+)\)$/.exec(value)
    if (rgba) {
      const channels = [Math.round(Number(rgba[4]) * 255), ...rgba.slice(1, 4).map(Number)]
      value = `#${channels.map((n) => n.toString(16).padStart(2, '0')).join('')}`
    }
    return { name, value }
  })
  for (const [name, value] of Object.entries(overrides)) {
    if (!(name in mapping)) {
      color.push({ name, value })
    }
  }
  write(
    resolve(main, 'resources', dir, 'element/color.json'),
    `${JSON.stringify({ color }, null, 2)}\n`
  )
}

const terminalInputs = []
write(
  resolve(main, 'resources/rawfile/terminal.html'),
  await terminalDocument(root, terminalInputs)
)

const appJson5Path = resolve(here, '../AppScope/app.json5')
const appJson5Raw = readFileSync(appJson5Path, 'utf8')
const versionNameMatch = /\bversionName\s*:\s*['"]([^'"]+)['"]/.exec(appJson5Raw)
const versionCodeMatch = /\bversionCode\s*:\s*(\d+)/.exec(appJson5Raw)
if (!versionNameMatch || !versionCodeMatch) {
  throw new Error(`Missing versionName or versionCode in ${appJson5Path}`)
}
write(
  resolve(main, 'ets/protocol/build-version.generated.ets'),
  `// Auto-generated from harmony/AppScope/app.json5 by harmony/mobile-adapter/generate.mjs\n` +
    `export const BUILD_VERSION_NAME = '${versionNameMatch[1]}';\n` +
    `export const BUILD_VERSION_CODE = ${Number(versionCodeMatch[1])};\n`
)

let releaseNotesVersion = versionNameMatch[1]
let releaseNotesZh = ''
let releaseNotesEn = ''
if (existsSync(CHANGELOG_PATH)) {
  const changelogRaw = readFileSync(CHANGELOG_PATH, 'utf8')
  const matchedSection =
    findChangelogSection(changelogRaw, versionNameMatch[1]) ??
    parseChangelogSections(changelogRaw).find((s) => s.version.toLowerCase() !== 'unreleased')
  if (matchedSection) {
    releaseNotesVersion = matchedSection.version
    releaseNotesZh = matchedSection.zhText || matchedSection.rawBody
    releaseNotesEn = matchedSection.enText || matchedSection.rawBody
  }
}
write(
  resolve(main, 'ets/protocol/release-notes.generated.ets'),
  `// Auto-generated from harmony/CHANGELOG.md by harmony/mobile-adapter/generate.mjs\n` +
    `export const RELEASE_NOTES_VERSION = ${JSON.stringify(releaseNotesVersion)};\n` +
    `export const RELEASE_NOTES_ZH = ${JSON.stringify(releaseNotesZh)};\n` +
    `export const RELEASE_NOTES_EN = ${JSON.stringify(releaseNotesEn)};\n`
)

const catalog = await generateHarmonyI18n({ root })
console.log(
  `Generated Harmony i18n artifacts (${catalog.keyCount} keys, ${catalog.locales.length} locales, ${catalog.updated} file(s) updated).`
)
export const adapterInputs = [
  ...[runtime, assets, agentAssets].flatMap((result) =>
    Object.keys(result.metafile.inputs).map((file) => resolve(file))
  ),
  ...catalog.dependencies,
  ...terminalInputs
]
  .map((file) => relative(root, file).replaceAll('\\', '/'))
  .filter((file) => file.startsWith('mobile/src/') || file.startsWith('src/shared/'))
