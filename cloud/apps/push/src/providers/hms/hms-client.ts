import { PUSH_DEFAULTS } from '@orca-cloud/push-contract/push-limits'
import { orcaDataStrings, type PushDelivery } from '../../delivery/push-delivery-message.js'
import { providerRetryAfter } from '../provider-retry-delay.js'
import type { PushProviderOutcome } from '../push-provider-outcome.js'
import type { HmsAccessTokenProvider } from './hms-access-token.js'

export type HmsPushType = 0 | 6 | 7

export type HmsRequest = {
  url: string
  accessToken: string
  pushType: HmsPushType
  body: string
}

export type HmsResponse = { status: number; body: string; retryAfterMs?: number }
export type HmsTransport = (request: HmsRequest) => Promise<HmsResponse>

export type HmsClientOptions = {
  projectId: string
  accessToken: HmsAccessTokenProvider
  transport: HmsTransport
  category?: string
  testMessage?: boolean
  now?: () => number
}

type HmsResponseBody = {
  code?: unknown
  msg?: unknown
}

export function hmsNotifyIdFor(collapseId: string): number {
  const parsed = Number.parseInt(collapseId.slice(0, 8), 16)
  if (!Number.isFinite(parsed)) return 1
  return Math.max(1, parsed & 0x7fffffff)
}

export function hmsMessagePayload(input: {
  delivery: PushDelivery
  token: string
  category: string
  testMessage: boolean
  now?: number
}): { pushType: HmsPushType; body: string } {
  const { delivery } = input
  const now = input.now ?? Date.now()
  const ttl = Math.max(0, Math.ceil((delivery.expiresAt - now) / 1000))
  const pushOptions = {
    ttl,
    ...(input.testMessage ? { testMessage: true } : {})
  }
  const target = { token: [input.token] }

  if (delivery.orca.kind === 'live-view' && delivery.liveView) {
    const { liveView } = delivery
    return {
      pushType: 7,
      body: JSON.stringify({
        payload: {
          activityId: liveView.activityId,
          event: liveView.event,
          operation: liveView.operation,
          version: liveView.version,
          ...(liveView.keepTime !== undefined ? { keepTime: liveView.keepTime } : {}),
          activityData: {
            notificationData: {
              type: 0,
              title: delivery.title,
              content: delivery.body,
              phase: liveView.phase,
              data: orcaDataStrings(delivery.orca)
            }
          }
        },
        target,
        pushOptions
      })
    }
  }

  if (delivery.orca.kind === 'dismiss') {
    return {
      pushType: 6,
      body: JSON.stringify({
        payload: {
          extraData: JSON.stringify(orcaDataStrings(delivery.orca))
        },
        target,
        pushOptions
      })
    }
  }

  return {
    pushType: 0,
    body: JSON.stringify({
      payload: {
        notification: {
          category: input.category,
          title: delivery.title,
          body: delivery.body,
          notifyId: hmsNotifyIdFor(delivery.collapseId),
          clickAction: {
            actionType: 0,
            data: orcaDataStrings(delivery.orca)
          }
        }
      },
      target,
      pushOptions
    })
  }
}

function readHmsCode(body: string): string | undefined {
  try {
    const parsed = JSON.parse(body) as HmsResponseBody
    return typeof parsed.code === 'string' ? parsed.code : undefined
  } catch {
    return undefined
  }
}

export class HmsClient {
  private readonly category: string
  private readonly testMessage: boolean
  private readonly now: () => number

  constructor(private readonly options: HmsClientOptions) {
    this.category = options.category ?? PUSH_DEFAULTS.hmsCategory
    this.testMessage = options.testMessage ?? false
    this.now = options.now ?? Date.now
  }

  async send(delivery: PushDelivery, device: { token: string }): Promise<PushProviderOutcome> {
    if (delivery.expiresAt <= this.now()) {
      return { status: 'error', reason: 'expired' }
    }
    if (delivery.orca.kind === 'live-view' && !delivery.liveView) {
      return { status: 'error', reason: 'missing_live_view_payload', retryable: false }
    }
    let response: HmsResponse
    try {
      const accessToken = await this.options.accessToken.getToken()
      const now = this.now()
      if (delivery.expiresAt <= now) {
        return { status: 'error', reason: 'expired' }
      }
      const { pushType, body } = hmsMessagePayload({
        delivery,
        token: device.token,
        category: this.category,
        testMessage: this.testMessage,
        now
      })
      response = await this.options.transport({
        url: `https://push-api.cloud.huawei.com/v3/${this.options.projectId}/messages:send`,
        accessToken,
        pushType,
        body
      })
    } catch (error) {
      return {
        status: 'error',
        reason: error instanceof Error ? error.name : 'transport_failed',
        retryable: true
      }
    }

    const code = readHmsCode(response.body)
    if (response.status >= 200 && response.status < 300 && code === '80000000') {
      return { status: 'sent' }
    }
    if (code === '80300007') {
      return { status: 'dead', reason: '80300007' }
    }
    if (code === '80200001' || code === '80200003' || response.status === 401) {
      this.options.accessToken.invalidate()
      return {
        status: 'error',
        reason: code ?? 'http_401',
        retryable: true,
        ...(response.retryAfterMs === undefined ? {} : { retryAfterMs: response.retryAfterMs })
      }
    }
    if (code === '80300002') {
      return { status: 'error', reason: '80300002', retryable: false }
    }
    if (response.status === 429 || response.status >= 500 || code === '80300010') {
      const minBackoffMs = response.status === 429 || code === '80300010' ? 60_000 : 10_000
      return {
        status: 'error',
        reason: code ?? `http_${response.status}`,
        retryable: true,
        retryAfterMs: Math.max(minBackoffMs, response.retryAfterMs ?? 0)
      }
    }
    return {
      status: 'error',
      reason: code ?? `http_${response.status}`,
      retryable: false
    }
  }
}

export function createHmsFetchTransport(fetchImpl: typeof fetch = fetch): HmsTransport {
  return async (request) => {
    const response = await fetchImpl(request.url, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${request.accessToken}`,
        'content-type': 'application/json',
        'push-type': String(request.pushType)
      },
      body: request.body,
      redirect: 'error',
      signal: AbortSignal.timeout(10_000)
    })
    return {
      status: response.status,
      body: await response.text(),
      retryAfterMs: providerRetryAfter(response.headers.get('retry-after') ?? undefined)
    }
  }
}
