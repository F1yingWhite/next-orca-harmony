import { AbilityConstant, common, Want } from '@kit.AbilityKit';
import { ComposerQuote } from '../features/composer/quote-state';
import {
  getWindowStorageString,
  setWindowStorageString,
  WINDOW_STORAGE_KEYS
} from '../state/WindowStorageKeys';

const CONTINUE_VERSION = 2;
const KEY_CONTINUE_VERSION = 'orca_continue_version';
const KEY_CONTINUE_TAB = 'orca_continue_tab';
const KEY_CONTINUE_HOST_ID = 'orca_continue_host_id';
const KEY_CONTINUE_WORKTREE_ID = 'orca_continue_worktree_id';
const KEY_CONTINUE_PANE_KEY = 'orca_continue_pane_key';
const KEY_CONTINUE_DRAFT_TEXT = 'orca_continue_draft_text';
const KEY_CONTINUE_QUOTE_TEXT = 'orca_continue_quote_text';
const KEY_CONTINUE_QUOTE_SOURCE = 'orca_continue_quote_source';
const KEY_CONTINUE_QUOTE_ROW_ID = 'orca_continue_quote_row_id';
const KEY_CONTINUE_FOLLOW_CHAT = 'orca_continue_follow_chat';
const KEY_CONTINUE_SCROLL_Y = 'orca_continue_scroll_y';
const KEY_CONTINUE_FULL_MESSAGES = 'orca_continue_full_messages';

// Bounded Want payload avoids ohos.permission.DISTRIBUTED_DATASYNC requirement.
const WANT_PARAM_DRAFT_CAP = 16384;
const WANT_PARAM_QUOTE_CAP = 1200;

export interface RichContinuationState {
  activeTab: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
  providerId: string;
  draftText: string;
  quote: ComposerQuote | null;
  followChat: boolean;
  scrollOffsetY: number;
  alwaysShowFullMessages: boolean;
  updatedAtMs: number;
}

export interface PartialRichContinuationState {
  activeTab?: string;
  hostId?: string;
  worktreeId?: string;
  paneKey?: string;
  providerId?: string;
  draftText?: string;
  quote?: ComposerQuote | null;
  followChat?: boolean;
  scrollOffsetY?: number;
  alwaysShowFullMessages?: boolean;
}

export interface RestoredContinuationRoute {
  activeTab: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
  hasRichState: boolean;
  viaDistributedObject: boolean;
}

function clipText(value: string, maxChars: number): string {
  if (value.length <= maxChars) {
    return value;
  }
  return value.slice(0, maxChars);
}

function readStringParam(parameters: Record<string, Object>, key: string): string {
  const value = parameters[key];
  return typeof value === 'string' ? value : '';
}

function readBooleanParam(parameters: Record<string, Object>, key: string, fallback: boolean): boolean {
  const value = parameters[key];
  if (typeof value === 'boolean') {
    return value;
  }
  return fallback;
}

function readNumberParam(parameters: Record<string, Object>, key: string, fallback: number): number {
  const value = parameters[key];
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value;
  }
  return fallback;
}

function normalizeTab(value: string): string {
  const lower = value.trim().toLowerCase();
  if (lower === 'feed' || lower === 'bots' || lower === 'agents' || lower === 'workspaces' || lower === 'tasks') {
    return lower;
  }
  return '';
}

export class HarmonyContinuationStateService {
  private context: common.UIAbilityContext | null = null;
  private state: RichContinuationState = {
    activeTab: 'feed',
    hostId: '',
    worktreeId: '',
    paneKey: '',
    providerId: '',
    draftText: '',
    quote: null,
    followChat: true,
    scrollOffsetY: 0,
    alwaysShowFullMessages: false,
    updatedAtMs: 0
  };
  private pendingRestore: RichContinuationState | null = null;
  private readonly restoreListeners: Set<(payload: RichContinuationState) => void> = new Set();

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  updateState(patch: PartialRichContinuationState): void {
    if (typeof patch.activeTab === 'string' && patch.activeTab.length > 0) {
      this.state.activeTab = patch.activeTab;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_ACTIVE_TAB, patch.activeTab);
    }
    if (typeof patch.hostId === 'string') {
      this.state.hostId = patch.hostId;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_HOST_ID, patch.hostId);
    }
    if (typeof patch.worktreeId === 'string') {
      this.state.worktreeId = patch.worktreeId;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_WORKTREE_ID, patch.worktreeId);
    }
    if (typeof patch.paneKey === 'string') {
      this.state.paneKey = patch.paneKey;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_PANE_KEY, patch.paneKey);
    }
    if (typeof patch.providerId === 'string') {
      this.state.providerId = patch.providerId;
    }
    if (typeof patch.draftText === 'string') {
      this.state.draftText = patch.draftText;
    }
    if (patch.quote !== undefined) {
      this.state.quote = patch.quote
        ? {
            text: patch.quote.text,
            sourceLabel: patch.quote.sourceLabel,
            rowId: patch.quote.rowId
          }
        : null;
    }
    if (typeof patch.followChat === 'boolean') {
      this.state.followChat = patch.followChat;
    }
    if (typeof patch.scrollOffsetY === 'number' && Number.isFinite(patch.scrollOffsetY)) {
      this.state.scrollOffsetY = Math.max(0, Math.round(patch.scrollOffsetY));
    }
    if (typeof patch.alwaysShowFullMessages === 'boolean') {
      this.state.alwaysShowFullMessages = patch.alwaysShowFullMessages;
    }
    this.state.updatedAtMs = Date.now();
  }

  private applyStateSnapshot(snap: RichContinuationState): void {
    this.updateState({
      activeTab: snap.activeTab,
      hostId: snap.hostId,
      worktreeId: snap.worktreeId,
      paneKey: snap.paneKey,
      providerId: snap.providerId,
      draftText: snap.draftText,
      quote: snap.quote,
      followChat: snap.followChat,
      scrollOffsetY: snap.scrollOffsetY,
      alwaysShowFullMessages: snap.alwaysShowFullMessages
    });
  }

  clearSessionRichState(): void {
    this.state.draftText = '';
    this.state.quote = null;
    this.state.followChat = true;
    this.state.scrollOffsetY = 0;
    this.state.alwaysShowFullMessages = false;
    this.state.providerId = '';
    this.state.updatedAtMs = Date.now();
  }

  getSnapshot(): RichContinuationState {
    const storedTab = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_ACTIVE_TAB);
    const storedHostId = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_HOST_ID);
    const storedWorktreeId = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_WORKTREE_ID);
    const storedPaneKey = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_PANE_KEY);
    return {
      activeTab: storedTab && storedTab.length > 0 ? storedTab : this.state.activeTab,
      hostId: typeof storedHostId === 'string' && storedHostId.length > 0 ? storedHostId : this.state.hostId,
      worktreeId: typeof storedWorktreeId === 'string' && storedWorktreeId.length > 0
        ? storedWorktreeId
        : this.state.worktreeId,
      paneKey: typeof storedPaneKey === 'string' && storedPaneKey.length > 0 ? storedPaneKey : this.state.paneKey,
      providerId: this.state.providerId,
      draftText: this.state.draftText,
      quote: this.state.quote
        ? {
            text: this.state.quote.text,
            sourceLabel: this.state.quote.sourceLabel,
            rowId: this.state.quote.rowId
          }
        : null,
      followChat: this.state.followChat,
      scrollOffsetY: this.state.scrollOffsetY,
      alwaysShowFullMessages: this.state.alwaysShowFullMessages,
      updatedAtMs: this.state.updatedAtMs
    };
  }

  /**
   * Populate `wantParam` in EntryAbility.onContinue using bounded Want serialization.
   */
  prepareContinue(
    context: common.UIAbilityContext | null,
    wantParam: Record<string, Object>
  ): AbilityConstant.OnContinueResult {
    try {
      if (context) {
        this.context = context;
      }
      const snap = this.getSnapshot();
      wantParam[KEY_CONTINUE_VERSION] = CONTINUE_VERSION;
      wantParam[KEY_CONTINUE_TAB] = snap.activeTab || 'feed';
      wantParam[KEY_CONTINUE_HOST_ID] = snap.hostId || '';
      wantParam[KEY_CONTINUE_WORKTREE_ID] = snap.worktreeId || '';
      wantParam[KEY_CONTINUE_PANE_KEY] = snap.paneKey || '';
      wantParam[KEY_CONTINUE_FOLLOW_CHAT] = snap.followChat;
      wantParam[KEY_CONTINUE_SCROLL_Y] = snap.scrollOffsetY;
      wantParam[KEY_CONTINUE_FULL_MESSAGES] = snap.alwaysShowFullMessages;

      if (snap.draftText.length > 0) {
        wantParam[KEY_CONTINUE_DRAFT_TEXT] = clipText(snap.draftText, WANT_PARAM_DRAFT_CAP);
      }
      if (snap.quote && snap.quote.text.length > 0) {
        wantParam[KEY_CONTINUE_QUOTE_TEXT] = clipText(snap.quote.text, WANT_PARAM_QUOTE_CAP);
        wantParam[KEY_CONTINUE_QUOTE_SOURCE] = snap.quote.sourceLabel || '';
        wantParam[KEY_CONTINUE_QUOTE_ROW_ID] = snap.quote.rowId || '';
      }

      return AbilityConstant.OnContinueResult.AGREE;
    } catch {
      return AbilityConstant.OnContinueResult.REJECT;
    }
  }

  /**
   * Restore continuation route and rich session state from an incoming continuation Want.
   */
  restoreFromWant(
    context: common.UIAbilityContext | null,
    want: Want
  ): RestoredContinuationRoute | null {
    const parameters = want.parameters;
    if (!parameters) {
      return null;
    }
    if (context) {
      this.context = context;
    }
    const activeTab = normalizeTab(readStringParam(parameters, KEY_CONTINUE_TAB)) || 'feed';
    const hostId = readStringParam(parameters, KEY_CONTINUE_HOST_ID);
    const worktreeId = readStringParam(parameters, KEY_CONTINUE_WORKTREE_ID);
    const paneKey = readStringParam(parameters, KEY_CONTINUE_PANE_KEY);
    const draftText = readStringParam(parameters, KEY_CONTINUE_DRAFT_TEXT);
    const quoteText = readStringParam(parameters, KEY_CONTINUE_QUOTE_TEXT);
    const quoteSourceLabel = readStringParam(parameters, KEY_CONTINUE_QUOTE_SOURCE);
    const quoteRowId = readStringParam(parameters, KEY_CONTINUE_QUOTE_ROW_ID);
    const followChat = readBooleanParam(parameters, KEY_CONTINUE_FOLLOW_CHAT, true);
    const scrollOffsetY = Math.max(0, Math.round(readNumberParam(parameters, KEY_CONTINUE_SCROLL_Y, 0)));
    const alwaysShowFullMessages = readBooleanParam(parameters, KEY_CONTINUE_FULL_MESSAGES, false);

    const quote: ComposerQuote | null = quoteText.length > 0
      ? {
          text: quoteText,
          sourceLabel: quoteSourceLabel || 'Assistant',
          rowId: quoteRowId || undefined
        }
      : null;

    const restored: RichContinuationState = {
      activeTab,
      hostId,
      worktreeId,
      paneKey,
      providerId: '',
      draftText,
      quote,
      followChat,
      scrollOffsetY,
      alwaysShowFullMessages,
      updatedAtMs: Date.now()
    };

    const hasRichState =
      draftText.length > 0 ||
      quote !== null ||
      !followChat ||
      scrollOffsetY > 0 ||
      alwaysShowFullMessages;

    this.applyStateSnapshot(restored);
    if (hasRichState) {
      this.publishPendingRestore(restored);
    }

    return {
      activeTab,
      hostId,
      worktreeId,
      paneKey,
      hasRichState,
      viaDistributedObject: false
    };
  }

  /**
   * Consume any pending restored rich state matching the active session.
   */
  consumePendingRestore(
    hostId: string,
    paneKey: string,
    providerId: string = ''
  ): RichContinuationState | null {
    const pending = this.pendingRestore;
    if (!pending) {
      return null;
    }
    if (pending.hostId && hostId && pending.hostId !== hostId) {
      return null;
    }
    const targetKey = pending.paneKey || pending.providerId;
    if (targetKey && paneKey && targetKey !== paneKey && (!providerId || targetKey !== providerId)) {
      return null;
    }
    this.pendingRestore = null;
    return pending;
  }

  subscribeRestored(listener: (payload: RichContinuationState) => void): () => void {
    this.restoreListeners.add(listener);
    return () => {
      this.restoreListeners.delete(listener);
    };
  }

  dispose(): void {
    this.pendingRestore = null;
    this.restoreListeners.clear();
  }

  private publishPendingRestore(payload: RichContinuationState): void {
    this.pendingRestore = payload;
    this.restoreListeners.forEach((listener: (item: RichContinuationState) => void) => {
      try {
        listener(payload);
      } catch {
        // Isolate subscriber errors
      }
    });
  }
}

export const continuationStateService: HarmonyContinuationStateService = new HarmonyContinuationStateService();
