import { t } from '../../i18n/harmony-i18n';
import { insertDictationText } from '../../mobile/orca-mobile';
import { SystemKitsFacade } from '../../platform/contracts';

export interface BotVoiceDictationCallbacks {
  getBaseDraft: () => string;
  onDraftChange: (nextText: string) => void;
  onListeningChange: (listening: boolean) => void;
  onError: (message: string) => void;
}

export class BotVoiceDictationController {
  private listening: boolean = false;
  private activeSessionSeq: number = 0;

  isListening(): boolean {
    return this.listening;
  }

  isAvailable(kits: SystemKitsFacade | null): boolean {
    return kits?.dictation.isAvailable() ?? false;
  }

  async stop(kits: SystemKitsFacade | null, keepScreenOn: boolean, onListeningChange?: (listening: boolean) => void): Promise<void> {
    this.activeSessionSeq++;
    const wasListening = this.listening;
    this.listening = false;
    if (onListeningChange) {
      onListeningChange(false);
    }
    if (wasListening && kits) {
      try {
        await kits.dictation.stopListening();
      } catch {
        // Ignore stop errors during teardown
      }
      if (!keepScreenOn) {
        void kits.keepAwake.setKeepScreenOn(false);
      }
    }
  }

  async start(
    kits: SystemKitsFacade | null,
    keepScreenOn: boolean,
    callbacks: BotVoiceDictationCallbacks
  ): Promise<void> {
    if (!kits || !kits.dictation.isAvailable()) {
      return;
    }
    if (this.listening) {
      return;
    }
    const seq = ++this.activeSessionSeq;
    const baseDraft = callbacks.getBaseDraft();
    if (!keepScreenOn) {
      void kits.keepAwake.setKeepScreenOn(true);
    }
    this.listening = true;
    callbacks.onListeningChange(true);

    const res = await kits.dictation.startListening(
      { language: t('session.screen.dictationLocale') },
      {
        onPartialResult: (text: string) => {
          if (seq !== this.activeSessionSeq) {
            return;
          }
          const next = insertDictationText(baseDraft, text, null);
          callbacks.onDraftChange(next.text);
        },
        onFinalResult: (text: string) => {
          if (seq !== this.activeSessionSeq) {
            return;
          }
          if (text) {
            const next = insertDictationText(baseDraft, text, null);
            callbacks.onDraftChange(next.text);
          }
          this.listening = false;
          callbacks.onListeningChange(false);
          if (!keepScreenOn) {
            void kits.keepAwake.setKeepScreenOn(false);
          }
        },
        onError: (_code: number, message: string) => {
          if (seq !== this.activeSessionSeq) {
            return;
          }
          this.listening = false;
          callbacks.onListeningChange(false);
          if (!keepScreenOn) {
            void kits.keepAwake.setKeepScreenOn(false);
          }
          callbacks.onError(message);
        },
        onStateChange: (listening: boolean) => {
          if (seq !== this.activeSessionSeq) {
            return;
          }
          this.listening = listening;
          callbacks.onListeningChange(listening);
          if (!listening && !keepScreenOn) {
            void kits.keepAwake.setKeepScreenOn(false);
          }
        }
      }
    );

    if (seq !== this.activeSessionSeq) {
      return;
    }
    if (!res.ok) {
      this.listening = false;
      callbacks.onListeningChange(false);
      if (!keepScreenOn) {
        void kits.keepAwake.setKeepScreenOn(false);
      }
      callbacks.onError(res.message);
    }
  }

  async toggle(
    kits: SystemKitsFacade | null,
    keepScreenOn: boolean,
    callbacks: BotVoiceDictationCallbacks
  ): Promise<void> {
    if (this.listening) {
      await this.stop(kits, keepScreenOn, callbacks.onListeningChange);
      return;
    }
    await this.start(kits, keepScreenOn, callbacks);
  }
}
