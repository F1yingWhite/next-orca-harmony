import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { CollaborationServiceFilter } from '@kit.ServiceCollaborationKit';
import { getHarmonyLocale } from '../i18n/harmony-i18n';
import { fromUtf8 } from '../security/byte-codec';
import { PickedAttachment } from './contracts';
import { diagnosticLogService } from './diagnostic-log-service';

export class ServiceCollaborationStateCode {
  static readonly SUCCESS: number = 0;
  static readonly CANCELED_BY_PEER: number = 1001202001;
  static readonly ERROR: number = 1001202002;
  static readonly CANCELED_BY_LOCAL: number = 1001202003;
  static readonly STARTED: number = 1001202004;
  static readonly ALL_IMAGES_SENT: number = 1001202005;
  static readonly FILE_NAME: number = 1001202006;
  static readonly NOT_STARTED: number = 1001202007;
}

export type ServiceCollaborationResultKind =
  | 'attachment'
  | 'started'
  | 'completed'
  | 'cancelled'
  | 'error'
  | 'ignored';

export interface ServiceCollaborationResult {
  kind: ServiceCollaborationResultKind;
  attachment?: PickedAttachment;
  message?: string;
}

const CAPTURE_SUBDIR = 'collaboration-captures';
const MAX_CACHED_CAPTURE_FILES = 20;
const MAX_COLLABORATION_RECEIVE_COUNT = 5;

function isZhLocale(): boolean {
  return getHarmonyLocale().toLowerCase().startsWith('zh');
}

function sanitizeFileName(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) {
    return '';
  }
  const slashIdx = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
  const base = slashIdx >= 0 ? trimmed.slice(slashIdx + 1) : trimmed;
  return base.replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 80);
}

interface DetectedMediaFormat {
  ext: string;
  mimeType: string;
}

function detectImageFormat(bytes: Uint8Array): DetectedMediaFormat {
  if (bytes.byteLength >= 4) {
    // PNG: 89 50 4E 47
    if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4E && bytes[3] === 0x47) {
      return { ext: '.png', mimeType: 'image/png' };
    }
    // WEBP: RIFF....WEBP
    if (
      bytes.byteLength >= 12 &&
      bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
    ) {
      return { ext: '.webp', mimeType: 'image/webp' };
    }
    // GIF: GIF8
    if (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x38) {
      return { ext: '.gif', mimeType: 'image/gif' };
    }
  }
  return { ext: '.jpg', mimeType: 'image/jpeg' };
}

function inferMimeFromExtension(name: string, fallbackMime: string): string {
  const lower = name.toLowerCase();
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.webp')) {
    return 'image/webp';
  }
  if (lower.endsWith('.gif')) {
    return 'image/gif';
  }
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (lower.endsWith('.mp4')) {
    return 'video/mp4';
  }
  return fallbackMime;
}

export function defaultCollaborationServiceFilters(): Array<CollaborationServiceFilter> {
  return [
    CollaborationServiceFilter.TAKE_PHOTO,
    CollaborationServiceFilter.SCAN_DOCUMENT,
    CollaborationServiceFilter.IMAGE_PICKER
  ];
}

export function defaultCollaborationReceiveLimit(): number {
  return MAX_COLLABORATION_RECEIVE_COUNT;
}

export class HarmonyServiceCollaborationService {
  private context: common.UIAbilityContext | null = null;
  private pendingFileName: string = '';
  private captureSeq: number = 0;

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  /**
   * Cross-device camera / document scan capture is supported on tablet and 2-in-1 devices
   * running API 23+ that expose `SystemCapability.Collaboration.Service`.
   */
  isSupported(): boolean {
    try {
      if ((deviceInfo.sdkApiVersion ?? 0) < 23) {
        return false;
      }
      if (!canIUse('SystemCapability.Collaboration.Service')) {
        return false;
      }
      const devType = (deviceInfo.deviceType || '').toLowerCase();
      return devType === 'tablet' || devType === '2in1';
    } catch {
      return false;
    }
  }

  handleStateCallback(
    stateCode: number,
    bufferType: string,
    buffer: ArrayBuffer | null | undefined
  ): ServiceCollaborationResult {
    if (stateCode === ServiceCollaborationStateCode.STARTED) {
      this.pendingFileName = '';
      return { kind: 'started' };
    }
    if (stateCode === ServiceCollaborationStateCode.ALL_IMAGES_SENT) {
      this.pendingFileName = '';
      return { kind: 'completed' };
    }
    if (
      stateCode === ServiceCollaborationStateCode.CANCELED_BY_PEER ||
      stateCode === ServiceCollaborationStateCode.CANCELED_BY_LOCAL
    ) {
      this.pendingFileName = '';
      return { kind: 'cancelled' };
    }
    if (stateCode === ServiceCollaborationStateCode.FILE_NAME) {
      if (buffer && buffer.byteLength > 0) {
        try {
          this.pendingFileName = sanitizeFileName(fromUtf8(new Uint8Array(buffer)));
        } catch {
          this.pendingFileName = '';
        }
      }
      return { kind: 'ignored' };
    }
    if (
      stateCode === ServiceCollaborationStateCode.ERROR ||
      stateCode === ServiceCollaborationStateCode.NOT_STARTED
    ) {
      this.pendingFileName = '';
      return {
        kind: 'error',
        message: isZhLocale()
          ? '跨设备拍照或扫描失败，请确认附近设备已登录同一华为账号。'
          : 'Cross-device camera capture failed. Ensure a nearby HarmonyOS device is signed into the same account.'
      };
    }
    if (stateCode !== ServiceCollaborationStateCode.SUCCESS) {
      return { kind: 'ignored' };
    }
    if (!buffer || buffer.byteLength <= 0) {
      return { kind: 'ignored' };
    }
    return this.persistCapturedBuffer(bufferType, buffer);
  }

  private persistCapturedBuffer(bufferType: string, buffer: ArrayBuffer): ServiceCollaborationResult {
    const cacheDir = this.context?.cacheDir || '';
    if (!cacheDir) {
      return {
        kind: 'error',
        message: isZhLocale() ? '无法保存跨设备拍摄的图片。' : 'Could not save captured attachment.'
      };
    }

    const dirPath = `${cacheDir}/${CAPTURE_SUBDIR}`;
    try {
      if (!fileIo.accessSync(dirPath)) {
        fileIo.mkdirSync(dirPath);
      }
    } catch {
      try {
        fileIo.mkdirSync(dirPath);
      } catch {
        // Directory may already exist
      }
    }

    const bytes = new Uint8Array(buffer);
    const isVideo = bufferType === 'general.video';
    const detected: DetectedMediaFormat = isVideo ? { ext: '.mp4', mimeType: 'video/mp4' } : detectImageFormat(bytes);
    const hintName = this.pendingFileName;
    this.pendingFileName = '';

    this.captureSeq += 1;
    const baseName = hintName || `capture-${Date.now()}-${this.captureSeq}${detected.ext}`;
    const hasExt = baseName.includes('.');
    const finalName = hasExt ? baseName : `${baseName}${detected.ext}`;
    const mimeType = inferMimeFromExtension(finalName, detected.mimeType);
    const filePath = `${dirPath}/${Date.now()}-${this.captureSeq}-${finalName}`;

    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC
      );
      let written = 0;
      while (written < buffer.byteLength) {
        const chunk = fileIo.writeSync(file.fd, buffer, {
          offset: written,
          length: buffer.byteLength - written
        });
        if (chunk <= 0) {
          throw new Error('short write');
        }
        written += chunk;
      }
    } catch {
      diagnosticLogService.info('OrcaCollab', 'Failed to persist collaboration capture buffer');
      return {
        kind: 'error',
        message: isZhLocale() ? '保存跨设备图片失败。' : 'Failed to save cross-device capture.'
      };
    } finally {
      if (file) {
        try {
          fileIo.closeSync(file);
        } catch {
          // Ignore close error
        }
      }
    }

    this.pruneOldCaptures(dirPath);

    let uri = filePath;
    try {
      uri = fileUri.getUriFromPath(filePath);
    } catch {
      uri = filePath;
    }

    const attachment: PickedAttachment = {
      uri,
      name: finalName,
      mimeType,
      sizeBytes: buffer.byteLength,
      kind: isVideo ? 'video' : 'image'
    };
    return {
      kind: 'attachment',
      attachment
    };
  }

  private pruneOldCaptures(dirPath: string): void {
    try {
      const files = fileIo.listFileSync(dirPath);
      if (files.length <= MAX_CACHED_CAPTURE_FILES) {
        return;
      }
      files.sort();
      const removeCount = files.length - MAX_CACHED_CAPTURE_FILES;
      for (let i = 0; i < removeCount; i++) {
        try {
          fileIo.unlinkSync(`${dirPath}/${files[i]}`);
        } catch {
          // Ignore individual unlink errors
        }
      }
    } catch {
      // Ignore prune failures
    }
  }
}

export const serviceCollaborationService: HarmonyServiceCollaborationService = new HarmonyServiceCollaborationService();
