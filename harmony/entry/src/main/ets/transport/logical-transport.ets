import { hilog } from '@kit.PerformanceAnalysisKit';
import { RpcRefusal, RpcResponse } from '../protocol/reply-readers';
import { DirectTransport } from './direct-transport';
import { ExecutionHostRouteRegistry } from './execution-host-router';
import { t } from '../i18n/harmony-i18n';
import {
  ConnectionPath,
  ConnectionState,
  isRuntimeExecutionHostId,
  PhysicalTransport,
  RpcEnvelopeFields,
  StreamListener
} from './transport-types';

const CUTOVER_WAIT_TIMEOUT_MS = 4000;
const UPLOAD_RECONNECT_WAIT_TIMEOUT_MS = 15000;
const UPLOAD_RECONNECT_MAX_RETRIES = 2;

interface LogicalSubscription {
  logicalId: string;
  method: string;
  params: Object;
  envelope?: RpcEnvelopeFields;
  listener: StreamListener;
  physicalId: string | null;
  attachedGeneration: number;
  cancelled: boolean;
}

interface CutoverWaiter {
  minGeneration: number;
  resolve: (ready: boolean) => void;
  timer: number;
}

interface TerminalViewport {
  cols: number;
  rows: number;
}

const EXACT_IDEMPOTENT_METHODS: Set<string> = new Set([
  'status.get',
  'worktree.ps',
  'git.status',
  'git.diff',
  'terminal.read',
  'pairing.getEndpoints',
  'pairing.getDirectEndpoints',
  'notifications.getMissedSince',
  'agentSession.history',
  'agentSession.currentRequests',
  'agentSession.createSupport',
  'agentSession.readVisual',
  'agentSession.readVisualImage',
  'runtime.clientCapabilities.update',
  'bots.items.owner.show',
  'mobileRelay.hosts.list',
  'mobileRelay.hosts.worktrees'
]);

const EXACT_NON_IDEMPOTENT_METHODS: Set<string> = new Set([
  'bots.items.owner.status'
]);

const MUTATION_KEYWORDS: string[] = [
  '.send',
  '.write',
  '.create',
  '.delete',
  '.remove',
  '.archive',
  '.commit',
  '.push',
  '.pull',
  '.merge',
  '.rebase',
  '.reset',
  '.checkout',
  '.stage',
  '.unstage',
  '.discard',
  '.respond',
  '.answer',
  '.approve',
  '.reject',
  '.start',
  '.stop',
  '.kill',
  '.pause',
  '.resume',
  '.set',
  '.update',
  '.clear',
  '.dismiss',
  '.provision',
  '.exchange',
  '.resize',
  '.subscribe',
  '.unsubscribe'
];

export function isIdempotentReadMethod(method: string): boolean {
  if (EXACT_NON_IDEMPOTENT_METHODS.has(method)) {
    return false;
  }
  if (EXACT_IDEMPOTENT_METHODS.has(method)) {
    return true;
  }
  const lower = method.toLowerCase();
  for (let i = 0; i < MUTATION_KEYWORDS.length; i++) {
    if (lower.includes(MUTATION_KEYWORDS[i])) {
      return false;
    }
  }
  return lower.includes('.list') ||
    lower.includes('.get') ||
    lower.includes('.read') ||
    lower.includes('.query') ||
    lower.includes('.search') ||
    lower.includes('.fetch') ||
    lower.includes('.history') ||
    lower.includes('.status') ||
    lower.includes('.diff');
}

export class LogicalRpcTransport extends DirectTransport {
  private physical: PhysicalTransport | null = null;
  private lastPhysical: PhysicalTransport | null = null;
  private generation: number = 0;
  private activePath: ConnectionPath | null = null;
  private cutoverPending: boolean = false;
  private subCounter: number = 0;
  private readonly subscriptions: Map<string, LogicalSubscription> = new Map();
  private readonly terminalViewports: Map<string, TerminalViewport> = new Map();
  private readonly cutoverWaiters: CutoverWaiter[] = [];
  private readonly executionHostRouter: ExecutionHostRouteRegistry = new ExecutionHostRouteRegistry();
  private readonly clientEventListeners: Set<StreamListener> = new Set();

  getExecutionHostRouter(): ExecutionHostRouteRegistry {
    return this.executionHostRouter;
  }

  addClientEventListener(listener: StreamListener): () => void {
    this.clientEventListeners.add(listener);
    return () => {
      this.clientEventListeners.delete(listener);
    };
  }

  private resolveEffectiveEnvelope(
    method: string,
    params?: Object,
    explicit?: RpcEnvelopeFields
  ): RpcEnvelopeFields | undefined {
    if (explicit && isRuntimeExecutionHostId(explicit.executionHost)) {
      return explicit;
    }
    const inferred = this.executionHostRouter.resolveExecutionHostForParams(method, params);
    if (inferred) {
      return { executionHost: inferred };
    }
    return undefined;
  }

  get lastInboundAt(): number {
    return this.physical ? this.physical.lastInboundAt : 0;
  }

  get ewmaRttMs(): number | null {
    return this.physical ? this.physical.ewmaRttMs : null;
  }

  isAuthenticated(): boolean {
    return this.physical !== null && this.physical.isAuthenticated();
  }

  probeLivenessNow(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.physical?.probeLivenessNow(decisiveTimeoutMs, missedLimit);
  }

  probeAfterBackground(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.physical?.probeAfterBackground(decisiveTimeoutMs, missedLimit);
  }

  getGeneration(): number {
    return this.generation;
  }

  getActivePath(): ConnectionPath | null {
    return this.activePath;
  }

  getPhysical(): PhysicalTransport | null {
    return this.physical;
  }

  getLastPhysical(): PhysicalTransport | null {
    return this.physical ?? this.lastPhysical;
  }

  setCutoverPending(pending: boolean): void {
    this.cutoverPending = pending;
    if (!pending) {
      this.flushWaiters(false);
    }
  }

  /**
   * Resolves true once an authenticated physical connection is active (immediately if already connected),
   * or false if the bounded wait expires or the transport closes.
   */
  waitForReconnect(timeoutMs: number = UPLOAD_RECONNECT_WAIT_TIMEOUT_MS): Promise<boolean> {
    if (this.physical && this.physical.isAuthenticated()) {
      return Promise.resolve(true);
    }
    const clampedTimeout = timeoutMs > 0 ? timeoutMs : UPLOAD_RECONNECT_WAIT_TIMEOUT_MS;
    return this.waitForNextGeneration(this.generation, clampedTimeout);
  }

  migrateTo(next: PhysicalTransport, path: ConnectionPath): void {
    const previous = this.physical;
    this.generation++;
    const nextGeneration = this.generation;
    this.physical = next;
    this.lastPhysical = next;
    this.activePath = path;
    this.cutoverPending = false;

    next.onStateChange = (state: ConnectionState) => {
      if (this.physical !== next) {
        return;
      }
      if (state === 'disconnected' || state === 'auth-failed') {
        this.physical = null;
      }
      this.emitStateChange(state);
    };

    // Re-attach all active subscriptions on the new physical transport with generation fencing.
    this.subscriptions.forEach((sub: LogicalSubscription) => {
      if (!sub.cancelled) {
        this.attachSubscription(sub, next, nextGeneration);
      }
    });

    // Wake any queued requests waiting for cutover.
    this.flushWaiters(true);

    if (next.isAuthenticated()) {
      const wasConnected = this.currentState === 'connected';
      this.notifyConnectionListeners(true);
      if (!wasConnected) {
        this.notifyStateListeners('connected');
      }
    }

    // Close the previous physical transport AFTER swapping so in-flight idempotent reads retry on `next`.
    if (previous && previous !== next) {
      previous.onStateChange = () => {};
      previous.close();
    }
  }

  detachPhysical(): void {
    const previous = this.physical;
    this.physical = null;
    if (previous) {
      previous.onStateChange = () => {};
      previous.close();
    }
    this.notifyConnectionListeners(false);
    if (this.currentState !== 'disconnected') {
      this.notifyStateListeners('disconnected');
    }
  }

  subscribe(
    method: string,
    params: Object,
    listener: StreamListener,
    envelope?: RpcEnvelopeFields
  ): string {
    const effectiveEnvelope = this.resolveEffectiveEnvelope(method, params, envelope);
    if (effectiveEnvelope && effectiveEnvelope.executionHost) {
      const verdict = this.executionHostRouter.validateRoute(effectiveEnvelope.executionHost);
      if (!verdict.allowed) {
        throw new RpcRefusal(verdict.message, verdict.code, false);
      }
    }
    const logicalId = `logical-sub-${++this.subCounter}-${Date.now()}`;
    const sub: LogicalSubscription = {
      logicalId,
      method,
      params,
      envelope: effectiveEnvelope,
      listener,
      physicalId: null,
      attachedGeneration: 0,
      cancelled: false
    };
    this.subscriptions.set(logicalId, sub);
    if (this.physical && this.physical.isAuthenticated()) {
      this.attachSubscription(sub, this.physical, this.generation);
    }
    return logicalId;
  }

  async unsubscribe(requestId: string): Promise<void> {
    const sub = this.subscriptions.get(requestId);
    if (!sub) {
      if (this.physical) {
        await this.physical.unsubscribe(requestId);
      }
      return;
    }
    sub.cancelled = true;
    this.subscriptions.delete(requestId);
    if (this.physical && sub.physicalId) {
      try {
        await this.physical.unsubscribe(sub.physicalId);
      } catch {
        // Best-effort unsubscribe
      }
    }
  }

  updateTerminalSubscriptionViewport(terminal: string, cols: number, rows: number): void {
    if (!terminal || !Number.isInteger(cols) || cols <= 0 || !Number.isInteger(rows) || rows <= 0) {
      return;
    }
    const viewport: TerminalViewport = { cols, rows };
    this.terminalViewports.set(terminal, viewport);
    this.subscriptions.forEach((sub: LogicalSubscription) => {
      if (sub.method !== 'terminal.subscribe') {
        return;
      }
      const rec = sub.params as Record<string, Object>;
      if (rec['terminal'] === terminal) {
        sub.params = this.applyViewportToParams(rec, viewport);
      }
    });
  }

  private attachSubscription(sub: LogicalSubscription, target: PhysicalTransport, targetGeneration: number): void {
    const effectiveParams = this.withLatestViewport(sub.method, sub.params);
    const isClientEvents = sub.method === 'runtime.clientEvents.subscribe';
    try {
      sub.attachedGeneration = targetGeneration;
      sub.physicalId = target.subscribe(sub.method, effectiveParams, (event: Record<string, Object>) => {
        if (!sub.cancelled && this.generation === targetGeneration) {
          sub.listener(event);
          if (isClientEvents && this.clientEventListeners.size > 0) {
            this.clientEventListeners.forEach((cb: StreamListener) => {
              try {
                cb(event);
              } catch {
                // Ignore observer errors
              }
            });
          }
        }
      }, sub.envelope);
    } catch (error) {
      sub.physicalId = null;
      hilog.warn(0x0001, 'OrcaTransport', 'attachSubscription failed method=%{public}s err=%{public}s',
        sub.method, error instanceof Error ? error.message : String(error));
    }
  }

  async request(
    method: string,
    params?: Object,
    listener?: StreamListener,
    timeoutMs?: number,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    const effectiveEnvelope = this.resolveEffectiveEnvelope(method, params, envelope);
    if (effectiveEnvelope && effectiveEnvelope.executionHost) {
      const verdict = this.executionHostRouter.validateRoute(effectiveEnvelope.executionHost);
      if (!verdict.allowed) {
        throw new RpcRefusal(verdict.message, verdict.code, false);
      }
    }
    this.recordTerminalResize(method, params);
    const idempotent = isIdempotentReadMethod(method);
    const deadline = Date.now() + CUTOVER_WAIT_TIMEOUT_MS;

    // Wait briefly if a cutover/failover is currently in progress.
    if ((!this.physical || !this.physical.isAuthenticated()) && this.cutoverPending && idempotent) {
      const remaining = deadline - Date.now();
      if (remaining > 0) {
        await this.waitForNextGeneration(this.generation, remaining);
      }
    }

    const active = this.physical;
    if (!active || !active.isAuthenticated()) {
      throw new RpcRefusal(t('transport.connection.desktopDisconnected'), 'disconnected', false);
    }

    const startGeneration = this.generation;
    const recordRelayedResult = (resp: RpcResponse): RpcResponse => {
      if (effectiveEnvelope && effectiveEnvelope.executionHost && resp.ok && resp.result) {
        this.executionHostRouter.registerResponseResources(effectiveEnvelope.executionHost, resp.result);
      }
      return resp;
    };
    try {
      return recordRelayedResult(await active.request(method, params, listener, timeoutMs, effectiveEnvelope));
    } catch (error) {
      if (!(error instanceof RpcRefusal)) {
        throw error as Error;
      }
      const isTransportInterruption = error.code === 'closed' ||
        error.code === 'disconnected' ||
        error.code === 'send_failed';
      if (!isTransportInterruption) {
        throw error;
      }

      // Strict deliveryUnknown guard: never auto-retry a mutation once written to the wire.
      if (!idempotent && error.deliveryUnknown) {
        throw error;
      }

      // If a cutover already swapped `this.physical`, retry once immediately.
      if (this.generation > startGeneration && this.physical && this.physical.isAuthenticated()) {
        return recordRelayedResult(
          await this.physical.request(method, params, listener, timeoutMs, effectiveEnvelope)
        );
      }

      // Otherwise, if cutover is in progress or this is an idempotent read, wait up to bounded cutover window.
      if (idempotent && (this.cutoverPending || this.generation === startGeneration)) {
        const remaining = deadline - Date.now();
        if (remaining > 0) {
          const ready = await this.waitForNextGeneration(startGeneration, remaining);
          if (ready && this.physical && this.physical.isAuthenticated()) {
            return recordRelayedResult(
              await this.physical.request(method, params, listener, timeoutMs, effectiveEnvelope)
            );
          }
        }
      }

      throw error;
    }
  }

  close(): void {
    this.cutoverPending = false;
    this.flushWaiters(false);
    this.subscriptions.forEach((sub: LogicalSubscription) => {
      sub.cancelled = true;
    });
    this.subscriptions.clear();
    this.terminalViewports.clear();
    const prev = this.physical;
    this.physical = null;
    this.activePath = null;
    if (prev) {
      prev.onStateChange = () => {};
      prev.close();
    }
    this.emitStateChange('disconnected');
  }

  private waitForNextGeneration(currentGeneration: number, timeoutMs: number): Promise<boolean> {
    if (this.generation > currentGeneration && this.physical && this.physical.isAuthenticated()) {
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve) => {
      const waiter: CutoverWaiter = {
        minGeneration: currentGeneration + 1,
        resolve,
        timer: -1
      };
      waiter.timer = setTimeout(() => {
        const idx = this.cutoverWaiters.indexOf(waiter);
        if (idx >= 0) {
          this.cutoverWaiters.splice(idx, 1);
        }
        resolve(false);
      }, timeoutMs);
      this.cutoverWaiters.push(waiter);
    });
  }

  private flushWaiters(ready: boolean): void {
    if (this.cutoverWaiters.length === 0) {
      return;
    }
    const remaining: CutoverWaiter[] = [];
    for (let i = 0; i < this.cutoverWaiters.length; i++) {
      const waiter = this.cutoverWaiters[i];
      if (!ready || this.generation >= waiter.minGeneration) {
        clearTimeout(waiter.timer);
        waiter.resolve(ready && this.physical !== null && this.physical.isAuthenticated());
      } else {
        remaining.push(waiter);
      }
    }
    this.cutoverWaiters.length = 0;
    for (let i = 0; i < remaining.length; i++) {
      this.cutoverWaiters.push(remaining[i]);
    }
  }

  private recordTerminalResize(method: string, params?: Object): void {
    if (!params || (method !== 'terminal.updateViewport' && method !== 'terminal.resize')) {
      return;
    }
    const rec = params as Record<string, Object>;
    const terminal = rec['terminal'];
    if (typeof terminal !== 'string') {
      return;
    }
    if (method === 'terminal.updateViewport') {
      const vp = rec['viewport'];
      if (vp && typeof vp === 'object') {
        const vpRec = vp as Record<string, Object>;
        const cols = vpRec['cols'];
        const rows = vpRec['rows'];
        if (typeof cols === 'number' && typeof rows === 'number') {
          this.updateTerminalSubscriptionViewport(terminal, cols, rows);
        }
      }
      return;
    }
    const cols = rec['cols'];
    const rows = rec['rows'];
    if (typeof cols === 'number' && typeof rows === 'number') {
      this.updateTerminalSubscriptionViewport(terminal, cols, rows);
    }
  }

  private applyViewportToParams(rec: Record<string, Object>, viewport: TerminalViewport): Record<string, Object> {
    const updated: Record<string, Object> = {};
    const keys = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      updated[key] = rec[key];
    }
    const nextViewport: TerminalViewport = { cols: viewport.cols, rows: viewport.rows };
    updated['viewport'] = nextViewport;
    return updated;
  }

  private withLatestViewport(method: string, params: Object): Object {
    if (method !== 'terminal.subscribe' || !params || typeof params !== 'object') {
      return params;
    }
    const rec = params as Record<string, Object>;
    const terminal = rec['terminal'];
    if (typeof terminal !== 'string') {
      return params;
    }
    const viewport = this.terminalViewports.get(terminal);
    if (!viewport) {
      return params;
    }
    return this.applyViewportToParams(rec, viewport);
  }
}

export function isTransportCutoverOrInterruptionError(error: Object): boolean {
  if (error instanceof RpcRefusal) {
    return error.code === 'closed' ||
      error.code === 'disconnected' ||
      error.code === 'send_failed' ||
      error.deliveryUnknown === true;
  }
  if (error instanceof Error) {
    const msg = error.message.toLowerCase();
    return msg.includes('disconnected') ||
      msg.includes('closed') ||
      msg.includes('cutover') ||
      msg.includes('suspended');
  }
  return false;
}

/**
 * Retries a connection-sensitive operation (e.g. chunked image upload) up to `maxRetries` times
 * across a Wi-Fi/cellular switch by waiting for the logical transport to reconnect.
 */
export async function executeWithReconnectRetry<T>(
  client: LogicalRpcTransport,
  operation: () => Promise<T>,
  maxRetries: number = UPLOAD_RECONNECT_MAX_RETRIES,
  waitTimeoutMs: number = UPLOAD_RECONNECT_WAIT_TIMEOUT_MS
): Promise<T> {
  let attempt = 0;
  while (true) {
    try {
      return await operation();
    } catch (error) {
      const errObj = error as Object;
      if (attempt >= maxRetries || !isTransportCutoverOrInterruptionError(errObj)) {
        throw error as Error;
      }
      const reconnected = await client.waitForReconnect(waitTimeoutMs);
      if (!reconnected) {
        throw error as Error;
      }
      attempt++;
    }
  }
}

export { LogicalRpcTransport as StableLogicalTransport };
