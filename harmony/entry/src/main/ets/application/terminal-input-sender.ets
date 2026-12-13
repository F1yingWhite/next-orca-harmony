import {
  MobileTerminalInputSender,
  TERMINAL_ORDERED_INPUT_MAX_BYTES,
  TERMINAL_ORDERED_INPUT_MAX_WAITERS,
  terminalOrderedInputByteLength
} from '../mobile/orca-mobile';
import { readTerminalAccepted, RpcResponse } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { classifyPredictiveInputKind } from './terminal-predictive-echo-store';

export interface TerminalPredictiveInputObserver {
  onPredictiveInput: (data: string, seq: number) => void;
  onPredictiveAck: (seq: number) => void;
  onPredictiveReset: () => void;
}

const predictiveObservers: Map<string, Set<TerminalPredictiveInputObserver>> = new Map();
let nextPredictiveInputSeq: number = 0;

export function registerTerminalPredictiveObserver(
  terminal: string,
  observer: TerminalPredictiveInputObserver
): () => void {
  if (!terminal) {
    return () => {};
  }
  let bucket = predictiveObservers.get(terminal);
  if (!bucket) {
    bucket = new Set();
    predictiveObservers.set(terminal, bucket);
  }
  bucket.add(observer);
  return () => {
    const existing = predictiveObservers.get(terminal);
    if (!existing) {
      return;
    }
    existing.delete(observer);
    if (existing.size === 0) {
      predictiveObservers.delete(terminal);
    }
  };
}

function notifyPredictiveInput(terminal: string, data: string, seq: number): void {
  const bucket = predictiveObservers.get(terminal);
  if (!bucket) {
    return;
  }
  bucket.forEach((observer: TerminalPredictiveInputObserver) => {
    observer.onPredictiveInput(data, seq);
  });
}

function notifyPredictiveAck(terminal: string, seq: number): void {
  const bucket = predictiveObservers.get(terminal);
  if (!bucket) {
    return;
  }
  bucket.forEach((observer: TerminalPredictiveInputObserver) => {
    observer.onPredictiveAck(seq);
  });
}

function notifyPredictiveReset(terminal: string): void {
  const bucket = predictiveObservers.get(terminal);
  if (!bucket) {
    return;
  }
  bucket.forEach((observer: TerminalPredictiveInputObserver) => {
    observer.onPredictiveReset();
  });
}

function notifyAllPredictiveReset(): void {
  predictiveObservers.forEach((bucket: Set<TerminalPredictiveInputObserver>) => {
    bucket.forEach((observer: TerminalPredictiveInputObserver) => {
      observer.onPredictiveReset();
    });
  });
}

export type SendOutcome = 'accepted' | 'rejected' | 'unknown' | 'disconnected' | 'dropped';

export interface TerminalInputOptions {
  clientId?: string;
  enter?: boolean;
  control?: boolean;
  gestureDeadlineMs?: number;
  inputKind?: string;
  orderedCapable?: boolean;
  onAdmission?: (admitted: boolean) => void;
}

interface InputClientIdentity {
  id: string;
  type: string;
}

interface InputRequestParams {
  terminal: string;
  text?: string;
  enter?: boolean;
  interrupt?: boolean;
  client?: InputClientIdentity;
  inputKind?: string;
}

interface InputEnqueueOptions {
  onAdmission?: (accepted: boolean) => void;
  control?: boolean;
  gestureDeadline?: number;
  isCurrent?: () => boolean;
}

export class TerminalInputSender {
  private readonly official: MobileTerminalInputSender = new MobileTerminalInputSender();
  private readonly terminalGenerations: Map<string, number> = new Map();
  private trackedBytes: number = 0;
  private trackedWaiters: number = 0;

  canAdmit(client: DirectTransport, textLength: number = 1): boolean {
    if (!client.isAuthenticated()) {
      return false;
    }
    const probeText = textLength > 0 ? ' '.repeat(Math.min(textLength, 4096)) : '';
    const extraScale = textLength > 4096 ? textLength - 4096 : 0;
    const estBytes = terminalOrderedInputByteLength({ text: probeText }) + extraScale * 3;
    return (
      this.trackedWaiters < TERMINAL_ORDERED_INPUT_MAX_WAITERS &&
      this.trackedBytes + estBytes <= TERMINAL_ORDERED_INPUT_MAX_BYTES
    );
  }

  async send(
    client: DirectTransport,
    terminal: string,
    text: string,
    options?: TerminalInputOptions
  ): Promise<SendOutcome> {
    if (!client.isAuthenticated()) {
      options?.onAdmission?.(false);
      return 'disconnected';
    }

    const enter = options?.enter === true;
    const clientId = options?.clientId ?? '';
    const inputKind = options?.inputKind ?? '';
    const deadline = options?.gestureDeadlineMs !== undefined
      ? Date.now() + options.gestureDeadlineMs
      : undefined;
    const clientIdentity: InputClientIdentity | undefined = clientId.length > 0
      ? { id: clientId, type: 'mobile' }
      : undefined;
    const params: InputRequestParams = {
      terminal,
      text,
      enter,
      client: clientIdentity,
      inputKind: inputKind.length > 0 ? inputKind : undefined
    };

    const byteCost = terminalOrderedInputByteLength(params);
    if (
      this.trackedWaiters >= TERMINAL_ORDERED_INPUT_MAX_WAITERS ||
      !Number.isFinite(byteCost) ||
      this.trackedBytes + byteCost > TERMINAL_ORDERED_INPUT_MAX_BYTES
    ) {
      options?.onAdmission?.(false);
      return 'rejected';
    }

    const gen = this.terminalGenerations.get(terminal) ?? 0;
    this.trackedBytes += byteCost;
    this.trackedWaiters += 1;

    let predictiveSeq: number | null = null;
    if (!enter && options?.gestureDeadlineMs === undefined && classifyPredictiveInputKind(text) !== 'boundary') {
      nextPredictiveInputSeq += 1;
      predictiveSeq = nextPredictiveInputSeq;
      notifyPredictiveInput(terminal, text, predictiveSeq);
    } else {
      notifyPredictiveReset(terminal);
    }

    let admitted = true;
    const enqueue: InputEnqueueOptions = {
      onAdmission: (accepted: boolean) => {
        admitted = accepted;
        options?.onAdmission?.(accepted);
      },
      control: options?.control === true || enter || inputKind.length > 0,
      gestureDeadline: deadline,
      isCurrent: () => (this.terminalGenerations.get(terminal) ?? 0) === gen
    };

    try {
      const rawReply = await this.official.request(
        toRpcClientPort(client),
        params,
        undefined,
        options?.orderedCapable === true,
        enqueue
      );
      let outcome: SendOutcome;
      if (!admitted) {
        outcome = 'rejected';
      } else if (!client.isAuthenticated()) {
        outcome = 'disconnected';
      } else if (deadline !== undefined && Date.now() > deadline && rawReply.ok) {
        const accepted = readTerminalAccepted(rawReply as RpcResponse);
        outcome = accepted ? 'accepted' : 'dropped';
      } else if (!rawReply.ok) {
        const code = rawReply.error?.code ?? '';
        outcome = code === 'disconnected' || code === 'closed' ? 'disconnected' : 'rejected';
      } else {
        outcome = readTerminalAccepted(rawReply as RpcResponse) ? 'accepted' : 'rejected';
      }
      if (predictiveSeq !== null) {
        if (outcome === 'accepted') {
          notifyPredictiveAck(terminal, predictiveSeq);
        } else {
          notifyPredictiveReset(terminal);
        }
      }
      return outcome;
    } catch {
      if (predictiveSeq !== null) {
        notifyPredictiveReset(terminal);
      }
      return client.isAuthenticated() ? 'unknown' : 'disconnected';
    } finally {
      this.trackedBytes = Math.max(0, this.trackedBytes - byteCost);
      this.trackedWaiters = Math.max(0, this.trackedWaiters - 1);
    }
  }

  cancelTerminal(terminal: string): void {
    const nextGen = (this.terminalGenerations.get(terminal) ?? 0) + 1;
    this.terminalGenerations.set(terminal, nextGen);
    notifyPredictiveReset(terminal);
  }

  cancelAll(): void {
    this.official.cancelAll();
    notifyAllPredictiveReset();
    const keys: string[] = [];
    this.terminalGenerations.forEach((_v: number, k: string) => {
      keys.push(k);
    });
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      this.terminalGenerations.set(k, (this.terminalGenerations.get(k) ?? 0) + 1);
    }
  }
}
