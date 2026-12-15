import { constants, generateKeyPairSync, verify } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import { PushDeviceRegistrationRequestSchema } from '@orca-cloud/push-contract/device-registration-messages'
import { PushNotificationSchema } from '@orca-cloud/push-contract/send-messages'
import { HMS_DEFAULT_TOKEN_URI, loadPushConfig, type HmsCredentials } from '../../config.js'
import { buildPushDelivery, type PushDelivery } from '../../delivery/push-delivery-message.js'
import {
  HMS_TOKEN_REFRESH_EARLY_MS,
  HMS_TOKEN_TTL_SECONDS,
  HmsServiceAccountToken
} from './hms-access-token.js'
import { HmsClient, hmsMessagePayload, hmsNotifyIdFor, type HmsRequest } from './hms-client.js'

const RSA_KEYPAIR = generateKeyPairSync('rsa', {
  modulusLength: 2048,
  privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
  publicKeyEncoding: { type: 'spki', format: 'pem' }
})

const HMS_CREDENTIALS: HmsCredentials = {
  projectId: '104912345678901234',
  subAccount: '104912345678901234',
  keyId: 'hms-key-1',
  privateKeyPem: RSA_KEYPAIR.privateKey,
  tokenUri: HMS_DEFAULT_TOKEN_URI
}

const HMS_TOKEN = 'IQAAAACy0b1234567890abcdefghijklmnopqrstuvwxyz_:/+-0123456789'

function alertDelivery(overrides: Partial<PushDelivery> = {}): PushDelivery {
  return {
    ...buildPushDelivery({
      expiresAt: 1_700_000_300_000,
      registrationId: 'reg-hms-1',
      hostFingerprint: 'host-fp-1',
      notification: {
        notificationId: 'note-1',
        notificationSeq: 7,
        notificationEpoch: 'epoch-1',
        source: 'agent-task-complete',
        agentState: 'needs-input',
        title: 'Agent needs input',
        body: 'Approve the migration plan',
        worktreeId: 'wt-1',
        paneKey: 'pane-1'
      }
    }),
    ...overrides
  }
}

function liveViewDelivery(): PushDelivery {
  return buildPushDelivery({
    expiresAt: 1_700_000_300_000,
    registrationId: 'reg-hms-1',
    hostFingerprint: 'host-fp-1',
    notification: {
      kind: 'live-view',
      notificationId: 'lv-1',
      notificationSeq: 8,
      notificationEpoch: 'epoch-1',
      source: 'agent-task-complete',
      agentState: 'needs-input',
      title: 'Building project',
      body: 'Running tests (3/5)',
      liveView: {
        event: 'PROGRESS',
        operation: 1,
        activityId: 42,
        version: 3,
        phase: 'testing',
        keepTime: 120
      }
    }
  })
}

describe('HmsServiceAccountToken', () => {
  it('signs valid RS256 and PS256 JWTs, caches until 300s before expiry, and refreshes after invalidate', () => {
    let nowMs = 1_700_000_000_000
    const rs256 = new HmsServiceAccountToken(HMS_CREDENTIALS, () => nowMs)
    const token1 = rs256.getToken()
    const [headerB64 = '', payloadB64 = '', sigB64 = ''] = token1.split('.')
    expect(sigB64).toBeTruthy()

    const header = JSON.parse(Buffer.from(headerB64, 'base64url').toString('utf8')) as Record<
      string,
      unknown
    >
    const payload = JSON.parse(Buffer.from(payloadB64, 'base64url').toString('utf8')) as Record<
      string,
      unknown
    >
    expect(header).toEqual({ alg: 'RS256', kid: 'hms-key-1', typ: 'JWT' })
    expect(payload).toEqual({
      iss: HMS_CREDENTIALS.subAccount,
      aud: HMS_CREDENTIALS.tokenUri,
      iat: 1_700_000_000,
      exp: 1_700_000_000 + HMS_TOKEN_TTL_SECONDS
    })
    expect(
      verify(
        'sha256',
        Buffer.from(`${headerB64}.${payloadB64}`, 'utf8'),
        RSA_KEYPAIR.publicKey,
        Buffer.from(sigB64, 'base64url')
      )
    ).toBe(true)

    // Still cached just before the 300s early-refresh window.
    nowMs += HMS_TOKEN_TTL_SECONDS * 1000 - HMS_TOKEN_REFRESH_EARLY_MS - 1_000
    expect(rs256.getToken()).toBe(token1)

    // Enters the 300s early-refresh window -> re-mints.
    nowMs += 1_000
    const token2 = rs256.getToken()
    expect(token2).not.toBe(token1)

    // invalidate() forces an immediate re-mint on the next call.
    nowMs += 1_000
    rs256.invalidate()
    const token3 = rs256.getToken()
    expect(token3).not.toBe(token2)

    // Verify PS256 signature as well.
    const ps256 = new HmsServiceAccountToken(HMS_CREDENTIALS, () => nowMs, { algorithm: 'PS256' })
    const psToken = ps256.getToken()
    const [psHeaderB64 = '', psPayloadB64 = '', psSigB64 = ''] = psToken.split('.')
    expect(
      verify(
        'sha256',
        Buffer.from(`${psHeaderB64}.${psPayloadB64}`, 'utf8'),
        {
          key: RSA_KEYPAIR.publicKey,
          padding: constants.RSA_PKCS1_PSS_PADDING,
          saltLength: 32
        },
        Buffer.from(psSigB64, 'base64url')
      )
    ).toBe(true)
  })
})

describe('hmsMessagePayload', () => {
  it('encodes alert payload with push-type 0, category, notifyId, clickAction, ttl, and optional testMessage', () => {
    const delivery = alertDelivery()
    const encoded = hmsMessagePayload({
      delivery,
      token: HMS_TOKEN,
      category: 'WORK',
      testMessage: true,
      now: 1_700_000_000_000
    })
    expect(encoded.pushType).toBe(0)
    const body = JSON.parse(encoded.body) as {
      payload: {
        notification: {
          category: string
          title: string
          body: string
          notifyId: number
          clickAction: { actionType: number; data: Record<string, string> }
        }
      }
      target: { token: string[] }
      pushOptions: { ttl: number; testMessage?: boolean }
    }
    expect(body.target).toEqual({ token: [HMS_TOKEN] })
    expect(body.pushOptions).toEqual({ ttl: 300, testMessage: true })
    expect(body.payload.notification).toEqual({
      category: 'WORK',
      title: 'Agent needs input',
      body: 'Approve the migration plan',
      notifyId: hmsNotifyIdFor(delivery.collapseId),
      clickAction: {
        actionType: 0,
        data: {
          hostFingerprint: 'host-fp-1',
          paneKey: 'pane-1',
          worktreeId: 'wt-1',
          notificationId: 'note-1',
          notificationSeq: '7',
          notificationEpoch: 'epoch-1',
          source: 'agent-task-complete',
          agentState: 'needs-input'
        }
      }
    })
  })

  it('encodes live-view payload with push-type 7 and liveView fields', () => {
    const delivery = liveViewDelivery()
    const encoded = hmsMessagePayload({
      delivery,
      token: HMS_TOKEN,
      category: 'WORK',
      testMessage: false,
      now: 1_700_000_000_000
    })
    expect(encoded.pushType).toBe(7)
    const body = JSON.parse(encoded.body) as {
      payload: {
        activityId: number
        event: string
        operation: number
        version: number
        keepTime?: number
        activityData: {
          notificationData: {
            type: number
            title: string
            content: string
            phase: string
            data: Record<string, string>
          }
        }
      }
      target: { token: string[] }
      pushOptions: { ttl: number; testMessage?: boolean }
    }
    expect(body.target).toEqual({ token: [HMS_TOKEN] })
    expect(body.pushOptions).toEqual({ ttl: 300 })
    expect(body.payload.activityId).toBe(42)
    expect(body.payload.event).toBe('PROGRESS')
    expect(body.payload.operation).toBe(1)
    expect(body.payload.version).toBe(3)
    expect(body.payload.keepTime).toBe(120)
    expect(body.payload.activityData.notificationData.title).toBe('Building project')
    expect(body.payload.activityData.notificationData.content).toBe('Running tests (3/5)')
    expect(body.payload.activityData.notificationData.phase).toBe('testing')
  })
})

describe('HmsClient', () => {
  it('maps 80000000 to sent, 80300007 to dead, and 80300002 to non-retryable error', async () => {
    const requests: HmsRequest[] = []
    let response = { status: 200, body: JSON.stringify({ code: '80000000', msg: 'Success' }) }
    const client = new HmsClient({
      projectId: HMS_CREDENTIALS.projectId,
      accessToken: { getToken: () => 'jwt-token', invalidate: () => undefined },
      transport: async (req) => {
        requests.push(req)
        return response
      },
      now: () => 1_700_000_000_000
    })

    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({ status: 'sent' })
    expect(requests[0]?.url).toBe(
      `https://push-api.cloud.huawei.com/v3/${HMS_CREDENTIALS.projectId}/messages:send`
    )
    expect(requests[0]?.pushType).toBe(0)

    response = { status: 200, body: JSON.stringify({ code: '80300007', msg: 'Invalid token' }) }
    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'dead',
      reason: '80300007'
    })

    response = { status: 200, body: JSON.stringify({ code: '80300002', msg: 'Invalid param' }) }
    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: '80300002',
      retryable: false
    })
  })

  it('invalidates cached token and marks retryable on 80200001 and 80200003', async () => {
    let invalidations = 0
    let code = '80200001'
    const client = new HmsClient({
      projectId: HMS_CREDENTIALS.projectId,
      accessToken: {
        getToken: () => 'jwt-token',
        invalidate: () => {
          invalidations += 1
        }
      },
      transport: async () => ({ status: 200, body: JSON.stringify({ code }) }),
      now: () => 1_700_000_000_000
    })

    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: '80200001',
      retryable: true
    })
    expect(invalidations).toBe(1)

    code = '80200003'
    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: '80200003',
      retryable: true
    })
    expect(invalidations).toBe(2)
  })

  it('returns retryable backoff on 429, 5xx, and 80300010', async () => {
    let response: { status: number; body: string; retryAfterMs?: number } = {
      status: 429,
      body: '{}',
      retryAfterMs: 90_000
    }
    const client = new HmsClient({
      projectId: HMS_CREDENTIALS.projectId,
      accessToken: { getToken: () => 'jwt-token', invalidate: () => undefined },
      transport: async () => response,
      now: () => 1_700_000_000_000
    })

    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: 'http_429',
      retryable: true,
      retryAfterMs: 90_000
    })

    response = { status: 200, body: JSON.stringify({ code: '80300010' }) }
    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: '80300010',
      retryable: true,
      retryAfterMs: 60_000
    })

    response = { status: 503, body: 'unavailable' }
    expect(await client.send(alertDelivery(), { token: HMS_TOKEN })).toEqual({
      status: 'error',
      reason: 'http_503',
      retryable: true,
      retryAfterMs: 10_000
    })
  })
})

describe('HMS config & contract validation', () => {
  const baseEnv: NodeJS.ProcessEnv = {
    ORCA_PUSH_PUBLIC_URL: 'https://push.onorca.dev',
    ORCA_PUSH_FCM_PROJECT_ID: 'onorca-cloud'
  }

  it('parses HMS service account JSON, validates Huawei HTTPS token URI, and enforces all-or-nothing', () => {
    const config = loadPushConfig({
      ...baseEnv,
      ORCA_PUSH_HMS_SERVICE_ACCOUNT_JSON: JSON.stringify({
        project_id: HMS_CREDENTIALS.projectId,
        sub_account: HMS_CREDENTIALS.subAccount,
        key_id: HMS_CREDENTIALS.keyId,
        private_key: HMS_CREDENTIALS.privateKeyPem,
        token_uri: HMS_DEFAULT_TOKEN_URI
      })
    })
    expect(config.hms?.projectId).toBe(HMS_CREDENTIALS.projectId)
    expect(config.hmsCategory).toBe('WORK')
    expect(config.hmsTestMessage).toBe(false)

    expect(() =>
      loadPushConfig({
        ...baseEnv,
        ORCA_PUSH_HMS_PROJECT_ID: HMS_CREDENTIALS.projectId
      })
    ).toThrow(/configured together/)

    expect(() =>
      loadPushConfig({
        ...baseEnv,
        ORCA_PUSH_HMS_PROJECT_ID: HMS_CREDENTIALS.projectId,
        ORCA_PUSH_HMS_SUB_ACCOUNT: HMS_CREDENTIALS.subAccount,
        ORCA_PUSH_HMS_KEY_ID: HMS_CREDENTIALS.keyId,
        ORCA_PUSH_HMS_PRIVATE_KEY: HMS_CREDENTIALS.privateKeyPem,
        ORCA_PUSH_HMS_TOKEN_URI: 'https://evil.example.com/oauth2/v3/token'
      })
    ).toThrow(/Huawei domain/)
  })

  it('validates harmony registration and live-view notification contracts', () => {
    expect(
      PushDeviceRegistrationRequestSchema.safeParse({
        v: 1,
        deviceId: 'dev-1',
        platform: 'harmony',
        token: HMS_TOKEN,
        liveView: { enabled: true, activityId: 42 }
      }).success
    ).toBe(true)

    expect(
      PushDeviceRegistrationRequestSchema.safeParse({
        v: 1,
        deviceId: 'dev-1',
        platform: 'harmony',
        token: HMS_TOKEN,
        apnsEnvironment: 'production'
      }).success
    ).toBe(false)

    expect(
      PushDeviceRegistrationRequestSchema.safeParse({
        v: 1,
        deviceId: 'dev-1',
        platform: 'android',
        token: 'cQ1abcDEF_gh:APA91bZZ-zz0123456789abcdefghijklmnopqrstuvwxyz',
        liveView: { enabled: true }
      }).success
    ).toBe(false)

    expect(
      PushNotificationSchema.safeParse({
        kind: 'live-view',
        notificationSeq: 1,
        notificationEpoch: 'epoch-1',
        source: 'agent-task-complete',
        agentState: 'needs-input',
        title: 'Working',
        body: 'Step 1',
        liveView: {
          event: 'PROGRESS',
          operation: 0,
          activityId: 100,
          version: 1,
          phase: 'running'
        }
      }).success
    ).toBe(true)

    expect(
      PushNotificationSchema.safeParse({
        kind: 'live-view',
        notificationSeq: 1,
        notificationEpoch: 'epoch-1',
        source: 'agent-task-complete',
        agentState: 'needs-input',
        title: 'Working',
        body: 'Step 1'
      }).success
    ).toBe(false)
  })
})
