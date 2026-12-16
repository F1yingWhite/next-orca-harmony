import { build } from 'esbuild'
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import process from 'node:process'
import { pathToFileURL } from 'node:url'

const PLURAL_SUFFIX_RE = /^(.*)_(zero|one|two|few|many|other)$/
const KEY_LITERAL_RE = /['"`]([A-Za-z][\w-]*(?:\.[\w-]+)+)['"`]/g
const DYNAMIC_KEY_HEAD_RE =
  /\b(?:t|tDynamic|translate\w*|this\.store\.label|store\.label|this\.label)\(\s*(?:`([A-Za-z][\w-]*\.[\w.-]*)\$\{|['"]([A-Za-z][\w-]*\.[\w.-]*)['"]\s*\+)/g

const SOURCE_EXTENSIONS = new Set(['.ets', '.ts', '.tsx', '.js', '.jsx', '.mjs'])
const SKIP_ETS_FILES = new Set(['i18n/i18n-keys.generated.ets', 'mobile/orca-mobile.js'])
const SKIP_ADAPTER_FILES = new Set(['generate.mjs', 'harmony-globals.js', 'terminal-document.mjs'])

function readJson(filePath) {
  return JSON.parse(readFileSync(filePath, 'utf8'))
}

export function flattenCatalog(value, prefix = '', entries = new Map()) {
  if (typeof value === 'string') {
    entries.set(prefix, value)
    return entries
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    return entries
  }
  for (const [key, child] of Object.entries(value)) {
    flattenCatalog(child, prefix ? `${prefix}.${key}` : key, entries)
  }
  return entries
}

export function nestCatalog(entries) {
  const catalog = {}
  const sorted = [...entries.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
  for (const [key, value] of sorted) {
    const parts = key.split('.')
    let cursor = catalog
    for (const part of parts.slice(0, -1)) {
      if (
        typeof cursor[part] !== 'object' ||
        cursor[part] === null ||
        Array.isArray(cursor[part])
      ) {
        cursor[part] = {}
      }
      cursor = cursor[part]
    }
    cursor[parts.at(-1)] = value
  }
  return catalog
}

function deepMerge(target, source) {
  for (const [key, value] of Object.entries(source)) {
    if (
      typeof value === 'object' &&
      value !== null &&
      !Array.isArray(value) &&
      typeof target[key] === 'object' &&
      target[key] !== null &&
      !Array.isArray(target[key])
    ) {
      deepMerge(target[key], value)
    } else {
      target[key] = value
    }
  }
  return target
}

export function readSupportedUiLocales(root) {
  const uiLocalePath = path.join(root, 'src', 'shared', 'i18n', 'ui-locale.ts')
  const source = readFileSync(uiLocalePath, 'utf8')
  const list = /SUPPORTED_UI_LOCALES = \[([^\]]*)\]/.exec(source)?.[1] ?? ''
  const locales = [...list.matchAll(/'([^']+)'/g)].map((match) => match[1])
  if (locales.length === 0) {
    throw new Error(`Could not read SUPPORTED_UI_LOCALES from ${uiLocalePath}`)
  }
  return locales
}

export function loadHarmonyDomainCatalog(harmonyLocalesDir, locale) {
  const dir = path.join(harmonyLocalesDir, locale)
  const merged = {}
  if (!existsSync(dir)) {
    return merged
  }
  for (const file of readdirSync(dir)
    .filter((name) => name.endsWith('.json'))
    .sort()) {
    deepMerge(merged, readJson(path.join(dir, file)))
  }
  return merged
}

export function loadMergedLocaleCatalog(root, locale) {
  const mobileFile = path.join(root, 'mobile', 'src', 'i18n', 'locales', `${locale}.json`)
  const merged = existsSync(mobileFile) ? readJson(mobileFile) : {}
  const harmonyDelta = loadHarmonyDomainCatalog(
    path.join(root, 'harmony', 'i18n', 'locales'),
    locale
  )
  deepMerge(merged, harmonyDelta)
  return flattenCatalog(merged)
}

function walkSourceFiles(baseDir, skipRelSet) {
  const files = []
  if (!existsSync(baseDir)) {
    return files
  }
  const visit = (dir) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const fullPath = path.join(dir, entry.name)
      if (entry.isDirectory()) {
        if (entry.name !== 'node_modules' && entry.name !== '.git' && entry.name !== 'build') {
          visit(fullPath)
        }
        continue
      }
      if (!entry.isFile() || entry.name.endsWith('.d.ts')) {
        continue
      }
      if (!SOURCE_EXTENSIONS.has(path.extname(entry.name))) {
        continue
      }
      const relFromBase = path.relative(baseDir, fullPath).split(path.sep).join('/')
      if (skipRelSet.has(relFromBase)) {
        continue
      }
      files.push(fullPath)
    }
  }
  visit(baseDir)
  return files
}

export async function collectAdapterBundledDeps(root) {
  const adapterDir = path.join(root, 'harmony', 'mobile-adapter')
  const entryPoint = path.join(adapterDir, 'mobile.ts')
  if (!existsSync(entryPoint)) {
    return []
  }
  const res = await build({
    absWorkingDir: root,
    entryPoints: [entryPoint],
    bundle: true,
    format: 'esm',
    target: 'es2021',
    platform: 'browser',
    write: false,
    metafile: true,
    logLevel: 'silent',
    plugins: [
      {
        name: 'harmony-i18n-dep-trace',
        setup(b) {
          b.onResolve(
            {
              filter:
                /^(lucide-react-native|expo-crypto|expo-haptics|react-native|react|expo-secure-store|@react-native-async-storage\/async-storage|@tanstack\/react-query|@tanstack\/query-persist-client-core|@ohos\..*)$/
            },
            (args) => ({ path: args.path, external: true })
          )
          b.onResolve({ filter: /^\.\/locale-catalog-imports$/ }, (args) =>
            args.importer.endsWith('/mobile/src/i18n/mobile-i18n.ts')
              ? { path: path.join(adapterDir, 'locale-catalog.ts') }
              : undefined
          )
        }
      }
    ]
  })
  return Object.keys(res.metafile.inputs)
    .filter(
      (rel) =>
        (rel.startsWith('mobile/src/') || rel.startsWith('src/shared/')) &&
        !rel.startsWith('mobile/src/i18n/locales/')
    )
    .map((rel) => path.join(root, rel))
}

function collectReferencedKeyCandidates(files) {
  const literals = new Set()
  const dynamicPrefixes = new Set()
  for (const filePath of files) {
    const sourceText = readFileSync(filePath, 'utf8')
    for (const match of sourceText.matchAll(KEY_LITERAL_RE)) {
      literals.add(match[1])
    }
    for (const match of sourceText.matchAll(DYNAMIC_KEY_HEAD_RE)) {
      const prefix = match[1] ?? match[2]
      if (prefix) {
        dynamicPrefixes.add(prefix)
      }
    }
  }
  return { literals, dynamicPrefixes }
}

function buildGeneratedKeysEts(prunedEnEntries) {
  const keys = [...prunedEnEntries.keys()].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0))
  const unionLines = keys.map((key) => `  | ${JSON.stringify(key)}`)
  const tableLines = keys.map(
    (key) => `  ${JSON.stringify(key)}: ${JSON.stringify(prunedEnEntries.get(key))}`
  )
  return [
    '// Auto-generated by harmony/i18n/generate-i18n.mjs. Do not edit manually.',
    'export type HarmonyI18nKey =',
    `${unionLines.join('\n')};`,
    '',
    'export const HARMONY_I18N_EN: Record<string, string> = {',
    tableLines.join(',\n'),
    '};',
    ''
  ].join('\n')
}

export async function generateHarmonyI18n({
  root = path.resolve(import.meta.dirname, '../..'),
  check = false
} = {}) {
  const locales = readSupportedUiLocales(root)
  const harmonyLocalesDir = path.join(root, 'harmony', 'i18n', 'locales')
  const harmonyEn = flattenCatalog(loadHarmonyDomainCatalog(harmonyLocalesDir, 'en'))
  const mergedEn = loadMergedLocaleCatalog(root, 'en')

  const etsDir = path.join(root, 'harmony', 'entry', 'src', 'main', 'ets')
  const adapterDir = path.join(root, 'harmony', 'mobile-adapter')
  const dependencies = await collectAdapterBundledDeps(root)
  const sourceFiles = [
    ...walkSourceFiles(etsDir, SKIP_ETS_FILES),
    ...walkSourceFiles(adapterDir, SKIP_ADAPTER_FILES),
    ...dependencies
  ]
  const { literals, dynamicPrefixes } = collectReferencedKeyCandidates(sourceFiles)

  // Keep every key declared in harmony/i18n/locales/en/*.json plus referenced mobile/shared keys.
  const keptKeys = new Set(harmonyEn.keys())
  const enPluralFamilies = new Map()
  for (const key of mergedEn.keys()) {
    const match = PLURAL_SUFFIX_RE.exec(key)
    if (match) {
      const family = match[1]
      const list = enPluralFamilies.get(family) ?? []
      list.push(key)
      enPluralFamilies.set(family, list)
    }
  }

  for (const key of mergedEn.keys()) {
    if (literals.has(key)) {
      keptKeys.add(key)
      continue
    }
    for (const prefix of dynamicPrefixes) {
      if (key.startsWith(prefix)) {
        keptKeys.add(key)
        break
      }
    }
  }

  // If code references a plural family (either by base key or any _one/_other form), keep the entire family.
  const keptPluralFamilies = new Set()
  for (const literal of [...literals, ...keptKeys]) {
    const base = PLURAL_SUFFIX_RE.exec(literal)?.[1] ?? literal
    if (enPluralFamilies.has(base)) {
      keptPluralFamilies.add(base)
      for (const sibling of enPluralFamilies.get(base)) {
        keptKeys.add(sibling)
      }
    }
  }
  for (const prefix of dynamicPrefixes) {
    for (const [family, siblings] of enPluralFamilies) {
      if (family.startsWith(prefix)) {
        keptPluralFamilies.add(family)
        for (const sibling of siblings) {
          keptKeys.add(sibling)
        }
      }
    }
  }

  const prunedEnEntries = new Map()
  for (const key of [...keptKeys].sort()) {
    const val = mergedEn.get(key)
    if (typeof val === 'string' && val.length > 0) {
      prunedEnEntries.set(key, val)
    }
  }

  const generatedKeysPath = path.join(etsDir, 'i18n', 'i18n-keys.generated.ets')
  const rawfileDir = path.join(
    root,
    'harmony',
    'entry',
    'src',
    'main',
    'resources',
    'rawfile',
    'i18n'
  )
  const expectedFiles = new Map()
  expectedFiles.set(generatedKeysPath, buildGeneratedKeysEts(prunedEnEntries))

  for (const locale of locales) {
    const mergedLocale = loadMergedLocaleCatalog(root, locale)
    const pruned = new Map()
    for (const [key, value] of mergedLocale) {
      if (typeof value !== 'string' || value.trim().length === 0) {
        continue
      }
      const pluralFamily = PLURAL_SUFFIX_RE.exec(key)?.[1]
      if (keptKeys.has(key) || (pluralFamily && keptPluralFamilies.has(pluralFamily))) {
        pruned.set(key, value)
      }
    }
    const rawfilePath = path.join(rawfileDir, `${locale}.json`)
    expectedFiles.set(rawfilePath, `${JSON.stringify(nestCatalog(pruned), null, 2)}\n`)
  }

  const staleIssues = []
  if (check) {
    for (const [filePath, expectedContent] of expectedFiles) {
      if (!existsSync(filePath)) {
        staleIssues.push(`Missing generated file: ${path.relative(root, filePath)}`)
      } else if (readFileSync(filePath, 'utf8') !== expectedContent) {
        staleIssues.push(`Stale generated file: ${path.relative(root, filePath)}`)
      }
    }
    if (existsSync(rawfileDir)) {
      const expectedRawNames = new Set(locales.map((l) => `${l}.json`))
      for (const name of readdirSync(rawfileDir)) {
        if (!expectedRawNames.has(name)) {
          staleIssues.push(
            `Extra rawfile i18n file: harmony/entry/src/main/resources/rawfile/i18n/${name}`
          )
        }
      }
    }
    return {
      ok: staleIssues.length === 0,
      issues: staleIssues,
      locales,
      keyCount: prunedEnEntries.size
    }
  }

  mkdirSync(rawfileDir, { recursive: true })
  const expectedRawNames = new Set(locales.map((l) => `${l}.json`))
  for (const name of readdirSync(rawfileDir)) {
    if (!expectedRawNames.has(name)) {
      rmSync(path.join(rawfileDir, name), { force: true })
    }
  }

  let updated = 0
  for (const [filePath, content] of expectedFiles) {
    mkdirSync(path.dirname(filePath), { recursive: true })
    if (!existsSync(filePath) || readFileSync(filePath, 'utf8') !== content) {
      writeFileSync(filePath, content, 'utf8')
      updated += 1
    }
  }

  return {
    ok: true,
    issues: [],
    locales,
    keyCount: prunedEnEntries.size,
    updated,
    dependencies
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const check = process.argv.includes('--check')
  const result = await generateHarmonyI18n({ check })
  if (!result.ok) {
    for (const issue of result.issues) {
      console.error(issue)
    }
    process.exit(1)
  }
  console.log(
    check
      ? `Harmony i18n artifacts up to date (${result.keyCount} keys, ${result.locales.length} locales).`
      : `Generated Harmony i18n artifacts (${result.keyCount} keys, ${result.locales.length} locales, ${result.updated} file(s) updated).`
  )
}
