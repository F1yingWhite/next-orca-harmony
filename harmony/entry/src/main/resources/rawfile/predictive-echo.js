;(function installOrcaHarmonyPredictiveEcho() {
  'use strict'

  if (typeof window === 'undefined' || window.__orcaHarmonyPredictiveEcho) {
    return
  }

  // Policy constants matching upstream src/shared/terminal/predictive-echo/policy.ts
  var DEFAULT_ENTER_RTT_MS = 30
  var DEFAULT_EXIT_RTT_MS = 20
  var DEFAULT_SINGLE_KEY_GLITCH_MS = 50
  var EXIT_CONSECUTIVE_LOW_SAMPLES = 4
  var MAX_RTT_SAMPLE_MS = 3000
  var SRTT_EWMA_ALPHA = 0.25
  var MAX_PENDING_OPS = 64
  var MAX_VERTICAL_SHIFT = 4
  var MAX_MIDLINE_SHIFT_COLS = 128
  var IDLE_ANCHOR_CONTEXT_ROWS = 2

  var UNDERLINE_STYLES = {
    2: 'double',
    3: 'wavy',
    4: 'dotted',
    5: 'dashed'
  }

  function nowMs() {
    return typeof performance !== 'undefined' && typeof performance.now === 'function'
      ? performance.now()
      : Date.now()
  }

  function parseMode(value) {
    return value === 'auto' || value === 'always' || value === 'off' ? value : undefined
  }

  function parseStyle(value) {
    return value === 'underline' || value === 'dim' || value === 'none' ? value : undefined
  }

  function isBoxDrawingOrBorderChar(ch) {
    if (!ch || ch.length !== 1) {
      return false
    }
    var code = ch.charCodeAt(0)
    return code >= 0x2500 && code <= 0x259f
  }

  function classifyPredictiveInput(data) {
    if (typeof data !== 'string' || data.length === 0) {
      return { kind: 'boundary' }
    }
    if (data.length === 1) {
      var code = data.charCodeAt(0)
      if (code >= 0x20 && code <= 0x7e) {
        return { kind: 'printable', char: data }
      }
      return code === 0x7f || code === 0x08 ? { kind: 'backspace' } : { kind: 'boundary' }
    }
    if (data === '\x1b[D' || data === '\x1bOD') {
      return { kind: 'cursor-left' }
    }
    if (data === '\x1b[C' || data === '\x1bOC') {
      return { kind: 'cursor-right' }
    }
    return { kind: 'boundary' }
  }

  function computePredictionExpiryMs(srttMs) {
    var base = srttMs === null ? 120 : srttMs
    return Math.max(500, Math.min(3000, Math.round(base * 2.5 + 150)))
  }

  function computeAckGraceMs(srttMs) {
    var base = srttMs === null ? 80 : srttMs
    return Math.max(120, Math.min(350, Math.round(base * 0.5 + 120)))
  }

  function resolveCellCharForRow(cell, col, cursorX) {
    var ch = cell.char || ' '
    if (cell.dim && col >= cursorX && !isBoxDrawingOrBorderChar(ch)) {
      return ' '
    }
    return ch
  }

  function canPromoteChar(ch) {
    return typeof ch === 'string' && ch.length === 1 && ch !== '*' && ch !== '#' && ch !== ' '
  }

  // Adaptive RTT gate with hysteresis
  function createAdaptiveRttGate() {
    var srttMs = null
    var active = false
    var consecutiveLowSamples = 0
    return {
      getSmoothedRttMs: function () {
        return srttMs
      },
      isActive: function () {
        return active
      },
      recordSample: function (sampleMs) {
        if (!Number.isFinite(sampleMs) || sampleMs < 0 || sampleMs > MAX_RTT_SAMPLE_MS) {
          return
        }
        srttMs =
          srttMs === null ? sampleMs : srttMs * (1 - SRTT_EWMA_ALPHA) + sampleMs * SRTT_EWMA_ALPHA
        if (!active) {
          if (srttMs >= DEFAULT_ENTER_RTT_MS || sampleMs >= DEFAULT_SINGLE_KEY_GLITCH_MS) {
            active = true
            consecutiveLowSamples = 0
          }
          return
        }
        if (sampleMs < DEFAULT_EXIT_RTT_MS) {
          consecutiveLowSamples += 1
          if (
            consecutiveLowSamples >= EXIT_CONSECUTIVE_LOW_SAMPLES &&
            srttMs < DEFAULT_EXIT_RTT_MS
          ) {
            active = false
            consecutiveLowSamples = 0
          }
          return
        }
        consecutiveLowSamples = 0
      }
    }
  }

  // xterm Terminal -> TerminalGridSnapshot adapter
  function createGridSnapshot(term) {
    var reusableCell
    var reusableBuffer = null

    function getReusableCell(buffer) {
      if (reusableBuffer !== buffer) {
        reusableBuffer = buffer
        reusableCell =
          buffer && typeof buffer.getNullCell === 'function' ? buffer.getNullCell() : undefined
      }
      return reusableCell
    }

    return {
      get cols() {
        return term.cols
      },
      get rows() {
        return term.rows
      },
      get cursorX() {
        return (term.buffer && term.buffer.active && term.buffer.active.cursorX) || 0
      },
      get cursorY() {
        return (term.buffer && term.buffer.active && term.buffer.active.cursorY) || 0
      },
      get baseY() {
        return (term.buffer && term.buffer.active && term.buffer.active.baseY) || 0
      },
      get viewportY() {
        return (term.buffer && term.buffer.active && term.buffer.active.viewportY) || 0
      },
      get bufferType() {
        return term.buffer && term.buffer.active && term.buffer.active.type === 'alternate'
          ? 'alternate'
          : 'normal'
      },
      get showCursor() {
        if (term.modes && term.modes.showCursor) {
          return true
        }
        if (term.modes && term.modes.showCursor === false) {
          var b = term.buffer && term.buffer.active
          if (!b) {
            return false
          }
          var cx = typeof b.cursorX === 'number' ? b.cursorX : -1
          var line = b.getLine(b.baseY + b.cursorY)
          var cell =
            line && cx >= 0 && cx < line.length && typeof line.getCell === 'function'
              ? line.getCell(cx, getReusableCell(b))
              : undefined
          return Boolean(cell && typeof cell.isInverse === 'function' && cell.isInverse())
        }
        return true
      },
      getLine: function (absRow) {
        var b = term.buffer && term.buffer.active
        if (!b || typeof b.getLine !== 'function') {
          return null
        }
        var line = b.getLine(absRow)
        if (!line) {
          return null
        }
        return {
          isWrapped: Boolean(line.isWrapped),
          length: line.length,
          readCell: function (col, out) {
            var cell =
              col >= 0 && col < line.length && typeof line.getCell === 'function'
                ? line.getCell(col, getReusableCell(b))
                : undefined
            if (!cell) {
              return false
            }
            out.char = (typeof cell.getChars === 'function' && cell.getChars()) || ' '
            out.width = typeof cell.getWidth === 'function' ? cell.getWidth() : 1
            out.dim = Boolean(typeof cell.isDim === 'function' && cell.isDim())
            return true
          }
        }
      }
    }
  }

  function hasValidGridCoords(grid) {
    return (
      grid.showCursor &&
      Number.isFinite(grid.cols) &&
      Number.isFinite(grid.rows) &&
      Number.isFinite(grid.baseY) &&
      Number.isFinite(grid.cursorX) &&
      Number.isFinite(grid.cursorY) &&
      grid.cols > 0 &&
      grid.rows > 0 &&
      grid.baseY >= 0 &&
      grid.cursorX >= 0 &&
      grid.cursorX <= grid.cols &&
      grid.cursorY >= 0 &&
      grid.cursorY < grid.rows
    )
  }

  function sameGridShape(grid, ref) {
    return grid.bufferType === ref.bufferType && grid.cols === ref.cols && grid.rows === ref.rows
  }

  function readTrimmedRowSignature(line, cols, scratch) {
    var out = ''
    var pendingSpaces = 0
    for (var col = 0; col < cols; col += 1) {
      var ch = line.readCell(col, scratch) ? resolveCellCharForRow(scratch, col, cols) : ' '
      if (ch === ' ') {
        pendingSpaces += 1
      } else {
        if (pendingSpaces > 0) {
          out += ' '.repeat(pendingSpaces)
          pendingSpaces = 0
        }
        out += ch
      }
    }
    return out
  }

  function captureContextRows(grid) {
    if (!hasValidGridCoords(grid)) {
      return null
    }
    var scratch = { char: ' ', width: 1, dim: false }
    var rows = []
    var aboveCount = Math.min(IDLE_ANCHOR_CONTEXT_ROWS, grid.cursorY)
    for (var offset = 1; offset <= aboveCount; offset += 1) {
      var aboveLine = grid.getLine(grid.baseY + grid.cursorY - offset)
      if (!aboveLine) {
        return null
      }
      rows.push(readTrimmedRowSignature(aboveLine, grid.cols, scratch))
    }
    return rows
  }

  function matchesContextRows(grid, expected) {
    if (
      !hasValidGridCoords(grid) ||
      Math.min(IDLE_ANCHOR_CONTEXT_ROWS, grid.cursorY) !== expected.length
    ) {
      return false
    }
    var scratch = { char: ' ', width: 1, dim: false }
    for (var offset = 1; offset <= expected.length; offset += 1) {
      var aboveLine = grid.getLine(grid.baseY + grid.cursorY - offset)
      if (
        !aboveLine ||
        readTrimmedRowSignature(aboveLine, grid.cols, scratch) !== expected[offset - 1]
      ) {
        return false
      }
    }
    return true
  }

  function captureRowBaseline(grid) {
    if (!hasValidGridCoords(grid)) {
      return null
    }
    var cols = grid.cols
    var cursorX = grid.cursorX
    var line = grid.getLine(grid.baseY + grid.cursorY)
    if (!line || line.isWrapped) {
      return null
    }
    var nextLine = grid.getLine(grid.baseY + grid.cursorY + 1)
    if (nextLine && nextLine.isWrapped) {
      return null
    }
    var chars = Array.from({ length: cols })
    var widths = Array.from({ length: cols })
    var scratch = { char: ' ', width: 1, dim: false }
    for (var col = 0; col < cols; col += 1) {
      if (line.readCell(col, scratch)) {
        chars[col] = resolveCellCharForRow(scratch, col, cursorX)
        widths[col] = scratch.width
      } else {
        chars[col] = ' '
        widths[col] = 1
      }
    }
    var segStart = 0
    for (var s = Math.min(cursorX - 1, cols - 1); s >= 0; s -= 1) {
      if (isBoxDrawingOrBorderChar(chars[s])) {
        segStart = s + 1
        break
      }
    }
    var segLimit = cols
    for (var e = Math.max(cursorX, 0); e < cols; e += 1) {
      if (isBoxDrawingOrBorderChar(chars[e])) {
        segLimit = e
        break
      }
    }
    var segLastText = segStart - 1
    var segRightmostWide = -1
    for (var i = segStart; i < segLimit; i += 1) {
      if (chars[i] !== ' ') {
        segLastText = i
      }
      if (widths[i] !== 1) {
        segRightmostWide = i
      }
    }
    return {
      bufferType: grid.bufferType,
      cols: cols,
      rows: grid.rows,
      viewportRow: grid.cursorY,
      cursorX: cursorX,
      chars: chars,
      widths: widths,
      segStart: segStart,
      segLimit: segLimit,
      segLastText: segLastText,
      segRightmostWide: segRightmostWide
    }
  }

  function createRowSimState(baseline) {
    var clampedCursor = Math.min(baseline.cursorX, baseline.cols - 1)
    return {
      baselineChars: baseline.chars,
      widths: baseline.widths,
      edits: new Map(),
      segStart: baseline.segStart,
      segLimit: baseline.segLimit,
      segRightmostWide: baseline.segRightmostWide,
      segLastText: baseline.segLastText,
      cursorCol: baseline.cursorX,
      dirtyMin: baseline.cols,
      dirtyMax: -1,
      visitedMin: clampedCursor,
      visitedMax: clampedCursor
    }
  }

  function readSimChar(state, col) {
    return state.edits.has(col) ? state.edits.get(col) : state.baselineChars[col]
  }

  function noteCursorVisited(state, col, cols) {
    var clamped = Math.max(0, Math.min(cols - 1, col))
    if (clamped < state.visitedMin) {
      state.visitedMin = clamped
    }
    if (clamped > state.visitedMax) {
      state.visitedMax = clamped
    }
  }

  function trimTrailingBlanksTo(state, minCol) {
    var steps = 0
    while (state.segLastText >= minCol && readSimChar(state, state.segLastText) === ' ') {
      state.segLastText -= 1
      steps += 1
      if (steps > MAX_MIDLINE_SHIFT_COLS) {
        return false
      }
    }
    return true
  }

  function applyRowOp(state, op, cols) {
    var widths = state.widths
    var edits = state.edits
    var segStart = state.segStart
    var segLimit = state.segLimit
    var segRightmostWide = state.segRightmostWide
    var col = state.cursorCol

    if (op.kind === 'insert') {
      if (col < segStart || col >= cols - 1 || widths[col] !== 1 || segLimit <= col + 1) {
        return false
      }
      if (state.segLastText >= col) {
        if (!trimTrailingBlanksTo(state, col)) {
          return false
        }
      }
      if (state.segLastText >= col) {
        var maxShiftedCol = segLimit === cols ? cols - 2 : segLimit - 1
        if (
          segRightmostWide >= col ||
          state.segLastText >= maxShiftedCol ||
          state.segLastText - col > MAX_MIDLINE_SHIFT_COLS
        ) {
          return false
        }
        var newLast = state.segLastText + 1
        for (var c = newLast; c > col; c -= 1) {
          edits.set(c, readSimChar(state, c - 1))
        }
        state.segLastText = newLast
        if (newLast > state.dirtyMax) {
          state.dirtyMax = newLast
        }
      } else if (op.char !== ' ') {
        state.segLastText = col
      }
      edits.set(col, op.char)
      state.cursorCol = col + 1
      if (col < state.dirtyMin) {
        state.dirtyMin = col
      }
      if (col > state.dirtyMax) {
        state.dirtyMax = col
      }
      noteCursorVisited(state, state.cursorCol, cols)
      return true
    }

    if (op.kind === 'backspace') {
      var target = col - 1
      if (target < segStart || col >= segLimit || widths[target] !== 1) {
        return false
      }
      if (state.segLastText >= col) {
        if (!trimTrailingBlanksTo(state, col)) {
          return false
        }
      }
      if (state.segLastText >= col) {
        if (segRightmostWide >= col || state.segLastText - col > MAX_MIDLINE_SHIFT_COLS) {
          return false
        }
        for (var d = target; d < state.segLastText; d += 1) {
          edits.set(d, readSimChar(state, d + 1))
        }
        edits.set(state.segLastText, ' ')
        if (state.segLastText > state.dirtyMax) {
          state.dirtyMax = state.segLastText
        }
        state.segLastText -= 1
      } else {
        edits.set(target, ' ')
        if (target > state.dirtyMax) {
          state.dirtyMax = target
        }
        if (state.segLastText === target) {
          state.segLastText = target - 1
        }
      }
      state.cursorCol = target
      if (target < state.dirtyMin) {
        state.dirtyMin = target
      }
      noteCursorVisited(state, target, cols)
      return true
    }

    if (op.kind === 'cursor-left') {
      if (
        col <= segStart ||
        col >= segLimit ||
        widths[col - 1] !== 1 ||
        (col < cols && widths[col] !== 1)
      ) {
        return false
      }
      state.cursorCol = col - 1
      noteCursorVisited(state, state.cursorCol, cols)
      return true
    }

    if (col >= cols - 1 || col + 1 >= segLimit || widths[col] !== 1 || widths[col + 1] !== 1) {
      return false
    }
    state.cursorCol = col + 1
    noteCursorVisited(state, state.cursorCol, cols)
    return true
  }

  function simulateRowOps(baseline, ops) {
    var state = createRowSimState(baseline)
    for (var i = 0; i < ops.length; i += 1) {
      if (!applyRowOp(state, ops[i], baseline.cols)) {
        return null
      }
    }
    return state
  }

  function hasPromotableSurvivingEdit(baseline, ops, matchedCount) {
    var state = createRowSimState(baseline)
    var promotableCols = new Set()
    for (var i = 0; i < matchedCount; i += 1) {
      var op = ops[i]
      if (!op) {
        return false
      }
      var cursorBefore = state.cursorCol
      if (!applyRowOp(state, op, baseline.cols)) {
        return false
      }
      if (op.kind === 'insert') {
        var nextIns = new Set()
        promotableCols.forEach(function (col) {
          var shifted = col >= cursorBefore ? col + 1 : col
          if (shifted < baseline.segLimit) {
            nextIns.add(shifted)
          }
        })
        if (canPromoteChar(op.char)) {
          nextIns.add(cursorBefore)
        }
        promotableCols = nextIns
      } else if (op.kind === 'backspace') {
        var deleted = cursorBefore - 1
        var nextBs = new Set()
        promotableCols.forEach(function (col) {
          if (col !== deleted) {
            nextBs.add(col > deleted ? col - 1 : col)
          }
        })
        promotableCols = nextBs
      }
    }
    return promotableCols.size > 0
  }

  function captureIdleAnchor(grid, contextRows) {
    if (!hasValidGridCoords(grid)) {
      return null
    }
    var line = grid.getLine(grid.baseY + grid.cursorY)
    if (!line) {
      return null
    }
    var end = Math.min(grid.cursorX, grid.cols)
    var prefix = []
    var scratch = { char: ' ', width: 1, dim: false }
    for (var col = 0; col < end; col += 1) {
      prefix.push(
        line.readCell(col, scratch) ? resolveCellCharForRow(scratch, col, grid.cursorX) : ' '
      )
    }
    return {
      bufferType: grid.bufferType,
      cols: grid.cols,
      rows: grid.rows,
      baseY: grid.baseY,
      cursorX: grid.cursorX,
      cursorY: grid.cursorY,
      prefix: prefix,
      contextRows: contextRows
    }
  }

  function matchesIdleAnchor(grid, anchor) {
    if (
      !hasValidGridCoords(grid) ||
      !sameGridShape(grid, anchor) ||
      grid.baseY !== anchor.baseY ||
      grid.cursorX !== anchor.cursorX ||
      grid.cursorY !== anchor.cursorY
    ) {
      return false
    }
    var line = grid.getLine(grid.baseY + grid.cursorY)
    if (!line) {
      return false
    }
    var scratch = { char: ' ', width: 1, dim: false }
    for (var col = 0; col < anchor.prefix.length; col += 1) {
      var ch = line.readCell(col, scratch) ? resolveCellCharForRow(scratch, col, grid.cursorX) : ' '
      if (ch !== anchor.prefix[col]) {
        return false
      }
    }
    return matchesContextRows(grid, anchor.contextRows)
  }

  function matchesLiveRangeFromBaseline(
    liveLine,
    baselineChars,
    liveCursorX,
    startCol,
    endCol,
    scratch
  ) {
    for (var col = startCol; col <= endCol; col += 1) {
      var liveChar = liveLine.readCell(col, scratch)
        ? resolveCellCharForRow(scratch, col, liveCursorX)
        : ' '
      if (liveChar !== baselineChars[col]) {
        return false
      }
    }
    return true
  }

  function matchesLiveRangeFromSim(liveLine, state, liveCursorX, startCol, endCol, scratch) {
    for (var col = startCol; col <= endCol; col += 1) {
      var liveChar = liveLine.readCell(col, scratch)
        ? resolveCellCharForRow(scratch, col, liveCursorX)
        : ' '
      if (liveChar !== readSimChar(state, col)) {
        return false
      }
    }
    return true
  }

  function isLiveRowUnchangedFromBaseline(baseline, sim, liveLine, liveCursorX) {
    if (liveCursorX !== baseline.cursorX) {
      return false
    }
    var maxCol = Math.max(sim.dirtyMax, sim.visitedMax)
    var scratch = { char: ' ', width: 1, dim: false }
    return matchesLiveRangeFromBaseline(liveLine, baseline.chars, liveCursorX, 0, maxCol, scratch)
  }

  function resolveReconcileTarget(grid, active) {
    if (!hasValidGridCoords(grid) || !sameGridShape(grid, active.baseline)) {
      return null
    }
    var expectedAbsRow = active.baseY + active.baseline.viewportRow
    var actualAbsRow = grid.baseY + grid.cursorY
    var verticalDelta = Math.abs(actualAbsRow - expectedAbsRow)
    if (verticalDelta > MAX_VERTICAL_SHIFT) {
      return null
    }
    var liveLine = grid.getLine(actualAbsRow)
    if (!liveLine || liveLine.isWrapped) {
      return null
    }
    return {
      liveLine: liveLine,
      sameAbsoluteRow: actualAbsRow === expectedAbsRow
    }
  }

  function matchesPendingBaseline(grid, active, confirmedContextRows) {
    if (
      !hasValidGridCoords(grid) ||
      !sameGridShape(grid, active.baseline) ||
      grid.baseY !== active.baseY ||
      grid.cursorY !== active.baseline.viewportRow
    ) {
      return false
    }
    var line = grid.getLine(grid.baseY + grid.cursorY)
    if (!line || line.isWrapped) {
      return false
    }
    if (!isLiveRowUnchangedFromBaseline(active.baseline, active.sim, line, grid.cursorX)) {
      return false
    }
    if (confirmedContextRows && !matchesContextRows(grid, confirmedContextRows)) {
      return false
    }
    return true
  }

  function canOpsReachCursor(startCol, segStart, segLimit, cols, ops, targetCol) {
    var col = startCol
    var maxCol = Math.min(cols, segLimit) - 1
    for (var i = 0; i < ops.length; i += 1) {
      var k = ops[i].kind
      col += k === 'insert' || k === 'cursor-right' ? 1 : -1
      if (col < segStart || col > maxCol) {
        return false
      }
      if (col === targetCol) {
        return true
      }
    }
    return false
  }

  function isSimNetZeroFromBaseline(baseline, state) {
    if (state.cursorCol !== baseline.cursorX) {
      return false
    }
    var isZero = true
    state.edits.forEach(function (ch, col) {
      if (ch !== baseline.chars[col]) {
        isZero = false
      }
    })
    return isZero
  }

  function findFirstMatchingOpPrefix(baseline, ops, liveLine, liveCursorX) {
    if (
      ops.length === 0 ||
      !canOpsReachCursor(
        baseline.cursorX,
        baseline.segStart,
        baseline.segLimit,
        baseline.cols,
        ops,
        liveCursorX
      )
    ) {
      return 0
    }
    var state = createRowSimState(baseline)
    var scratch = { char: ' ', width: 1, dim: false }
    for (var i = 0; i < ops.length; i += 1) {
      if (!applyRowOp(state, ops[i], baseline.cols)) {
        return 0
      }
      if (state.cursorCol !== liveCursorX || isSimNetZeroFromBaseline(baseline, state)) {
        continue
      }
      var minCol = Math.min(state.dirtyMin, state.visitedMin)
      var maxCol = Math.max(state.dirtyMax, state.visitedMax)
      if (
        matchesLiveRangeFromSim(liveLine, state, liveCursorX, minCol, maxCol, scratch) &&
        (minCol === 0 ||
          matchesLiveRangeFromSim(liveLine, state, liveCursorX, 0, minCol - 1, scratch))
      ) {
        return i + 1
      }
    }
    return 0
  }

  function buildPredictedCells(baseline, sim, viewportRow) {
    if (sim.dirtyMax < sim.dirtyMin || sim.edits.size === 0) {
      return []
    }
    var cells = []
    for (var col = sim.dirtyMin; col <= sim.dirtyMax; col += 1) {
      var nextChar = sim.edits.get(col)
      if (nextChar === undefined || nextChar === baseline.chars[col]) {
        continue
      }
      cells.push({
        row: viewportRow,
        col: col,
        char: nextChar,
        kind: nextChar === ' ' ? 'erase' : 'char'
      })
    }
    return cells
  }

  function samePredictedCells(left, right) {
    if (left.length !== right.length) {
      return false
    }
    for (var i = 0; i < left.length; i += 1) {
      var a = left[i]
      var b = right[i]
      if (a.row !== b.row || a.col !== b.col || a.char !== b.char || a.kind !== b.kind) {
        return false
      }
    }
    return true
  }

  function createHiddenOverlay(style) {
    return { visible: false, style: style, cells: [], cursorRow: 0, cursorCol: 0, revision: 0 }
  }

  function transitionHiddenOverlay(current, style) {
    if (!current.visible && current.cells.length === 0) {
      return current
    }
    return {
      visible: false,
      style: style,
      cells: [],
      cursorRow: 0,
      cursorCol: 0,
      revision: current.revision + 1
    }
  }

  function transitionVisibleOverlay(current, style, baseline, sim) {
    var cells = buildPredictedCells(baseline, sim, baseline.viewportRow)
    var cursorRow = baseline.viewportRow
    var cursorCol = sim.cursorCol
    if (cells.length === 0 && cursorCol === baseline.cursorX) {
      return transitionHiddenOverlay(current, style)
    }
    if (
      current.visible &&
      current.style === style &&
      current.cursorRow === cursorRow &&
      current.cursorCol === cursorCol &&
      samePredictedCells(current.cells, cells)
    ) {
      return current
    }
    return {
      visible: true,
      style: style,
      cells: cells,
      cursorRow: cursorRow,
      cursorCol: cursorCol,
      revision: current.revision + 1
    }
  }

  // Core stateful predictive echo engine
  function createPredictiveEchoEngine(initialMode, initialStyle) {
    var mode = initialMode || 'off'
    var style = initialStyle || 'underline'
    var rttGate = createAdaptiveRttGate()
    var predictionEpoch = 1
    var confirmedEpoch = 0
    var confirmedContextRows = null
    var lastConfirmedAnchor = null
    var active = null
    var pendingOps = []
    var viewportPinned = true
    var overlay = createHiddenOverlay(style)

    function ctx() {
      return confirmedEpoch === predictionEpoch ? confirmedContextRows : null
    }

    function getNextDeadlineAt() {
      if (pendingOps.length === 0) {
        return null
      }
      var srtt = rttGate.getSmoothedRttMs()
      var expiryWindow = computePredictionExpiryMs(srtt)
      var ackWindow = computeAckGraceMs(srtt)
      var earliest = Number.POSITIVE_INFINITY
      for (var i = 0; i < pendingOps.length; i += 1) {
        var op = pendingOps[i]
        var expiry = op.createdAt + expiryWindow
        var effective = op.ackedAt === null ? expiry : Math.min(expiry, op.ackedAt + ackWindow)
        if (effective < earliest) {
          earliest = effective
        }
      }
      return earliest
    }

    function recomputeOverlay() {
      var show =
        active !== null &&
        viewportPinned &&
        mode !== 'off' &&
        (mode === 'always' || rttGate.isActive()) &&
        confirmedEpoch === predictionEpoch &&
        pendingOps.length > 0
      overlay = show
        ? transitionVisibleOverlay(overlay, style, active.baseline, active.sim)
        : transitionHiddenOverlay(overlay, style)
    }

    function invalidateConfidence() {
      pendingOps = []
      active = null
      confirmedContextRows = null
      lastConfirmedAnchor = null
      predictionEpoch += 1
      overlay = transitionHiddenOverlay(overlay, style)
      return overlay
    }

    function verifyIdleAnchor(grid) {
      var confirmed = confirmedEpoch === predictionEpoch
      if (confirmed && (!lastConfirmedAnchor || !matchesIdleAnchor(grid, lastConfirmedAnchor))) {
        invalidateConfidence()
      }
    }

    function expireStale(now, grid) {
      if (!Number.isFinite(now)) {
        return overlay
      }
      var wasPinned = viewportPinned
      if (grid) {
        viewportPinned = grid.viewportY === grid.baseY
      }
      var deadline = getNextDeadlineAt()
      if (deadline !== null && now >= deadline) {
        return invalidateConfidence()
      }
      var repinned = viewportPinned && !wasPinned
      if (repinned && grid && active && !matchesPendingBaseline(grid, active, ctx())) {
        return invalidateConfidence()
      }
      if (!viewportPinned || repinned) {
        recomputeOverlay()
      }
      return overlay
    }

    function commitConfirmedPrefix(matchedCount, grid, now) {
      var last = pendingOps[matchedCount - 1]
      if (!last || !active) {
        return
      }
      rttGate.recordSample(now - last.createdAt)
      if (
        last.epoch > confirmedEpoch &&
        hasPromotableSurvivingEdit(active.baseline, pendingOps, matchedCount)
      ) {
        if (!matchesContextRows(grid, active.contextRows)) {
          invalidateConfidence()
          return
        }
        confirmedEpoch = last.epoch
        confirmedContextRows = active.contextRows
      } else if (confirmedEpoch === predictionEpoch) {
        if (!confirmedContextRows || !matchesContextRows(grid, confirmedContextRows)) {
          invalidateConfidence()
          return
        }
      }
      pendingOps = pendingOps.slice(matchedCount)
      if (pendingOps.length === 0) {
        active = null
        var confirmed = confirmedEpoch === predictionEpoch
        lastConfirmedAnchor =
          confirmed && confirmedContextRows ? captureIdleAnchor(grid, confirmedContextRows) : null
        if (confirmed && !lastConfirmedAnchor) {
          invalidateConfidence()
        } else {
          overlay = transitionHiddenOverlay(overlay, style)
        }
        return
      }
      lastConfirmedAnchor = null
      var baseline = captureRowBaseline(grid)
      var sim = baseline ? simulateRowOps(baseline, pendingOps) : null
      if (!baseline || !sim) {
        invalidateConfidence()
        return
      }
      active = { baseline: baseline, baseY: grid.baseY, sim: sim, contextRows: active.contextRows }
      recomputeOverlay()
    }

    return {
      getOverlayState: function () {
        return overlay
      },
      hasPendingPredictions: function () {
        return pendingOps.length > 0
      },
      getNextDeadlineAt: getNextDeadlineAt,
      setSettings: function (nextMode, nextStyle) {
        var resolvedMode = parseMode(nextMode)
        var resolvedStyle = parseStyle(nextStyle)
        if (resolvedMode && resolvedMode !== mode) {
          mode = resolvedMode
          if (mode === 'off') {
            return invalidateConfidence()
          }
        }
        if (resolvedStyle && resolvedStyle !== style) {
          style = resolvedStyle
        }
        recomputeOverlay()
        return overlay
      },
      handleInput: function (event, grid) {
        if (mode === 'off' || !Number.isFinite(event.now)) {
          return overlay
        }
        if (!grid || grid.bufferType === 'alternate' || !hasValidGridCoords(grid)) {
          return invalidateConfidence()
        }
        var classified = classifyPredictiveInput(event.data)
        if (classified.kind === 'boundary') {
          return invalidateConfidence()
        }
        viewportPinned = grid.viewportY === grid.baseY
        if (!viewportPinned) {
          return invalidateConfidence()
        }
        if (pendingOps.length >= MAX_PENDING_OPS) {
          return invalidateConfidence()
        }
        if (pendingOps.length === 0) {
          verifyIdleAnchor(grid)
          var baseline = captureRowBaseline(grid)
          var contextRows = captureContextRows(grid)
          if (!baseline || !contextRows) {
            return invalidateConfidence()
          }
          var sim = createRowSimState(baseline)
          active = { baseline: baseline, baseY: grid.baseY, sim: sim, contextRows: contextRows }
          lastConfirmedAnchor = null
        } else if (!active || !matchesPendingBaseline(grid, active, ctx())) {
          return invalidateConfidence()
        }
        var inputSeq =
          typeof event.inputSeq === 'number' &&
          Number.isFinite(event.inputSeq) &&
          event.inputSeq > 0
            ? event.inputSeq
            : null
        var op = {
          epoch: predictionEpoch,
          inputSeq: inputSeq,
          createdAt: event.now,
          kind: classified.kind === 'printable' ? 'insert' : classified.kind,
          char: classified.kind === 'printable' ? classified.char : '',
          ackedAt: null
        }
        if (!applyRowOp(active.sim, op, active.baseline.cols)) {
          return invalidateConfidence()
        }
        pendingOps.push(op)
        recomputeOverlay()
        return overlay
      },
      handleInputAck: function (appliedSeq, now) {
        if (
          pendingOps.length === 0 ||
          !Number.isFinite(appliedSeq) ||
          appliedSeq <= 0 ||
          !Number.isFinite(now)
        ) {
          return overlay
        }
        for (var i = 0; i < pendingOps.length; i += 1) {
          var op = pendingOps[i]
          if (op.ackedAt === null && op.inputSeq !== null && op.inputSeq <= appliedSeq) {
            op.ackedAt = now
          }
        }
        return expireStale(now)
      },
      reconcileOutput: function (grid, now) {
        if (pendingOps.length === 0 || mode === 'off' || !Number.isFinite(now)) {
          return overlay
        }
        if (!grid || grid.bufferType === 'alternate') {
          return invalidateConfidence()
        }
        var deadline = getNextDeadlineAt()
        if (!active || (deadline !== null && now >= deadline)) {
          return invalidateConfidence()
        }
        var target = resolveReconcileTarget(grid, active)
        if (!target) {
          return invalidateConfidence()
        }
        if (
          target.sameAbsoluteRow &&
          isLiveRowUnchangedFromBaseline(
            active.baseline,
            active.sim,
            target.liveLine,
            grid.cursorX
          ) &&
          (!ctx() || matchesContextRows(grid, ctx()))
        ) {
          return expireStale(now, grid)
        }
        viewportPinned = grid.viewportY === grid.baseY
        var matched = findFirstMatchingOpPrefix(
          active.baseline,
          pendingOps,
          target.liveLine,
          grid.cursorX
        )
        if (matched > 0) {
          commitConfirmedPrefix(matched, grid, now)
          return overlay
        }
        return invalidateConfidence()
      },
      expireStale: expireStale,
      reset: function () {
        return invalidateConfidence()
      }
    }
  }

  // Cursor style resolution & overlay renderer matching upstream 7385af76d
  function resolveOpaqueBg(raw) {
    if (typeof raw === 'string' && raw.trim().length > 0 && raw !== 'transparent') {
      return raw
    }
    return '#1a1b26'
  }

  function resolveCursorStyle(term) {
    if (term.modes && term.modes.showCursor === false) {
      return 'block'
    }
    var core = term._core
    var focused =
      core && core._coreBrowserService && typeof core._coreBrowserService.isFocused === 'boolean'
        ? core._coreBrowserService.isFocused
        : !(term.textarea && term.textarea.readOnly)
    var opts = term.options || {}
    if (!focused) {
      return opts.cursorInactiveStyle || 'outline'
    }
    var decStyle =
      core && core.coreService && core.coreService.decPrivateModes
        ? core.coreService.decPrivateModes.cursorStyle
        : undefined
    return decStyle || opts.cursorStyle || 'block'
  }

  function resolveBarCursorWidth(term) {
    var raw = term.options && term.options.cursorWidth
    return typeof raw === 'number' && Number.isFinite(raw) ? Math.max(1, Math.floor(raw)) : 1
  }

  function measureCellSize(term) {
    var dims =
      term._core &&
      term._core._renderService &&
      term._core._renderService.dimensions &&
      term._core._renderService.dimensions.css &&
      term._core._renderService.dimensions.css.cell
    if (dims && dims.width > 0 && dims.height > 0) {
      return { width: dims.width, height: dims.height }
    }
    var screen = term.element && term.element.querySelector('.xterm-screen')
    if (screen && term.cols > 0 && term.rows > 0) {
      var rect = screen.getBoundingClientRect()
      if (rect.width > 0 && rect.height > 0) {
        return { width: rect.width / term.cols, height: rect.height / term.rows }
      }
    }
    return null
  }

  function readCursorCell(term, state, predRow, predCol, reusableCell, needsChar) {
    for (var i = state.cells.length - 1; i >= 0; i -= 1) {
      var cell = state.cells[i]
      if (cell.row === predRow && cell.col === predCol) {
        var dotted = needsChar && cell.kind === 'char' && state.style === 'underline'
        return {
          drawCol: predCol,
          width: 1,
          char: needsChar ? (cell.kind === 'erase' ? ' ' : cell.char) : '',
          bold: false,
          italic: false,
          decoration: dotted ? 'underline' : '',
          decorationStyle: dotted ? 'dotted' : ''
        }
      }
    }
    var buf = term.buffer && term.buffer.active
    var blank = {
      drawCol: predCol,
      width: 1,
      char: needsChar ? ' ' : '',
      bold: false,
      italic: false,
      decoration: '',
      decorationStyle: ''
    }
    if (!buf) {
      return blank
    }
    var liveRow = buf.cursorY
    var liveCol = buf.cursorX || 0
    var line = buf.getLine(buf.baseY + predRow)
    var drawCol = predCol
    var c =
      line && typeof line.getCell === 'function' ? line.getCell(drawCol, reusableCell) : undefined
    var isSuppressed = function (candidate, col) {
      if (!candidate || predRow !== liveRow || col < liveCol) {
        return false
      }
      if (!(typeof candidate.isDim === 'function' && candidate.isDim())) {
        return false
      }
      var ch = (typeof candidate.getChars === 'function' && candidate.getChars()) || ' '
      return !isBoxDrawingOrBorderChar(ch)
    }
    if (isSuppressed(c, drawCol)) {
      return blank
    }
    if (c && typeof c.getWidth === 'function' && c.getWidth() === 0 && drawCol > 0) {
      var leadCol = drawCol - 1
      for (var j = 0; j < state.cells.length; j += 1) {
        if (state.cells[j].row === predRow && state.cells[j].col === leadCol) {
          return blank
        }
      }
      var leadCell =
        line && typeof line.getCell === 'function' ? line.getCell(leadCol, reusableCell) : undefined
      if (isSuppressed(leadCell, leadCol)) {
        return blank
      }
      drawCol = leadCol
      c = leadCell
    }
    var decs = ''
    if (needsChar && c) {
      if (typeof c.isUnderline === 'function' && c.isUnderline()) {
        decs += ' underline'
      }
      if (typeof c.isStrikethrough === 'function' && c.isStrikethrough()) {
        decs += ' line-through'
      }
      if (typeof c.isOverline === 'function' && c.isOverline()) {
        decs += ' overline'
      }
      decs = decs.trim()
    }
    var extStyle =
      needsChar && c && c.extended && typeof c.extended.underlineStyle === 'number'
        ? UNDERLINE_STYLES[c.extended.underlineStyle] || ''
        : ''
    return {
      drawCol: drawCol,
      width: Math.max(1, (c && typeof c.getWidth === 'function' ? c.getWidth() : 1) || 1),
      char: needsChar
        ? c && typeof c.isInvisible === 'function' && c.isInvisible()
          ? ' '
          : (c && typeof c.getChars === 'function' && c.getChars()) || ' '
        : '',
      bold: Boolean(needsChar && c && typeof c.isBold === 'function' && c.isBold()),
      italic: Boolean(needsChar && c && typeof c.isItalic === 'function' && c.isItalic()),
      decoration: decs,
      decorationStyle: extStyle
    }
  }

  function createPredictiveEchoOverlay(term) {
    var layer = null
    var cursorEl = null
    var cursorMaskEl = null
    var cellPool = []
    var activeCount = 0
    var visible = false
    var disposed = false
    var lastKey = ''
    var reusableCell

    function ensureLayer() {
      if (layer && layer.isConnected) {
        return layer
      }
      var screen = term.element && term.element.querySelector('.xterm-screen')
      if (!screen) {
        return null
      }
      if (!layer) {
        layer = document.createElement('div')
        layer.setAttribute('data-orca-predictive-echo', '1')
        layer.style.cssText =
          'position:absolute;top:0;left:0;right:0;bottom:0;pointer-events:none;overflow:hidden;z-index:12;display:none;'
        cursorMaskEl = document.createElement('span')
        cursorMaskEl.style.cssText =
          'position:absolute;top:0;left:0;display:none;box-sizing:border-box;white-space:pre;overflow:hidden;pointer-events:none;'
        cursorEl = document.createElement('span')
        cursorEl.style.cssText =
          'position:absolute;top:0;left:0;display:none;box-sizing:border-box;white-space:pre;overflow:hidden;pointer-events:none;'
        layer.appendChild(cursorMaskEl)
        layer.appendChild(cursorEl)
      }
      screen.appendChild(layer)
      return layer
    }

    function hide() {
      if (!visible) {
        return
      }
      visible = false
      lastKey = ''
      if (layer) {
        layer.style.display = 'none'
      }
    }

    function paintCursor(el, cfg) {
      if (cfg.style === 'none') {
        el.style.display = 'none'
        return
      }
      el.style.display = 'block'
      el.style.transform = `translate3d(${cfg.cell.drawCol * cfg.cellW}px,${cfg.row * cfg.cellH}px,0)`
      el.style.height = `${cfg.cellH}px`
      el.style.lineHeight = `${cfg.cellH}px`
      el.style.textDecoration = ''
      el.style.textDecorationStyle = ''
      el.style.fontWeight = ''
      el.style.fontStyle = ''
      el.style.boxShadow = ''
      el.style.border = ''

      if (cfg.style === 'bar') {
        el.textContent = ''
        el.style.width = `${cfg.barWidth}px`
        el.style.backgroundColor = cfg.cursorColor
        el.style.color = 'transparent'
        return
      }
      var spanW = cfg.cell.width * cfg.cellW
      el.style.width = `${spanW}px`
      if (cfg.style === 'underline') {
        el.textContent = ''
        el.style.backgroundColor = 'transparent'
        el.style.color = 'transparent'
        el.style.boxShadow = `inset 0 -2px 0 ${cfg.cursorColor}`
        return
      }
      if (cfg.style === 'outline') {
        el.textContent = ''
        el.style.backgroundColor = 'transparent'
        el.style.color = 'transparent'
        el.style.boxShadow = `inset 0 0 0 1px ${cfg.cursorColor}`
        return
      }
      // block cursor
      el.style.backgroundColor = cfg.cursorColor
      el.style.color = cfg.cursorAccent
      el.style.fontWeight = cfg.cell.bold ? String(cfg.fontWeightBold || 'bold') : ''
      el.style.fontStyle = cfg.cell.italic ? 'italic' : ''
      el.style.textDecoration = cfg.cell.decoration || ''
      el.style.textDecorationStyle = cfg.cell.decorationStyle || ''
      el.textContent = cfg.cell.char || ' '
    }

    return {
      render: function (state) {
        if (disposed) {
          return
        }
        if (!state || !state.visible) {
          hide()
          return
        }
        var root = ensureLayer()
        var cellSize = measureCellSize(term)
        if (!root || !cellSize) {
          hide()
          return
        }
        var buf = term.buffer && term.buffer.active
        if (!buf) {
          hide()
          return
        }
        var opts = term.options || {}
        var liveColors = term._core && term._core._themeService && term._core._themeService.colors
        var fg =
          (liveColors && liveColors.foreground && liveColors.foreground.css) ||
          (opts.theme && opts.theme.foreground) ||
          '#ffffff'
        var bg = resolveOpaqueBg(
          (liveColors && liveColors.background && liveColors.background.css) ||
            (opts.theme && opts.theme.background)
        )
        var inverseCaret = Boolean(term.modes && term.modes.showCursor === false)
        var cursorColor = inverseCaret
          ? fg
          : (liveColors && liveColors.cursor && liveColors.cursor.css) ||
            (opts.theme && opts.theme.cursor) ||
            fg
        var cursorAccent = inverseCaret
          ? bg
          : (liveColors && liveColors.cursorAccent && liveColors.cursorAccent.css) ||
            (opts.theme && opts.theme.cursorAccent) ||
            bg
        var cursorStyle = resolveCursorStyle(term)
        var barWidth = cursorStyle === 'bar' ? resolveBarCursorWidth(term) : 0
        var liveRow = buf.cursorY
        var liveCol = buf.cursorX || 0
        var predCol = Math.min(Math.max(0, state.cursorCol), Math.max(0, term.cols - 1))
        var predRow = Math.min(Math.max(0, state.cursorRow), Math.max(0, term.rows - 1))

        var showMask =
          liveRow >= 0 &&
          liveRow < term.rows &&
          liveCol >= 0 &&
          liveCol < term.cols &&
          (liveRow !== predRow || liveCol !== predCol)
        if (showMask) {
          for (var m = 0; m < state.cells.length; m += 1) {
            if (state.cells[m].row === liveRow && state.cells[m].col === liveCol) {
              showMask = false
              break
            }
          }
        }
        reusableCell =
          reusableCell || (typeof buf.getNullCell === 'function' ? buf.getNullCell() : undefined)
        var maskChars = ' '
        var maskWidth = 1
        if (showMask) {
          var liveLine = buf.getLine(buf.baseY + liveRow)
          var mc =
            liveLine && typeof liveLine.getCell === 'function'
              ? liveLine.getCell(liveCol, reusableCell)
              : undefined
          if (mc) {
            maskChars = (typeof mc.getChars === 'function' && mc.getChars()) || ' '
            maskWidth = Math.max(1, (typeof mc.getWidth === 'function' ? mc.getWidth() : 1) || 1)
          }
        }

        var needsCursorCell =
          cursorStyle === 'block' || cursorStyle === 'underline' || cursorStyle === 'outline'
        var isBlock = cursorStyle === 'block'
        var cursorCell = needsCursorCell
          ? readCursorCell(term, state, predRow, predCol, reusableCell, isBlock)
          : {
              drawCol: predCol,
              width: 1,
              char: '',
              bold: false,
              italic: false,
              decoration: '',
              decorationStyle: ''
            }

        var maskPart = showMask ? `${liveCol}:${maskChars}:${maskWidth}` : ''
        var key = `${state.revision}|${liveRow}|${liveCol}|${buf.baseY}|${fg}|${bg}|${cursorStyle}:${barWidth}:${cursorColor}:${cursorAccent}:${cursorCell.drawCol}:${cursorCell.width}:${cursorCell.char}|${maskPart}`
        if (visible && key === lastKey) {
          return
        }
        lastKey = key

        var cellW = cellSize.width
        var cellH = cellSize.height
        root.style.fontFamily = opts.fontFamily || 'monospace'
        root.style.fontSize = `${opts.fontSize || 13}px`
        root.style.fontWeight = String(opts.fontWeight || 'normal')
        root.style.lineHeight = `${cellH}px`

        // Render live cursor mask
        if (cursorMaskEl) {
          if (showMask) {
            cursorMaskEl.style.display = 'block'
            cursorMaskEl.style.width = `${maskWidth * cellW}px`
            cursorMaskEl.style.height = `${cellH}px`
            cursorMaskEl.style.lineHeight = `${cellH}px`
            cursorMaskEl.style.backgroundColor = bg
            cursorMaskEl.style.color = fg
            cursorMaskEl.style.transform = `translate3d(${liveCol * cellW}px,${liveRow * cellH}px,0)`
            cursorMaskEl.textContent = maskChars
          } else {
            cursorMaskEl.style.display = 'none'
          }
        }

        // Render predicted cells
        var count = state.cells.length
        for (var idx = 0; idx < count; idx += 1) {
          var pc = state.cells[idx]
          var span = cellPool[idx]
          if (!span) {
            span = document.createElement('span')
            span.style.cssText =
              'position:absolute;top:0;left:0;box-sizing:border-box;white-space:pre;overflow:hidden;pointer-events:none;'
            root.insertBefore(span, cursorEl)
            cellPool.push(span)
          }
          span.style.display = 'block'
          span.style.width = `${cellW}px`
          span.style.height = `${cellH}px`
          span.style.lineHeight = `${cellH}px`
          span.style.backgroundColor = bg
          span.style.color = fg
          span.style.opacity = pc.kind === 'char' && state.style === 'dim' ? '0.65' : '1'
          if (pc.kind === 'char' && state.style === 'underline') {
            span.style.textDecoration = 'underline'
            span.style.textDecorationStyle = 'dotted'
          } else {
            span.style.textDecoration = ''
            span.style.textDecorationStyle = ''
          }
          span.style.transform = `translate3d(${pc.col * cellW}px,${pc.row * cellH}px,0)`
          span.textContent = pc.kind === 'erase' ? ' ' : pc.char
        }
        for (var hideIdx = count; hideIdx < activeCount; hideIdx += 1) {
          cellPool[hideIdx].style.display = 'none'
        }
        activeCount = count

        // Render predicted cursor
        if (cursorEl) {
          paintCursor(cursorEl, {
            style: cursorStyle,
            barWidth: barWidth,
            cellW: cellW,
            cellH: cellH,
            row: predRow,
            cell: cursorCell,
            fontWeightBold: opts.fontWeightBold || 'bold',
            cursorColor: cursorColor,
            cursorAccent: cursorAccent
          })
        }

        if (!visible) {
          root.style.display = 'block'
          visible = true
        }
      },
      hide: hide,
      dispose: function () {
        disposed = true
        visible = false
        lastKey = ''
        activeCount = 0
        cellPool.length = 0
        cursorEl = null
        cursorMaskEl = null
        reusableCell = undefined
        if (layer && layer.parentNode) {
          layer.parentNode.removeChild(layer)
        }
        layer = null
      }
    }
  }

  // Runtime binding between xterm instance, engine, timers, and host messages
  var currentMode = 'off'
  var currentStyle = 'underline'
  var initReplaying = false
  var runtime = null

  function clearTimer(rt) {
    if (rt && rt.expiryTimer !== null) {
      clearTimeout(rt.expiryTimer)
      rt.expiryTimer = null
      rt.armedDeadlineAt = null
    }
  }

  function armExpiryTimer(rt) {
    var deadline = rt.engine.getNextDeadlineAt()
    if (deadline === null) {
      clearTimer(rt)
      return
    }
    if (rt.armedDeadlineAt === deadline && rt.expiryTimer !== null) {
      return
    }
    clearTimer(rt)
    rt.armedDeadlineAt = deadline
    var delay = Math.max(0, Math.ceil(deadline - nowMs()))
    rt.expiryTimer = setTimeout(function () {
      rt.expiryTimer = null
      rt.armedDeadlineAt = null
      if (runtime !== rt) {
        return
      }
      applyOverlay(rt, rt.engine.expireStale(nowMs(), rt.snapshot))
    }, delay)
  }

  function applyOverlay(rt, state) {
    if (state && state.visible) {
      if (!rt.overlay) {
        rt.overlay = createPredictiveEchoOverlay(rt.term)
      }
      rt.overlay.render(state)
    } else if (rt.overlay) {
      rt.overlay.render(state)
      rt.overlay.hide()
    }
    armExpiryTimer(rt)
  }

  function resetRuntime() {
    if (!runtime) {
      return
    }
    clearTimer(runtime)
    var next = runtime.engine.reset()
    if (runtime.overlay) {
      runtime.overlay.render(next)
      runtime.overlay.hide()
    }
  }

  function detachRuntime() {
    if (!runtime) {
      return
    }
    clearTimer(runtime)
    for (var i = 0; i < runtime.disposables.length; i += 1) {
      try {
        runtime.disposables[i].dispose()
      } catch {
        // Ignore disposable cleanup errors during detach.
      }
    }
    if (runtime.overlay) {
      runtime.overlay.dispose()
    }
    runtime = null
  }

  function attachTerm(term) {
    if (!term || (runtime && runtime.term === term)) {
      return
    }
    detachRuntime()
    var snapshot = createGridSnapshot(term)
    var engine = createPredictiveEchoEngine(currentMode, currentStyle)
    var disposables = []
    var rt = {
      term: term,
      snapshot: snapshot,
      engine: engine,
      overlay: null,
      expiryTimer: null,
      armedDeadlineAt: null,
      disposables: disposables
    }
    runtime = rt

    if (typeof term.onWriteParsed === 'function') {
      disposables.push(
        term.onWriteParsed(function () {
          if (runtime !== rt) {
            return
          }
          if (initReplaying) {
            initReplaying = false
            resetRuntime()
            return
          }
          if (rt.engine.hasPendingPredictions()) {
            applyOverlay(rt, rt.engine.reconcileOutput(rt.snapshot, nowMs()))
          }
        })
      )
    }
    if (typeof term.onScroll === 'function') {
      disposables.push(
        term.onScroll(function () {
          if (runtime !== rt) {
            return
          }
          if (rt.engine.hasPendingPredictions()) {
            applyOverlay(rt, rt.engine.expireStale(nowMs(), rt.snapshot))
          }
        })
      )
    }
    if (typeof term.onResize === 'function') {
      disposables.push(
        term.onResize(function () {
          if (runtime === rt) {
            resetRuntime()
          }
        })
      )
    }
    if (typeof term.onRender === 'function') {
      disposables.push(
        term.onRender(function () {
          if (runtime !== rt) {
            return
          }
          var state = rt.engine.getOverlayState()
          if (state.visible && rt.overlay) {
            rt.overlay.render(state)
          }
        })
      )
    }
  }

  // Hook Terminal.prototype so we capture both prepared and newly-created xterm instances
  function installTerminalPrototypeHooks() {
    var TermCtor = window.Terminal
    if (!TermCtor || !TermCtor.prototype || TermCtor.prototype.__orcaPredictiveEchoHooked) {
      return
    }
    TermCtor.prototype.__orcaPredictiveEchoHooked = true

    var origOpen = TermCtor.prototype.open
    if (typeof origOpen === 'function') {
      TermCtor.prototype.open = function () {
        var res = origOpen.apply(this, arguments)
        attachTerm(this)
        return res
      }
    }

    var origWrite = TermCtor.prototype.write
    if (typeof origWrite === 'function') {
      TermCtor.prototype.write = function () {
        if (!runtime || (this.element && this.element.isConnected && runtime.term !== this)) {
          attachTerm(this)
        }
        return origWrite.apply(this, arguments)
      }
    }

    var origResize = TermCtor.prototype.resize
    if (typeof origResize === 'function') {
      TermCtor.prototype.resize = function () {
        if (!runtime || (this.element && this.element.isConnected && runtime.term !== this)) {
          attachTerm(this)
        }
        if (runtime && runtime.term === this) {
          resetRuntime()
        }
        return origResize.apply(this, arguments)
      }
    }

    var origReset = TermCtor.prototype.reset
    if (typeof origReset === 'function') {
      TermCtor.prototype.reset = function () {
        if (runtime && runtime.term === this) {
          resetRuntime()
        }
        return origReset.apply(this, arguments)
      }
    }

    var origClear = TermCtor.prototype.clear
    if (typeof origClear === 'function') {
      TermCtor.prototype.clear = function () {
        if (runtime && runtime.term === this) {
          resetRuntime()
        }
        return origClear.apply(this, arguments)
      }
    }
  }

  function handleMessage(msg) {
    if (!msg || typeof msg !== 'object') {
      return
    }
    var type = msg.type
    if (type === 'set-predictive-echo') {
      var nextMode = parseMode(msg.mode)
      var nextStyle = parseStyle(msg.style)
      if (nextMode) {
        currentMode = nextMode
      }
      if (nextStyle) {
        currentStyle = nextStyle
      }
      if (runtime) {
        applyOverlay(runtime, runtime.engine.setSettings(currentMode, currentStyle))
      }
      return
    }
    if (type === 'predictive-input') {
      if (initReplaying || currentMode === 'off' || !runtime || typeof msg.data !== 'string') {
        return
      }
      applyOverlay(
        runtime,
        runtime.engine.handleInput(
          {
            data: msg.data,
            now: nowMs(),
            inputSeq: typeof msg.seq === 'number' ? msg.seq : undefined
          },
          runtime.snapshot
        )
      )
      return
    }
    if (type === 'predictive-ack') {
      if (!runtime || typeof msg.seq !== 'number') {
        return
      }
      applyOverlay(runtime, runtime.engine.handleInputAck(msg.seq, nowMs()))
      return
    }
    if (type === 'predictive-reset') {
      resetRuntime()
      return
    }
    if (type === 'init') {
      initReplaying = Boolean(msg.initialData)
      resetRuntime()
      return
    }
    if (
      type === 'resize' ||
      type === 'reflow' ||
      type === 'clear' ||
      type === 'set-theme' ||
      type === 'set-font-scale' ||
      type === 'set-font-style' ||
      type === 'do-select-all'
    ) {
      if (type === 'clear') {
        initReplaying = false
      }
      resetRuntime()
      return
    }
    if (type === 'set-interaction-active' && msg.active === false) {
      resetRuntime()
    }
  }

  installTerminalPrototypeHooks()

  window.addEventListener('message', function (event) {
    var raw = event && event.data
    if (typeof raw === 'string') {
      try {
        handleMessage(JSON.parse(raw))
      } catch {
        // Ignore malformed bridge messages.
      }
    } else if (raw && typeof raw === 'object') {
      handleMessage(raw)
    }
  })

  window.addEventListener('blur', function () {
    resetRuntime()
  })

  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', function () {
      if (document.hidden) {
        resetRuntime()
      }
    })
  }

  window.__orcaHarmonyPredictiveEcho = {
    version: 1,
    handleMessage: handleMessage,
    reset: resetRuntime
  }
})()
