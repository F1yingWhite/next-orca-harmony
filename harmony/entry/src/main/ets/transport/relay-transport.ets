import { http, webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  encodeRelayHelloHeaderValue,
  encodeRelayPhoneAuthHeader,
  MOBILE_RELAY_CLOSE_CODE,
  MOBILE_RELAY_PHONE_CLOSE_REASON,
  OfficialRelayOuterError,
  parseOfficialRelayPhoneHello,
  RELAY_PHONE_AUTH_HEADER,
  RELAY_PHONE_E2EE_HELLO_HEADER,
  relayConnectWebSocketUrl,
  relayHostCloseReasonFrom,
  RelayOriginKind,
  relayOriginKind,
  resolveRelayEndpointWithFetch
} from '../mobile/orca-mobile';
import { E2eeV2Codec } from '../security/e2ee-v2-codec';
import { isCanonicalHttpsOrigin } from '../security/pairing-codec';
import { DirectTransport } from './direct-transport';
import { MobileRelayEndpoint } from './transport-types';
import { t } from '../i18n/harmony-i18n';

const RELAY_ERROR_CLOSE_GRACE_MS = 250;

export class RelayOuterError extends OfficialRelayOuterError {
  constructor(
    code: number,
    rejectedByRelayHello: boolean = false,
    closeReason: string = '',
    originKind: RelayOriginKind = 'other'
  ) {
    super(code, rejectedByRelayHello, closeReason, originKind);
  }

  isDirectorRecoverable(): boolean {
    if (this.code === MOBILE_RELAY_CLOSE_CODE.WRONG_CELL || this.code === MOBILE_RELAY_CLOSE_CODE.DRAINING) {
      return true;
    }
    if (this.code === 1006) {
      return this.closeReason !== 'connect-rejected' && this.closeReason !== 'cancelled';
    }
    return false;
  }

  isAuthFailure(): boolean {
    return this.code === 4001 || this.code === MOBILE_RELAY_CLOSE_CODE.BAD_OUTER_CREDENTIAL;
  }

  isAttachTimeout(): boolean {
    return this.code === MOBILE_RELAY_CLOSE_CODE.HOST_OFFLINE &&
      this.closeReason === MOBILE_RELAY_PHONE_CLOSE_REASON.HOST_ATTACH_TIMEOUT;
  }

  isHostOffline(): boolean {
    return this.code === MOBILE_RELAY_CLOSE_CODE.HOST_OFFLINE && !this.isAttachTimeout();
  }

  // 1001 ("going away") is no verdict on this phone: earns one quick redial per streak.
  isGoingAway(): boolean {
    return !this.rejectedByRelayHello && this.code === 1001;
  }
}

export interface RelayHelloAccepted {
  credentialKind: 'invite' | 'resume';
  leaseExpiresAt: number;
  e2eeHelloForwarded: boolean;
  acceptedCredentialVersion?: number;
  acceptedAs?: 'current' | 'grace';
  resumeExpiresAt?: number;
  graceExpiresAt?: number;
}

export interface RelayConnectOptions {
  cellUrl: string;
  directorUrl: string;
  relayHostId: string;
  credential: string;
  credentialVersion?: number;
  expectedCredentialKind: 'invite' | 'resume';
  publicKeyB64: string;
  deviceToken: string;
  hostName: string;
  timeoutMs?: number;
}

export interface RelayMovedResult {
  cellUrl: string;
  assignmentEpoch: number;
}

interface RelayAuthFrame {
  type: string;
  v: number;
  mode: string;
  credential: string;
}

interface DirectorResolveBody {
  v: number;
  relayHostId: string;
  resumeToken: string;
}

class HarmonyFetchHeaders {
  private readonly raw: Record<string, string> = {};

  constructor(headerObj: Object | undefined) {
    if (headerObj && typeof headerObj === 'object') {
      const rec = headerObj as Record<string, Object>;
      const keys = Object.keys(rec);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const v = rec[k];
        this.raw[k.toLowerCase()] = Array.isArray(v) ? String((v as Object[])[0] ?? '') : String(v ?? '');
      }
    }
  }

  get(name: string): string | null {
    const val = this.raw[name.toLowerCase()];
    return val !== undefined ? val : null;
  }
}

class HarmonyFetchResponse {
  readonly ok: boolean;
  readonly status: number;
  readonly headers: HarmonyFetchHeaders;
  private readonly bodyText: string;

  constructor(status: number, headerObj: Object | undefined, bodyText: string) {
    this.status = status;
    this.ok = status >= 200 && status < 300;
    this.headers = new HarmonyFetchHeaders(headerObj);
    this.bodyText = bodyText;
  }

  async text(): Promise<string> {
    return this.bodyText;
  }
}

export async function resolveRelayEndpoint(
  relay: MobileRelayEndpoint,
  resumeToken: string,
  timeoutMs: number = 5000
): Promise<MobileRelayEndpoint> {
  return await resolveRelayEndpointWithFetch({
    relay,
    resumeToken,
    timeoutMs,
    fetchImpl: async (url: string, init: object): Promise<object> => {
      const initRec = init as Record<string, Object>;
      const client = http.createHttp();
      try {
        const defaultHeader: Record<string, string> = { 'content-type': 'application/json' };
        const response = await client.request(url, {
          method: http.RequestMethod.POST,
          header: (initRec['headers'] as Object) ?? (defaultHeader as Object),
          extraData: typeof initRec['body'] === 'string' ? initRec['body'] as string : '',
          connectTimeout: timeoutMs,
          readTimeout: timeoutMs,
          expectDataType: http.HttpDataType.STRING
        });
        const body = typeof response.result === 'string' ? response.result : '';
        return new HarmonyFetchResponse(response.responseCode, response.header, body);
      } finally {
        client.destroy();
      }
    }
  });
}

export function resolveInviteMovedFromDirector(
  directorUrl: string,
  relayHostId: string,
  inviteToken: string,
  timeoutMs: number = 6000
): Promise<RelayMovedResult> {
  return new Promise<RelayMovedResult>((resolve, reject) => {
    const socket = webSocket.createWebSocket();
    let settled = false;
    const finish = (error: Object | null, result?: RelayMovedResult): void => {
      if (settled) {
        return;
      }
      settled = true;
      clearTimeout(timer);
      try {
        socket.off('open');
        socket.off('message');
        socket.off('close');
        socket.off('error');
      } catch {
        // Ignore detach errors
      }
      socket.close().catch(() => {});
      if (error) {
        reject(error);
      } else if (result) {
        resolve(result);
      }
    };
    const timer = setTimeout(() => {
      finish(new Error(t('transport.relay.directorTimeout')));
    }, timeoutMs);

    socket.on('open', () => {
      const authFrame: RelayAuthFrame = {
        type: 'relay-auth',
        v: 1,
        mode: 'connect',
        credential: inviteToken
      };
      socket.send(JSON.stringify(authFrame)).catch((err: Error) => finish(err));
    });
    socket.on('message', (err: BusinessError, data: string | ArrayBuffer) => {
      if (err || typeof data !== 'string') {
        return;
      }
      try {
        const msg = JSON.parse(data) as Record<string, Object>;
        if (msg['type'] === 'relay-moved' && msg['v'] === 1 &&
          typeof msg['cellUrl'] === 'string' && isCanonicalHttpsOrigin(msg['cellUrl'] as string) &&
          typeof msg['assignmentEpoch'] === 'number' && Number.isInteger(msg['assignmentEpoch'] as number) &&
          (msg['assignmentEpoch'] as number) >= 0) {
          finish(null, {
            cellUrl: msg['cellUrl'] as string,
            assignmentEpoch: msg['assignmentEpoch'] as number
          });
          return;
        }
        if (msg['type'] === 'relay-hello' && msg['ok'] === false && typeof msg['code'] === 'number') {
          finish(new RelayOuterError(msg['code'] as number, true, '', 'director'));
          return;
        }
        finish(new Error(t('transport.relay.directorNoRedirect')));
      } catch {
        finish(new Error(t('transport.relay.directorParseFailed')));
      }
    });
    socket.on('error', (err: BusinessError) => {
      finish(new Error(t('transport.relay.directorConnectFailed', { 'code': err.code })));
    });
    socket.on('close', (_err: BusinessError, result: webSocket.CloseResult) => {
      finish(new RelayOuterError(result?.code || 1006, false, result?.reason ?? '', 'director'));
    });

    const headers: Record<string, string> = {};
    headers[RELAY_PHONE_AUTH_HEADER] = `Bearer ${inviteToken}`;
    const url = relayConnectWebSocketUrl(directorUrl, relayHostId);
    socket.connect(url, { header: headers }).then((accepted: boolean) => {
      if (!accepted) {
        finish(new Error(t('transport.relay.directorUnavailable')));
      }
    }).catch((err: Error) => {
      finish(err);
    });
  });
}

export class RelayTransport extends DirectTransport {
  private outerReady: boolean = false;
  private rejectedHelloCode: number | null = null;
  private closeGraceTimer: number = -1;
  private relayCredential: string = '';
  private expectedKind: 'invite' | 'resume' = 'resume';
  private currentOriginKind: RelayOriginKind = 'other';
  usedCredentialVersion: number = 1;
  lastHello: RelayHelloAccepted | null = null;
  lastOuterError: RelayOuterError | null = null;

  getLeaseExpiresAt(): number {
    return this.lastHello?.leaseExpiresAt ?? 0;
  }

  getResumeExpiresAt(): number {
    return this.lastHello?.resumeExpiresAt ?? 0;
  }

  async connectRelay(options: RelayConnectOptions): Promise<RelayHelloAccepted> {
    this.close();
    this.offer = {
      endpoint: options.cellUrl,
      deviceToken: options.deviceToken,
      publicKeyB64: options.publicKeyB64,
      hostName: options.hostName
    };
    this.closed = false;
    this._lastInboundAt = 0;
    this.outerReady = false;
    this.rejectedHelloCode = null;
    this.lastHello = null;
    this.lastOuterError = null;
    this.relayCredential = options.credential;
    this.usedCredentialVersion = options.credentialVersion ?? 1;
    this.expectedKind = options.expectedCredentialKind;
    this.currentOriginKind = relayOriginKind(options.cellUrl, options.directorUrl);
    this.transportGeneration++;
    this.watchdog.configure({
      idleProbeMs: 15000,
      probeTimeoutMs: 4000,
      missedProbeLimit: 2,
      minDecisiveMissedLimit: 2,
      requestTimeoutMs: 30000
    });
    this.emitStateChange('connecting');

    // Create E2EE v2 codec up front so x-orca-e2ee-hello can ride on the WS upgrade request.
    const codec = await E2eeV2Codec.create(options.publicKeyB64, 'relay', options.relayHostId);
    if (this.closed) {
      throw new RelayOuterError(1006, false, 'cancelled', this.currentOriginKind);
    }
    this.codec = codec;

    const socket = webSocket.createWebSocket();
    this.socket = socket;
    socket.on('open', () => {
      if (this.socket === socket) {
        this.sendRelayAuth();
      }
    });
    socket.on('message', (error: BusinessError, data: string | ArrayBuffer) => {
      if (this.socket !== socket || error) {
        return;
      }
      if (typeof data === 'string') {
        const raw = data;
        this.enqueueInbound(() => this.handleRelayText(raw));
      } else if (data instanceof ArrayBuffer) {
        const bytes = new Uint8Array(data);
        this.enqueueInbound(() => {
          if (this.outerReady) {
            this.handleBinary(bytes);
          }
        });
      }
    });
    socket.on('close', (_error: BusinessError, result: webSocket.CloseResult) => {
      if (this.socket === socket) {
        this.handleRelayClose(result?.code, result?.reason ?? '');
      }
    });
    socket.on('error', (_error: BusinessError) => {
      if (this.socket !== socket || this.closed) {
        return;
      }
      this.awaitRelayClose();
    });

    const connected = new Promise<void>((resolve, reject) => {
      this.connectResolve = resolve;
      this.connectReject = reject;
    });
    const timeoutMs = options.timeoutMs ?? 10000;
    this.connectTimeout = setTimeout(() => {
      const err = new RelayOuterError(1006, false, 'timeout', this.currentOriginKind);
      this.lastOuterError = err;
      this.failConnect(err);
      this.close();
    }, timeoutMs);

    const headers: Record<string, string> = {};
    headers[RELAY_PHONE_AUTH_HEADER] = encodeRelayPhoneAuthHeader(options.credential);
    headers[RELAY_PHONE_E2EE_HELLO_HEADER] = encodeRelayHelloHeaderValue(codec.helloText());
    const wsUrl = relayConnectWebSocketUrl(options.cellUrl, options.relayHostId);

    try {
      const accepted = await socket.connect(wsUrl, { header: headers });
      if (!accepted) {
        this.close();
        throw new RelayOuterError(1006, false, 'connect-rejected', this.currentOriginKind);
      }
    } catch (error) {
      this.close();
      throw error as Error;
    }

    await connected;
    await this.finishCapabilityAdvertisement();
    if (!this.lastHello) {
      throw new Error(t('transport.relay.missingHello'));
    }
    return this.lastHello;
  }

  // Server rejects clientCapabilities in v2 Relay token e2ee_auth for non-runtime scopes (4001 bad_auth).
  protected shouldIncludeCapabilitiesInE2eeAuth(): boolean {
    return false;
  }

  close(): void {
    this.clearCloseGrace();
    this.outerReady = false;
    this.rejectedHelloCode = null;
    super.close();
  }

  private sendRelayAuth(): void {
    if (this.closed || this.outerReady) {
      return;
    }
    this.emitStateChange('handshaking');
    const authFrame: RelayAuthFrame = {
      type: 'relay-auth',
      v: 1,
      mode: 'connect',
      credential: this.relayCredential
    };
    this.sendText(JSON.stringify(authFrame)).catch((error: Error) => {
      this.failConnect(error);
      this.close();
    });
  }

  private async handleRelayText(raw: string): Promise<void> {
    if (this.closed || this.rejectedHelloCode !== null) {
      return;
    }
    if (this.outerReady) {
      await this.handleText(raw);
      return;
    }
    try {
      const parsed = parseOfficialRelayPhoneHello(raw);
      if (!parsed) {
        throw new Error(t('transport.relay.invalidHello'));
      }
      if (!parsed.ok) {
        const code = parsed.code ?? 4000;
        this.rejectedHelloCode = code;
        this.awaitRelayClose();
        return;
      }
      const kind = parsed.credentialKind;
      if (kind !== this.expectedKind) {
        throw new Error(t('transport.relay.credentialKindMismatch'));
      }
      this.noteInboundFrame();
      const accepted: RelayHelloAccepted = {
        credentialKind: kind,
        leaseExpiresAt: parsed.leaseExpiresAt ?? 0,
        e2eeHelloForwarded: parsed.e2eeHelloForwarded === true,
        acceptedCredentialVersion: parsed.acceptedCredentialVersion,
        acceptedAs: parsed.acceptedAs,
        resumeExpiresAt: parsed.resumeExpiresAt,
        graceExpiresAt: parsed.graceExpiresAt
      };
      this.lastHello = accepted;
      this.outerReady = true;
      if (!accepted.e2eeHelloForwarded && this.codec && !this.closed) {
        await this.sendText(this.codec.helloText());
      }
    } catch (error) {
      this.failConnect(error as Error);
      this.close();
    }
  }

  private awaitRelayClose(): void {
    if (this.closeGraceTimer >= 0) {
      return;
    }
    this.closeGraceTimer = setTimeout(() => {
      this.closeGraceTimer = -1;
      const code = this.rejectedHelloCode ?? 1006;
      const wasRejectedByHello = this.rejectedHelloCode !== null;
      const isAuthFail = code === 4001 || code === 4401;
      const err = new RelayOuterError(code, wasRejectedByHello, '', this.currentOriginKind);
      this.lastOuterError = err;
      this.failConnect(err);
      this.close();
      if (isAuthFail) {
        this.emitStateChange('auth-failed');
      }
    }, RELAY_ERROR_CLOSE_GRACE_MS);
  }

  private clearCloseGrace(): void {
    if (this.closeGraceTimer >= 0) {
      clearTimeout(this.closeGraceTimer);
      this.closeGraceTimer = -1;
    }
  }

  private handleRelayClose(code?: number, reason: string = ''): void {
    this.clearCloseGrace();
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.authenticated = false;
    this.outerReady = false;
    this.stopHeartbeat();
    this.resetTransportQueues();
    const socket = this.socket;
    this.socket = null;
    this.codec = null;
    if (socket) {
      this.detachSocketListeners(socket);
    }
    this.clearActiveStreams();
    this.clearTerminalStreams();
    if (this.connectTimeout >= 0) {
      clearTimeout(this.connectTimeout);
      this.connectTimeout = -1;
    }
    this.invokeReleaseHook();
    const effectiveCode = this.rejectedHelloCode ?? (code || 1006);
    const typedReason = relayHostCloseReasonFrom(reason);
    const outerErr = new RelayOuterError(
      effectiveCode,
      this.rejectedHelloCode !== null,
      typedReason ?? reason,
      this.currentOriginKind
    );
    this.lastOuterError = outerErr;
    this.failConnect(outerErr);
    this.rejectPending(t('transport.relay.disconnectedUnconfirmed'), 'disconnected');
    if (effectiveCode === 4001 || effectiveCode === 4401) {
      this.emitStateChange('auth-failed');
    } else {
      this.emitStateChange('disconnected');
    }
  }
}
