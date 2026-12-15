import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { t } from '../i18n/harmony-i18n';
import {
  DictationCallbacks,
  DictationOptions,
  DictationService,
  KitOperationResult
} from './contracts';

const MIC_PERMISSION: Permissions = 'ohos.permission.MICROPHONE';

export class HarmonyDictationService implements DictationService {
  private context: common.UIAbilityContext | null = null;
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private engineLanguage: string = '';
  private sessionId: string = '';
  private listening: boolean = false;
  private activeCallbacks: DictationCallbacks = {};

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  getContext(): common.UIAbilityContext | null {
    return this.context;
  }

  isAvailable(): boolean {
    return this.context !== null;
  }

  isListening(): boolean {
    return this.listening;
  }

  async startListening(
    options: DictationOptions,
    callbacks: DictationCallbacks
  ): Promise<KitOperationResult> {
    if (!this.context) {
      return { ok: false, message: t('platform.dictation.notInitialized') };
    }
    const granted = await this.ensureMicrophonePermission(this.context);
    if (!granted) {
      const msg = t('platform.dictation.micPermissionDenied');
      callbacks.onError?.(201, msg);
      return { ok: false, message: msg, code: 201 };
    }

    if (this.listening) {
      await this.stopListening();
    }

    this.activeCallbacks = callbacks;
    this.sessionId = `orca-dictation-${Date.now()}`;

    try {
      const engine = await this.ensureEngine(options.language || 'zh-CN');
      const listener: speechRecognizer.RecognitionListener = {
        onStart: (_sessionId: string, _eventMessage: string) => {
          this.listening = true;
          this.activeCallbacks.onStateChange?.(true);
        },
        onEvent: (_sessionId: string, _eventCode: number, _eventMessage: string) => {},
        onResult: (_sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
          const text = result.result ?? '';
          if (result.isFinal) {
            this.activeCallbacks.onFinalResult?.(text);
          } else {
            this.activeCallbacks.onPartialResult?.(text);
          }
        },
        onComplete: (_sessionId: string, _eventMessage: string) => {
          this.listening = false;
          this.activeCallbacks.onStateChange?.(false);
        },
        onError: (_sessionId: string, errorCode: number, errorMessage: string) => {
          this.listening = false;
          this.activeCallbacks.onStateChange?.(false);
          this.activeCallbacks.onError?.(errorCode, errorMessage || t('platform.dictation.error'));
        }
      };
      engine.setListener(listener);

      const audioInfo: speechRecognizer.AudioInfo = {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      };
      const extraParams: Record<string, Object> = {
        'recognitionMode': 0,
        'vadBegin': 2000,
        'vadEnd': 3000,
        'maxAudioDuration': options.maxAudioDurationMs ?? 60000
      };
      const startParams: speechRecognizer.StartParams = {
        sessionId: this.sessionId,
        audioInfo,
        extraParams
      };
      engine.startListening(startParams);
      this.listening = true;
      callbacks.onStateChange?.(true);
      return { ok: true, message: t('platform.dictation.started') };
    } catch (err) {
      this.listening = false;
      callbacks.onStateChange?.(false);
      const error = err as BusinessError;
      const msg = error.message || t('platform.dictation.unsupported');
      callbacks.onError?.(error.code ?? -1, msg);
      return { ok: false, message: msg, code: error.code };
    }
  }

  async stopListening(): Promise<void> {
    if (!this.engine || !this.sessionId) {
      this.listening = false;
      this.activeCallbacks.onStateChange?.(false);
      return;
    }
    try {
      this.engine.finish(this.sessionId);
    } catch {
      // ignore
    } finally {
      this.listening = false;
      this.activeCallbacks.onStateChange?.(false);
    }
  }

  async cancel(): Promise<void> {
    if (!this.engine || !this.sessionId) {
      this.listening = false;
      this.activeCallbacks.onStateChange?.(false);
      return;
    }
    try {
      this.engine.cancel(this.sessionId);
    } catch {
      // ignore
    } finally {
      this.listening = false;
      this.activeCallbacks.onStateChange?.(false);
    }
  }

  private normalizeLanguage(language: string): string {
    const lower = language.trim().toLowerCase();
    if (lower.startsWith('zh')) {
      return 'zh-CN';
    }
    if (lower.startsWith('en')) {
      return 'en-US';
    }
    return 'en-US';
  }

  private async ensureEngine(language: string): Promise<speechRecognizer.SpeechRecognitionEngine> {
    const resolvedLanguage = this.normalizeLanguage(language);
    if (this.engine && this.engineLanguage === resolvedLanguage) {
      return this.engine;
    }
    if (this.engine) {
      try {
        this.engine.shutdown();
      } catch {
        // Ignore shutdown errors before recreating engine for new language
      }
      this.engine = null;
      this.engineLanguage = '';
    }
    const extraParams: Record<string, Object> = {
      'locate': resolvedLanguage === 'zh-CN' ? 'CN' : 'US',
      'recognizerMode': 'short'
    };
    const createParams: speechRecognizer.CreateEngineParams = {
      language: resolvedLanguage,
      online: 1,
      extraParams
    };
    try {
      this.engine = await speechRecognizer.createEngine(createParams);
      this.engineLanguage = resolvedLanguage;
      return this.engine;
    } catch (err) {
      const error = err as BusinessError;
      throw new Error(error.message || t('platform.dictation.unsupported'));
    }
  }

  async ensureMicrophonePermission(contextOverride?: common.UIAbilityContext): Promise<boolean> {
    const targetContext = contextOverride ?? this.context;
    if (!targetContext) {
      return false;
    }
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(targetContext, [MIC_PERMISSION]);
      return result.authResults.length > 0 && result.authResults[0] === 0;
    } catch {
      return false;
    }
  }
}
