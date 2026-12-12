import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PasteboardReadResult, PasteboardService } from './contracts';

export class HarmonyPasteboardService implements PasteboardService {
  async copyText(text: string): Promise<boolean> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch {
      return false;
    }
  }

  /**
   * Reads plain text under explicit PasteButton temporary authorization; never call silently.
   */
  async readText(): Promise<string> {
    const detailed = await this.readTextDetailed();
    return detailed.text;
  }

  /**
   * Reads plain text under explicit PasteButton temporary authorization and reports denial/empty states.
   */
  async readTextDetailed(): Promise<PasteboardReadResult> {
    try {
      const board = pasteboard.getSystemPasteboard();
      const hasData = await board.hasData();
      if (!hasData) {
        return { ok: true, text: '', empty: true, denied: false, error: '' };
      }
      const data = await board.getData();
      const text = data.getPrimaryText() ?? '';
      return {
        ok: true,
        text: text,
        empty: text.trim().length === 0,
        denied: false,
        error: ''
      };
    } catch (err) {
      const bizErr = err as BusinessError;
      const code = bizErr?.code ?? 0;
      const message = bizErr?.message ?? String(err);
      const denied = code === 201 || code === 12900003 || message.toLowerCase().includes('permission');
      hilog.warn(0x0001, 'OrcaPasteboard', 'readText failed code=%{public}d denied=%{public}s msg=%{public}s',
        code, String(denied), message);
      return {
        ok: false,
        text: '',
        empty: false,
        denied: denied,
        error: message
      };
    }
  }

  async copyUri(uri: string, mimeType: string = pasteboard.MIMETYPE_TEXT_URI): Promise<boolean> {
    try {
      const data = pasteboard.createData(mimeType, uri);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch {
      return false;
    }
  }

  async hasText(): Promise<boolean> {
    try {
      const board = pasteboard.getSystemPasteboard();
      return await board.hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN);
    } catch {
      return false;
    }
  }
}
