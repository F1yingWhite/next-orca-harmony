import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { t } from '../i18n/harmony-i18n';
import { readResult } from '../protocol/reply-readers';
import { toBase64 } from '../security/byte-codec';
import { DirectTransport } from '../transport/direct-transport';

const DICTATION_SAMPLE_RATE = 16000;
const PCM_BYTES_PER_SAMPLE = 2;
const TARGET_CHUNK_BYTES = 16000; // 500ms of 16kHz 16-bit mono PCM
const MAX_CHUNK_BYTES = DICTATION_SAMPLE_RATE * PCM_BYTES_PER_SAMPLE * 5;
const DEFAULT_MAX_AUDIO_MS = 60000;
const MAX_ALLOWED_AUDIO_MS = 10 * 60 * 1000;
const PROBE_TIMEOUT_MS = 5000;
const START_TIMEOUT_MS = 15000;
const CHUNK_TIMEOUT_MS = 15000;
const FINISH_TIMEOUT_MS = 45000;
const CANCEL_TIMEOUT_MS = 5000;

export interface DesktopSpeechProbeResult {
  available: boolean;
  modelId: string;
  modelLabel: string;
  reason: string;
}

export interface DesktopSpeechStartOptions {
  worktreeId?: string;
  modelId?: string;
  maxAudioDurationMs?: number;
}

export interface DesktopSpeechCallbacks {
  onPartialResult?: (text: string) => void;
  onFinalResult?: (text: string) => void;
  onError?: (message: string) => void;
  onStateChange?: (recording: boolean) => void;
  onTranscribingChange?: (transcribing: boolean) => void;
}

interface SpeechModelsListParams {
  worktreeId?: string;
  locale?: string;
}

interface DictationStartParams {
  dictationId: string;
  modelId?: string;
  worktreeId?: string;
}

interface DictationChunkParams {
  dictationId: string;
  audioBase64: string;
  sampleRate: number;
  seq: number;
}

interface DictationHandleParams {
  dictationId: string;
}

let desktopDictationCounter: number = 0;

function readStringField(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value : '';
}

function errorMessageFrom(err: Object): string {
  if (err instanceof Error && err.message) {
    return err.message;
  }
  const busErr = err as BusinessError;
  if (busErr && typeof busErr.message === 'string' && busErr.message.length > 0) {
    return busErr.message;
  }
  return t('session.dictation.desktopError');
}

export class DesktopSpeechService {
  private capturer: audio.AudioCapturer | null = null;
  private activeClient: DirectTransport | null = null;
  private dictationId: string = '';
  private activeCallbacks: DesktopSpeechCallbacks = {};
  private recording: boolean = false;
  private transcribing: boolean = false;
  private finalizing: boolean = false;
  private seq: number = 0;
  private pendingChunks: Uint8Array[] = [];
  private pendingByteLength: number = 0;
  private sendChain: Promise<void> = Promise.resolve();
  private maxDurationTimer: number = -1;
  private lastPartialText: string = '';
  private sessionFailed: boolean = false;

  private readonly onReadData = (buffer: ArrayBuffer): void => {
    if (!this.recording || this.finalizing || this.sessionFailed || buffer.byteLength <= 0) {
      return;
    }
    const copy = new Uint8Array(buffer.byteLength);
    copy.set(new Uint8Array(buffer));
    this.pendingChunks.push(copy);
    this.pendingByteLength += copy.byteLength;
    if (this.pendingByteLength >= TARGET_CHUNK_BYTES) {
      this.flushBufferedAudio();
    }
  };

  isRecording(): boolean {
    return this.recording;
  }

  isTranscribing(): boolean {
    return this.transcribing;
  }

  isBusy(): boolean {
    return this.recording || this.transcribing;
  }

  async probeAvailability(
    client: DirectTransport | null,
    worktreeId?: string,
    locale?: string
  ): Promise<DesktopSpeechProbeResult> {
    if (!client) {
      return {
        available: false,
        modelId: '',
        modelLabel: '',
        reason: t('session.dictation.desktopDisconnected')
      };
    }
    try {
      const params: SpeechModelsListParams = {};
      if (worktreeId) {
        params.worktreeId = worktreeId;
      }
      if (locale) {
        params.locale = locale;
      }
      const response = await client.request('speech.models.list', params, undefined, PROBE_TIMEOUT_MS);
      const data = readResult(response);
      if (data['enabled'] === false) {
        return {
          available: false,
          modelId: '',
          modelLabel: '',
          reason: t('session.dictation.desktopDisabled')
        };
      }
      const selectedModelId = readStringField(data, 'selectedModelId');
      const rawModels = data['models'];
      let matchedModelId = '';
      let matchedLabel = '';
      if (Array.isArray(rawModels)) {
        for (let i = 0; i < rawModels.length; i++) {
          const item = rawModels[i] as Record<string, Object>;
          if (!item || typeof item !== 'object') {
            continue;
          }
          const id = readStringField(item, 'id');
          const status = readStringField(item, 'status');
          if (!id || status !== 'ready') {
            continue;
          }
          const label = readStringField(item, 'label') || id;
          if (selectedModelId && id === selectedModelId) {
            matchedModelId = id;
            matchedLabel = label;
            break;
          }
          if (!matchedModelId) {
            matchedModelId = id;
            matchedLabel = label;
          }
        }
      }
      if (!matchedModelId) {
        return {
          available: false,
          modelId: '',
          modelLabel: '',
          reason: t('session.dictation.desktopNoReadyModel')
        };
      }
      return {
        available: true,
        modelId: matchedModelId,
        modelLabel: matchedLabel,
        reason: ''
      };
    } catch (err) {
      return {
        available: false,
        modelId: '',
        modelLabel: '',
        reason: errorMessageFrom(err as Object)
      };
    }
  }

  async start(
    client: DirectTransport,
    options: DesktopSpeechStartOptions,
    callbacks: DesktopSpeechCallbacks
  ): Promise<boolean> {
    if (this.recording || this.transcribing) {
      await this.cancel();
    }

    const dictationId = `harmony-dictation-${Date.now()}-${++desktopDictationCounter}`;
    this.activeClient = client;
    this.dictationId = dictationId;
    this.activeCallbacks = callbacks;
    this.seq = 0;
    this.pendingChunks = [];
    this.pendingByteLength = 0;
    this.sendChain = Promise.resolve();
    this.lastPartialText = '';
    this.sessionFailed = false;
    this.finalizing = false;

    const startParams: DictationStartParams = { dictationId };
    if (options.modelId) {
      startParams.modelId = options.modelId;
    }
    if (options.worktreeId) {
      startParams.worktreeId = options.worktreeId;
    }

    try {
      const startResp = await client.request('speech.dictation.start', startParams, undefined, START_TIMEOUT_MS);
      readResult(startResp);
    } catch (err) {
      const msg = errorMessageFrom(err as Object);
      this.resetState();
      callbacks.onError?.(msg);
      return false;
    }

    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      };
      const capturerOptions: audio.AudioCapturerOptions = {
        streamInfo,
        capturerInfo
      };
      const capturer = await audio.createAudioCapturer(capturerOptions);
      this.capturer = capturer;
      capturer.on('readData', this.onReadData);
      await capturer.start();
    } catch (err) {
      const msg = errorMessageFrom(err as Object);
      await this.releaseCapturer();
      this.sendBestEffortCancel(client, dictationId);
      this.resetState();
      callbacks.onError?.(msg);
      return false;
    }

    this.recording = true;
    const requestedMaxMs = options.maxAudioDurationMs ?? DEFAULT_MAX_AUDIO_MS;
    const clampedMaxMs = Math.max(5000, Math.min(requestedMaxMs, MAX_ALLOWED_AUDIO_MS));
    this.maxDurationTimer = setTimeout(() => {
      if (this.recording && !this.finalizing) {
        void this.stopAndFinish();
      }
    }, clampedMaxMs);

    callbacks.onStateChange?.(true);
    return true;
  }

  async stopAndFinish(): Promise<void> {
    if (!this.recording || this.finalizing) {
      return;
    }
    this.finalizing = true;
    this.recording = false;
    this.clearDurationTimer();

    const client = this.activeClient;
    const dictationId = this.dictationId;
    const callbacks = this.activeCallbacks;

    await this.releaseCapturer();
    callbacks.onStateChange?.(false);

    if (!client || !dictationId) {
      this.resetState();
      return;
    }

    this.flushBufferedAudio();
    this.transcribing = true;
    callbacks.onTranscribingChange?.(true);

    try {
      await this.sendChain;
      if (this.sessionFailed) {
        return;
      }
      const finishParams: DictationHandleParams = { dictationId };
      const finishResp = await client.request('speech.dictation.finish', finishParams, undefined, FINISH_TIMEOUT_MS);
      const data = readResult(finishResp);
      const finalText = readStringField(data, 'text') || this.lastPartialText;
      this.transcribing = false;
      callbacks.onTranscribingChange?.(false);
      this.resetState();
      callbacks.onFinalResult?.(finalText);
    } catch (err) {
      const msg = errorMessageFrom(err as Object);
      this.transcribing = false;
      callbacks.onTranscribingChange?.(false);
      this.sendBestEffortCancel(client, dictationId);
      this.resetState();
      callbacks.onError?.(msg);
    }
  }

  async cancel(): Promise<void> {
    const client = this.activeClient;
    const dictationId = this.dictationId;
    const callbacks = this.activeCallbacks;
    const wasRecording = this.recording;
    const wasTranscribing = this.transcribing;

    this.finalizing = true;
    this.recording = false;
    this.transcribing = false;
    this.clearDurationTimer();
    this.pendingChunks = [];
    this.pendingByteLength = 0;

    await this.releaseCapturer();
    if (client && dictationId) {
      this.sendBestEffortCancel(client, dictationId);
    }
    this.resetState();

    if (wasRecording) {
      callbacks.onStateChange?.(false);
    }
    if (wasTranscribing) {
      callbacks.onTranscribingChange?.(false);
    }
  }

  private flushBufferedAudio(): void {
    if (this.pendingByteLength <= 0 || !this.activeClient || !this.dictationId) {
      return;
    }
    const merged = this.drainPendingBytes();
    if (merged.byteLength <= 0) {
      return;
    }
    const client = this.activeClient;
    const dictationId = this.dictationId;
    let offset = 0;
    while (offset < merged.byteLength) {
      const end = Math.min(offset + MAX_CHUNK_BYTES, merged.byteLength);
      const slice = merged.subarray(offset, end);
      const seq = this.seq++;
      const audioBase64 = toBase64(slice);
      this.enqueueChunkSend(client, dictationId, audioBase64, seq);
      offset = end;
    }
  }

  private drainPendingBytes(): Uint8Array {
    const total = this.pendingByteLength;
    const chunks = this.pendingChunks;
    this.pendingChunks = [];
    this.pendingByteLength = 0;
    if (chunks.length === 1) {
      return chunks[0];
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (let i = 0; i < chunks.length; i++) {
      merged.set(chunks[i], offset);
      offset += chunks[i].byteLength;
    }
    return merged;
  }

  private enqueueChunkSend(
    client: DirectTransport,
    dictationId: string,
    audioBase64: string,
    seq: number
  ): void {
    this.sendChain = this.sendChain.then(async () => {
      if (this.sessionFailed || this.dictationId !== dictationId) {
        return;
      }
      const params: DictationChunkParams = {
        dictationId,
        audioBase64,
        sampleRate: DICTATION_SAMPLE_RATE,
        seq
      };
      try {
        const resp = await client.request('speech.dictation.chunk', params, undefined, CHUNK_TIMEOUT_MS);
        const data = readResult(resp);
        const partial = readStringField(data, 'text');
        if (partial && partial !== this.lastPartialText && this.dictationId === dictationId) {
          this.lastPartialText = partial;
          this.activeCallbacks.onPartialResult?.(partial);
        }
        if (data['audioLimitReached'] === true && this.recording && !this.finalizing && this.dictationId === dictationId) {
          void this.stopAndFinish();
        }
      } catch (err) {
        if (this.dictationId !== dictationId || this.sessionFailed) {
          return;
        }
        this.sessionFailed = true;
        const msg = errorMessageFrom(err as Object);
        const callbacks = this.activeCallbacks;
        this.recording = false;
        this.transcribing = false;
        this.clearDurationTimer();
        await this.releaseCapturer();
        this.sendBestEffortCancel(client, dictationId);
        this.resetState();
        callbacks.onStateChange?.(false);
        callbacks.onTranscribingChange?.(false);
        callbacks.onError?.(msg);
      }
    });
  }

  private sendBestEffortCancel(client: DirectTransport, dictationId: string): void {
    const params: DictationHandleParams = { dictationId };
    void client.request('speech.dictation.cancel', params, undefined, CANCEL_TIMEOUT_MS).catch(() => {});
  }

  private async releaseCapturer(): Promise<void> {
    const cap = this.capturer;
    this.capturer = null;
    if (!cap) {
      return;
    }
    try {
      cap.off('readData', this.onReadData);
    } catch {
      // Ignore listener removal error
    }
    try {
      await cap.stop();
    } catch {
      // Ignore stop error if already stopped
    }
    try {
      await cap.release();
    } catch {
      // Ignore release error
    }
  }

  private clearDurationTimer(): void {
    if (this.maxDurationTimer >= 0) {
      clearTimeout(this.maxDurationTimer);
      this.maxDurationTimer = -1;
    }
  }

  private resetState(): void {
    this.clearDurationTimer();
    this.activeClient = null;
    this.dictationId = '';
    this.activeCallbacks = {};
    this.recording = false;
    this.transcribing = false;
    this.finalizing = false;
    this.pendingChunks = [];
    this.pendingByteLength = 0;
    this.lastPartialText = '';
    this.sessionFailed = false;
  }
}
