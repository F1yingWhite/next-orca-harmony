import { promisify } from 'node:util'
import { execFile, execFileSync } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import {
  HARMONY_DIR,
  RELEASE_SIGN_DIR,
  ROOT_DIR,
  WARECAST_GH_CONFIG_DIR,
  buildToolchainEnv,
  buildWarecastGhEnv,
  bumpAppVersion,
  computeFileDigest,
  detectGhUser,
  parseCliArgs,
  readAppManifest,
  resolveToolchain
} from './deveco-toolchain.mjs'
import { formatGitHubReleaseNotes, resolveReleaseNotes } from './release-notes.mjs'

export const GITHUB_REPO = 'warecast/next-orca-harmony'
export const UNSIGNED_HAP = resolve(
  HARMONY_DIR,
  'entry/build/default/outputs/default/entry-default-unsigned.hap'
)
const UNSIGNED_APP = resolve(HARMONY_DIR, 'build/outputs/default/harmony-default-unsigned.app')

function readReleasePassword() {
  if (process.env.HARMONY_RELEASE_STOREPASS) {
    return process.env.HARMONY_RELEASE_STOREPASS.trim()
  }
  const passFile = join(RELEASE_SIGN_DIR, '.storepass')
  if (!existsSync(passFile)) {
    throw new Error(`Missing ${passFile} or HARMONY_RELEASE_STOREPASS env var`)
  }
  return readFileSync(passFile, 'utf8').trim()
}

function signArtifact(tc, env, storePwd, opts) {
  const certFile = join(RELEASE_SIGN_DIR, 'next-orca-release.cer')
  const profileFile = join(RELEASE_SIGN_DIR, 'next-orca-release.p7b')
  const keystoreFile = join(RELEASE_SIGN_DIR, 'next-orca-release.p12')
  const alias = process.env.HARMONY_RELEASE_KEY_ALIAS ?? 'next-orca-release'
  const args = [
    '-jar',
    tc.hapSignToolJar,
    'sign-app',
    '-mode',
    'localSign',
    '-keyAlias',
    alias,
    '-keyPwd',
    storePwd,
    '-appCertFile',
    certFile,
    '-profileFile',
    profileFile,
    '-keystoreFile',
    keystoreFile,
    '-keystorePwd',
    storePwd,
    '-signAlg',
    'SHA256withECDSA',
    '-inFile',
    opts.inFile,
    '-outFile',
    opts.outFile
  ]
  if (opts.inForm) {
    args.push('-inForm', opts.inForm)
  } else {
    args.push('-compatibleVersion', opts.compatibleApi, '-signCode', '1')
  }
  execFileSync(tc.javaBin, args, { env, stdio: 'inherit' })
}

export async function publishGitHubRelease({
  manifest,
  hapPath,
  hapDigest,
  notesFile,
  inlineNotes,
  dryRun
}) {
  const tag = `v${manifest.versionName}`
  const resolvedNotes = resolveReleaseNotes({
    versionName: manifest.versionName,
    notesFile,
    inlineNotes,
    allowMissing: Boolean(dryRun)
  })
  const notes = formatGitHubReleaseNotes(resolvedNotes, manifest, hapDigest)
  const ghUser = detectGhUser()
  if (ghUser !== 'warecast' && !dryRun) {
    throw new Error(
      `gh CLI active user is "${ghUser ?? 'none'}", expected "warecast". Run isolated login: env -u GITHUB_TOKEN -u GH_TOKEN GH_CONFIG_DIR="${WARECAST_GH_CONFIG_DIR}" gh auth login --hostname github.com`
    )
  }
  const existingTag = execFileSync('git', ['tag', '-l', tag], {
    cwd: ROOT_DIR,
    encoding: 'utf8'
  }).trim()
  if (dryRun) {
    console.log(`[dry-run] gh user check: ${ghUser ?? 'not logged in'} (required: warecast)`)
    console.log(`[dry-run] tag ${tag}: ${existingTag ? 'exists locally' : 'would create & push'}`)
    console.log(`[dry-run] release notes source: ${resolvedNotes.source}`)
    console.log(
      `[dry-run] gh release create ${tag} ${hapPath} --repo ${GITHUB_REPO} --title "PodPilot ${tag}"`
    )
    return { tag, published: false, dryRun: true, notesSource: resolvedNotes.source }
  }
  if (!existingTag) {
    execFileSync('git', ['tag', '-a', tag, '-m', `PodPilot ${tag}`], {
      cwd: ROOT_DIR,
      stdio: 'inherit'
    })
  }
  execFileSync('git', ['push', 'origin', tag], { cwd: ROOT_DIR, stdio: 'inherit' })

  const tmpDir = mkdtempSync(join(tmpdir(), 'podpilot-notes-'))
  try {
    const tmpNotes = join(tmpDir, 'notes.md')
    writeFileSync(tmpNotes, notes)
    await promisify(execFile)(
      'gh',
      [
        'release',
        'create',
        tag,
        hapPath,
        '--repo',
        GITHUB_REPO,
        '--title',
        `PodPilot ${tag}`,
        '--notes-file',
        tmpNotes
      ],
      { cwd: ROOT_DIR, env: buildWarecastGhEnv(), timeout: 900000 }
    )
  } finally {
    rmSync(tmpDir, { recursive: true, force: true })
  }
  return { tag, published: true }
}

export async function runHarmonyRelease(argv = process.argv.slice(2)) {
  const { flags } = parseCliArgs(argv)
  const dryRun = Boolean(flags['dry-run'])
  const skipBuild = Boolean(flags['skip-build'])
  const withGithub = Boolean(flags.github)
  const bump = typeof flags.bump === 'string' ? flags.bump : undefined
  const notesFile =
    typeof flags['notes-file'] === 'string' ? resolve(flags['notes-file']) : undefined
  const inlineNotes = typeof flags.notes === 'string' ? flags.notes : undefined

  const tc = resolveToolchain()
  const env = { ...buildToolchainEnv(tc), ORCA_DEBUG_ADAPTER: '0' }
  const manifest = bump && !dryRun ? bumpAppVersion(bump) : readAppManifest()
  const targetVer = bump ?? manifest.versionName
  if (withGithub) {
    // Validate changelog/notes presence before running full build & sign.
    resolveReleaseNotes({
      versionName: targetVer,
      notesFile,
      inlineNotes,
      allowMissing: dryRun
    })
  }
  const signedAppPath = resolve(
    HARMONY_DIR,
    `build/outputs/default/podpilot-${targetVer}-release-signed.app`
  )

  console.log(`[harmony:release] Target PodPilot ${targetVer} (${manifest.versionCode})`)

  if (!skipBuild) {
    const hapArgs = [
      '--mode',
      'module',
      '-p',
      'product=default',
      '-p',
      'module=entry@default',
      '-p',
      'buildMode=release',
      'assembleHap',
      '--no-daemon'
    ]
    const appArgs = [
      '--mode',
      'project',
      '-p',
      'product=default',
      '-p',
      'buildMode=release',
      'assembleApp',
      '--no-daemon'
    ]
    if (dryRun) {
      console.log(`[dry-run] hvigorw ${hapArgs.join(' ')}`)
      console.log(`[dry-run] hvigorw ${appArgs.join(' ')}`)
    } else {
      execFileSync(tc.hvigorwBin, hapArgs, { cwd: HARMONY_DIR, env, stdio: 'inherit' })
      execFileSync(tc.hvigorwBin, appArgs, { cwd: HARMONY_DIR, env, stdio: 'inherit' })
    }
  }

  if (dryRun) {
    console.log(
      `[dry-run] sign inner entry-default.hap and outer ${signedAppPath} via hap-sign-tool.jar + verify-app`
    )
  } else {
    const storePwd = readReleasePassword()
    const workDir = mkdtempSync(join(tmpdir(), 'podpilot-sign-'))
    try {
      execFileSync('unzip', ['-q', UNSIGNED_APP, '-d', workDir], { stdio: 'inherit' })
      const rawInnerHap = join(workDir, 'entry-default.hap')
      const signedInnerHap = join(workDir, 'entry-default-signed.hap')
      const packedUnsignedApp = join(workDir, 'repacked-unsigned.app')
      signArtifact(tc, env, storePwd, {
        inFile: rawInnerHap,
        outFile: signedInnerHap,
        compatibleApi: manifest.compatibleApi
      })
      execFileSync('mv', [signedInnerHap, rawInnerHap])
      execFileSync(
        'zip',
        ['-qr', packedUnsignedApp, 'entry-default.hap', 'pack.info', 'pac.json'],
        {
          cwd: workDir,
          stdio: 'inherit'
        }
      )
      signArtifact(tc, env, storePwd, {
        inFile: packedUnsignedApp,
        outFile: signedAppPath,
        inForm: 'zip'
      })
      execFileSync(
        tc.javaBin,
        [
          '-jar',
          tc.hapSignToolJar,
          'verify-app',
          '-inFile',
          signedAppPath,
          '-inForm',
          'zip',
          '-outCertChain',
          join(workDir, 'verify.cer'),
          '-outProfile',
          join(workDir, 'verify.p7b')
        ],
        { env, stdio: 'inherit' }
      )
    } finally {
      rmSync(workDir, { recursive: true, force: true })
    }
  }

  const hapDigest = existsSync(UNSIGNED_HAP)
    ? await computeFileDigest(UNSIGNED_HAP)
    : { size: 0, sha256: 'dry-run' }
  const appDigest = existsSync(signedAppPath)
    ? await computeFileDigest(signedAppPath)
    : { size: 0, sha256: 'dry-run' }
  console.log(
    JSON.stringify(
      {
        manifest,
        unsignedHap: { path: UNSIGNED_HAP, ...hapDigest },
        signedApp: { path: signedAppPath, ...appDigest }
      },
      null,
      2
    )
  )

  if (withGithub) {
    await publishGitHubRelease({
      manifest,
      hapPath: UNSIGNED_HAP,
      hapDigest,
      notesFile,
      inlineNotes,
      dryRun
    })
  }
  return { manifest, unsignedHapPath: UNSIGNED_HAP, signedAppPath, hapDigest, appDigest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await runHarmonyRelease()
}
