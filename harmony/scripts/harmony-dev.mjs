import { execFileSync } from 'node:child_process'
import { existsSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import {
  HARMONY_DIR,
  buildToolchainEnv,
  listHdcTargets,
  parseCliArgs,
  readAppManifest,
  resolveToolchain
} from './deveco-toolchain.mjs'

const DEBUG_HAP = resolve(
  HARMONY_DIR,
  'entry/build/default/outputs/default/entry-default-signed.hap'
)

export function runHarmonyDev(argv = process.argv.slice(2)) {
  const { flags } = parseCliArgs(argv)
  const dryRun = Boolean(flags['dry-run'])
  const buildOnly = Boolean(flags['build-only'])
  const noLaunch = Boolean(flags['no-launch'])
  const tc = resolveToolchain()
  const env = { ...buildToolchainEnv(tc), ORCA_DEBUG_ADAPTER: '1' }
  const manifest = readAppManifest()

  const buildArgs = [
    '--mode',
    'module',
    '-p',
    'product=default',
    '-p',
    'module=entry@default',
    '-p',
    'buildMode=debug',
    'assembleHap',
    '--no-daemon'
  ]

  console.log(`[harmony:dev] PodPilot ${manifest.versionName} (${manifest.versionCode})`)
  if (dryRun) {
    console.log(`[dry-run] hvigorw ${buildArgs.join(' ')}`)
  } else {
    execFileSync(tc.hvigorwBin, buildArgs, { cwd: HARMONY_DIR, env, stdio: 'inherit' })
    if (!existsSync(DEBUG_HAP)) {
      throw new Error(`Debug HAP missing after build: ${DEBUG_HAP}`)
    }
  }

  if (buildOnly) {
    console.log(`[harmony:dev] build-only complete: ${DEBUG_HAP}`)
    return { installed: false, hap: DEBUG_HAP }
  }

  const targets = listHdcTargets(tc)
  const requested = typeof flags.target === 'string' ? flags.target : undefined
  if (!dryRun && (requested ? !targets.includes(requested) : targets.length > 1)) {
    throw new Error('Select a connected device with --target')
  }
  const target = requested ?? targets[0]
  if (!target) {
    if (dryRun) {
      console.log(`[dry-run] no connected hdc target; would run hdc install -r ${DEBUG_HAP}`)
      return { installed: false, dryRun: true }
    }
    throw new Error(
      'No connected HarmonyOS device found via hdc list targets. Pass --build-only or connect a device.'
    )
  }

  console.log(`[harmony:dev] Installing on target ${target}...`)
  if (dryRun) {
    console.log(`[dry-run] hdc -t ${target} install -r ${DEBUG_HAP}`)
  } else {
    execFileSync(tc.hdcBin, ['-t', target, 'install', '-r', DEBUG_HAP], { env, stdio: 'inherit' })
  }

  if (!noLaunch) {
    console.log(`[harmony:dev] Starting ${manifest.bundleName}/EntryAbility...`)
    const startArgs = [
      '-t',
      target,
      'shell',
      'aa',
      'start',
      '-a',
      'EntryAbility',
      '-b',
      manifest.bundleName
    ]
    if (dryRun) {
      console.log(`[dry-run] hdc ${startArgs.join(' ')}`)
    } else {
      execFileSync(tc.hdcBin, startArgs, { env, stdio: 'inherit' })
    }
  }

  return { installed: !dryRun, target, hap: DEBUG_HAP }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runHarmonyDev()
}
