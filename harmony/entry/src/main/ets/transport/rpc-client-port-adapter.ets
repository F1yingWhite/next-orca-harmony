import { AdapterRpcClient, markRpcDeliveryUnknown } from '../mobile/orca-mobile';
import { RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from './direct-transport';
import { LogicalRpcTransport } from './logical-transport';
import { ConnectionState, isRuntimeExecutionHostId, RpcEnvelopeFields } from './transport-types';
import { t } from '../i18n/harmony-i18n';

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
    if (options && typeof options === 'object') {
      const optRec = options as Record<string, Object>;
      if (optRec['failWhenDisconnected'] === true && !this.transport.isAuthenticated()) {
        throw markRpcDeliveryUnknown(new RpcRefusal(t('transport.rpc.hostDisconnected'), 'disconnected', true));
      }
      const beforeSend = optRec['beforeSend'];
      if (typeof beforeSend === 'function') {
        (beforeSend as () => void)();
      }
    }
    const envelope = extractEnvelope(options);
    try {
      const resp = await this.transport.request(method, params as Object | undefined, undefined, undefined, envelope);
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
    if (this.transport instanceof LogicalRpcTransport) {
      return this.transport.getGeneration();
    }
    return 0;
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
