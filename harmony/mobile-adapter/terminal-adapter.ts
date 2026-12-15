export {
  createTerminalOutputAck,
  writeTerminalStreamOutput,
  createTerminalDocumentWrites,
  type TerminalOutputAck
} from '../../mobile/src/terminal/output-flow/terminal-output-ack'
export {
  createTerminalWriteCoalescer,
  TERMINAL_WRITE_FLUSH_WINDOW_MS,
  TERMINAL_INTERACTIVE_WRITE_WINDOW_MS,
  TERMINAL_INTERACTIVE_WRITE_DURATION_MS,
  TERMINAL_WRITE_MAX_PENDING_UNITS
} from '../../mobile/src/terminal/output-flow/terminal-write-coalescer'
export { createTerminalWebViewPendingMessages } from '../../mobile/src/terminal/webview/terminal-webview-pending-messages'
export { MobileTerminalInputSender } from '../../mobile/src/terminal/input-delivery/mobile-terminal-input-sender'
export {
  TERMINAL_ORDERED_INPUT_CAPABILITY,
  TERMINAL_ORDERED_INPUT_MAX_BYTES,
  TERMINAL_ORDERED_INPUT_MAX_WAITERS,
  terminalOrderedInputByteLength
} from '../../src/shared/terminal/input/terminal-ordered-input'
export { acceptTerminalLayoutSeq } from '../../mobile/src/terminal/session/streaming/terminal-stream-layout'
export {
  resolveTerminalUpdateViewportCapability,
  reduceTerminalFrameHeightRefit,
  isTerminalViewportRefitTargetCurrent,
  type TerminalUpdateViewportCapability,
  type TerminalFrameHeightRefitState,
  type TerminalFrameHeightRefitEvent
} from '../../mobile/src/terminal/viewport/terminal-viewport-refit-state'
import { Terminal } from '@xterm/headless'
import {
  TerminalViewportResubscribeBudget as BaseTerminalViewportResubscribeBudget,
  resolveTerminalViewportResubscribe,
  readTerminalViewportDims,
  MAX_TERMINAL_VIEWPORT_RESUBSCRIBE_ATTEMPTS
} from '../../mobile/src/terminal/session/streaming/mobile-terminal-viewport-resubscribe'

export {
  resolveTerminalViewportResubscribe,
  readTerminalViewportDims,
  MAX_TERMINAL_VIEWPORT_RESUBSCRIBE_ATTEMPTS
}

export class TerminalViewportResubscribeBudget extends BaseTerminalViewportResubscribeBudget {
  /** @deprecated Use markConverged() */
  noteConverged(handle: string): void {
    this.markConverged(handle)
  }

  /** @deprecated Use shouldAnnounceExhaustion() */
  claimExhaustionNotice(handle: string): boolean {
    return this.shouldAnnounceExhaustion(handle)
  }
}

export function createTerminal(cols: number, rows: number, render: (text: string) => void) {
  const terminal = new Terminal({ cols, rows, scrollback: 3000, allowProposedApi: true })
  let revision = 0
  return {
    write(text: string) {
      const write = ++revision
      terminal.write(text, () => {
        if (write !== revision) {
          return
        }
        const buffer = terminal.buffer.active
        const lines: string[] = []
        for (let y = 0; y < buffer.length; y++) {
          lines.push(buffer.getLine(y)?.translateToString(true) ?? '')
        }
        render(lines.join('\n').trimEnd())
      })
    },
    dispose() {
      revision++
      terminal.dispose()
    }
  }
}
export {
  TERMINAL_BASE_FONT_PX,
  TERMINAL_MIN_FONT_PX,
  TERMINAL_MAX_FONT_PX,
  terminalFontPxForScale,
  terminalTextScaleForPx,
  MIN_TERMINAL_TEXT_SCALE,
  MAX_TERMINAL_TEXT_SCALE,
  snapTerminalTextScale,
  pinchedTerminalTextScale
} from '../../mobile/src/terminal/preferences/terminal-text-scales'
export { PHONE_DOCK_SHORTCUTS } from '../../mobile/src/terminal/session/accessory-keys/phone-dock-shortcuts'
export { encodeTerminalKeyForModes } from '../../mobile/src/terminal/key-input/terminal-key-mode-encoding'

import {
  SPECIAL_KEY_LABELS,
  TERMINAL_ACCESSORY_KEY_DEFINITIONS
} from '../../mobile/src/terminal/key-input/terminal-key-definitions'
import { buildTerminalShortcutKey } from '../../mobile/src/terminal/key-input/terminal-accessory-keys'
import { fitDimensionsFromCell } from '../../mobile/src/terminal/viewport/terminal-grid-fit'
import { clampTerminalViewport } from '../../src/shared/terminal/viewport/terminal-viewport'

export function terminalGrid(cellWidth: number, cellHeight: number, width: number, height: number) {
  const fit =
    cellWidth > 0 && cellHeight > 0 && width > 0 && height > 0
      ? fitDimensionsFromCell({ cellWidth, cellHeight }, width, height)
      : null
  return clampTerminalViewport(fit?.cols ?? 80, fit?.rows ?? 24)
}

export const phoneKeyRows = {
  main: 'arrowUp arrowDown backspace enter'.split(' '),
  shortcuts: 'ctrlC ctrlD ctrlZ ctrlR ctrlA ctrlE ctrlW ctrlU ctrlL'.split(' '),
  keys: 'escape tab enter backspace ctrl alt arrowUp arrowDown arrowLeft arrowRight shiftTab space delete home end pageUp pageDown insert'.split(
    ' '
  ),
  functionKeys: Array.from({ length: 12 }, (_, i) => `f${i + 1}`)
}

export function phoneKey(id: string, ctrl = false, alt = false, shift = false) {
  if (id === 'ctrl' || id === 'alt') {
    return { id, label: id === 'ctrl' ? 'Ctrl' : 'Alt', bytes: '' }
  }
  const b = TERMINAL_ACCESSORY_KEY_DEFINITIONS.find((k) => k.id === id)
  if (b && !ctrl && !alt && !shift) {
    return b
  }
  const cc = /^ctrl([A-Z])$/.exec(id)
  const chord = buildTerminalShortcutKey({
    key: cc ? cc[1].toLowerCase() : id === 'shiftTab' ? 'tab' : id,
    modifiers: [
      ...(ctrl || cc ? (['ctrl'] as const) : []),
      ...(alt ? (['alt'] as const) : []),
      ...(shift || id === 'shiftTab' ? (['shift'] as const) : [])
    ]
  })
  return { id, label: b?.label ?? SPECIAL_KEY_LABELS[id] ?? id, bytes: chord?.bytes ?? '' }
}

export { terminalHostSettingsRead } from '../../mobile/src/terminal/preferences/terminal-host-settings'
export { computeUnifiedDiffLines } from './unified-diff'
