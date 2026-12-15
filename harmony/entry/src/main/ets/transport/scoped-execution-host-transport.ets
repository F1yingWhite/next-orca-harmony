import { RpcResponse } from '../protocol/reply-readers';
import { DirectTransport } from './direct-transport';
import { ConnectionState, isRuntimeExecutionHostId, RpcEnvelopeFields, StreamListener } from './transport-types';

/**
 * Routes every RPC request/subscription through a paired desktop transport with a fixed
 * `executionHost` envelope (e.g. `runtime:<environmentId>` for an SSH-managed Orca server).
 * Closing a scoped view never closes the underlying desktop connection.
 */
export class ScopedExecutionHostTransport extends DirectTransport {
  private readonly inner: DirectTransport;
  readonly executionHost: string;

  constructor(inner: DirectTransport, executionHost: string) {
    super();
    this.inner = inner;
    this.executionHost = executionHost;
  }

  get lastInboundAt(): number {
    return this.inner.lastInboundAt;
  }

  get ewmaRttMs(): number | null {
    return this.inner.ewmaRttMs;
  }

  isAuthenticated(): boolean {
    return this.inner.isAuthenticated();
  }

  getConnectionState(): ConnectionState {
    return this.inner.getConnectionState();
  }

  getGeneration(): number {
    return this.inner.getGeneration();
  }

  getReconnectAttempt(): number {
    return this.inner.getReconnectAttempt();
  }

  addConnectionListener(listener: (connected: boolean) => void): () => void {
    return this.inner.addConnectionListener(listener);
  }

  addStateListener(listener: (state: ConnectionState) => void): () => void {
    return this.inner.addStateListener(listener);
  }

  notifyForeground(reason?: string): void {
    this.inner.notifyForeground(reason);
  }

  probeLivenessNow(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.inner.probeLivenessNow(decisiveTimeoutMs, missedLimit);
  }

  probeAfterBackground(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.inner.probeAfterBackground(decisiveTimeoutMs, missedLimit);
  }

  updateTerminalSubscriptionViewport(terminal: string, cols: number, rows: number): void {
    this.inner.updateTerminalSubscriptionViewport(terminal, cols, rows);
  }

  private buildEnvelope(override?: RpcEnvelopeFields): RpcEnvelopeFields {
    const target = override && isRuntimeExecutionHostId(override.executionHost)
      ? (override.executionHost as string)
      : this.executionHost;
    return { executionHost: target };
  }

  subscribe(
    method: string,
    params: Object,
    listener: StreamListener,
    envelope?: RpcEnvelopeFields
  ): string {
    return this.inner.subscribe(method, params, listener, this.buildEnvelope(envelope));
  }

  request(
    method: string,
    params?: Object,
    listener?: StreamListener,
    timeoutMs?: number,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    return this.inner.request(method, params, listener, timeoutMs, this.buildEnvelope(envelope));
  }

  unsubscribe(requestId: string): Promise<void> {
    return this.inner.unsubscribe(requestId);
  }

  close(): void {
    // Shared desktop transport owns the connection lifecycle.
  }
}

const scopedCache: WeakMap<DirectTransport, Map<string, ScopedExecutionHostTransport>> = new WeakMap();

export function scopeTransportToExecutionHost(
  transport: DirectTransport,
  executionHost?: string
): DirectTransport {
  if (!executionHost || !executionHost.startsWith('runtime:')) {
    return transport;
  }
  const base = transport instanceof ScopedExecutionHostTransport
    ? (transport as ScopedExecutionHostTransport)
    : null;
  if (base && base.executionHost === executionHost) {
    return base;
  }
  let byHost = scopedCache.get(transport);
  if (!byHost) {
    byHost = new Map<string, ScopedExecutionHostTransport>();
    scopedCache.set(transport, byHost);
  }
  let scoped = byHost.get(executionHost);
  if (!scoped) {
    scoped = new ScopedExecutionHostTransport(transport, executionHost);
    byHost.set(executionHost, scoped);
  }
  return scoped;
}
