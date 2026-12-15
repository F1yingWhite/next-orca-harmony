// Delegates terminal output coalescing and pre-web-ready buffering to the official mobile engine.

import {
  createTerminalDocumentWrites,
  createTerminalWebViewPendingMessages,
  TERMINAL_INTERACTIVE_WRITE_DURATION_MS,
  TERMINAL_INTERACTIVE_WRITE_WINDOW_MS,
  TERMINAL_WRITE_FLUSH_WINDOW_MS,
  TERMINAL_WRITE_MAX_PENDING_UNITS,
  TerminalDocumentWritesHandle
} from '../mobile/orca-mobile';

export {
  TERMINAL_WRITE_FLUSH_WINDOW_MS,
  TERMINAL_INTERACTIVE_WRITE_WINDOW_MS,
  TERMINAL_INTERACTIVE_WRITE_DURATION_MS,
  TERMINAL_WRITE_MAX_PENDING_UNITS
};

export class TerminalPendingMessageQueue {
  private dropHandler: ((ackId: number) => void) | undefined = undefined;
  private queuedAckIds: Set<number> = new Set();
  private readonly inner = createTerminalWebViewPendingMessages((dropped: Record<string, object>) => {
    const ackId = dropped['ackId'];
    if (typeof ackId === 'number' && ackId > 0) {
      this.queuedAckIds.delete(ackId);
      if (this.dropHandler) {
        this.dropHandler(ackId);
      }
    }
  });

  clear(onDroppedWrite?: (ackId: number) => void): void {
    const notify = onDroppedWrite ?? this.dropHandler;
    if (notify && this.queuedAckIds.size > 0) {
      const pendingAcks: number[] = Array.from(this.queuedAckIds);
      this.queuedAckIds.clear();
      for (let i = 0; i < pendingAcks.length; i++) {
        notify(pendingAcks[i]);
      }
    } else {
      this.queuedAckIds.clear();
    }
    this.inner.clear();
  }

  queue(command: Record<string, Object>, onDroppedWrite?: (ackId: number) => void): void {
    if (onDroppedWrite) {
      this.dropHandler = onDroppedWrite;
    }
    const ackId = command['ackId'];
    if (typeof ackId === 'number' && ackId > 0) {
      this.queuedAckIds.add(ackId);
    }
    this.inner.queue(command as Record<string, object>);
  }

  flush(deliver: (command: Record<string, Object>) => void): void {
    this.queuedAckIds.clear();
    this.inner.flush((cmd: Record<string, object>) => {
      deliver(cmd as Record<string, Object>);
    });
  }
}

export class TerminalWriteCoalescer {
  private readonly docWrites: TerminalDocumentWritesHandle;

  constructor(deliver: (data: string, ackId: number) => void) {
    this.docWrites = createTerminalDocumentWrites(
      (cmd: Record<string, object>) => {
        const data = typeof cmd['data'] === 'string' ? (cmd['data'] as string) : '';
        const ackId = typeof cmd['ackId'] === 'number' ? (cmd['ackId'] as number) : 0;
        deliver(data, ackId);
      },
      { coalesce: true }
    );
  }

  markInteractive(): void {
    this.docWrites.markInteractive();
  }

  write(data: string, onParsed?: () => void): void {
    if (onParsed) {
      this.docWrites.parseAck.writeWithParseAck(data, onParsed);
      return;
    }
    this.docWrites.write(data);
  }

  flushNow(): void {
    this.docWrites.flushNow();
  }

  ackParsed(ackId: number): void {
    this.docWrites.ackParsed(ackId);
  }

  clear(): void {
    this.docWrites.clear();
  }
}
