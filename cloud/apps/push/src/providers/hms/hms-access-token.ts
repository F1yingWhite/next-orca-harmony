import { constants, createPrivateKey, type KeyObject, sign } from 'node:crypto'
import type { HmsCredentials } from '../../config.js'

export const HMS_TOKEN_TTL_SECONDS = 3600
// Refresh 5 minutes before expiry so in-flight sends never hit the token boundary.
export const HMS_TOKEN_REFRESH_EARLY_MS = 300 * 1000

export type HmsJwtAlgorithm = 'RS256' | 'PS256'

export type HmsAccessTokenProvider = {
  getToken(): Promise<string> | string
  invalidate(): void
}

function base64UrlJson(value: Record<string, unknown>): string {
  return Buffer.from(JSON.stringify(value), 'utf8').toString('base64url')
}

export class HmsServiceAccountToken implements HmsAccessTokenProvider {
  private readonly privateKey: KeyObject
  private readonly algorithm: HmsJwtAlgorithm
  private cached: { token: string; expiresAtMs: number } | null = null

  constructor(
    private readonly credentials: HmsCredentials,
    private readonly now: () => number = Date.now,
    options: { algorithm?: HmsJwtAlgorithm } = {}
  ) {
    this.privateKey = createPrivateKey(credentials.privateKeyPem)
    this.algorithm = options.algorithm ?? 'RS256'
  }

  getToken(): string {
    const nowMs = this.now()
    if (this.cached && nowMs < this.cached.expiresAtMs - HMS_TOKEN_REFRESH_EARLY_MS) {
      return this.cached.token
    }
    const issuedAtSec = Math.floor(nowMs / 1000)
    const expSec = issuedAtSec + HMS_TOKEN_TTL_SECONDS
    const header = base64UrlJson({
      alg: this.algorithm,
      kid: this.credentials.keyId,
      typ: 'JWT'
    })
    const payload = base64UrlJson({
      iss: this.credentials.subAccount,
      aud: this.credentials.tokenUri,
      iat: issuedAtSec,
      exp: expSec
    })
    const signingInput = `${header}.${payload}`
    const signature =
      this.algorithm === 'PS256'
        ? sign('sha256', Buffer.from(signingInput, 'utf8'), {
            key: this.privateKey,
            padding: constants.RSA_PKCS1_PSS_PADDING,
            saltLength: 32
          }).toString('base64url')
        : sign('sha256', Buffer.from(signingInput, 'utf8'), this.privateKey).toString('base64url')
    const token = `${signingInput}.${signature}`
    this.cached = { token, expiresAtMs: expSec * 1000 }
    return token
  }

  invalidate(): void {
    this.cached = null
  }
}

export function createHmsAccessTokenProvider(
  credentials: HmsCredentials,
  now: () => number = Date.now,
  options: { algorithm?: HmsJwtAlgorithm } = {}
): HmsAccessTokenProvider {
  return new HmsServiceAccountToken(credentials, now, options)
}
