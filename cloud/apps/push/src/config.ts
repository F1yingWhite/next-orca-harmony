import { PUSH_DEFAULTS } from '@orca-cloud/push-contract/push-limits'
import { z } from 'zod'

export const PUSH_DATABASE_POOL_MAX = 10

const OptionalTextSchema = z.preprocess(
  (value) => (value === '' ? undefined : value),
  z.string().min(1).optional()
)

const OptionalBooleanSchema = z.preprocess((value) => {
  if (value === undefined || value === '') return false
  if (typeof value === 'boolean') return value
  if (typeof value === 'string') {
    const normalized = value.trim().toLowerCase()
    if (normalized === 'true' || normalized === '1') return true
    if (normalized === 'false' || normalized === '0') return false
  }
  return value
}, z.boolean())

export const HMS_DEFAULT_TOKEN_URI = 'https://oauth-login.cloud.huawei.com/oauth2/v3/token'

const EnvSchema = z.object({
  ORCA_PUSH_MODE: z.enum(['active', 'validation']).default('active'),
  PORT: z.coerce.number().int().positive().default(8080),
  ORCA_PUSH_PUBLIC_URL: z.string().url(),
  ORCA_PUSH_DATABASE_URL: OptionalTextSchema,
  ORCA_PUSH_DATA_DIR: z.string().min(1).default('./data/push'),
  ORCA_PUSH_DATABASE_POOL_MAX: z.coerce.number().int().positive().max(100).optional(),
  ORCA_PUSH_APNS_KEY: OptionalTextSchema,
  ORCA_PUSH_APNS_KEY_ID: z.preprocess(
    (value) => (value === '' ? undefined : value),
    z
      .string()
      .regex(/^[A-Z0-9]{10}$/)
      .optional()
  ),
  ORCA_PUSH_APPLE_TEAM_ID: z.preprocess(
    (value) => (value === '' ? undefined : value),
    z
      .string()
      .regex(/^[A-Z0-9]{10}$/)
      .optional()
  ),
  ORCA_PUSH_APNS_TOPIC: z.string().min(1).max(255).default(PUSH_DEFAULTS.apnsTopic),
  ORCA_PUSH_FCM_PROJECT_ID: z.string().regex(/^[a-z0-9-]{4,64}$/),
  ORCA_PUSH_HMS_PROJECT_ID: OptionalTextSchema,
  ORCA_PUSH_HMS_SUB_ACCOUNT: OptionalTextSchema,
  ORCA_PUSH_HMS_KEY_ID: OptionalTextSchema,
  ORCA_PUSH_HMS_PRIVATE_KEY: OptionalTextSchema,
  ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON: OptionalTextSchema,
  ORCA_PUSH_HMS_TOKEN_URI: OptionalTextSchema,
  ORCA_PUSH_HMS_CATEGORY: z.string().min(1).max(64).default(PUSH_DEFAULTS.hmsCategory),
  ORCA_PUSH_HMS_TEST_MESSAGE: OptionalBooleanSchema,
  // How many proxies append to x-forwarded-for after the client. 0 is Cloud Run
  // alone; raise it to 1 when a load balancer fronts the service.
  ORCA_PUSH_TRUSTED_PROXY_HOPS: z.coerce.number().int().nonnegative().max(8).default(0)
})

export type ApnsCredentials = { keyPem: string; keyId: string; teamId: string }

export type HmsCredentials = {
  projectId: string
  subAccount: string
  keyId: string
  privateKeyPem: string
  tokenUri: string
}

export type PushConfig = {
  mode: 'active' | 'validation'
  port: number
  publicUrl: string
  databaseUrl?: string
  dataDir: string
  databasePoolMax: number
  apns?: ApnsCredentials
  apnsTopic: string
  fcmProjectId: string
  hms?: HmsCredentials
  hmsCategory: string
  hmsTestMessage: boolean
  trustedProxyHops: number
}

function canonicalOrigin(value: string, name: string): string {
  const url = new URL(value)
  if (url.origin !== value || url.pathname !== '/') throw new Error(`${name} must be an origin`)
  const loopback = ['127.0.0.1', 'localhost', '::1', '[::1]'].includes(url.hostname)
  if (url.protocol !== 'https:' && !(loopback && url.protocol === 'http:')) {
    throw new Error(`${name} must use HTTPS outside loopback development`)
  }
  return value
}

// The APNs key, key id, and team id are one credential; a partial set would
// pass startup and then fail every iOS send at runtime.
function readApnsCredentials(parsed: z.infer<typeof EnvSchema>): ApnsCredentials | undefined {
  const parts = [
    parsed.ORCA_PUSH_APNS_KEY,
    parsed.ORCA_PUSH_APNS_KEY_ID,
    parsed.ORCA_PUSH_APPLE_TEAM_ID
  ]
  const present = parts.filter((value) => value !== undefined).length
  if (present === 0) return undefined
  if (present !== parts.length) {
    throw new Error('APNs key, key id, and team id must be configured together')
  }
  const keyPem = parsed.ORCA_PUSH_APNS_KEY!
  if (!keyPem.includes('-----BEGIN')) throw new Error('ORCA_PUSH_APNS_KEY must be PEM text')
  return {
    keyPem,
    keyId: parsed.ORCA_PUSH_APNS_KEY_ID!,
    teamId: parsed.ORCA_PUSH_APPLE_TEAM_ID!
  }
}

const HmsServiceAccountJsonSchema = z.object({
  project_id: z.string().min(1).optional(),
  sub_account: z.string().min(1).optional(),
  key_id: z.string().min(1).optional(),
  private_key: z.string().min(1).optional(),
  token_uri: z.string().url().optional()
})

function validateHmsTokenUri(value: string): string {
  const url = new URL(value)
  if (url.protocol !== 'https:') {
    throw new Error('ORCA_PUSH_HMS_TOKEN_URI must use HTTPS')
  }
  const host = url.hostname.toLowerCase()
  const isHuaweiHost =
    host === 'huawei.com' ||
    host.endsWith('.huawei.com') ||
    host === 'hicloud.com' ||
    host.endsWith('.hicloud.com')
  if (!isHuaweiHost) {
    throw new Error('ORCA_PUSH_HMS_TOKEN_URI must be a Huawei domain')
  }
  return value
}

function readHmsCredentials(parsed: z.infer<typeof EnvSchema>): HmsCredentials | undefined {
  const configured = [
    parsed.ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON,
    parsed.ORCA_PUSH_HMS_PROJECT_ID,
    parsed.ORCA_PUSH_HMS_SUB_ACCOUNT,
    parsed.ORCA_PUSH_HMS_KEY_ID,
    parsed.ORCA_PUSH_HMS_PRIVATE_KEY,
    parsed.ORCA_PUSH_HMS_TOKEN_URI
  ]
  if (configured.every((value) => value === undefined)) return undefined

  let serviceAccount: z.infer<typeof HmsServiceAccountJsonSchema> | undefined
  if (parsed.ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON !== undefined) {
    let rawJson: unknown
    try {
      rawJson = JSON.parse(parsed.ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON)
    } catch {
      throw new Error('ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON must be valid JSON')
    }
    serviceAccount = HmsServiceAccountJsonSchema.parse(rawJson)
  }

  const projectId = parsed.ORCA_PUSH_HMS_PROJECT_ID ?? serviceAccount?.project_id
  const subAccount = parsed.ORCA_PUSH_HMS_SUB_ACCOUNT ?? serviceAccount?.sub_account
  const keyId = parsed.ORCA_PUSH_HMS_KEY_ID ?? serviceAccount?.key_id
  const privateKeyRaw = parsed.ORCA_PUSH_HMS_PRIVATE_KEY ?? serviceAccount?.private_key
  const tokenUri = parsed.ORCA_PUSH_HMS_TOKEN_URI ?? serviceAccount?.token_uri ?? HMS_DEFAULT_TOKEN_URI

  if (!projectId || !subAccount || !keyId || !privateKeyRaw) {
    throw new Error(
      'HMS project id, sub account, key id, and private key must be configured together'
    )
  }
  const privateKeyPem =
    privateKeyRaw.includes('\\n') && !privateKeyRaw.includes('\n')
      ? privateKeyRaw.replace(/\\n/g, '\n')
      : privateKeyRaw
  if (!privateKeyPem.includes('-----BEGIN')) {
    throw new Error('ORCA_PUSH_HMS_PRIVATE_KEY must be PEM text')
  }

  return {
    projectId,
    subAccount,
    keyId,
    privateKeyPem,
    tokenUri: validateHmsTokenUri(tokenUri)
  }
}

export function loadPushConfig(env: NodeJS.ProcessEnv = process.env): PushConfig {
  const parsed = EnvSchema.parse(
    Object.fromEntries(
      Object.entries(env).map(([key, value]) => [
        key,
        key !== 'ORCA_PUSH_MODE' && value?.trim() === '' ? undefined : value
      ])
    )
  )
  return {
    mode: parsed.ORCA_PUSH_MODE,
    port: parsed.PORT,
    publicUrl: canonicalOrigin(parsed.ORCA_PUSH_PUBLIC_URL, 'ORCA_PUSH_PUBLIC_URL'),
    databaseUrl: parsed.ORCA_PUSH_DATABASE_URL,
    dataDir: parsed.ORCA_PUSH_DATA_DIR,
    databasePoolMax: parsed.ORCA_PUSH_DATABASE_POOL_MAX ?? PUSH_DATABASE_POOL_MAX,
    apns: readApnsCredentials(parsed),
    apnsTopic: parsed.ORCA_PUSH_APNS_TOPIC,
    fcmProjectId: parsed.ORCA_PUSH_FCM_PROJECT_ID,
    hms: readHmsCredentials(parsed),
    hmsCategory: parsed.ORCA_PUSH_HMS_CATEGORY,
    hmsTestMessage: parsed.ORCA_PUSH_HMS_TEST_MESSAGE,
    trustedProxyHops: parsed.ORCA_PUSH_TRUSTED_PROXY_HOPS
  }
}
