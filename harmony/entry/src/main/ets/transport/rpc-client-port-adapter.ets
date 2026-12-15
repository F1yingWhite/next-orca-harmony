import { AdapterRpcClient, markRpcDeliveryUnknown } from '../mobile/orca-mobile';
import { RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from './direct-transport';
import { LogicalRpcTransport } from './logical-transport';
import { ConnectionState, isRuntimeExecutionHostId, RpcEnvelopeFields } from './transport-types';
import { t } from '../i18n/harmony-i18n';

interface AbortSignalLike {
  aborted?: boolean;
  addEventListener?: (type: string, listener: () => void) => void;
  removeEventListener?: (type: string, listener: () => void) => void;
}

function readEnvelopeExecutionHost(options?: object): string | undefined {
  if (!options || typeof options !== 'object') {
    return undefined;
  }
  const optRec = options as Record<string, Object>;
  const envelope = optRec['envelope'];
  if (!envelope || typeof envelope !== 'object') {
    return undefined;
  }
  const execHost = (envelope as Record<string, Object>)['executionHost'];
  return typeof execHost === 'string' && execHost.length > 0 ? execHost : undefined;
}

function readTimeoutMs(options?: object): number | undefined {
  if (!options || typeof options !== 'object') {
    return undefined;
  }
  const raw = (options as Record<string, Object>)['timeoutMs'];
  return typeof raw === 'number' && Number.isFinite(raw) && raw > 0 ? raw : undefined;
}

function readAbortSignal(options?: object): AbortSignalLike | null {
  if (!options || typeof options !== 'object') {
    return null;
  }
  const raw = (options as Record<string, Object>)['signal'];
  if (!raw || typeof raw !== 'object') {
    return null;
  }
  return raw as AbortSignalLike;
}

function isSignalAborted(signal: AbortSignalLike | null): boolean {
  return signal !== null && signal.aborted === true;
}

export interface TerminalViewportSize {
  cols: number;
  rows: number;
}

export interface RpcClientPortOptions {
  getReconnectAttempt?: () => number;
  notifyForeground?: (reason?: string) => void;
  onStateChange?: (listener: (state: string) => void) => () => void;
}

function extractEnvelope(options?: object): RpcEnvelopeFields | undefined {
  if (!options || typeof options !== 'object') {
    return undefined;
  }
  const optRec = options as Record<string, Object>;
  const rawEnvelope = optRec['envelope'];
  if (!rawEnvelope || typeof rawEnvelope !== 'object' || Array.isArray(rawEnvelope)) {
    return undefined;
  }
  const envRec = rawEnvelope as Record<string, Object>;
  const execHost = envRec['executionHost'];
  if (typeof execHost === 'string' && isRuntimeExecutionHostId(execHost)) {
    return { executionHost: execHost };
  }
  return undefined;
}

export class RpcClientPortAdapter implements AdapterRpcClient {
  private readonly transport: DirectTransport;
  private readonly attachedAt: number;
  private readonly options?: RpcClientPortOptions;
  private lastConnectedAt: number | null;
  private readonly unsubscribeStateTracking: () => void;

  constructor(transport: DirectTransport, options?: RpcClientPortOptions) {
    this.transport = transport;
    this.attachedAt = Date.now();
    this.options = options;
    this.lastConnectedAt = transport.isAuthenticated() ? this.attachedAt : null;
    this.unsubscribeStateTracking = transport.addStateListener((state: ConnectionState) => {
      if (state === 'connected') {
        this.lastConnectedAt = Date.now();
      }
    });
  }

  async sendRequest(method: string, params?: object, options?: object): Promise<object> {
    const signal = readAbortSignal(options);
    if (isSignalAborted(signal)) {
      throw new RpcRefusal(t('transport.connection.cancelled'), 'aborted', false);
    }
    if (options && typeof options === 'object') {
      const optRec = options as Record<string, Object>;
      if (optRec['failWhenDisconnected'] === true && !this.transport.isAuthenticated()) {
        throw new RpcRefusal(t('transport.rpc.hostDisconnected'), 'disconnected', false);
      }
      const beforeSend = optRec['beforeSend'];
      if (typeof beforeSend === 'function') {
        (beforeSend as () => void)();
      }
    }
    if (isSignalAborted(signal)) {
      throw new RpcRefusal(t('transport.connection.cancelled'), 'aborted', false);
    }
    const timeoutMs = readTimeoutMs(options);
    const envelope = extractEnvelope(options);
    let onAbort: (() => void) | null = null;
    try {
      const reqPromise = this.transport.request(
        method,
        params as Object | undefined,
        undefined,
        timeoutMs,
        envelope
      );
      let respPromise = reqPromise;
      if (signal && typeof signal.addEventListener === 'function') {
        const abortPromise = new Promise<never>((_resolve, reject) => {
          onAbort = () => {
            reqPromise.catch(() => {});
            reject(new RpcRefusal(t('transport.connection.cancelled'), 'aborted', false));
          };
          signal.addEventListener?.('abort', onAbort);
        });
        respPromise = Promise.race([reqPromise, abortPromise]);
      }
      const resp = await respPromise;
      if (resp.ok) {
        const out: Record<string, Object> = {
          'id': resp.id,
          'ok': true,
          'result': resp.result ?? new Object()
        };
        return out;
      }
      const errObj: Record<string, Object> = {
        'code': resp.error?.code || 'refused',
        'message': resp.error?.message || t('transport.rpc.requestRefused')
      };
      if (resp.error?.data !== undefined) {
        errObj['data'] = resp.error.data;
      }
      const failOut: Record<string, Object> = {
        'id': resp.id,
        'ok': false,
        'error': errObj
      };
      return failOut;
    } catch (error) {
      if (error instanceof RpcRefusal && error.deliveryUnknown) {
        markRpcDeliveryUnknown(error);
      }
      throw error as Error;
    } finally {
      if (signal && onAbort && typeof signal.removeEventListener === 'function') {
        signal.removeEventListener('abort', onAbort);
      }
    }
  }

  subscribe(method: string, params: object, onData: (result: object) => void, options?: object): () => void {
    const envelope = extractEnvelope(options);
    const id = this.transport.subscribe(method, params as Object, (ev: Record<string, Object>) => {
      onData(ev);
    }, envelope);
    return () => {
      void this.transport.unsubscribe(id);
    };
  }

  carriesRpcEnvelope(): boolean {
    return true;
  }

  updateTerminalSubscriptionViewport(terminal: string, viewport: TerminalViewportSize): void {
    this.transport.updateTerminalSubscriptionViewport(terminal, viewport.cols, viewport.rows);
  }

  getState(): string {
    return this.transport.getConnectionState();
  }

  getGeneration(): number {
    return this.transport.getGeneration();
  }

  getReconnectAttempt(): number {
    if (this.options?.getReconnectAttempt) {
      return this.options.getReconnectAttempt();
    }
    return this.transport.getReconnectAttempt();
  }

  getLastConnectedAt(): number | null {
    if (this.transport.isAuthenticated()) {
      return this.lastConnectedAt ?? this.attachedAt;
    }
    return this.lastConnectedAt;
  }

  onStateChange(listener: (state: string) => void): () => void {
    if (this.options?.onStateChange) {
      return this.options.onStateChange(listener);
    }
    return this.transport.addStateListener((state: ConnectionState) => {
      listener(state);
    });
  }

  notifyForeground(reason?: string): void {
    if (this.options?.notifyForeground) {
      this.options.notifyForeground(reason);
      return;
    }
    this.transport.notifyForeground(reason);
  }

  close(): void {
    // Lifecycle managed by HostConnectionService; keep cached adapter reusable.
    if (this.options) {
      this.unsubscribeStateTracking();
    }
  }
}

const portCache: WeakMap<DirectTransport, RpcClientPortAdapter> = new WeakMap();

export function toRpcClientPort(transport: DirectTransport, options?: RpcClientPortOptions): AdapterRpcClient {
  if (options) {
    return new RpcClientPortAdapter(transport, options);
  }
  let port = portCache.get(transport);
  if (!port) {
    port = new RpcClientPortAdapter(transport);
    portCache.set(transport, port);
  }
  return port;
}
