import { createHash } from 'node:crypto'
import {
  existsSync,
  readdirSync,
  readFileSync,
  writeFileSync,
  mkdirSync,
  renameSync,
  statSync
} from 'node:fs'
import { resolve, relative, dirname } from 'node:path'
import { ROOT_DIR, HARMONY_DIR } from './deveco-toolchain.mjs'

const cache = resolve(HARMONY_DIR, '.hvigor/adapter-inputs.json')
const roots = [
  'package.json',
  'pnpm-lock.yaml',
  'tsconfig.json',
  'mobile/tsconfig.json',
  'mobile/package.json',
  'mobile/pnpm-lock.yaml',
  'mobile/scripts',
  'mobile/assets',
  'harmony/mobile-adapter',
  'harmony/scripts',
  'harmony/i18n',
  'harmony/AppScope',
  'harmony/CHANGELOG.md',
  'harmony/entry/src/main/ets',
  'harmony/entry/src/main/resources',
  'node_modules/.modules.yaml',
  'mobile/node_modules/.modules.yaml'
]

const trees = ['mobile/src', 'src/shared']
const prefix = (path) =>
  trees.some((tree) => path.startsWith(`${tree}/`)) && !path.split('/').includes('..')
function census(inputs) {
  const dirs = [...trees]
  const files = new Set(inputs.filter(prefix))
  for (const dir of dirs) {
    for (const entry of readdirSync(resolve(ROOT_DIR, dir), { withFileTypes: true })) {
      const file = `${dir}/${entry.name}`
      if (entry.isDirectory()) {
        dirs.push(file)
      } else if (
        file.startsWith('mobile/src/terminal/') ||
        file.startsWith('mobile/src/i18n/') ||
        file.startsWith('src/shared/agent-icons/') ||
        file.endsWith('.json')
      ) {
        files.add(file)
      }
    }
  }
  return { dirs, files: [...files].sort() }
}

function fingerprint({ dirs, files }) {
  const hash = createHash('sha256').update(
    JSON.stringify([
      process.version,
      process.platform,
      process.arch,
      process.env.NODE_ENV,
      ROOT_DIR,
      dirs,
      files
    ])
  )
  // Directory changes invalidate resolution when a new sibling shadows a bundled import.
  for (const dir of dirs) {
    const info = statSync(resolve(ROOT_DIR, dir), { throwIfNoEntry: false })
    if (!info?.isDirectory()) {
      return null
    }
    hash.update(JSON.stringify([info.ino, info.ctimeMs, info.mtimeMs]))
  }
  function visit(path) {
    const bytes = readFileSync(path)
    hash.update(JSON.stringify([relative(ROOT_DIR, path), bytes.length])).update(bytes)
  }
  for (const file of files) {
    const info = statSync(resolve(ROOT_DIR, file), { throwIfNoEntry: false })
    if (!info?.isFile()) {
      return null
    }
    if (file.endsWith('.generated.ts')) {
      visit(resolve(ROOT_DIR, file))
    } else {
      hash.update(JSON.stringify([info.ino, info.size, info.ctimeMs, info.mtimeMs]))
    }
  }
  for (const name of roots) {
    const path = resolve(ROOT_DIR, name)
    if (!existsSync(path)) {
      continue
    }
    if (statSync(path).isFile()) {
      visit(path)
      continue
    }
    for (const entry of readdirSync(path, { recursive: true, withFileTypes: true })) {
      if (entry.isFile() || entry.isSymbolicLink()) {
        visit(resolve(entry.parentPath, entry.name))
      }
    }
  }
  return hash.digest('hex')
}
let last
try {
  const saved = JSON.parse(readFileSync(cache, 'utf8'))
  if (
    saved?.digest &&
    Array.isArray(saved.files) &&
    Array.isArray(saved.dirs) &&
    saved.files.every(prefix) &&
    saved.dirs.every((dir) => trees.includes(dir) || prefix(dir))
  ) {
    last = saved
  }
} catch (error) {
  if (error.code !== 'ENOENT' && !(error instanceof SyntaxError)) {
    throw error
  }
}
if (last && last.digest === fingerprint(last)) {
  console.log('[harmony:dev] adapter inputs and outputs unchanged')
} else {
  const started = Date.now()
  const { adapterInputs } = await import('../mobile-adapter/generate.mjs')
  const { terminalDocumentBundle } =
    await import('../../mobile/scripts/build-terminal-document-script.mjs')
  const terminal = await terminalDocumentBundle()
  const index = census([
    ...adapterInputs,
    ...terminal.inputs.map((file) =>
      relative(ROOT_DIR, resolve(ROOT_DIR, 'mobile', file)).replaceAll('\\', '/')
    )
  ])
  mkdirSync(dirname(cache), { recursive: true })
  const tmp = `${cache}.${process.pid}`
  const digest = fingerprint(index)
  const unstable = index.files.some(
    (file) =>
      !file.endsWith('.generated.ts') && statSync(resolve(ROOT_DIR, file)).ctimeMs >= started
  )
  if (!unstable && digest) {
    writeFileSync(tmp, JSON.stringify({ ...index, digest }))
    renameSync(tmp, cache)
  }
}
