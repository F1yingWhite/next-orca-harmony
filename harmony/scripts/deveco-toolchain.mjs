import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { createReadStream, existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { delimiter, dirname, join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

export const ROOT_DIR = resolve(import.meta.dirname, '../..')
export const HARMONY_DIR = resolve(ROOT_DIR, 'harmony')
export const APP_JSON5_PATH = resolve(HARMONY_DIR, 'AppScope/app.json5')
export const BUILD_PROFILE_PATH = resolve(HARMONY_DIR, 'build-profile.json5')
export const RELEASE_SIGN_DIR = resolve(HARMONY_DIR, '.sign/release')
export const AGC_CONFIG_PATH = join(homedir(), '.config/podpilot/agc-credentials.json')
export const AGC_SERVICE_ACCOUNT_PATH =
  process.env.AGC_SERVICE_ACCOUNT_PATH ??
  join(homedir(), '.config/podpilot/agc-service-account.json')
export const WARECAST_GH_CONFIG_DIR =
  process.env.HARMONY_GH_CONFIG_DIR ?? join(homedir(), '.config/gh-warecast')

export const DEFAULT_AGC_APP_ID = '6917623896441319045'
export const DEFAULT_AGC_GROUP_ID = '87a3ee6ef18e47f682e1d2c967ae52ea'
export const DEFAULT_AGC_TASK_ID = '00a13cd79383cf5c4abda37ca69196f1'

const IS_WIN = process.platform === 'win32'

function pickExisting(candidates) {
  const valid = candidates.filter((p) => typeof p === 'string' && p.length > 0)
  return valid.find((p) => existsSync(p)) ?? valid[0] ?? ''
}

function resolveWindowsDevEcoRoot() {
  return pickExisting([
    process.env.DEVECO_STUDIO_HOME,
    'C:\\Program Files\\Huawei\\DevEco Studio',
    'D:\\Program Files\\Huawei\\DevEco Studio',
    process.env.LOCALAPPDATA ? join(process.env.LOCALAPPDATA, 'Huawei', 'DevEco Studio') : ''
  ])
}

function quoteCmdArg(arg) {
  if (/[\s"&|<>^()]/.test(arg)) {
    return `"${arg.replace(/"/g, '""')}"`
  }
  return arg
}

export function execToolchainSync(bin, args, options = {}) {
  if (IS_WIN && /\.(bat|cmd)$/i.test(bin)) {
    const comspec = process.env.ComSpec || 'cmd.exe'
    const cmdLine = `"${[quoteCmdArg(bin), ...args.map(quoteCmdArg)].join(' ')}"`
    return execFileSync(comspec, ['/d', '/s', '/c', cmdLine], {
      ...options,
      windowsVerbatimArguments: true
    })
  }
  return execFileSync(bin, args, options)
}

export function resolveToolchain() {
  const winStudioRoot = IS_WIN ? resolveWindowsDevEcoRoot() : ''
  const devecoSdkHome = pickExisting([
    process.env.DEVECO_SDK_HOME,
    winStudioRoot ? join(winStudioRoot, 'sdk') : '',
    '/Applications/DevEco-Studio.app/Contents/sdk'
  ])
  const javaHome = pickExisting([
    process.env.JAVA_HOME,
    winStudioRoot ? join(winStudioRoot, 'jbr') : '',
    '/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home'
  ])
  const javaExe = IS_WIN ? 'java.exe' : 'java'
  const hvigorExe = IS_WIN ? 'hvigorw.bat' : 'hvigorw'
  const ohpmExe = IS_WIN ? 'ohpm.bat' : 'ohpm'
  const hdcExe = IS_WIN ? 'hdc.exe' : 'hdc'
  return {
    devecoSdkHome,
    javaHome,
    javaBin: join(javaHome, 'bin', javaExe),
    hvigorwBin: pickExisting([
      process.env.HVIGORW_BIN,
      winStudioRoot ? join(winStudioRoot, 'tools', 'hvigor', 'bin', hvigorExe) : '',
      '/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw'
    ]),
    ohpmBin: pickExisting([
      process.env.OHPM_BIN,
      winStudioRoot ? join(winStudioRoot, 'tools', 'ohpm', 'bin', ohpmExe) : '',
      '/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin/ohpm'
    ]),
    hdcBin: pickExisting([
      process.env.HDC_BIN,
      join(devecoSdkHome, 'default', 'openharmony', 'toolchains', hdcExe)
    ]),
    hapSignToolJar: pickExisting([
      process.env.HAP_SIGN_TOOL_JAR,
      join(devecoSdkHome, 'default', 'openharmony', 'toolchains', 'lib', 'hap-sign-tool.jar')
    ]),
    devecoNodeBinDir: pickExisting([
      winStudioRoot ? join(winStudioRoot, 'tools', 'node') : '',
      '/Applications/DevEco-Studio.app/Contents/tools/node/bin'
    ])
  }
}

export function buildToolchainEnv(toolchain = resolveToolchain()) {
  const pathKey = Object.keys(process.env).find((k) => k.toLowerCase() === 'path') ?? 'PATH'
  const pathParts = [
    join(toolchain.javaHome, 'bin'),
    toolchain.devecoNodeBinDir,
    toolchain.ohpmBin ? dirname(toolchain.ohpmBin) : '',
    dirname(toolchain.hvigorwBin),
    dirname(toolchain.hdcBin),
    process.env[pathKey] ?? ''
  ].filter(Boolean)
  return {
    ...process.env,
    DEVECO_SDK_HOME: toolchain.devecoSdkHome,
    JAVA_HOME: toolchain.javaHome,
    [pathKey]: pathParts.join(delimiter)
  }
}

export function readAppManifest() {
  const raw = readFileSync(APP_JSON5_PATH, 'utf8')
  const bundleMatch = /\bbundleName\s*:\s*['"]([^'"]+)['"]/.exec(raw)
  const nameMatch = /\bversionName\s*:\s*['"]([^'"]+)['"]/.exec(raw)
  const codeMatch = /\bversionCode\s*:\s*(\d+)/.exec(raw)
  if (!bundleMatch || !nameMatch || !codeMatch) {
    throw new Error(`Invalid app manifest: ${APP_JSON5_PATH}`)
  }
  const profileRaw = readFileSync(BUILD_PROFILE_PATH, 'utf8')
  const apiMatch = /compatibleSdkVersion\s*:\s*['"][^'"]*\((\d+)\)['"]/.exec(profileRaw)
  return {
    bundleName: bundleMatch[1],
    versionName: nameMatch[1],
    versionCode: Number(codeMatch[1]),
    compatibleApi: apiMatch ? apiMatch[1] : '20'
  }
}

export function bumpAppVersion(nextVersionName) {
  if (!/^\d+\.\d+\.\d+$/.test(nextVersionName)) {
    throw new Error(`Expected semver x.y.z, got: ${nextVersionName}`)
  }
  const current = readAppManifest()
  const nextCode = current.versionCode + 1
  const raw = readFileSync(APP_JSON5_PATH, 'utf8')
  const updated = raw
    .replace(/\bversionCode\s*:\s*\d+/, `versionCode: ${nextCode}`)
    .replace(/\bversionName\s*:\s*['"][^'"]+['"]/, `versionName: '${nextVersionName}'`)
  writeFileSync(APP_JSON5_PATH, updated)
  return { ...current, versionName: nextVersionName, versionCode: nextCode }
}

export async function computeFileDigest(filePath) {
  const size = statSync(filePath).size
  const hash = createHash('sha256')
  await new Promise((resolveDone, rejectDone) => {
    const stream = createReadStream(filePath)
    stream.on('data', (chunk) => hash.update(chunk))
    stream.on('end', resolveDone)
    stream.on('error', rejectDone)
  })
  return { size, sha256: hash.digest('hex') }
}

export function parseCliArgs(argv) {
  const flags = {}
  const positionals = []
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i]
    if (token === '--') {
      continue
    }
    if (!token.startsWith('--')) {
      positionals.push(token)
      continue
    }
    const eqIdx = token.indexOf('=')
    if (eqIdx !== -1) {
      flags[token.slice(2, eqIdx)] = token.slice(eqIdx + 1)
      continue
    }
    const key = token.slice(2)
    const next = argv[i + 1]
    if (next && !next.startsWith('--')) {
      flags[key] = next
      i++
    } else {
      flags[key] = true
    }
  }
  return { flags, positionals }
}

export function listHdcTargets(toolchain = resolveToolchain()) {
  if (!existsSync(toolchain.hdcBin)) {
    return []
  }
  try {
    const out = execFileSync(toolchain.hdcBin, ['list', 'targets'], {
      env: buildToolchainEnv(toolchain),
      encoding: 'utf8'
    })
    return out
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter((line) => line && line !== '[Empty]')
  } catch {
    return []
  }
}

export function buildWarecastGhEnv() {
  if (!existsSync(WARECAST_GH_CONFIG_DIR)) {
    return { ...process.env }
  }
  const env = { ...process.env, GH_CONFIG_DIR: WARECAST_GH_CONFIG_DIR }
  delete env.GITHUB_TOKEN
  delete env.GH_TOKEN
  return env
}

export function detectGhUser() {
  try {
    return execFileSync('gh', ['api', 'user', '--jq', '.login'], {
      env: buildWarecastGhEnv(),
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore']
    }).trim()
  } catch {
    return null
  }
}

export function loadAgcConfig() {
  let fileCfg = {}
  if (existsSync(AGC_CONFIG_PATH)) {
    fileCfg = JSON.parse(readFileSync(AGC_CONFIG_PATH, 'utf8'))
  }
  let serviceAccount = null
  if (existsSync(AGC_SERVICE_ACCOUNT_PATH)) {
    const rawSa = JSON.parse(readFileSync(AGC_SERVICE_ACCOUNT_PATH, 'utf8'))
    if (rawSa.key_id && rawSa.private_key && rawSa.sub_account) {
      serviceAccount = {
        key_id: rawSa.key_id,
        private_key: rawSa.private_key,
        sub_account: rawSa.sub_account,
        token_uri: rawSa.token_uri ?? 'https://oauth-login.cloud.huawei.com/oauth2/v3/token'
      }
    }
  }
  const clientId = process.env.AGC_CLIENT_ID ?? fileCfg.clientId ?? ''
  const clientSecret = process.env.AGC_CLIENT_SECRET ?? fileCfg.clientSecret ?? ''
  const authMode = serviceAccount
    ? 'service-account'
    : clientId && clientSecret
      ? 'api-client'
      : 'none'
  return {
    authMode,
    serviceAccount,
    clientId,
    clientSecret,
    appId: process.env.AGC_APP_ID ?? fileCfg.appId ?? DEFAULT_AGC_APP_ID,
    testGroupId: process.env.AGC_TEST_GROUP_ID ?? fileCfg.testGroupId ?? DEFAULT_AGC_GROUP_ID,
    taskId: process.env.AGC_TASK_ID ?? fileCfg.taskId ?? DEFAULT_AGC_TASK_ID,
    configFileExists: existsSync(AGC_CONFIG_PATH),
    serviceAccountExists: Boolean(serviceAccount)
  }
}

export function printDoctorReport() {
  const tc = resolveToolchain()
  const manifest = readAppManifest()
  const targets = listHdcTargets(tc)
  const ghUser = detectGhUser()
  const agc = loadAgcConfig()
  const signingFiles = [
    'next-orca-release.cer',
    'next-orca-release.p7b',
    'next-orca-release.p12',
    '.storepass'
  ]
  const report = {
    app: manifest,
    toolchain: {
      hvigorw: existsSync(tc.hvigorwBin) ? tc.hvigorwBin : `MISSING (${tc.hvigorwBin})`,
      hdc: existsSync(tc.hdcBin) ? tc.hdcBin : `MISSING (${tc.hdcBin})`,
      java: existsSync(tc.javaBin) ? tc.javaBin : `MISSING (${tc.javaBin})`,
      hapSignToolJar: existsSync(tc.hapSignToolJar)
        ? tc.hapSignToolJar
        : `MISSING (${tc.hapSignToolJar})`
    },
    releaseSigningReady: signingFiles.every((f) => existsSync(join(RELEASE_SIGN_DIR, f))),
    hdcTargets: targets,
    githubCli: {
      activeUser: ghUser ?? 'not logged in',
      readyForWarecast: ghUser === 'warecast',
      isolatedConfigDir: WARECAST_GH_CONFIG_DIR,
      isolatedConfigExists: existsSync(WARECAST_GH_CONFIG_DIR)
    },
    agcApi: {
      configured: agc.authMode !== 'none',
      authMode: agc.authMode,
      serviceAccountPath: AGC_SERVICE_ACCOUNT_PATH,
      configPath: AGC_CONFIG_PATH,
      appId: agc.appId,
      testGroupId: agc.testGroupId
    }
  }
  console.log(JSON.stringify(report, null, 2))
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  if (process.argv.includes('--doctor')) {
    printDoctorReport()
  }
}
