import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { runAgcCommand } from './agc-apptest.mjs'
import { parseCliArgs, printDoctorReport } from './deveco-toolchain.mjs'
import { runHarmonyRelease } from './harmony-release.mjs'

export async function runHarmonyShip(argv = process.argv.slice(2)) {
  const { flags } = parseCliArgs(argv)
  const dryRun = Boolean(flags['dry-run'])
  const withGithub = Boolean(flags.github)
  const withAgc = Boolean(flags.agc)
  const refreshInvite = Boolean(flags['refresh-invite'])
  const syncReadme = Boolean(flags['sync-readme'])
  const bump = typeof flags.bump === 'string' ? flags.bump : undefined

  console.log('[harmony:ship] Step 1/4: Toolchain & readiness check')
  printDoctorReport()

  console.log('[harmony:ship] Step 2/4: Release build, sign & GitHub release')
  const releaseArgs = []
  if (bump) {
    releaseArgs.push('--bump', bump)
  }
  if (flags['skip-build']) {
    releaseArgs.push('--skip-build')
  }
  if (withGithub) {
    releaseArgs.push('--github')
  }
  if (flags['notes-file']) {
    releaseArgs.push('--notes-file', String(flags['notes-file']))
  }
  if (flags.notes) {
    releaseArgs.push('--notes', String(flags.notes))
  }
  if (dryRun) {
    releaseArgs.push('--dry-run')
  }
  const releaseResult = await runHarmonyRelease(releaseArgs)

  if (withAgc) {
    console.log('[harmony:ship] Step 3/4: AGC upload & invite-test submit')
    const uploadArgs = ['upload', '--file', releaseResult.signedAppPath]
    if (dryRun) {
      uploadArgs.push('--dry-run')
    }
    const uploadResult = await runAgcCommand(uploadArgs)
    const submitArgs = ['submit', '--pkg-id', String(uploadResult?.pkgId ?? '')]
    if (flags['notes-file']) {
      submitArgs.push('--notes-file', String(flags['notes-file']))
    }
    if (flags.notes) {
      submitArgs.push('--notes', String(flags.notes))
    }
    if (flags.desc) {
      submitArgs.push('--desc', String(flags.desc))
    }
    if (flags['with-en']) {
      submitArgs.push('--with-en')
    }
    if (flags.days) {
      submitArgs.push('--days', String(flags.days))
    }
    if (flags['version-id']) {
      submitArgs.push('--version-id', String(flags['version-id']))
    }
    if (dryRun) {
      submitArgs.push('--dry-run')
    }
    await runAgcCommand(submitArgs)
  } else {
    console.log('[harmony:ship] Step 3/4: AGC upload/submit skipped (pass --agc to enable)')
  }

  if (refreshInvite) {
    console.log('[harmony:ship] Step 4/4: Refresh App Test invite code')
    const inviteArgs = ['invite-refresh']
    if (syncReadme) {
      inviteArgs.push('--sync-readme')
    }
    if (dryRun) {
      inviteArgs.push('--dry-run')
    }
    await runAgcCommand(inviteArgs)
  } else {
    console.log('[harmony:ship] Step 4/4: Invite refresh skipped (pass --refresh-invite to enable)')
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await runHarmonyShip()
}
