import { util } from '@kit.ArkTS';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { appLog } from '../platform/diagnostic-log-service';
import { sha256, utf8 } from '../security/byte-codec';

const base64Helper = new util.Base64Helper();

export function avatarCacheKey(botId: string, version: string): string {
  return `${botId}:${version}`;
}

function hashAvatarKeyHex(key: string): string {
  const digest = sha256(utf8(key));
  let hex = '';
  for (let i = 0; i < digest.length; i++) {
    hex += digest[i].toString(16).padStart(2, '0');
  }
  return hex;
}

@ObservedV2
export class BotAvatarRegistry {
  @Trace uriByKey: Map<string, string> = new Map();
  private avatarDir: string = '';

  init(cacheDir: string): void {
    const trimmed = cacheDir.trim();
    if (!trimmed) {
      return;
    }
    this.avatarDir = `${trimmed}/bot-avatars`;
    try {
      if (!fileIo.accessSync(this.avatarDir)) {
        fileIo.mkdirSync(this.avatarDir, true);
      }
    } catch (err) {
      appLog.warn('OrcaAvatar', `init mkdir failed err=${(err as Error).message}`);
      this.avatarDir = '';
    }
  }

  private filePathFor(botId: string, version: string): string {
    if (!this.avatarDir) {
      return '';
    }
    return `${this.avatarDir}/${hashAvatarKeyHex(avatarCacheKey(botId, version))}.png`;
  }

  getCachedUri(botId: string, version: string): string {
    if (!botId || !version) {
      return '';
    }
    const key = avatarCacheKey(botId, version);
    const existing = this.uriByKey.get(key);
    if (existing) {
      return existing;
    }
    const path = this.filePathFor(botId, version);
    if (!path) {
      return '';
    }
    try {
      if (fileIo.accessSync(path)) {
        const uri = fileUri.getUriFromPath(path);
        this.uriByKey.set(key, uri);
        return uri;
      }
    } catch {
      // Ignore probe error and treat as cache miss
    }
    return '';
  }

  saveBase64Png(botId: string, version: string, rawPng: string): string {
    const trimmed = rawPng.trim();
    if (!trimmed) {
      return '';
    }
    const commaIdx = trimmed.startsWith('data:image/') ? trimmed.indexOf(',') : -1;
    const payload = (commaIdx >= 0 ? trimmed.slice(commaIdx + 1) : trimmed).replace(/\s+/g, '');
    if (!payload) {
      return '';
    }

    const key = avatarCacheKey(botId, version);
    const path = this.filePathFor(botId, version);
    if (path) {
      let file: fileIo.File | null = null;
      try {
        const bytes = base64Helper.decodeSync(payload);
        if (bytes.byteLength > 0) {
          file = fileIo.openSync(
            path,
            fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC
          );
          fileIo.writeSync(file.fd, bytes.buffer);
          fileIo.closeSync(file);
          file = null;
          const uri = fileUri.getUriFromPath(path);
          this.uriByKey.set(key, uri);
          appLog.info('OrcaAvatar', `saved avatar file bot=${botId} bytes=${bytes.byteLength}`);
          return uri;
        }
      } catch (err) {
        if (file !== null) {
          try {
            fileIo.closeSync(file);
          } catch {
            // Ignore close failure
          }
        }
        appLog.warn('OrcaAvatar', `save avatar file failed bot=${botId} err=${(err as Error).message}`);
      }
    }

    const fallbackUri = trimmed.startsWith('data:image/')
      ? trimmed
      : `data:image/png;base64,${payload}`;
    this.uriByKey.set(key, fallbackUri);
    return fallbackUri;
  }
}

export const botAvatarRegistry = new BotAvatarRegistry();
