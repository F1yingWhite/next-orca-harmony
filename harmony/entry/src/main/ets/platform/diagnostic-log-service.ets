import { common, errorManager } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { redactConnectionLogText } from '../mobile/orca-mobile';
import {
  APP_BUNDLE_NAME,
  APP_VERSION,
  APP_VERSION_CODE,
  BUILD_MODE_NAME,
  HARMONY_API_VERSION,
  MOBILE_PROTOCOL,
  ORCA_BASELINE
} from '../protocol/build-info';

const LOG_DOMAIN = 0x0001;
const LOG_DIR_NAME = 'logs';
const CURRENT_LOG_FILE = 'podpilot-current.log';
const PREV_LOG_FILE = 'podpilot-prev.log';
const FAULT_LOG_FILE = 'faults.jsonl';
const MAX_RING_LINES = 400;
const MAX_LOG_FILE_BYTES = 256 * 1024;
const MAX_FAULTS = 20;
const FLUSH_DEBOUNCE_MS = 350;
const WATCHER_NAME = 'podpilot_fault_watcher';

export type LogLevel = 'D' | 'I' | 'W' | 'E';

export type DiagnosticLogFilter = 'all' | 'warn' | 'fault';

export interface DiagnosticLogStats {
  logLineCount: number;
  faultCount: number;
  approxBytes: number;
}

export interface DiagnosticFeedbackContext {
  category?: string;
  note?: string;
}

export interface DiagnosticExportResult {
  ok: boolean;
  filePath: string;
  fileUri: string;
  message: string;
}

interface FaultEntry {
  ts: string;
  kind: string;
  name: string;
  detail: string;
}

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

function pad3(value: number): string {
  if (value < 10) {
    return `00${value}`;
  }
  if (value < 100) {
    return `0${value}`;
  }
  return `${value}`;
}

function formatTimestamp(ms: number): string {
  const d = new Date(ms);
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ` +
    `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}.${pad3(d.getMilliseconds())}`;
}

function formatFileTimestamp(ms: number): string {
  const d = new Date(ms);
  return `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}-` +
    `${pad2(d.getHours())}${pad2(d.getMinutes())}${pad2(d.getSeconds())}`;
}

function encodeUtf8(text: string): ArrayBuffer {
  const bytes: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code = text.charCodeAt(i);
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const next = text.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        const cp = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        bytes.push(
          0xf0 | (cp >> 18),
          0x80 | ((cp >> 12) & 0x3f),
          0x80 | ((cp >> 6) & 0x3f),
          0x80 | (cp & 0x3f)
        );
        i++;
      }
    } else {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
  }
  return new Uint8Array(bytes).buffer;
}

function decodeUtf8(buffer: ArrayBuffer): string {
  const bytes = new Uint8Array(buffer);
  let out = '';
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i];
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
      i += 1;
    } else if ((b0 & 0xe0) === 0xc0 && i + 1 < bytes.length) {
      out += String.fromCharCode(((b0 & 0x1f) << 6) | (bytes[i + 1] & 0x3f));
      i += 2;
    } else if ((b0 & 0xf0) === 0xe0 && i + 2 < bytes.length) {
      out += String.fromCharCode(((b0 & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f));
      i += 3;
    } else if ((b0 & 0xf8) === 0xf0 && i + 3 < bytes.length) {
      const cp = ((b0 & 0x07) << 18) |
        ((bytes[i + 1] & 0x3f) << 12) |
        ((bytes[i + 2] & 0x3f) << 6) |
        (bytes[i + 3] & 0x3f);
      const offset = cp - 0x10000;
      out += String.fromCharCode(0xd800 + (offset >> 10), 0xdc00 + (offset & 0x3ff));
      i += 4;
    } else {
      i += 1;
    }
  }
  return out;
}

function readTextFileSync(path: string): string {
  let file: fileIo.File | null = null;
  try {
    if (!fileIo.accessSync(path)) {
      return '';
    }
    file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    const stat = fileIo.statSync(file.fd);
    if (stat.size <= 0) {
      return '';
    }
    const maxRead = Math.min(stat.size, MAX_LOG_FILE_BYTES);
    const buf = new ArrayBuffer(maxRead);
    const offset = stat.size > maxRead ? stat.size - maxRead : 0;
    const readLen = fileIo.readSync(file.fd, buf, { offset });
    return decodeUtf8(buf.slice(0, readLen));
  } catch {
    return '';
  } finally {
    if (file !== null) {
      try {
        fileIo.closeSync(file);
      } catch {
        // Ignore close failure
      }
    }
  }
}

function writeTextFileSync(path: string, content: string): boolean {
  let file: fileIo.File | null = null;
  try {
    file = fileIo.openSync(
      path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC
    );
    const encoded = encodeUtf8(content);
    fileIo.writeSync(file.fd, encoded);
    return true;
  } catch {
    return false;
  } finally {
    if (file !== null) {
      try {
        fileIo.closeSync(file);
      } catch {
        // Ignore close failure
      }
    }
  }
}

function safeParamString(params: Record<string, Object>, key: string): string {
  const value = params[key];
  if (typeof value === 'string') {
    return value;
  }
  if (typeof value === 'number' || typeof value === 'boolean') {
    return String(value);
  }
  if (value !== undefined && value !== null) {
    try {
      return JSON.stringify(value);
    } catch {
      return '';
    }
  }
  return '';
}

function truncateText(text: string, maxLen: number): string {
  if (text.length <= maxLen) {
    return text;
  }
  return `${text.slice(0, maxLen)}...`;
}

export class DiagnosticLogService {
  private context: common.UIAbilityContext | null = null;
  private logDirPath: string = '';
  private initialized: boolean = false;
  private enabled: boolean = false;
  private errorObserverId: number = -1;
  private rejectionObserverRegistered: boolean = false;
  private watcherRegistered: boolean = false;
  private ringLines: string[] = [];
  private pendingFileLines: string[] = [];
  private faults: FaultEntry[] = [];
  private flushTimer: number = -1;
  private readonly rejectionHandler = (reason: Error): void => {
    const rawMsg = reason instanceof Error
      ? `${reason.name}: ${reason.message}${reason.stack ? ` | ${reason.stack}` : ''}`
      : String(reason);
    const clean = redactConnectionLogText(truncateText(rawMsg || 'UnhandledRejection', 1200));
    this.emitHilog('E', 'OrcaFault', `UnhandledRejection: ${clean}`);
    this.recordFault('UnhandledRejection', 'Promise', clean);
  };

  init(context: common.UIAbilityContext | null | undefined): void {
    if (!context) {
      return;
    }
    this.context = context;
    const filesDir = context.filesDir;
    this.logDirPath = filesDir ? `${filesDir}/${LOG_DIR_NAME}` : '';
    if (!this.enabled) {
      return;
    }
    this.startCollection();
  }

  private startCollection(): void {
    if (this.initialized || !this.context || !this.enabled) {
      return;
    }
    this.initialized = true;
    this.ensureLogDir();
    this.loadPersistedState();
    this.registerErrorManager();
    this.registerAppEventWatcher();
  }

  private unregisterObservers(): void {
    if (this.errorObserverId !== -1) {
      try {
        void errorManager.off('error', this.errorObserverId);
      } catch {
        // Ignore unregister failure
      }
      this.errorObserverId = -1;
    }
    if (this.rejectionObserverRegistered) {
      try {
        errorManager.off('unhandledRejection', this.rejectionHandler);
      } catch {
        // Ignore unregister failure
      }
      this.rejectionObserverRegistered = false;
    }
    if (this.watcherRegistered) {
      try {
        hiAppEvent.removeWatcher({ name: WATCHER_NAME });
      } catch {
        // Ignore watcher removal failure
      }
      this.watcherRegistered = false;
    }
  }

  setEnabled(enabled: boolean): void {
    this.enabled = enabled;
    if (!enabled) {
      if (this.flushTimer !== -1) {
        clearTimeout(this.flushTimer);
        this.flushTimer = -1;
      }
      this.pendingFileLines = [];
      this.unregisterObservers();
      this.initialized = false;
      return;
    }
    if (this.context && !this.initialized) {
      this.startCollection();
    }
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  dispose(): void {
    if (this.flushTimer !== -1) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    if (!this.initialized) {
      this.pendingFileLines = [];
      this.unregisterObservers();
      this.context = null;
      return;
    }
    this.flushPendingSync();
    this.unregisterObservers();
    this.initialized = false;
    this.context = null;
  }

  log(level: LogLevel, tag: string, message: string): void {
    if (!this.initialized || !this.enabled) {
      return;
    }
    const cleanTag = tag.trim() || 'PodPilot';
    const cleanMsg = redactConnectionLogText(message).replace(/\r?\n/g, ' \\n ');
    this.emitHilog(level, cleanTag, cleanMsg);

    const line = `${formatTimestamp(Date.now())} [${level}] [${cleanTag}] ${cleanMsg}`;
    this.pushRingLine(line);
    this.pendingFileLines.push(line);
    this.scheduleFlush();
  }

  debug(tag: string, message: string): void {
    this.log('D', tag, message);
  }

  info(tag: string, message: string): void {
    this.log('I', tag, message);
  }

  warn(tag: string, message: string): void {
    this.log('W', tag, message);
  }

  error(tag: string, message: string): void {
    this.log('E', tag, message);
  }

  getStats(): DiagnosticLogStats {
    this.flushPendingSync();
    let approxBytes = 0;
    for (let i = 0; i < this.ringLines.length; i++) {
      approxBytes += this.ringLines[i].length + 1;
    }
    if (this.logDirPath) {
      const paths = [this.currentLogPath(), this.prevLogPath(), this.faultLogPath()];
      for (let i = 0; i < paths.length; i++) {
        try {
          if (fileIo.accessSync(paths[i])) {
            approxBytes += fileIo.statSync(paths[i]).size;
          }
        } catch {
          // Ignore stat failure
        }
      }
    }
    return {
      logLineCount: this.ringLines.length,
      faultCount: this.faults.length,
      approxBytes
    };
  }

  getRecentEntries(filter: DiagnosticLogFilter = 'all', limit: number = 60): string[] {
    this.flushPendingSync();
    const maxItems = Math.max(1, limit);
    if (filter === 'fault') {
      const faultLines: string[] = [];
      for (let i = 0; i < this.faults.length; i++) {
        const f = this.faults[i];
        faultLines.push(`${f.ts} [${f.kind}] ${f.name}${f.detail ? ` — ${f.detail}` : ''}`);
      }
      return faultLines.slice(Math.max(0, faultLines.length - maxItems)).reverse();
    }
    const matched: string[] = [];
    for (let i = 0; i < this.ringLines.length; i++) {
      const line = this.ringLines[i];
      if (filter === 'warn' && !line.includes(' [W] ') && !line.includes(' [E] ')) {
        continue;
      }
      matched.push(line);
    }
    return matched.slice(Math.max(0, matched.length - maxItems)).reverse();
  }

  buildCompactSummary(runtimeAndHostReport: string, feedback?: DiagnosticFeedbackContext): string {
    this.flushPendingSync();
    const lines: string[] = [
      `PodPilot ${APP_VERSION} (${APP_VERSION_CODE}) [${BUILD_MODE_NAME}]`,
      `Device: ${deviceInfo.brand} ${deviceInfo.marketName} (${deviceInfo.productModel})`,
      `OS: ${deviceInfo.osFullName} | SDK API: ${deviceInfo.sdkApiVersion}`
    ];
    const category = (feedback?.category || '').trim();
    const note = (feedback?.note || '').trim();
    if (category.length > 0 || note.length > 0) {
      lines.push('');
      lines.push('Feedback:');
      if (category.length > 0) {
        lines.push(`- Category: ${category}`);
      }
      if (note.length > 0) {
        lines.push(`- Note: ${truncateText(note.replace(/\r?\n/g, ' '), 280)}`);
      }
    }
    if (runtimeAndHostReport.trim().length > 0) {
      lines.push('');
      lines.push(redactConnectionLogText(truncateText(runtimeAndHostReport.trim(), 700)));
    }
    lines.push('');
    lines.push(`Faults: ${this.faults.length} | Buffered Logs: ${this.ringLines.length}`);
    const recentWarn = this.getRecentEntries('warn', 3);
    if (recentWarn.length > 0) {
      lines.push('Recent Warnings/Errors:');
      for (let i = 0; i < recentWarn.length; i++) {
        lines.push(`  ${truncateText(recentWarn[i], 160)}`);
      }
    }
    return truncateText(redactConnectionLogText(lines.join('\n')), 1500);
  }

  buildDiagnosticBundle(runtimeAndHostReport: string, feedback?: DiagnosticFeedbackContext): string {
    this.flushPendingSync();
    const header: string[] = [
      '=== PodPilot Diagnostic Log Bundle ===',
      `Generated At: ${formatTimestamp(Date.now())}`,
      `Logging Enabled: ${this.enabled ? 'yes' : 'no (opt-in)'}`,
      `App: ${APP_BUNDLE_NAME} ${APP_VERSION} (${APP_VERSION_CODE}) [${BUILD_MODE_NAME}]`,
      `Protocol: v${MOBILE_PROTOCOL} | Harmony API: ${HARMONY_API_VERSION} | Baseline: ${ORCA_BASELINE}`,
      `Device: ${deviceInfo.brand} ${deviceInfo.marketName} (${deviceInfo.productModel})`,
      `OS: ${deviceInfo.osFullName} | SDK API: ${deviceInfo.sdkApiVersion}`,
      ''
    ];

    const category = (feedback?.category || '').trim();
    const note = (feedback?.note || '').trim();
    if (category.length > 0 || note.length > 0) {
      header.push('--- User Feedback ---');
      if (category.length > 0) {
        header.push(`Category: ${category}`);
      }
      if (note.length > 0) {
        header.push(`Description: ${note}`);
      }
      header.push('');
    }

    if (runtimeAndHostReport.trim().length > 0) {
      header.push('--- Runtime & Paired Hosts ---');
      header.push(redactConnectionLogText(runtimeAndHostReport.trim()));
      header.push('');
    }

    header.push(`--- Captured Faults & Unhandled Exceptions (${this.faults.length}) ---`);
    if (this.faults.length === 0) {
      header.push('(none)');
    } else {
      for (let i = 0; i < this.faults.length; i++) {
        const f = this.faults[i];
        header.push(`[${i + 1}] ${f.ts} | ${f.kind} | ${f.name}`);
        if (f.detail) {
          header.push(`    ${f.detail}`);
        }
      }
    }
    header.push('');

    header.push(`--- Recent Application Logs (${this.ringLines.length} lines) ---`);
    if (this.ringLines.length === 0) {
      header.push('(empty)');
    } else {
      for (let i = 0; i < this.ringLines.length; i++) {
        header.push(this.ringLines[i]);
      }
    }
    return redactConnectionLogText(header.join('\n'));
  }

  async exportLogFile(
    runtimeAndHostReport: string,
    feedback?: DiagnosticFeedbackContext
  ): Promise<DiagnosticExportResult> {
    if (!this.context) {
      return {
        ok: false,
        filePath: '',
        fileUri: '',
        message: 'Diagnostic context not initialized'
      };
    }
    try {
      this.cleanupCachedExports();
      const content = this.buildDiagnosticBundle(runtimeAndHostReport, feedback);
      const fileName = `podpilot-diagnostics-${formatFileTimestamp(Date.now())}.log`;
      const outPath = `${this.context.cacheDir}/${fileName}`;
      const ok = writeTextFileSync(outPath, content);
      if (!ok) {
        return {
          ok: false,
          filePath: '',
          fileUri: '',
          message: 'Failed to write diagnostic log file'
        };
      }
      return {
        ok: true,
        filePath: outPath,
        fileUri: fileUri.getUriFromPath(outPath),
        message: fileName
      };
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        filePath: '',
        fileUri: '',
        message
      };
    }
  }

  async clearLogs(): Promise<void> {
    if (this.flushTimer !== -1) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    this.ringLines = [];
    this.pendingFileLines = [];
    this.faults = [];
    this.cleanupCachedExports();
    const paths = [this.currentLogPath(), this.prevLogPath(), this.faultLogPath()];
    for (let i = 0; i < paths.length; i++) {
      try {
        if (paths[i] && fileIo.accessSync(paths[i])) {
          fileIo.unlinkSync(paths[i]);
        }
      } catch {
        // Ignore cleanup failure
      }
    }
  }

  private cleanupCachedExports(): void {
    if (!this.context) {
      return;
    }
    const cacheDir = this.context.cacheDir;
    if (!cacheDir) {
      return;
    }
    try {
      const entries = fileIo.listFileSync(cacheDir);
      for (let i = 0; i < entries.length; i++) {
        const name = entries[i];
        if (name.startsWith('podpilot-diagnostics-') && name.endsWith('.log')) {
          try {
            fileIo.unlinkSync(`${cacheDir}/${name}`);
          } catch {
            // Ignore unlink error
          }
        }
      }
    } catch {
      // Ignore cache listing error
    }
  }

  private emitHilog(level: LogLevel, tag: string, msg: string): void {
    try {
      if (level === 'D') {
        hilog.debug(LOG_DOMAIN, tag, '%{public}s', msg);
      } else if (level === 'I') {
        hilog.info(LOG_DOMAIN, tag, '%{public}s', msg);
      } else if (level === 'W') {
        hilog.warn(LOG_DOMAIN, tag, '%{public}s', msg);
      } else {
        hilog.error(LOG_DOMAIN, tag, '%{public}s', msg);
      }
    } catch {
      // Ignore hilog failure in non-native environments
    }
  }

  private pushRingLine(line: string): void {
    this.ringLines.push(line);
    if (this.ringLines.length > MAX_RING_LINES) {
      this.ringLines.splice(0, this.ringLines.length - MAX_RING_LINES);
    }
  }

  private currentLogPath(): string {
    return this.logDirPath ? `${this.logDirPath}/${CURRENT_LOG_FILE}` : '';
  }

  private prevLogPath(): string {
    return this.logDirPath ? `${this.logDirPath}/${PREV_LOG_FILE}` : '';
  }

  private faultLogPath(): string {
    return this.logDirPath ? `${this.logDirPath}/${FAULT_LOG_FILE}` : '';
  }

  private ensureLogDir(): void {
    if (!this.logDirPath) {
      return;
    }
    try {
      if (!fileIo.accessSync(this.logDirPath)) {
        fileIo.mkdirSync(this.logDirPath, true);
      }
    } catch {
      // Ignore directory creation failure
    }
  }

  private loadPersistedState(): void {
    if (!this.logDirPath) {
      return;
    }
    try {
      const prevText = readTextFileSync(this.prevLogPath());
      const curText = readTextFileSync(this.currentLogPath());
      const combined = `${prevText}\n${curText}`.split('\n');
      for (let i = 0; i < combined.length; i++) {
        const line = combined[i].trim();
        if (line.length > 0) {
          this.pushRingLine(line);
        }
      }
    } catch {
      // Ignore log reload failure
    }

    try {
      const rawFaults = readTextFileSync(this.faultLogPath());
      const lines = rawFaults.split('\n');
      for (let i = 0; i < lines.length; i++) {
        const line = lines[i].trim();
        if (line.length === 0) {
          continue;
        }
        try {
          const parsed = JSON.parse(line) as FaultEntry;
          if (parsed && typeof parsed.ts === 'string' && typeof parsed.kind === 'string') {
            this.faults.push(parsed);
          }
        } catch {
          // Skip malformed fault line
        }
      }
      if (this.faults.length > MAX_FAULTS) {
        this.faults.splice(0, this.faults.length - MAX_FAULTS);
      }
    } catch {
      // Ignore fault reload failure
    }
  }

  private registerErrorManager(): void {
    if (this.errorObserverId !== -1) {
      return;
    }
    try {
      this.errorObserverId = errorManager.on('error', {
        onUnhandledException: (errorMsg: string): void => {
          const clean = redactConnectionLogText(truncateText(errorMsg || 'UnhandledException', 1200));
          this.emitHilog('E', 'OrcaFault', clean);
          this.recordFault('UnhandledException', 'ArkTS', clean);
        },
        onException: (errObject: Error): void => {
          const name = errObject.name || 'Error';
          const stackSnippet = errObject.stack ? ` | ${errObject.stack}` : '';
          const clean = redactConnectionLogText(truncateText(`${errObject.message}${stackSnippet}`, 1200));
          this.emitHilog('E', 'OrcaFault', `${name}: ${clean}`);
          this.recordFault('ArkTSException', name, clean);
        }
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.emitHilog('W', 'OrcaDiag', `errorManager registration skipped: ${msg}`);
    }
    if (!this.rejectionObserverRegistered) {
      try {
        errorManager.on('unhandledRejection', this.rejectionHandler);
        this.rejectionObserverRegistered = true;
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        this.emitHilog('W', 'OrcaDiag', `unhandledRejection registration skipped: ${msg}`);
      }
    }
  }

  private registerAppEventWatcher(): void {
    if (this.watcherRegistered) {
      return;
    }
    const onReceiveEvents = (_domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>): void => {
      for (let g = 0; g < appEventGroups.length; g++) {
        const group = appEventGroups[g];
        for (let i = 0; i < group.appEventInfos.length; i++) {
          const info = group.appEventInfos[i];
          const params = info.params as Record<string, Object>;
          const crashType = safeParamString(params, 'crash_type');
          const exception = safeParamString(params, 'exception');
          const externalLog = safeParamString(params, 'external_log');
          const rawSummary = [crashType, exception, externalLog]
            .filter((part: string) => part.length > 0)
            .join(' | ');
          const cleanDetail = redactConnectionLogText(
            truncateText(rawSummary || `event=${info.name}`, 1200)
          );
          this.emitHilog('E', 'OrcaFault', `${group.name}: ${cleanDetail}`);
          this.recordFault(group.name || info.name, crashType || info.name, cleanDetail);
        }
      }
    };
    const eventSets: string[][] = [
      [
        hiAppEvent.event.APP_CRASH,
        hiAppEvent.event.APP_FREEZE,
        hiAppEvent.event.MAIN_THREAD_JANK,
        hiAppEvent.event.APP_KILLED
      ],
      [hiAppEvent.event.APP_CRASH, hiAppEvent.event.APP_FREEZE]
    ];
    for (let idx = 0; idx < eventSets.length; idx++) {
      try {
        hiAppEvent.addWatcher({
          name: WATCHER_NAME,
          appEventFilters: [
            {
              domain: hiAppEvent.domain.OS,
              names: eventSets[idx]
            }
          ],
          onReceive: onReceiveEvents
        });
        this.watcherRegistered = true;
        return;
      } catch (err) {
        if (idx === eventSets.length - 1) {
          const msg = err instanceof Error ? err.message : String(err);
          this.emitHilog('W', 'OrcaDiag', `hiAppEvent watcher skipped: ${msg}`);
        }
      }
    }
  }

  private recordFault(kind: string, name: string, detail: string): void {
    if (!this.initialized || !this.enabled) {
      return;
    }
    const entry: FaultEntry = {
      ts: formatTimestamp(Date.now()),
      kind: redactConnectionLogText(kind),
      name: redactConnectionLogText(name),
      detail: redactConnectionLogText(detail).replace(/\r?\n/g, ' \\n ')
    };
    this.faults.push(entry);
    if (this.faults.length > MAX_FAULTS) {
      this.faults.splice(0, this.faults.length - MAX_FAULTS);
    }
    this.pushRingLine(`${entry.ts} [E] [OrcaFault] ${entry.kind}(${entry.name}): ${entry.detail}`);
    if (this.logDirPath) {
      this.ensureLogDir();
      try {
        const serialized = this.faults.map((item: FaultEntry) => JSON.stringify(item)).join('\n');
        writeTextFileSync(this.faultLogPath(), serialized.length > 0 ? `${serialized}\n` : '');
      } catch {
        // Ignore fault persistence failure
      }
    }
  }

  private scheduleFlush(): void {
    if (!this.logDirPath || this.flushTimer !== -1) {
      return;
    }
    this.flushTimer = setTimeout(() => {
      this.flushTimer = -1;
      this.flushPendingSync();
    }, FLUSH_DEBOUNCE_MS);
  }

  private flushPendingSync(): void {
    if (!this.initialized || !this.enabled || !this.logDirPath || this.pendingFileLines.length === 0) {
      return;
    }
    const chunk = `${this.pendingFileLines.join('\n')}\n`;
    this.pendingFileLines = [];
    this.ensureLogDir();
    const curPath = this.currentLogPath();
    try {
      if (fileIo.accessSync(curPath)) {
        const stat = fileIo.statSync(curPath);
        if (stat.size >= MAX_LOG_FILE_BYTES) {
          const prevPath = this.prevLogPath();
          if (fileIo.accessSync(prevPath)) {
            fileIo.unlinkSync(prevPath);
          }
          fileIo.renameSync(curPath, prevPath);
        }
      }
    } catch {
      // Ignore rotation error
    }
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        curPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.APPEND
      );
      fileIo.writeSync(file.fd, encodeUtf8(chunk));
    } catch {
      // Ignore log append error
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch {
          // Ignore close error
        }
      }
    }
  }
}

export const diagnosticLogService = new DiagnosticLogService();

export class AppLogFacade {
  debug(tag: string, message: string): void {
    diagnosticLogService.debug(tag, message);
  }

  info(tag: string, message: string): void {
    diagnosticLogService.info(tag, message);
  }

  warn(tag: string, message: string): void {
    diagnosticLogService.warn(tag, message);
  }

  error(tag: string, message: string): void {
    diagnosticLogService.error(tag, message);
  }
}

export const appLog = new AppLogFacade();
