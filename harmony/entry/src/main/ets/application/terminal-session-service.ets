import {
  acceptTerminalLayoutSeq,
  AdapterRpcClient,
  createTerminalOutputAck,
  readTerminalViewportDims,
  resolveTerminalUpdateViewportCapability,
  resolveTerminalViewportResubscribe,
  TerminalOutputAckController,
  TerminalViewportResubscribeBudget
} from '../mobile/orca-mobile';
import { t } from '../i18n/harmony-i18n';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';

export type TerminalStreamState = 'idle' | 'opening' | 'live' | 'ended' | 'error';

export interface TerminalViewport {
  cols: number;
  rows: number;
}

interface TerminalSubscribeParams {
  terminal: string;
  client: TerminalClient;
  viewport: TerminalViewport;
  capabilities: Record<string, number>;
}

interface TerminalClient {
  id: string;
  type: string;
}

class OutputCapabilities {
  terminalBinaryStream: number = 1;
}

class OutputAckRpcTarget {
  private readonly port: AdapterRpcClient;

  constructor(transport: DirectTransport) {
    this.port = toRpcClientPort(transport);
  }

  sendRequest(method: string, params?: object): Promise<object> {
    return this.port.sendRequest(method, params);
  }
}

class OutputAckTerminalTarget {
  private readonly writeFn: (data: string, onParsed: () => void) => void;

  constructor(writeFn: (data: string, onParsed: () => void) => void) {
    this.writeFn = writeFn;
  }

  writeWithParseAck(data: string, onParsed: () => void): void {
    this.writeFn(data, onParsed);
  }
}

interface UpdateViewportError {
  code?: string;
  message?: string;
}

interface UpdateViewportReply {
  id: string;
  ok: boolean;
  result?: object;
  error?: UpdateViewportError;
}

export class TerminalSessionService {
  private subscriptionId: string | null = null;
  private client: DirectTransport | null = null;
  private generation: number = 0;

  private subscriber: string = '';
  private desiredCols: number = 0;
  private desiredRows: number = 0;
  private appliedCols: number = 0;
  private appliedRows: number = 0;
  private updating: boolean = false;
  private state: TerminalStreamState = 'idle';

  private readonly layoutMarks: Map<string, number> = new Map();
  private readonly resubscribeBudget: TerminalViewportResubscribeBudget = new TerminalViewportResubscribeBudget();
  private updateViewportCapability: 'unknown' | 'supported' | 'unsupported' = 'unknown';
  private snapshotStreamId: Object | undefined = undefined;
  private initialized: boolean = false;
  private currentDisplayMode: string | null = null;
  private activeTerminalHandle: string = '';
  private resubscribeTimer: number = -1;

  private outputAck: TerminalOutputAckController | null = null;

  private lastFontScale: number = 1;
  private lastTerminalTheme: Record<string, Object> | undefined = undefined;
  private lastFontStyle: Record<string, Object> | undefined = undefined;
  private lastClientId: string = '';

  onMode: (mode: string) => void = () => {};
  onSubscriber: (id: string, cols: number, rows: number) => void = () => {};
  onFrame: (command: Record<string, Object>) => void = () => {};
  onOutput: (chunk: string, onParsed?: () => void) => void = () => {};
  onError: (message: string) => void = () => {};
  onStateChange: (state: TerminalStreamState) => void = () => {};
  onRecoverRequested: (reason: string) => void = () => {};

  getState(): TerminalStreamState {
    return this.state;
  }

  getViewport(): TerminalViewport {
    return { cols: this.appliedCols, rows: this.appliedRows };
  }

  isOpen(): boolean {
    return this.subscriptionId !== null && this.client !== null;
  }

  private setState(next: TerminalStreamState): void {
    if (this.state !== next) {
      this.state = next;
      this.onStateChange(next);
    }
  }

  private clearResubscribeTimer(): void {
    if (this.resubscribeTimer >= 0) {
      clearTimeout(this.resubscribeTimer);
      this.resubscribeTimer = -1;
    }
  }

  private scheduleResubscribe(terminal: string, delayMs: number): void {
    this.clearResubscribeTimer();
    const generation = this.generation;
    this.resubscribeTimer = setTimeout(() => {
      this.resubscribeTimer = -1;
      if (
        generation !== this.generation ||
        this.client === null ||
        !this.client.isAuthenticated()
      ) {
        return;
      }
      this.resubscribeBudget.chargeAttempt(terminal);
      void this.open(
        this.client,
        terminal,
        this.desiredCols > 0 ? this.desiredCols : this.appliedCols,
        this.desiredRows > 0 ? this.desiredRows : this.appliedRows,
        this.lastFontScale,
        this.lastTerminalTheme,
        this.lastFontStyle,
        true,
        this.lastClientId
      ).catch(() => {});
    }, Math.max(0, delayMs));
  }

  async fit(terminal: string, cols: number, rows: number): Promise<void> {
    this.desiredCols = cols;
    this.desiredRows = rows;
    if (cols === this.appliedCols && rows === this.appliedRows) {
      return;
    }
    if (!this.subscriber || !this.client || !this.client.isAuthenticated()) {
      return;
    }
    this.onSubscriber(this.subscriber, cols, rows);

    if (this.updateViewportCapability === 'unsupported') {
      const targetVp: TerminalViewport = { cols, rows };
      const decision = resolveTerminalViewportResubscribe({
        hostCols: this.appliedCols > 0 ? this.appliedCols : null,
        hostRows: this.appliedRows > 0 ? this.appliedRows : null,
        viewportMeasured: true,
        viewport: targetVp,
        attempts: this.resubscribeBudget.attempts(terminal),
        displayMode: this.currentDisplayMode
      });
      if (decision.kind === 'resubscribe') {
        this.scheduleResubscribe(terminal, decision.delayMs ?? 0);
      } else if (decision.kind === 'exhausted' && this.resubscribeBudget.shouldAnnounceExhaustion(terminal)) {
        this.onError("Couldn't fit the terminal to this screen");
      }
      return;
    }

    if (this.updating) {
      return;
    }
    this.updating = true;
    const generation = this.generation;
    let shouldResubscribe = false;
    try {
      while (
        generation === this.generation &&
        this.client !== null &&
        this.client.isAuthenticated() &&
        (this.desiredCols !== this.appliedCols || this.desiredRows !== this.appliedRows)
      ) {
        const viewport: TerminalViewport = { cols: this.desiredCols, rows: this.desiredRows };
        const subscriber: TerminalClient = { id: this.subscriber, type: 'mobile' };
        const params: Record<string, Object> = {
          'terminal': terminal,
          'client': subscriber,
          'viewport': viewport
        };
        const hadConflictingResize = this.resubscribeBudget.trackInFlightResize(terminal, viewport);
        const rawResponse = await this.client.request('terminal.updateViewport', params);
        if (generation !== this.generation) {
          return;
        }
        const errDetail: UpdateViewportError | undefined = rawResponse.error
          ? { code: rawResponse.error.code, message: rawResponse.error.message }
          : undefined;
        const replyView: UpdateViewportReply = {
          id: rawResponse.id,
          ok: rawResponse.ok,
          result: rawResponse.result as object | undefined,
          error: errDetail
        };
        const cap = resolveTerminalUpdateViewportCapability(replyView);
        if (cap !== 'unknown') {
          this.updateViewportCapability = cap;
        }
        if (!rawResponse.ok) {
          shouldResubscribe = true;
          return;
        }
        const result = readResult(rawResponse);
        if (result['updated'] !== true) {
          shouldResubscribe = true;
          return;
        }
        if (hadConflictingResize()) {
          shouldResubscribe = true;
          return;
        }
        this.appliedCols = viewport.cols;
        this.appliedRows = viewport.rows;
        this.client.updateTerminalSubscriptionViewport(terminal, viewport.cols, viewport.rows);
        if (result['applied'] === true) {
          this.resubscribeBudget.markConverged(terminal);
          const reflowCmd: Record<string, Object> = {
            'type': 'reflow',
            'cols': viewport.cols,
            'rows': viewport.rows
          };
          this.onFrame(reflowCmd);
        }
      }
    } catch {
      if (generation === this.generation && this.client !== null && this.client.isAuthenticated()) {
        shouldResubscribe = true;
      }
    } finally {
      if (generation === this.generation) {
        this.updating = false;
      }
    }

    if (
      shouldResubscribe &&
      generation === this.generation &&
      this.client !== null &&
      this.client.isAuthenticated()
    ) {
      const desiredVp: TerminalViewport = { cols: this.desiredCols, rows: this.desiredRows };
      const decision = resolveTerminalViewportResubscribe({
        hostCols: this.appliedCols > 0 ? this.appliedCols : null,
        hostRows: this.appliedRows > 0 ? this.appliedRows : null,
        viewportMeasured: true,
        viewport: desiredVp,
        attempts: this.resubscribeBudget.attempts(terminal),
        displayMode: this.currentDisplayMode
      });
      if (decision.kind === 'resubscribe') {
        this.scheduleResubscribe(terminal, decision.delayMs ?? 0);
      } else if (decision.kind === 'exhausted' && this.resubscribeBudget.shouldAnnounceExhaustion(terminal)) {
        this.onError("Couldn't fit the terminal to this screen");
      }
    }
  }

  async open(
    client: DirectTransport,
    terminal: string,
    cols: number,
    rows: number,
    fontScale: number,
    terminalTheme?: Record<string, Object>,
    fontStyle?: Record<string, Object>,
    preserveScroll: boolean = false,
    clientId: string = ''
  ): Promise<void> {
    const previousClient = this.client;
    const cleanup = this.close();
    const generation = this.generation;
    await cleanup;
    if (generation !== this.generation) {
      return;
    }
    if (previousClient !== client) {
      this.updateViewportCapability = 'unknown';
    }
    this.setState('opening');
    this.client = client;
    this.activeTerminalHandle = terminal;
    this.lastFontScale = fontScale;
    this.lastTerminalTheme = terminalTheme;
    this.lastFontStyle = fontStyle;
    this.lastClientId = clientId;
    this.layoutMarks.clear();
    this.resubscribeBudget.notifyListedHandles(new Set<string>([terminal]));
    this.snapshotStreamId = undefined;
    this.initialized = false;
    this.clearResubscribeTimer();

    const ackController = createTerminalOutputAck({
      client: new OutputAckRpcTarget(client),
      capabilities: new OutputCapabilities() as Object as Record<string, number>,
      terminal: new OutputAckTerminalTarget((chunk: string, onParsed: () => void) => {
        this.onOutput(chunk, onParsed);
      }),
      isCurrent: () =>
        generation === this.generation &&
        this.client !== null &&
        this.client.isAuthenticated()
    });
    this.outputAck = ackController;

    const viewport: TerminalViewport = { cols, rows };
    const resolvedId = clientId.length > 0 ? clientId : 'harmony-terminal-client';
    const terminalClient: TerminalClient = {
      id: resolvedId,
      type: 'mobile'
    };
    this.subscriber = terminalClient.id;
    this.appliedCols = cols;
    this.appliedRows = rows;
    this.desiredCols = cols;
    this.desiredRows = rows;
    this.onSubscriber(terminalClient.id, cols, rows);

    const params: TerminalSubscribeParams = {
      terminal,
      client: terminalClient,
      viewport,
      capabilities: ackController.capabilities
    };

    const emitSnapshot = (text: string, meta?: Record<string, Object>): void => {
      const frame: Record<string, Object> = {
        'type': 'init',
        'cols': viewport.cols,
        'rows': viewport.rows,
        'initialData': text,
        'fontScale': fontScale,
        'preserveScroll': preserveScroll || this.initialized
      };
      if (terminalTheme) {
        frame['terminalTheme'] = terminalTheme;
      }
      if (fontStyle) {
        frame['fontStyle'] = fontStyle;
      }
      if (meta) {
        const metaKeys: string[] = ['terminalTheme', 'oscLinks', 'kittyKeyboardFlags'];
        for (let i = 0; i < metaKeys.length; i++) {
          const key = metaKeys[i];
          if (meta[key] !== undefined) {
            frame[key] = meta[key];
          }
        }
      }
      this.onFrame(frame);
    };

    this.subscriptionId = client.subscribe(
      'terminal.subscribe',
      params,
      (event: Record<string, Object>) => {
        if (generation !== this.generation) {
          return;
        }
        const mode = event['displayMode'];
        if (mode === 'desktop' || mode === 'auto' || mode === 'phone') {
          this.currentDisplayMode = String(mode);
          this.onMode(String(mode));
        }

        const eventType = event['type'];
        if (eventType === 'subscribed') {
          acceptTerminalLayoutSeq(this.layoutMarks, terminal, event as Record<string, object>);
          ackController.start(event as Record<string, object>);
          if (this.initialized && event['resumed'] === true && event['streamId'] !== undefined) {
            this.snapshotStreamId = event['streamId'];
          }
          return;
        }

        if (eventType === 'metadata') {
          return;
        }

        if (eventType === 'end') {
          this.setState('ended');
          if (this.client && this.client.isAuthenticated()) {
            this.onRecoverRequested('ended');
          } else {
            this.onError(t('application.terminal.streamEnded'));
          }
          return;
        }

        if (eventType === 'error') {
          this.setState('error');
          const msg = typeof event['message'] === 'string'
            ? (event['message'] as string)
            : t('application.terminal.readFailed');
          if (this.client && this.client.isAuthenticated()) {
            this.onRecoverRequested(msg);
          } else {
            this.onError(msg);
          }
          return;
        }

        if (!acceptTerminalLayoutSeq(this.layoutMarks, terminal, event as Record<string, object>)) {
          return;
        }

        if (eventType === 'scrollback' || eventType === 'resized') {
          if (
            eventType === 'scrollback' &&
            this.initialized &&
            event['streamId'] !== undefined &&
            event['streamId'] === this.snapshotStreamId
          ) {
            return;
          }
          const desiredForResize: TerminalViewport | null =
            this.desiredCols > 0 && this.desiredRows > 0
              ? { cols: this.desiredCols, rows: this.desiredRows }
              : null;
          if (eventType === 'resized') {
            this.resubscribeBudget.observeResize(terminal, event as Record<string, object>, desiredForResize);
          }
          const dims = readTerminalViewportDims(event as Record<string, object>);
          const nextCols = dims.hostCols ?? Number(event['cols']);
          const nextRows = dims.hostRows ?? Number(event['rows']);
          if (
            Number.isInteger(nextCols) &&
            nextCols > 0 &&
            nextCols <= 1024 &&
            Number.isInteger(nextRows) &&
            nextRows > 0 &&
            nextRows <= 500
          ) {
            viewport.cols = nextCols;
            viewport.rows = nextRows;
            this.appliedCols = nextCols;
            this.appliedRows = nextRows;
          }
          if (typeof event['serialized'] === 'string') {
            this.setState('live');
            emitSnapshot(event['serialized'] as string, event);
            this.initialized = true;
            if (eventType === 'scrollback') {
              this.snapshotStreamId = event['streamId'];
            }
          } else if (
            eventType === 'resized' &&
            nextCols === viewport.cols &&
            nextRows === viewport.rows
          ) {
            const resize: Record<string, Object> = {
              'type': 'resize',
              'cols': nextCols,
              'rows': nextRows
            };
            this.onFrame(resize);
          }

          if (dims.hostCols !== null && dims.hostRows !== null && desiredForResize !== null) {
            const decision = resolveTerminalViewportResubscribe({
              hostCols: dims.hostCols,
              hostRows: dims.hostRows,
              viewportMeasured: true,
              viewport: desiredForResize,
              attempts: this.resubscribeBudget.attempts(terminal),
              displayMode: this.currentDisplayMode
            });
            if (decision.kind === 'converged') {
              this.resubscribeBudget.markConverged(terminal);
            } else if (decision.kind === 'resubscribe' && eventType === 'scrollback') {
              this.scheduleResubscribe(terminal, decision.delayMs ?? 0);
            } else if (decision.kind === 'exhausted' && this.resubscribeBudget.shouldAnnounceExhaustion(terminal)) {
              this.onError("Couldn't fit the terminal to this screen");
            }
          }
        } else if (eventType === 'data' && typeof event['chunk'] === 'string') {
          const chunk = event['chunk'] as string;
          this.setState('live');
          const settle = ackController.owe(event as Record<string, object>);
          if (settle) {
            this.onOutput(chunk, settle);
          } else {
            this.onOutput(chunk);
          }
        }
      }
    );
  }

  async close(): Promise<void> {
    this.generation++;
    this.clearResubscribeTimer();
    this.subscriber = '';
    this.updating = false;
    this.layoutMarks.clear();
    this.snapshotStreamId = undefined;
    this.initialized = false;
    this.outputAck = null;
    this.setState('idle');
    if (this.subscriptionId && this.client) {
      const id = this.subscriptionId;
      const client = this.client;
      this.subscriptionId = null;
      this.client = null;
      await client.unsubscribe(id).catch(() => {});
    }
  }
}
