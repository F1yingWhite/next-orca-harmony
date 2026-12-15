import {
  buildRequestStreamUnsubscribe,
  chatCapabilities,
  readMobileStagedReply,
  TerminalUnreadableFrameResets,
  workerContract
} from '../mobile/orca-mobile';
import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { concat } from '../security/byte-codec';
import { PairingOffer } from '../security/pairing-codec';
import { E2eeV2Codec } from '../security/e2ee-v2-codec';
import { RpcRefusal, RpcResponse } from '../protocol/reply-readers';
import {
  classifyDirectPath,
  ConnectionPath,
  ConnectionState,
  isRuntimeExecutionHostId,
  PhysicalTransport,
  RpcEnvelopeFields,
  StreamListener
} from './transport-types';
import { LivenessWatchdog } from './liveness-watchdog';
import { appLifecycleBus } from './network-monitor';
import { t } from '../i18n/harmony-i18n';

export { ConnectionState, StreamListener };

export class DirectAuthRejectedError extends Error {
  constructor(message: string) {
    super(message);
  }
}

export class WebSocketCreateError extends Error {
  constructor(message: string) {
    super(message);
  }
}

const CAPABILITY_ADVERT_TIMEOUT_MS = 8000;
const CAPABILITY_ADVERT_RETRY_DELAY_MS = 600;
const DEFAULT_RPC_TIMEOUT_MS = 30000;
const STREAM_OPEN_TIMEOUT_MS = 15000;
const DIRECT_ERROR_CLOSE_GRACE_MS = 250;
const RUNTIME_RPC_REPLY_STAGED_CODE = 'reply_staged';
const RUNTIME_RPC_READ_STAGED_REPLY_METHOD = 'rpc.readStagedReply';
const RUNTIME_RPC_STAGED_REPLY_CLIENT_CAPABILITY = 'rpc.staged-reply.v1';
const RELAY_HOST_ROWS_CHANGED_CAPABILITY = 'mobile.relay-host-rows-changed-event.v1';
const BINARY_CHANNEL_KIND = 0x6d;
const BINARY_CHANNEL_VERSION = 1;
const BINARY_CHANNEL_OPCODE_DATA = 1;
const BINARY_CHANNEL_HEADER_BYTES = 8;

function buildAdvertisedClientCapabilities(): string[] {
  const out: string[] = chatCapabilities.slice();
  if (!out.includes(RELAY_HOST_ROWS_CHANGED_CAPABILITY)) {
    out.push(RELAY_HOST_ROWS_CHANGED_CAPABILITY);
  }
  if (!out.includes(RUNTIME_RPC_STAGED_REPLY_CLIENT_CAPABILITY)) {
    out.push(RUNTIME_RPC_STAGED_REPLY_CLIENT_CAPABILITY);
  }
  return out;
}

const CLIENT_ADVERTISED_CAPABILITIES: string[] = buildAdvertisedClientCapabilities();

function shouldBypassSystemProxy(endpoint: string, pathHint?: ConnectionPath): boolean {
  if (pathHint === 'lan' || pathHint === 'tailscale') {
    return true;
  }
  const lower = endpoint.trim().toLowerCase();
  return lower.startsWith('ws://127.0.0.1') ||
    lower.startsWith('wss://127.0.0.1') ||
    lower.startsWith('ws://localhost') ||
    lower.startsWith('wss://localhost') ||
    lower.startsWith('ws://[::1]') ||
    lower.startsWith('wss://[::1]');
}

interface AuthMessage {
  type: string;
  v: number;
  transcriptHashB64: string;
  deviceToken: string;
  clientCapabilities?: string[];
}

interface NotificationUnsubscribeParams {
  subscriptionId: string;
}

interface StatusProbeParams {
  probe: boolean;
}

interface OutboundSendItem {
  generation: number;
  seal: boolean;
  payload: string;
  resolve: () => void;
  reject: (error: Error) => void;
}

interface PendingRequest {
  method: string;
  resolve: (response: RpcResponse) => void;
  reject: (error: RpcRefusal) => void;
  listener: StreamListener | null;
  timeout: number;
  sentToWire: boolean;
  isProbe: boolean;
}

interface ActiveStream {
  method: string;
  params: Object;
  envelope?: RpcEnvelopeFields;
  listener: StreamListener | null;
  timeout: number;
  subscriptionId: string | null;
  terminal: string | null;
  clientId: string | null;
  sentToWire: boolean;
  opened: boolean;
}

export class DirectTransport implements PhysicalTransport {
  protected socket: webSocket.WebSocket | null = null;
  protected codec: E2eeV2Codec | null = null;
  private pendingCodecPromise: Promise<E2eeV2Codec> | null = null;
  private pending: Map<string, PendingRequest> = new Map();
  private streams: Map<string, ActiveStream> = new Map();
  private requestCounter: number = 0;
  protected authenticated: boolean = false;
  protected closed: boolean = true;
  protected offer: PairingOffer | null = null;
  protected connectResolve: (() => void) | null = null;
  protected connectReject: ((error: Object) => void) | null = null;
  protected connectTimeout: number = -1;
  private directCloseGraceTimer: number = -1;
  private pendingErrorCode: number | null = null;
  protected transportGeneration: number = 0;
  private outboundQueue: OutboundSendItem[] = [];
  private outboundDraining: boolean = false;
  private inboundChain: Promise<void> = Promise.resolve();
  private terminalListeners: Map<number, StreamListener> = new Map();
  private terminalIdsByRequest: Map<string, Set<number>> = new Map();
  private terminalSnapshotMeta: Map<number, Record<string, Object>> = new Map();
  private terminalSnapshotChunks: Map<number, Uint8Array[]> = new Map();
  private outputDecoders: Map<number, util.TextDecoder> = new Map();
  private unreadableFrameResets: TerminalUnreadableFrameResets = new TerminalUnreadableFrameResets();
  private decryptFailures: number = 0;
  protected _lastInboundAt: number = 0;
  private releaseHook: (() => void) | null = null;
  protected readonly watchdog: LivenessWatchdog;
  protected readonly connectionListeners: Set<(connected: boolean) => void> = new Set();
  protected readonly stateListeners: Set<(state: ConnectionState) => void> = new Set();
  private lastNotifiedConnected: boolean | null = null;
  protected currentState: ConnectionState = 'disconnected';
  protected reconnectAttemptCount: number = 0;
  private foregroundHandler: ((reason?: string) => void) | null = null;

  onStateChange: (state: ConnectionState) => void = () => {};
  onRttSample: ((rttMs: number) => void) | null = null;

  constructor() {
    this.watchdog = new LivenessWatchdog({
      sendProbe: async (timeoutMs: number): Promise<void> => {
        const params: StatusProbeParams = { probe: true };
        await this.requestWithTimeout('status.get', params, timeoutMs, undefined, true);
      },
      getLastInboundAt: (): number => this._lastInboundAt,
      isAuthenticated: (): boolean => this.authenticated && !this.closed,
      isLinkBusy: (framesArrived: boolean, silentMs: number): boolean => {
        return framesArrived || (silentMs < DEFAULT_RPC_TIMEOUT_MS && this.hasWrittenPendingRequest());
      },
      requestTimeoutMs: DEFAULT_RPC_TIMEOUT_MS,
      onDead: (reason: string): void => {
        hilog.warn(0x0001, 'OrcaConn', 'watchdog onDead reason=%{public}s', reason);
        this.close();
      },
      onRttSample: (rttMs: number): void => {
        this.onRttSample?.(rttMs);
      }
    });
  }

  get lastInboundAt(): number {
    return this._lastInboundAt;
  }

  get ewmaRttMs(): number | null {
    return this.watchdog.ewmaRttMs;
  }

  isAuthenticated(): boolean {
    return this.authenticated && !this.closed;
  }

  addConnectionListener(listener: (connected: boolean) => void): () => void {
    this.connectionListeners.add(listener);
    return () => {
      this.connectionListeners.delete(listener);
    };
  }

  getConnectionState(): ConnectionState {
    if (this.isAuthenticated()) {
      return 'connected';
    }
    return this.currentState;
  }

  getGeneration(): number {
    return 0;
  }

  getReconnectAttempt(): number {
    return this.reconnectAttemptCount;
  }

  setReconnectAttempt(attempt: number): void {
    this.reconnectAttemptCount = Math.max(0, attempt);
  }

  setForegroundHandler(handler: ((reason?: string) => void) | null): void {
    this.foregroundHandler = handler;
  }

  notifyForeground(reason?: string): void {
    if (this.foregroundHandler) {
      try {
        this.foregroundHandler(reason);
      } catch {
        // Ignore foreground handler errors
      }
    }
    appLifecycleBus.notifyForeground();
    if (!this.foregroundHandler && this.isAuthenticated()) {
      this.probeLivenessNow();
    }
  }

  addStateListener(listener: (state: ConnectionState) => void): () => void {
    this.stateListeners.add(listener);
    return () => {
      this.stateListeners.delete(listener);
    };
  }

  updateTerminalSubscriptionViewport(_terminal: string, _cols: number, _rows: number): void {
    // Implemented by LogicalRpcTransport.
  }

  protected notifyConnectionListeners(connected: boolean): void {
    if (this.lastNotifiedConnected === connected) {
      return;
    }
    this.lastNotifiedConnected = connected;
    this.connectionListeners.forEach((listener: (isConnected: boolean) => void) => {
      try {
        listener(connected);
      } catch {
        // Ignore listener errors
      }
    });
  }

  protected notifyStateListeners(state: ConnectionState): void {
    this.currentState = state;
    if (state === 'connected') {
      this.reconnectAttemptCount = 0;
    }
    this.stateListeners.forEach((listener: (nextState: ConnectionState) => void) => {
      try {
        listener(state);
      } catch {
        // Ignore listener errors
      }
    });
  }

  protected emitStateChange(state: ConnectionState): void {
    this.currentState = state;
    if (state === 'connected') {
      this.reconnectAttemptCount = 0;
    }
    this.onStateChange(state);
    this.notifyStateListeners(state);
    if (state === 'connected') {
      this.notifyConnectionListeners(true);
    } else if (state === 'disconnected' || state === 'auth-failed') {
      this.notifyConnectionListeners(false);
    }
  }

  probeLivenessNow(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.watchdog.probeNow(decisiveTimeoutMs, missedLimit);
  }

  probeAfterBackground(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.watchdog.probeAfterBackground(decisiveTimeoutMs, missedLimit);
  }

  setReleaseHook(release: (() => void) | null): void {
    this.releaseHook = release;
  }

  protected invokeReleaseHook(): void {
    const hook = this.releaseHook;
    this.releaseHook = null;
    if (hook) {
      try {
        hook();
      } catch {
        // Ignore cleanup failure
      }
    }
  }

  protected noteInboundFrame(): void {
    this._lastInboundAt = Date.now();
    this.watchdog.noteInbound();
  }

  private hasWrittenPendingRequest(): boolean {
    let found = false;
    this.pending.forEach((entry: PendingRequest) => {
      if (!entry.isProbe && entry.sentToWire) {
        found = true;
      }
    });
    return found;
  }

  protected resetTransportQueues(): void {
    this.transportGeneration++;
    const queued = this.outboundQueue;
    this.outboundQueue = [];
    for (let i = 0; i < queued.length; i++) {
      queued[i].reject(new Error(t('transport.connection.closed')));
    }
    this.inboundChain = Promise.resolve();
  }

  protected detachSocketListeners(socket: webSocket.WebSocket): void {
    try {
      socket.off('open');
      socket.off('message');
      socket.off('close');
      socket.off('error');
    } catch {
      // Ignore detach errors on already-closed sockets
    }
  }

  protected enqueueInbound(task: () => Promise<void> | void): void {
    const gen = this.transportGeneration;
    this.inboundChain = this.inboundChain.then((): Promise<void> | void => {
      if (gen !== this.transportGeneration || this.closed) {
        return;
      }
      return task();
    }).catch(() => {
      // Errors inside inbound handlers are handled locally
    });
  }

  protected enqueueSend(payload: string, seal: boolean): Promise<void> {
    if (!this.socket || this.closed || (seal && !this.codec)) {
      return Promise.reject(new Error(t('transport.connection.unavailable')));
    }
    const gen = this.transportGeneration;
    return new Promise<void>((resolve, reject) => {
      this.outboundQueue.push({
        generation: gen,
        seal,
        payload,
        resolve,
        reject
      });
      void this.drainOutboundQueue();
    });
  }

  private async drainOutboundQueue(): Promise<void> {
    if (this.outboundDraining) {
      return;
    }
    this.outboundDraining = true;
    try {
      while (this.outboundQueue.length > 0) {
        const item = this.outboundQueue.shift()!;
        if (item.generation !== this.transportGeneration || this.closed || !this.socket) {
          item.reject(new Error(t('transport.connection.unavailable')));
          continue;
        }
        if (item.seal && !this.codec) {
          item.reject(new Error(t('transport.connection.unavailable')));
          continue;
        }
        let wireText: string;
        try {
          // Encrypt only when dequeued so FIFO ordering matches E2EE v2 outboundCounter.
          wireText = item.seal ? this.codec!.sealText(item.payload) : item.payload;
        } catch (error) {
          item.reject(error as Error);
          continue;
        }
        const sock = this.socket;
        try {
          const sent = await sock.send(wireText);
          if (!sent) {
            throw new Error(t('transport.connection.writeFailed'));
          }
          item.resolve();
        } catch (error) {
          item.reject(error as Error);
          if (item.seal && item.generation === this.transportGeneration && !this.closed) {
            // sealText already incremented outboundCounter; close socket to prevent E2EE counter desync.
            this.close();
          }
        }
      }
    } finally {
      this.outboundDraining = false;
    }
  }

  protected sendText(text: string): Promise<void> {
    return this.enqueueSend(text, false);
  }

  protected sendSealedText(plaintext: string): Promise<void> {
    return this.enqueueSend(plaintext, true);
  }

  async connect(offer: PairingOffer, timeoutMs: number = 12000): Promise<void> {
    const pendingReleaseHook = this.socket === null ? this.releaseHook : null;
    if (pendingReleaseHook) {
      this.releaseHook = null;
    }
    this.close();
    if (pendingReleaseHook) {
      this.releaseHook = pendingReleaseHook;
    }
    this.offer = offer;
    this.closed = false;
    this._lastInboundAt = 0;
    this.pendingErrorCode = null;
    this.transportGeneration++;
    const effectivePath = offer.pathHint ?? classifyDirectPath(offer.endpoint);
    const isTailscale = effectivePath === 'tailscale';
    this.watchdog.configure({
      minDecisiveMissedLimit: isTailscale ? 2 : 1,
      missedProbeLimit: 3,
      idleProbeMs: 20000,
      probeTimeoutMs: 8000,
      requestTimeoutMs: DEFAULT_RPC_TIMEOUT_MS
    });
    this.emitStateChange('connecting');
    const socket = webSocket.createWebSocket();
    this.socket = socket;
    socket.on('open', () => {
      if (this.socket === socket) {
        void this.startHandshake(socket);
      }
    });
    socket.on('message', (error: BusinessError, data: string | ArrayBuffer) => {
      if (this.socket !== socket || error) {
        return;
      }
      if (typeof data === 'string') {
        const raw = data;
        this.enqueueInbound(() => this.handleText(raw));
      } else if (data instanceof ArrayBuffer) {
        const bytes = new Uint8Array(data);
        this.enqueueInbound(() => this.handleBinary(bytes));
      }
    });
    socket.on('close', (_error: BusinessError, result: webSocket.CloseResult) => {
      if (this.socket === socket) {
        this.handleClose(result?.code);
      }
    });
    socket.on('error', (error: BusinessError) => {
      if (this.socket !== socket || this.closed) {
        return;
      }
      this.pendingErrorCode = error?.code ?? -1;
      this.awaitDirectClose();
    });
    const connected = new Promise<void>((resolve, reject) => {
      this.connectResolve = resolve;
      this.connectReject = reject;
    });
    this.connectTimeout = setTimeout(() => {
      this.failConnect(new Error(t('transport.connection.handshakeTimeout')));
      this.close();
    }, timeoutMs);
    const codecPromise = E2eeV2Codec.create(offer.publicKeyB64);
    codecPromise.catch(() => {});
    this.pendingCodecPromise = codecPromise;
    try {
      const connectOptions: webSocket.WebSocketRequestOptions | undefined =
        shouldBypassSystemProxy(offer.endpoint, effectivePath)
          ? { proxy: 'no-proxy' }
          : undefined;
      const accepted = connectOptions
        ? await socket.connect(offer.endpoint, connectOptions)
        : await socket.connect(offer.endpoint);
      if (!accepted) {
        this.close();
        throw new WebSocketCreateError(t('transport.connection.wsCreateFailed'));
      }
    } catch (error) {
      this.close();
      throw error as Error;
    }
    await connected;
    await this.finishCapabilityAdvertisement();
  }

  private awaitDirectClose(): void {
    if (this.directCloseGraceTimer >= 0) {
      return;
    }
    this.directCloseGraceTimer = setTimeout(() => {
      this.directCloseGraceTimer = -1;
      if (this.closed) {
        return;
      }
      const code = this.pendingErrorCode ?? -1;
      this.failConnect(new Error(t('transport.connection.wsConnectFailed', { 'code': code })));
      this.close();
    }, DIRECT_ERROR_CLOSE_GRACE_MS);
  }

  private clearDirectCloseGrace(): void {
    if (this.directCloseGraceTimer >= 0) {
      clearTimeout(this.directCloseGraceTimer);
      this.directCloseGraceTimer = -1;
    }
    this.pendingErrorCode = null;
  }

  protected shouldIncludeCapabilitiesInE2eeAuth(): boolean {
    return true;
  }

  protected advertisedClientCapabilities(): string[] {
    if (chatCapabilities.includes(RUNTIME_RPC_STAGED_REPLY_CLIENT_CAPABILITY)) {
      return chatCapabilities;
    }
    return chatCapabilities.concat([RUNTIME_RPC_STAGED_REPLY_CLIENT_CAPABILITY]);
  }

  protected async finishCapabilityAdvertisement(): Promise<void> {
    const capabilityParams: Record<string, Object> = { 'clientCapabilities': CLIENT_ADVERTISED_CAPABILITIES };
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const resp = await this.requestWithTimeout(
          'runtime.clientCapabilities.update',
          capabilityParams,
          CAPABILITY_ADVERT_TIMEOUT_MS
        );
        if (resp.ok) {
          return;
        }
        const code = resp.error?.code ?? 'unknown';
        const msg = resp.error?.message ?? '';
        hilog.warn(
          0x0001,
          'OrcaConn',
          'clientCapabilities.update refused attempt=%{public}d code=%{public}s msg=%{public}s',
          attempt + 1,
          code,
          msg
        );
        if (code === 'method_not_found' || code === 'method_not_supported' ||
          code === 'client_capabilities_update_unsupported' ||
          msg.includes('client_capabilities_update_unsupported')) {
          return;
        }
      } catch (error) {
        const errCode = error instanceof RpcRefusal ? error.code : 'error';
        const errMsg = (error as Error).message || 'unknown';
        hilog.warn(
          0x0001,
          'OrcaConn',
          'clientCapabilities.update failed attempt=%{public}d code=%{public}s msg=%{public}s',
          attempt + 1,
          errCode,
          errMsg
        );
        if (error instanceof RpcRefusal) {
          const fatal = error.code === 'disconnected' || error.code === 'closed' || error.code === 'send_failed';
          if (fatal) {
            throw error;
          }
          if (error.code === 'method_not_found' || error.code === 'method_not_supported' ||
            error.code === 'client_capabilities_update_unsupported' ||
            errMsg.includes('client_capabilities_update_unsupported')) {
            return;
          }
        } else {
          throw error as Error;
        }
      }
      if (attempt === 0 && this.authenticated && !this.closed) {
        await new Promise<void>((resolve) => {
          setTimeout(resolve, CAPABILITY_ADVERT_RETRY_DELAY_MS);
        });
        if (!this.authenticated || this.closed) {
          return;
        }
      }
    }
  }

  subscribe(
    method: string,
    params: Object,
    listener: StreamListener,
    envelope?: RpcEnvelopeFields
  ): string {
    if (!this.authenticated || !this.socket || !this.codec) {
      throw new RpcRefusal(t('transport.connection.desktopDisconnected'), 'disconnected', false);
    }
    const id = `harmony-${++this.requestCounter}-${Date.now()}`;
    const request: Record<string, Object> = {
      'id': id,
      'deviceToken': this.offer!.deviceToken,
      'method': method,
      'params': params
    };
    if (envelope && isRuntimeExecutionHostId(envelope.executionHost)) {
      request['executionHost'] = envelope.executionHost as string;
    }
    const paramsRec = params && typeof params === 'object' ? params as Record<string, Object> : null;
    const terminal = method === 'terminal.subscribe' && paramsRec && typeof paramsRec['terminal'] === 'string'
      ? paramsRec['terminal'] as string : null;
    let clientId: string | null = null;
    const clientVal = paramsRec ? paramsRec['client'] : undefined;
    if (clientVal && typeof clientVal === 'object') {
      const clientRec = clientVal as Record<string, Object>;
      if (typeof clientRec['id'] === 'string') {
        clientId = clientRec['id'] as string;
      }
    }
    const timeout = setTimeout(() => {
      const entry = this.streams.get(id);
      if (!entry || entry.opened) {
        return;
      }
      this.streams.delete(id);
      this.resetTerminalStreamForRequest(id);
      const cb = entry.listener;
      entry.listener = null;
      cb?.({ 'type': 'error', 'message': t('transport.connection.subscriptionTimeout') });
    }, STREAM_OPEN_TIMEOUT_MS);

    const stream: ActiveStream = {
      method,
      params,
      envelope,
      listener,
      timeout,
      subscriptionId: null,
      terminal,
      clientId,
      sentToWire: false,
      opened: false
    };
    this.streams.set(id, stream);

    this.sendSealedText(JSON.stringify(request)).then(() => {
      const entry = this.streams.get(id);
      if (entry) {
        entry.sentToWire = true;
      }
    }).catch(() => {
      const entry = this.streams.get(id);
      if (entry) {
        if (entry.timeout >= 0) {
          clearTimeout(entry.timeout);
          entry.timeout = -1;
        }
        this.streams.delete(id);
        this.resetTerminalStreamForRequest(id);
        const cb = entry.listener;
        entry.listener = null;
        if (!this.closed && cb) {
          cb({ 'type': 'error', 'message': t('transport.connection.subscriptionSendFailed') });
        }
      }
    });
    return id;
  }

  request(
    method: string,
    params?: Object,
    listener?: StreamListener,
    timeoutMs?: number,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    const resolvedTimeout = timeoutMs !== undefined && timeoutMs > 0 ? timeoutMs : DEFAULT_RPC_TIMEOUT_MS;
    return this.requestWithTimeout(method, params, resolvedTimeout, listener, false, envelope);
  }

  protected async requestWithTimeout(
    method: string,
    params: Object | undefined,
    timeoutMs: number,
    listener?: StreamListener,
    isProbe: boolean = false,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    const startedAt = Date.now();
    const response = await this.sendSingleRequestWithTimeout(
      method,
      params,
      timeoutMs,
      listener,
      isProbe,
      envelope
    );
    if (
      !isProbe &&
      !response.ok &&
      response.error?.code === RUNTIME_RPC_REPLY_STAGED_CODE &&
      method !== RUNTIME_RPC_READ_STAGED_REPLY_METHOD
    ) {
      const elapsed = Date.now() - startedAt;
      const remainingMs = Math.max(1000, timeoutMs - elapsed);
      const stagedOptions: Record<string, Object> = {
        'timeoutMs': remainingMs,
        'failWhenDisconnected': true
      };
      const stagedReply = await readMobileStagedReply(
        response,
        {
          sendRequest: async (partMethod: string, partParams?: object, partOpts?: object): Promise<object> => {
            let partTimeout = remainingMs;
            if (partOpts && typeof partOpts === 'object') {
              const rawTimeout = (partOpts as Record<string, Object>)['timeoutMs'];
              if (typeof rawTimeout === 'number' && Number.isFinite(rawTimeout) && rawTimeout > 0) {
                partTimeout = rawTimeout;
              }
            }
            return await this.sendSingleRequestWithTimeout(
              partMethod,
              partParams as Object | undefined,
              partTimeout,
              undefined,
              false,
              envelope
            );
          }
        },
        stagedOptions,
        RUNTIME_RPC_REPLY_STAGED_CODE
      );
      return stagedReply as RpcResponse;
    }
    return response;
  }

  private sendSingleRequestWithTimeout(
    method: string,
    params: Object | undefined,
    timeoutMs: number,
    listener?: StreamListener,
    isProbe: boolean = false,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    if (!this.authenticated || !this.socket || !this.codec) {
      return Promise.reject(new RpcRefusal(t('transport.connection.desktopDisconnected'), 'disconnected', false));
    }
    const id = `harmony-${++this.requestCounter}-${Date.now()}`;
    const request: Record<string, Object> = {
      'id': id,
      'deviceToken': this.offer!.deviceToken,
      'method': method
    };
    if (envelope && isRuntimeExecutionHostId(envelope.executionHost)) {
      request['executionHost'] = envelope.executionHost as string;
    }
    if (method === 'orchestration.approvalAnswer') {
      request['orchestrationContractVersion'] = workerContract;
    }
    if (params !== undefined) {
      request['params'] = params;
    }
    const sentAt = Date.now();
    return new Promise<RpcResponse>((resolve, reject) => {
      const timeout = setTimeout(() => {
        const entry = this.pending.get(id);
        this.pending.delete(id);
        if (!isProbe) {
          this.watchdog.noteRpcFinished(id);
        }
        reject(new RpcRefusal(t('transport.connection.requestTimeout', { 'method': method }), 'timeout', entry ? entry.sentToWire : true));
      }, timeoutMs);
      this.pending.set(id, {
        method,
        resolve,
        reject,
        listener: listener ?? null,
        timeout,
        sentToWire: false,
        isProbe
      });
      if (!isProbe) {
        this.watchdog.noteRpcStarted(id, sentAt);
      }
      this.sendSealedText(JSON.stringify(request)).then(() => {
        const entry = this.pending.get(id);
        if (entry) {
          entry.sentToWire = true;
        }
      }).catch((error: Error) => {
        const entry = this.pending.get(id);
        if (!entry) {
          return;
        }
        clearTimeout(timeout);
        this.pending.delete(id);
        if (!isProbe) {
          this.watchdog.noteRpcFinished(id);
        }
        reject(new RpcRefusal(error.message, 'send_failed', false));
      });
    });
  }

  async unsubscribe(requestId: string): Promise<void> {
    const stream = this.streams.get(requestId);
    if (stream) {
      stream.listener = null;
      this.streams.delete(requestId);
      if (stream.timeout >= 0) {
        clearTimeout(stream.timeout);
        stream.timeout = -1;
      }
      this.resetTerminalStreamForRequest(requestId);
      if (!this.authenticated || this.closed || !stream.sentToWire) {
        return;
      }
      const unsubReq = buildRequestStreamUnsubscribe(stream.method, stream.params, requestId);
      if (unsubReq) {
        await this.request(unsubReq.method, unsubReq.params as Object, undefined, undefined, stream.envelope);
      } else if (stream.subscriptionId && !stream.terminal) {
        const params: NotificationUnsubscribeParams = { subscriptionId: stream.subscriptionId };
        await this.request('notifications.unsubscribe', params, undefined, undefined, stream.envelope);
      }
      return;
    }

    const pending = this.pending.get(requestId);
    if (!pending) {
      return;
    }
    this.pending.delete(requestId);
    clearTimeout(pending.timeout);
    if (!pending.isProbe) {
      this.watchdog.noteRpcFinished(requestId);
    }
    this.resetTerminalStreamForRequest(requestId);
  }

  close(): void {
    const notify = !this.closed;
    this.clearDirectCloseGrace();
    this.failConnect(new Error(t('transport.connection.cancelled')));
    this.closed = true;
    this.authenticated = false;
    this.stopHeartbeat();
    this.decryptFailures = 0;
    if (this.connectTimeout >= 0) {
      clearTimeout(this.connectTimeout);
      this.connectTimeout = -1;
    }
    this.resetTransportQueues();
    const socket = this.socket;
    this.socket = null;
    this.codec = null;
    this.pendingCodecPromise = null;
    this.clearActiveStreams();
    this.clearTerminalStreams();
    if (socket) {
      this.detachSocketListeners(socket);
      socket.close().catch(() => {});
    }
    this.invokeReleaseHook();
    this.rejectPending(t('transport.connection.closedPending'), 'closed');
    if (notify) {
      this.emitStateChange('disconnected');
    }
  }

  protected clearActiveStreams(): void {
    this.streams.forEach((stream: ActiveStream) => {
      stream.listener = null;
      if (stream.timeout >= 0) {
        clearTimeout(stream.timeout);
        stream.timeout = -1;
      }
    });
    this.streams.clear();
  }

  protected clearTerminalStreams(): void {
    this.outputDecoders.clear();
    this.terminalListeners.clear();
    this.terminalIdsByRequest.clear();
    this.terminalSnapshotMeta.clear();
    this.terminalSnapshotChunks.clear();
    this.unreadableFrameResets.clear();
  }

  private registerTerminalStream(requestId: string, streamId: number, listener: StreamListener): void {
    let ids = this.terminalIdsByRequest.get(requestId);
    if (!ids) {
      ids = new Set<number>();
      this.terminalIdsByRequest.set(requestId, ids);
    }
    ids.add(streamId);
    this.terminalListeners.set(streamId, listener);
  }

  private resetTerminalStreamForRequest(requestId: string): void {
    const ids = this.terminalIdsByRequest.get(requestId);
    if (!ids) {
      return;
    }
    ids.forEach((streamId: number) => {
      this.terminalListeners.delete(streamId);
      this.outputDecoders.delete(streamId);
      this.terminalSnapshotMeta.delete(streamId);
      this.terminalSnapshotChunks.delete(streamId);
      this.forgetUnreadableFrame(streamId);
    });
    this.terminalIdsByRequest.delete(requestId);
  }

  private forgetUnreadableFrame(streamId: number): void {
    this.unreadableFrameResets.forget(streamId);
  }

  private reportUnreadableTerminalFrame(streamId: number, opcode: number): void {
    if (!this.terminalListeners.has(streamId)) {
      return;
    }
    this.unreadableFrameResets.report(streamId, opcode, () => {
      const listener = this.terminalListeners.get(streamId);
      if (!listener) {
        return;
      }
      this.terminalSnapshotMeta.delete(streamId);
      this.terminalSnapshotChunks.delete(streamId);
      listener({
        'type': 'error',
        'streamId': streamId,
        'message': t('transport.connection.unsupportedTerminalFrame', { 'opcode': opcode })
      });
    });
  }

  private async startHandshake(socket: webSocket.WebSocket): Promise<void> {
    if (this.closed || !this.offer || this.socket !== socket) {
      return;
    }
    try {
      this.emitStateChange('handshaking');
      const pendingCodec = this.pendingCodecPromise;
      this.pendingCodecPromise = null;
      const codec = pendingCodec ? await pendingCodec : await E2eeV2Codec.create(this.offer.publicKeyB64);
      if (this.closed || this.socket !== socket) {
        return;
      }
      this.codec = codec;
      await this.sendText(codec.helloText());
    } catch (error) {
      this.failConnect(error as Error);
      this.close();
    }
  }

  protected async handleText(raw: string): Promise<void> {
    if (this.closed || !this.codec) {
      return;
    }
    if (!this.authenticated) {
      if (!this.codec.transcriptReady) {
        const accepted = await this.codec.acceptReady(raw);
        if (this.closed || !this.codec) {
          return;
        }
        if (!accepted) {
          this.failConnect(new Error(t('transport.connection.e2eeVerifyFailed', { 'detail': this.codec.lastError })));
          this.close();
          return;
        }
        this.noteInboundFrame();
        const auth: AuthMessage = this.shouldIncludeCapabilitiesInE2eeAuth()
          ? {
              type: 'e2ee_auth',
              v: 2,
              transcriptHashB64: this.codec.transcriptHashB64(),
              deviceToken: this.offer!.deviceToken,
              clientCapabilities: CLIENT_ADVERTISED_CAPABILITIES
            }
          : {
              type: 'e2ee_auth',
              v: 2,
              transcriptHashB64: this.codec.transcriptHashB64(),
              deviceToken: this.offer!.deviceToken
            };
        try {
          await this.sendSealedText(JSON.stringify(auth));
        } catch (error) {
          this.failConnect(error as Error);
          this.close();
        }
        return;
      }
      const plaintext = this.codec.openText(raw);
      if (!plaintext) {
        this.failConnect(new Error(t('transport.connection.authDecryptFailed')));
        this.close();
        return;
      }
      this.noteInboundFrame();
      const reply = JSON.parse(plaintext) as Record<string, Object>;
      if (reply['type'] !== 'e2ee_authenticated' || reply['v'] !== 2 ||
        reply['transcriptHashB64'] !== this.codec.transcriptHashB64()) {
        this.failConnect(new DirectAuthRejectedError(t('transport.connection.pairingRevoked')));
        this.close();
        this.emitStateChange('auth-failed');
        return;
      }
      this.authenticated = true;
      this.decryptFailures = 0;
      clearTimeout(this.connectTimeout);
      this.connectTimeout = -1;
      this.emitStateChange('connected');
      this.startHeartbeat();
      this.connectResolve?.();
      this.connectResolve = null;
      this.connectReject = null;
      return;
    }
    const plaintext = this.codec.openText(raw);
    if (!plaintext) {
      this.noteDecryptFailure();
      return;
    }
    this.decryptFailures = 0;
    this.noteInboundFrame();
    let response: RpcResponse;
    try {
      response = JSON.parse(plaintext) as RpcResponse;
    } catch {
      return;
    }

    const stream = this.streams.get(response.id);
    if (stream) {
      if (stream.timeout >= 0) {
        clearTimeout(stream.timeout);
        stream.timeout = -1;
      }
      stream.opened = true;
      if (response.ok && response.result) {
        const result = response.result as Record<string, Object>;
        const subscriptionId = result['subscriptionId'];
        if (typeof subscriptionId === 'string') {
          stream.subscriptionId = subscriptionId;
        }
        if (result['type'] === 'subscribed' && typeof result['streamId'] === 'number' && stream.listener) {
          this.registerTerminalStream(response.id, result['streamId'] as number, stream.listener);
        }
        if (result['type'] === 'end') {
          const cb = stream.listener;
          stream.listener = null;
          this.streams.delete(response.id);
          this.resetTerminalStreamForRequest(response.id);
          cb?.(result);
          return;
        }
        stream.listener?.(result);
        return;
      }
      const cb = stream.listener;
      stream.listener = null;
      this.streams.delete(response.id);
      this.resetTerminalStreamForRequest(response.id);
      cb?.({
        'type': 'error',
        'code': response.error?.code ?? '',
        'message': response.error?.message ?? '',
        'error': response.error ?? new Object()
      });
      return;
    }

    const pending = this.pending.get(response.id);
    if (!pending) {
      return;
    }
    if (pending.listener && response.ok && response.result) {
      const result = response.result as Record<string, Object>;
      if (result['type'] === 'subscribed' && typeof result['streamId'] === 'number') {
        this.registerTerminalStream(response.id, result['streamId'] as number, pending.listener);
      }
      clearTimeout(pending.timeout);
      if (!pending.isProbe) {
        this.watchdog.noteRpcFinished(response.id);
      }
      pending.listener(result);
      if (response.streaming === true || result['type'] === 'scrollback') {
        return;
      }
      this.pending.delete(response.id);
      pending.resolve(response);
      return;
    }
    if (pending.listener && !response.ok) {
      pending.listener({ 'type': 'error', 'message': response.error?.message ?? '' });
    }
    clearTimeout(pending.timeout);
    this.pending.delete(response.id);
    if (!pending.isProbe) {
      this.watchdog.noteRpcFinished(response.id);
    }
    pending.resolve(response);
  }

  protected handleBinary(frame: Uint8Array): void {
    if (!this.codec) {
      return;
    }
    const plaintext = this.codec.openBinary(frame);
    if (!plaintext) {
      this.noteDecryptFailure();
      return;
    }
    this.decryptFailures = 0;
    this.noteInboundFrame();
    let terminalBytes = plaintext;
    if (
      terminalBytes.length >= BINARY_CHANNEL_HEADER_BYTES &&
      terminalBytes[0] === BINARY_CHANNEL_KIND &&
      terminalBytes[1] === BINARY_CHANNEL_VERSION &&
      terminalBytes[3] === 0
    ) {
      if (terminalBytes[2] !== BINARY_CHANNEL_OPCODE_DATA) {
        return;
      }
      terminalBytes = terminalBytes.subarray(BINARY_CHANNEL_HEADER_BYTES);
    }
    if (terminalBytes.length < 16 || terminalBytes[0] !== 0x74 || terminalBytes[1] !== 1) {
      return;
    }
    const view = new DataView(terminalBytes.buffer, terminalBytes.byteOffset, terminalBytes.byteLength);
    const opcode = view.getUint8(2);
    const streamId = view.getUint32(4, true);
    const listener = this.terminalListeners.get(streamId);
    if (!listener) {
      return;
    }
    const payload = terminalBytes.subarray(16);
    if (opcode === 1) {
      let decoder = this.outputDecoders.get(streamId);
      if (!decoder) {
        decoder = util.TextDecoder.create('utf-8');
        this.outputDecoders.set(streamId, decoder);
      }
      listener({
        'type': 'data',
        'streamId': streamId,
        'chunk': decoder.decodeToString(payload, { stream: true })
      });
      return;
    }
    if (opcode === 2) {
      try {
        this.terminalSnapshotMeta.set(streamId, JSON.parse(util.TextDecoder.create('utf-8').decodeToString(payload)));
        this.terminalSnapshotChunks.set(streamId, []);
      } catch {
        // Ignore malformed snapshot meta
      }
      return;
    }
    if (opcode === 3) {
      this.terminalSnapshotChunks.get(streamId)?.push(payload);
      return;
    }
    if (opcode === 4) {
      const meta = this.terminalSnapshotMeta.get(streamId);
      if (meta) {
        meta['type'] = meta['kind'] === 'resized' ? 'resized' : 'scrollback';
        meta['streamId'] = streamId;
        meta['serialized'] = util.TextDecoder.create('utf-8').decodeToString(concat(this.terminalSnapshotChunks.get(streamId) ?? []));
        listener(meta);
      }
      this.terminalSnapshotMeta.delete(streamId);
      this.terminalSnapshotChunks.delete(streamId);
      return;
    }
    if (opcode === 5) {
      try {
        const geometry = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(payload)) as Record<string, Object>;
        geometry['type'] = 'resized';
        geometry['streamId'] = streamId;
        listener(geometry);
      } catch {
        // Ignore malformed resize payload
      }
      return;
    }
    if (opcode === 6) {
      try {
        const meta = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(payload)) as Record<string, Object>;
        meta['type'] = 'metadata';
        meta['streamId'] = streamId;
        listener(meta);
      } catch {
        // Ignore malformed metadata payload
      }
      return;
    }
    if (opcode === 7) {
      const message = util.TextDecoder.create('utf-8').decodeToString(payload);
      listener({
        'type': 'error',
        'streamId': streamId,
        'message': message
      });
      return;
    }
    if (opcode === 15) {
      try {
        const span = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(payload)) as Record<string, Object>;
        if (typeof span['data'] === 'string') {
          listener({ 'type': 'data', 'streamId': streamId, 'chunk': span['data'] as string });
          return;
        }
      } catch {
        // Fall through to unreadable-frame reset
      }
      this.reportUnreadableTerminalFrame(streamId, opcode);
      return;
    }
    this.reportUnreadableTerminalFrame(streamId, opcode);
  }

  protected startHeartbeat(): void {
    this.watchdog.start();
  }

  protected stopHeartbeat(): void {
    this.watchdog.stop();
  }

  private noteDecryptFailure(): void {
    this.decryptFailures++;
    if (this.decryptFailures >= 5) {
      this.close();
    }
  }

  protected failConnect(error: Object): void {
    if (this.connectReject) {
      this.connectReject(error);
      this.connectReject = null;
      this.connectResolve = null;
    }
  }

  protected handleClose(code?: number): void {
    this.clearDirectCloseGrace();
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.authenticated = false;
    this.stopHeartbeat();
    this.resetTransportQueues();
    const socket = this.socket;
    this.socket = null;
    this.codec = null;
    this.pendingCodecPromise = null;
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
    const reason = code === 4001 ? t('transport.connection.pairingRevokedWithCode')
      : code === undefined ? t('transport.connection.desktopClosed') : t('transport.connection.desktopClosedWithCode', { 'code': code });
    this.failConnect(new Error(reason));
    this.rejectPending(t('transport.connection.disconnectedUnconfirmed'), 'disconnected');
    if (code === 4001) {
      this.emitStateChange('auth-failed');
    } else {
      this.emitStateChange('disconnected');
    }
  }

  protected rejectPending(message: string, code: string): void {
    this.pending.forEach((pending: PendingRequest) => {
      clearTimeout(pending.timeout);
      pending.reject(new RpcRefusal(message, code, pending.sentToWire));
    });
    this.pending.clear();
  }
}
