export { MobileEndpointHysteresis } from '../../mobile/src/transport/connection/mobile-endpoint-hysteresis'
export { RelayDirectorRefusalStreak } from '../../mobile/src/transport/relay/relay-director-refusal-streak'
export {
  ConnectivityHandoffs,
  type NetworkStateReport
} from '../../mobile/src/transport/connection/connectivity-handoff'
export {
  relayOriginKind,
  type RelayOriginKind
} from '../../src/shared/remote-runtime/relay/client/relay-origin-kind'
export {
  diagnoseConnection,
  type ConnectionDiagnosis
} from '../../mobile/src/diagnostics/connection-diagnostics-analysis'
import { readMobileStagedReply as readMobileStagedReplyUpstream } from '../../mobile/src/transport/rpc/rpc-staged-reply-read'
import type { RpcResponse } from '../../mobile/src/transport/rpc/rpc-wire-types'
import type {
  SendRequestOptions,
  UnvalidatedRpcRequestPort
} from '../../mobile/src/transport/rpc/unvalidated-rpc-request-port'

export async function readMobileStagedReply(
  response: RpcResponse,
  session: UnvalidatedRpcRequestPort,
  options?: SendRequestOptions,
  code?: string
): Promise<RpcResponse> {
  return await readMobileStagedReplyUpstream(response, session, options, code)
}
export {
  DirectReturnProbe,
  directProbeTimeoutMsForEndpoint
} from '../../mobile/src/transport/relay/mobile-direct-return-probe'
export { RelayLeaseRotationTimer } from '../../mobile/src/transport/relay/mobile-relay-lease-rotation-timer'
import {
  MobileRelayBackgroundGraceTimer as BaseMobileRelayBackgroundGraceTimer,
  RELAY_BACKGROUND_GRACE_MS,
  RELAY_FOREGROUND_HEDGE_MS
} from '../../mobile/src/transport/relay/mobile-relay-background-grace'

export { RELAY_BACKGROUND_GRACE_MS, RELAY_FOREGROUND_HEDGE_MS }

export class MobileRelayBackgroundGraceTimer extends BaseMobileRelayBackgroundGraceTimer {
  /** @deprecated Use consumeExpired() */
  consumeExpiredOnResume(): boolean {
    return this.consumeExpired()
  }
}
export {
  RelayRetryDelays,
  RELAY_HOST_OFFLINE_RETRY_CEILING_MS,
  RELAY_STABLE_CONNECTION_MS
} from '../../mobile/src/transport/relay/mobile-relay-retry-delays'
export {
  resolveRelayEndpoint as resolveRelayEndpointWithFetch,
  RelayDirectorHttpError,
  RelayDirectorResolveTimeoutError,
  RelayResolveTimeoutBudget,
  relayDirectorRetryAfterMs,
  RELAY_DIRECTOR_RETRY_AFTER_MAX_MS
} from '../../src/shared/remote-runtime/relay/client/relay-director-resolve'
export {
  RelayHostOfflineStreak,
  isHostAttachTimeout
} from '../../src/shared/remote-runtime/relay/client/relay-host-offline-streak'
export { RelayOuterError as OfficialRelayOuterError } from '../../src/shared/remote-runtime/relay/client/relay-e2ee-link'
export {
  MOBILE_RELAY_CLOSE_CODE,
  MOBILE_RELAY_PHONE_CLOSE_REASON
} from '../../src/shared/remote-runtime/relay/mobile-relay-close-codes'
export {
  evaluateCompat as evaluateProtocolCompat,
  type CompatVerdict
} from '../../mobile/src/transport/connection/protocol-compat'
export {
  mobileConnectionPathLabel,
  mobileConnectionPathAccessibilityLabel
} from '../../mobile/src/transport/connection/mobile-connection-path-label'
export { TerminalUnreadableFrameResets } from '../../mobile/src/transport/rpc/terminal-unreadable-frame-resets'
export { buildRequestStreamUnsubscribe } from '../../mobile/src/transport/rpc/rpc-client-terminal-subscription'
export { hostStatusSchema } from '../../mobile/src/transport/hosts/host-status-reply-schema'
export {
  extractPairingCodeFromUrl,
  parsePairingCode as parseOfficialPairingCode
} from '../../mobile/src/pairing/pairing'
export { PairingOfferSchema } from '../../src/shared/remote-runtime/pairing/mobile-relay-pairing-offer'
export {
  applyResumeConfirmation,
  mobileRelayCredentialNeedsRotation,
  pendingRelayCredentialLease,
  persistResumeConfirmation,
  rotateMobileRelayCredential
} from '../../mobile/src/transport/relay/mobile-relay-credential-rotation'
export {
  MobileRelayCredentialBundleSchema,
  type MobileRelayCredentialBundle
} from '../../mobile/src/host-credentials/mobile-relay-credential-bundle'
export {
  confirmRelayResume,
  installRelayResumeCredential
} from '../../src/shared/remote-runtime/relay/client/relay-resume-credential'
export {
  hashRelayCredential,
  mintRelayCredential
} from '../../src/shared/remote-runtime/relay/relay-credential-hash'
export { relayConnectWebSocketUrl } from '../../src/shared/remote-runtime/relay/client/relay-connect-url'
export {
  RELAY_PHONE_AUTH_HEADER,
  RELAY_PHONE_E2EE_HELLO_HEADER,
  encodeRelayPhoneAuthHeader
} from '../../src/shared/remote-runtime/relay/mobile-relay-phone-protocol'
export { relayHostCloseReasonFrom } from '../../src/shared/remote-runtime/relay/relay-host-close-reason'

import { PairedE2EEV2ClientSession } from '../../src/shared/remote-runtime/e2ee/paired-e2ee-v2-client-session'
import type {
  AeadOpen,
  AeadSeal
} from '../../src/shared/remote-runtime/e2ee/mobile-e2ee-v2-framing'
import type { PairedE2EEPrimitives } from '../../src/shared/remote-runtime/e2ee/paired-e2ee-primitives'
import { MOBILE_PAIRED_E2EE_PRIMITIVES } from '../../mobile/src/transport/encryption/mobile-paired-e2ee-primitives'
import { RelayPhoneHelloSchema } from '../../src/shared/remote-runtime/relay/mobile-relay-phone-protocol'

export type HarmonyE2eeV2SessionArgs = {
  desktopPublicKeyB64: string
  transport: 'direct' | 'relay'
  relayHostId?: string
  sealAes256Gcm?: AeadSeal
  openAes256Gcm?: AeadOpen
}

export function createOfficialE2eeV2Session(
  args: HarmonyE2eeV2SessionArgs
): PairedE2EEV2ClientSession {
  const hasGcm = args.sealAes256Gcm !== undefined && args.openAes256Gcm !== undefined
  const primitives: PairedE2EEPrimitives = {
    ...MOBILE_PAIRED_E2EE_PRIMITIVES,
    ...(args.sealAes256Gcm ? { sealAes256Gcm: args.sealAes256Gcm } : {}),
    ...(args.openAes256Gcm ? { openAes256Gcm: args.openAes256Gcm } : {})
  }
  const session = PairedE2EEV2ClientSession.create({
    primitives,
    desktopPublicKeyB64: args.desktopPublicKeyB64,
    transport: args.transport,
    relayHostId: args.relayHostId,
    ciphers: hasGcm ? ['aes-256-gcm', 'xsalsa20-poly1305'] : ['xsalsa20-poly1305']
  })
  session.precomputeSharedSecret()
  return session
}

export function encodeRelayHelloHeaderValue(helloText: string): string {
  const b64 = MOBILE_PAIRED_E2EE_PRIMITIVES.encodeBase64(new TextEncoder().encode(helloText))
  return b64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')
}

export type ParsedRelayHelloFrame = {
  ok: boolean
  code?: number
  credentialKind?: 'invite' | 'resume'
  leaseExpiresAt?: number
  e2eeHelloForwarded?: boolean
  acceptedCredentialVersion?: number
  acceptedAs?: 'current' | 'grace'
  resumeExpiresAt?: number
  graceExpiresAt?: number
}

export function parseOfficialRelayPhoneHello(rawJson: string): ParsedRelayHelloFrame | null {
  let value: unknown
  try {
    value = JSON.parse(rawJson)
  } catch {
    return null
  }
  const parsed = RelayPhoneHelloSchema.safeParse(value)
  if (!parsed.success) {
    return null
  }
  if (!parsed.data.ok) {
    return { ok: false, code: parsed.data.code }
  }
  const data = parsed.data
  if (data.credentialKind === 'resume') {
    return {
      ok: true,
      credentialKind: 'resume',
      leaseExpiresAt: data.leaseExpiresAt,
      e2eeHelloForwarded: data.e2eeHelloForwarded === true,
      acceptedCredentialVersion: data.acceptedCredentialVersion,
      acceptedAs: data.acceptedAs,
      resumeExpiresAt: data.resumeExpiresAt,
      graceExpiresAt: data.graceExpiresAt
    }
  }
  return {
    ok: true,
    credentialKind: 'invite',
    leaseExpiresAt: data.leaseExpiresAt,
    e2eeHelloForwarded: data.e2eeHelloForwarded === true
  }
}
