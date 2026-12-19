import { LengthMetrics } from '@kit.ArkUI';
import { sanitizeActivityDetail } from '../../application/activity-ranking';
import { isFeedContextLong } from '../../application/feed-context-text';
import {
  FeedItemModel,
  FEED_BOT_SNOOZE_OPTION_ID
} from '../../application/feed-action-service';
import { t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import { HomeRow } from '../../mobile/orca-mobile';
import {
  FeedCardActionStrip,
  FeedQuickActionOption
} from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { buildI18nParams } from '../../state/SettingsState';
import { OrcaInlineBanner, OrcaLoadingBanner } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  normalizeOrcaLiveState,
  OrcaActivityPill,
  OrcaLiveState
} from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';
import { BotAvatarView, StatusDot } from '../../ui/StatusViews';

export const FEED_SUBMIT_MULTI_OPTION_ID: string = '__submit_multi__';
export const FEED_CUSTOM_REPLY_OPTION_ID: string = '__custom_reply__';

/** Strips common Markdown syntax so single/two-line list previews render clean plain text. */
export function stripMarkdownPreview(raw: string): string {
  if (!raw) {
    return '';
  }
  const lines = raw.split(/\r?\n/);
  const cleanedLines: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    let line = lines[i].trim();
    if (!line) {
      continue;
    }
    if (/^```/.test(line) || /^\|?[\s:-]+(?:\|[\s:-]+)+\|?$/.test(line)) {
      continue;
    }
    line = line.replace(/(?:^|\s)[-*_]{3,}(?=\s|$)/g, ' ');
    line = line.replace(/(?:^|\s)#{1,6}\s+/g, ' ');
    line = line.replace(/^(?:>\s*)+/, '');
    if (line.includes('|')) {
      line = line.replace(/^\|\s*/, '').replace(/\s*\|$/, '').replace(/\s*\|\s*/g, ' · ');
    }
    line = line.replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1');
    line = line.replace(/\[([^\]]+)\]\([^)]*\)/g, '$1');
    line = line.replace(/`+([^`]*)`+/g, '$1');
    line = line.replace(/\*\*([^*]+)\*\*/g, '$1');
    line = line.replace(/__([^_]+)__/g, '$1');
    line = line.replace(/~~([^~]+)~~/g, '$1');
    line = line.replace(/(^|[\s(])\*([^*\n]+)\*(?=[\s).,!?;:]|$)/g, '$1$2');
    line = line.replace(/(^|[\s(])_([^_\n]+)_(?=[\s).,!?;:]|$)/g, '$1$2');
    line = line.replace(/\*\*|~~|`/g, '');
    line = line.replace(/\s+/g, ' ').trim();
    if (line) {
      cleanedLines.push(line);
    }
  }
  return cleanedLines.join(' ').replace(/\s+/g, ' ').trim();
}

const EMPTY_HOME_ROW: HomeRow = {
  title: '',
  detail: '',
  workspace: '',
  pane: ''
};

const EMPTY_FEED_ITEM: FeedItemModel = {
  id: '',
  sourceKind: 'agent',
  category: 'running',
  hostId: '',
  hostName: '',
  title: '',
  subtitle: '',
  detail: '',
  state: '',
  stateWord: '',
  age: '',
  activityAt: 0,
  needsYou: 0,
  unread: false,
  offline: false,
  paused: false,
  workspace: '',
  pane: '',
  botId: '',
  botSession: '',
  botAgent: '',
  agentType: '',
  avatarUri: '',
  mascot: '',
  avatarColor: '',
  avatarText: '',
  questionMultiSelect: false,
  row: EMPTY_HOME_ROW,
  actionStrip: null
};

@ComponentV2
export struct FeedActionCard {
  @Param item: FeedItemModel = EMPTY_FEED_ITEM;
  @Param embedded: boolean = false;
  @Event onOpenBody: () => void = () => {};
  @Event onSelectOption: (option: FeedQuickActionOption) => void = () => {};
  @Event onToggleOption: (optionId: string) => void = () => {};
  @Event onOpenCustomReply: (option: FeedQuickActionOption) => void = () => {};
  @Local private hovered: boolean = false;
  @Local private contextExpanded: boolean = false;

  private strip(): FeedCardActionStrip | null {
    return this.item.actionStrip;
  }

  private hasQuickActions(): boolean {
    const s = this.strip();
    if (!s) {
      return false;
    }
    return s.options.length > 0 || s.supportsOtherInput || s.supportsOpenChat || s.busy || s.errorText.length > 0;
  }

  private isNeedsYou(): boolean {
    return this.item.category === 'needs-you';
  }

  private isUnreadCompleted(): boolean {
    return this.item.category === 'unread';
  }

  private isFailedState(): boolean {
    return this.item.state === 'failed' || this.item.state === 'error';
  }

  private showStatusPill(): boolean {
    if (this.isFailedState() || this.item.offline || this.item.paused) {
      return true;
    }
    const s = this.strip();
    if (!s) {
      return false;
    }
    return s.kind === 'agent-approval'
      || s.kind === 'agent-question'
      || s.kind === 'bot-access-request';
  }

  private statusPillState(): OrcaLiveState {
    if (this.isFailedState()) {
      return 'error';
    }
    if (this.item.offline) {
      return 'offline';
    }
    if (this.item.paused) {
      return 'idle';
    }
    if (this.isNeedsYou()) {
      return 'needs_you';
    }
    return normalizeOrcaLiveState(this.resolvedDotState());
  }

  private statusPillLabel(): string {
    if (this.isFailedState()) {
      return this.item.stateWord || t('common.status.error');
    }
    if (this.item.offline) {
      return this.item.stateWord || t('common.status.offline');
    }
    if (this.item.paused) {
      return this.item.stateWord || t('common.status.idle');
    }
    const s = this.strip();
    if (s) {
      if (s.kind === 'agent-approval') {
        return t('home.feed.approval');
      }
      if (s.kind === 'agent-question') {
        return t('home.feed.question');
      }
      if (s.kind === 'bot-access-request') {
        return t('home.feed.access');
      }
    }
    if (this.item.stateWord) {
      return this.item.stateWord;
    }
    if (this.isNeedsYou()) {
      return t('home.feed.needsYou');
    }
    if (this.isUnreadCompleted()) {
      return t('home.feed.completedUnread');
    }
    return t('home.feed.working');
  }

  private resolvedDotState(): string {
    if (this.item.state === 'failed' || this.item.state === 'error') {
      return this.item.state;
    }
    if (this.isUnreadCompleted()) {
      return 'completed';
    }
    if (this.item.state) {
      return this.item.state;
    }
    return this.isNeedsYou() ? 'waiting' : 'working';
  }

  private visibleDetailText(): string {
    const pillLabel = this.showStatusPill() ? this.statusPillLabel() : '';
    const detail = stripMarkdownPreview(
      sanitizeActivityDetail(
        this.item.detail,
        pillLabel,
        this.item.category === 'running'
      )
    );
    const ctx = this.visibleContextText();
    if (detail && ctx) {
      const collapsedDetail = detail.replace(/\s+/g, ' ').trim();
      const collapsedCtx = ctx.replace(/\s+/g, ' ').trim();
      if (collapsedCtx === collapsedDetail || collapsedCtx.includes(collapsedDetail)) {
        return '';
      }
    }
    return detail;
  }

  private secondaryPromptText(): string {
    const s = this.strip();
    if (!s) {
      return '';
    }
    const p = stripMarkdownPreview(
      sanitizeActivityDetail(
        s.promptText,
        this.showStatusPill() ? this.statusPillLabel() : '',
        this.item.category === 'running'
      )
    );
    const d = this.visibleDetailText();
    if (!p) {
      return '';
    }
    if (!d || (p !== d && !d.includes(p))) {
      return p;
    }
    return '';
  }

  private visibleContextText(): string {
    const raw = (this.strip()?.contextText ?? '').trim();
    if (!raw) {
      return '';
    }
    const prompt = (this.strip()?.promptText ?? '').trim();
    if (prompt) {
      const collapsedRaw = raw.replace(/\s+/g, ' ').trim();
      const collapsedPrompt = prompt.replace(/\s+/g, ' ').trim();
      if (collapsedRaw === collapsedPrompt || collapsedPrompt.includes(collapsedRaw)) {
        return '';
      }
    }
    return raw;
  }

  private isApprovalContext(): boolean {
    return this.strip()?.kind === 'agent-approval';
  }

  private selectedOptionCount(): number {
    const s = this.strip();
    if (!s) {
      return 0;
    }
    let count = 0;
    for (const opt of s.options) {
      if (opt.selected) {
        count++;
      }
    }
    return count;
  }

  private isBusy(): boolean {
    return this.strip()?.busy === true;
  }

  private buildCustomReplyOption(): FeedQuickActionOption {
    return {
      id: FEED_CUSTOM_REPLY_OPTION_ID,
      label: t('home.feed.other'),
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    };
  }

  private buildSubmitMultiOption(): FeedQuickActionOption {
    return {
      id: FEED_SUBMIT_MULTI_OPTION_ID,
      label: t('home.feed.submit'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    };
  }

  private buildOpenChatOption(): FeedQuickActionOption {
    return {
      id: 'open-chat',
      label: this.item.sourceKind === 'agent'
        ? t('home.harmony.viewChat')
        : t('home.harmony.openChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    };
  }

  private isPrimaryOption(opt: FeedQuickActionOption): boolean {
    return (this.item.questionMultiSelect && opt.selected) || opt.tone === 'primary';
  }

  private optionPillBg(opt: FeedQuickActionOption): ResourceColor {
    if (this.isPrimaryOption(opt)) {
      return $r('app.color.orca_button_primary_bg');
    }
    return $r('app.color.orca_button_secondary_bg');
  }

  private optionPillTextColor(opt: FeedQuickActionOption): ResourceColor {
    if (this.isPrimaryOption(opt)) {
      return $r('app.color.orca_button_primary_fg');
    }
    if (opt.tone === 'danger') {
      return $r('app.color.orca_destructive');
    }
    return $r('app.color.orca_button_secondary_fg');
  }

  private optionBorderColor(opt: FeedQuickActionOption): ResourceColor {
    if (this.item.questionMultiSelect && opt.selected) {
      return $r('app.color.orca_blue');
    }
    if (opt.tone === 'danger') {
      return $r('app.color.orca_destructive');
    }
    if (opt.recommended || opt.tone === 'recommended') {
      return $r('app.color.orca_blue');
    }
    return $r('app.color.orca_border');
  }

  private accessibilitySummary(): string {
    const parts: string[] = [this.item.title, this.statusPillLabel()];
    if (this.item.subtitle) {
      parts.push(this.item.subtitle);
    }
    const detail = this.visibleDetailText();
    if (detail) {
      parts.push(detail);
    }
    if (this.item.age) {
      parts.push(this.item.age);
    }
    return parts.join(', ');
  }

  private shouldShowBotOpenChat(s: FeedCardActionStrip): boolean {
    return s.kind === 'bot-item-options'
      && s.options.some((o: FeedQuickActionOption) => o.id === FEED_BOT_SNOOZE_OPTION_ID)
      && s.supportsOpenChat;
  }

  private hasExtraTrailingControls(s: FeedCardActionStrip): boolean {
    return s.supportsOtherInput
      || (this.item.questionMultiSelect && (s.kind === 'agent-question' || s.kind === 'bot-item-options'))
      || this.shouldShowBotOpenChat(s);
  }

  private detailedOptions(s: FeedCardActionStrip): FeedQuickActionOption[] {
    return s.options.filter((o: FeedQuickActionOption) => o.detail.trim().length > 0);
  }

  private compactOptions(s: FeedCardActionStrip): FeedQuickActionOption[] {
    return s.options.filter((o: FeedQuickActionOption) => o.detail.trim().length === 0);
  }

  @Builder
  private avatarStatusDot() {
    Stack({ alignContent: Alignment.Center }) {
      StatusDot({
        state: this.resolvedDotState(),
        dotSize: 8
      })
    }
    .width(14)
    .height(14)
    .borderRadius(7)
    .backgroundColor($r('app.color.orca_card'))
    .border({ width: 1.5, color: $r('app.color.orca_card') })
    .translate({ x: 3, y: 3 })
  }

  @Builder
  private leadingAvatar() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (
        this.item.sourceKind === 'bot' ||
        this.item.sourceKind === 'bot-access' ||
        this.item.botId.length > 0 ||
        this.item.mascot.length > 0 ||
        this.item.avatarUri.length > 0
      ) {
        BotAvatarView({
          avatarUri: this.item.avatarUri || this.item.row.avatarUri || '',
          uploadBotId: this.item.row.uploadBotId ?? '',
          avatarVersion: this.item.row.avatarVersion ?? '',
          mascot: this.item.mascot || this.item.row.mascot || '',
          avatarColor: this.item.avatarColor || this.item.row.avatarColor || '',
          avatarText: this.item.avatarText || this.item.row.avatarText || '',
          avatarSize: 36
        })
      } else if (this.item.agentType && resolveAgentIcon(this.item.agentType) !== undefined) {
        Stack({ alignContent: Alignment.Center }) {
          Image(resolveAgentIcon(this.item.agentType) as Resource)
            .width(22)
            .height(22)
        }
        .width(36)
        .height(36)
        .borderRadius(OrcaRadius.SURFACE)
        .backgroundColor($r('app.color.orca_accent'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      } else {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(OrcaIcons.AGENT)
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_blue')])
        }
        .width(36)
        .height(36)
        .borderRadius(OrcaRadius.SURFACE)
        .backgroundColor($r('app.color.orca_accent'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }

      this.avatarStatusDot()
    }
    .width(38)
    .height(38)
  }

  @Builder
  private recommendedBadge(inverted: boolean = false) {
    Text(t('home.feed.recommended'))
      .fontSize($r('app.float.orca_badge_size'))
      .lineHeight($r('app.float.orca_badge_line'))
      .fontWeight(FontWeight.Medium)
      .fontColor(inverted ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_blue'))
      .backgroundColor(inverted ? $r('app.color.orca_translucent_fill') : $r('app.color.orca_card'))
      .borderRadius(OrcaRadius.PILL)
      .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
      .maxLines(1)
      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  @Builder
  private optionCapsuleContent(opt: FeedQuickActionOption) {
    Row({ space: OrcaSpacing.XSM }) {
      if (this.item.questionMultiSelect && opt.selected) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_button_primary_fg')])
      }
      Text(opt.label)
        .fontSize($r('app.float.orca_buttoncompact_size'))
        .lineHeight($r('app.float.orca_buttoncompact_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.optionPillTextColor(opt))
        .flexShrink(1)
        .constraintSize({ minWidth: 0 })
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      if (opt.recommended) {
        this.recommendedBadge(this.isPrimaryOption(opt))
      }
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private optionCapsuleButton(opt: FeedQuickActionOption) {
    Button({ type: ButtonType.Capsule }) {
      this.optionCapsuleContent(opt)
    }
    .constraintSize({ minHeight: OrcaTouch.COMPACT_CHIP, maxWidth: '100%' })
    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .backgroundColor(this.optionPillBg(opt))
    .border(this.isPrimaryOption(opt)
      ? { width: 0 }
      : { width: 0.6, color: this.optionBorderColor(opt) })
    .enabled(!this.isBusy())
    .opacity(this.isBusy() ? 0.6 : 1)
    .stateEffect(false)
    .stateStyles({
      normal: {
        .backgroundColor(this.optionPillBg(opt))
        .opacity(this.isBusy() ? 0.6 : 1)
      },
      pressed: {
        .backgroundColor(this.isPrimaryOption(opt)
          ? $r('app.color.orca_button_primary_bg')
          : $r('app.color.orca_pressed'))
        .opacity(this.isBusy() ? 0.6 : (this.isPrimaryOption(opt) ? 0.88 : 1))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      systemKits.haptics.impact('selection');
      if (opt.id === 'open-chat') {
        this.onOpenBody();
        return;
      }
      if (this.item.questionMultiSelect) {
        this.onToggleOption(opt.id);
      } else {
        this.onSelectOption(opt);
      }
    })
  }

  @Builder
  private optionDetailedPill(opt: FeedQuickActionOption) {
    Row({ space: OrcaSpacing.MD }) {
      if (this.item.questionMultiSelect) {
        Stack({ alignContent: Alignment.Center }) {
          if (opt.selected) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(OrcaIconSize.XS)
              .fontColor([$r('app.color.orca_button_primary_fg')])
          }
        }
        .width(20)
        .height(20)
        .borderRadius(OrcaRadius.TILE)
        .backgroundColor(opt.selected ? $r('app.color.orca_button_primary_bg') : $r('app.color.orca_card'))
        .border({
          width: opt.selected ? 0 : 1,
          color: $r('app.color.orca_border')
        })
      }

      Column({ space: OrcaSpacing.XXS }) {
        Row({ space: OrcaSpacing.XSM }) {
          Text(opt.label)
            .fontSize($r('app.float.orca_buttoncompact_size'))
            .lineHeight($r('app.float.orca_buttoncompact_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_button_secondary_fg'))
            .layoutWeight(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          if (opt.recommended) {
            this.recommendedBadge(false)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (opt.detail.trim().length > 0) {
          Text(opt.detail)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (!this.item.questionMultiSelect) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_muted')])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: OrcaTouch.ICON_BUTTON })
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .borderRadius(OrcaRadius.CONTROL)
    .backgroundColor($r('app.color.orca_button_secondary_bg'))
    .border({
      width: (opt.selected || opt.recommended) ? 1 : 0.5,
      color: (opt.selected || opt.recommended) ? $r('app.color.orca_blue') : $r('app.color.orca_border')
    })
    .enabled(!this.isBusy())
    .opacity(this.isBusy() ? 0.6 : 1)
    .stateStyles({
      normal: {
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      systemKits.haptics.impact('selection');
      if (opt.id === 'open-chat') {
        this.onOpenBody();
        return;
      }
      if (this.item.questionMultiSelect) {
        this.onToggleOption(opt.id);
      } else {
        this.onSelectOption(opt);
      }
    })
  }

  @Builder
  private otherReplyPill() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: OrcaSpacing.XSM }) {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_button_secondary_fg')])
        Text(t('home.feed.other'))
          .fontSize($r('app.float.orca_buttoncompact_size'))
          .lineHeight($r('app.float.orca_buttoncompact_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_button_secondary_fg'))
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(VerticalAlign.Center)
    }
    .constraintSize({ minHeight: OrcaTouch.COMPACT_CHIP, maxWidth: '100%' })
    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .backgroundColor($r('app.color.orca_button_secondary_bg'))
    .border({ width: 0.6, color: $r('app.color.orca_border') })
    .enabled(!this.isBusy())
    .opacity(this.isBusy() ? 0.6 : 1)
    .stateEffect(false)
    .stateStyles({
      normal: {
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      systemKits.haptics.impact('selection');
      this.onOpenCustomReply(this.buildCustomReplyOption());
    })
  }

  @Builder
  private multiSubmitPill() {
    Button({ type: ButtonType.Capsule }) {
      Text(
        this.selectedOptionCount() > 0
          ? t('home.feed.submitCount', buildI18nParams('count', this.selectedOptionCount()))
          : t('home.feed.submit')
      )
        .fontSize($r('app.float.orca_buttoncompact_size'))
        .lineHeight($r('app.float.orca_buttoncompact_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_button_primary_fg'))
        .maxLines(1)
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .constraintSize({ minHeight: OrcaTouch.COMPACT_CHIP, maxWidth: '100%' })
    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .backgroundColor($r('app.color.orca_button_primary_bg'))
    .enabled(!this.isBusy() && this.selectedOptionCount() > 0)
    .opacity((this.isBusy() || this.selectedOptionCount() === 0) ? 0.5 : 1)
    .stateEffect(false)
    .stateStyles({
      normal: {
        .opacity((this.isBusy() || this.selectedOptionCount() === 0) ? 0.5 : 1)
      },
      pressed: {
        .opacity((this.isBusy() || this.selectedOptionCount() === 0) ? 0.5 : 0.88)
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      systemKits.haptics.impact('medium');
      this.onSelectOption(this.buildSubmitMultiOption());
    })
  }

  @Builder
  private quickActionPills(s: FeedCardActionStrip | null) {
    if (s !== null) {
      Column({ space: OrcaSpacing.SM }) {
        if (s.busy) {
          OrcaLoadingBanner({
            message: t('home.feed.sending'),
            compact: true,
            inline: true
          })
        }

        if (s.errorText.trim().length > 0) {
          OrcaInlineBanner({
            message: s.errorText,
            tone: 'error',
            cardRadius: OrcaRadius.SURFACE
          })
        }

        if (s.kind === 'running-controls' && s.options.length === 0 && s.supportsOpenChat) {
          Row() {
            this.optionCapsuleButton(this.buildOpenChatOption())
          }
          .width('100%')
        } else {
          if (this.detailedOptions(s).length > 0) {
            Column({ space: OrcaSpacing.SM }) {
              ForEach(this.detailedOptions(s), (opt: FeedQuickActionOption, idx: number) => {
                this.optionDetailedPill(opt)
              }, (opt: FeedQuickActionOption, idx: number) => `detail-opt:${idx}:${opt.id}:${opt.selected ? 1 : 0}:${opt.recommended ? 1 : 0}`)
            }
            .width('100%')
          }

          if (this.compactOptions(s).length > 0 || this.hasExtraTrailingControls(s)) {
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) }
            }) {
              ForEach(this.compactOptions(s), (opt: FeedQuickActionOption, idx: number) => {
                this.optionCapsuleButton(opt)
              }, (opt: FeedQuickActionOption, idx: number) => `strip-opt:${idx}:${opt.id}:${opt.selected ? 1 : 0}:${opt.recommended ? 1 : 0}`)

              if (s.supportsOtherInput) {
                this.otherReplyPill()
              }
              if (this.item.questionMultiSelect && (s.kind === 'agent-question' || s.kind === 'bot-item-options')) {
                this.multiSubmitPill()
              }
              if (this.shouldShowBotOpenChat(s)) {
                this.optionCapsuleButton(this.buildOpenChatOption())
              }
            }
            .width('100%')
          }
        }
      }
      .width('100%')
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.XXS, bottom: OrcaSpacing.MD })
      .onClick(() => {
        // Isolated handler: keep quick-action whitespace taps from triggering onOpenBody
      })
    }
  }

  build() {
    Column() {
      // Message Body Area - tapping opens/inspects item
      Column({ space: OrcaSpacing.SM }) {
        Row({ space: OrcaSpacing.MD }) {
          this.leadingAvatar()

          Column({ space: OrcaSpacing.XS }) {
            Row({ space: OrcaSpacing.SM }) {
              Text(this.item.title)
                .layoutWeight(1)
                .fontSize($r('app.float.orca_rowtitle_size'))
                .lineHeight($r('app.float.orca_rowtitle_line'))
                .fontWeight((this.item.unread || this.isNeedsYou()) ? FontWeight.Bold : FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              if (this.item.age) {
                Text(this.item.age)
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.showStatusPill() || this.item.subtitle) {
              Row({ space: OrcaSpacing.XSM }) {
                if (this.showStatusPill()) {
                  OrcaActivityPill({
                    state: this.statusPillState(),
                    label: this.statusPillLabel(),
                    compact: true
                  })
                }

                if (this.item.subtitle) {
                  Text(this.item.subtitle)
                    .layoutWeight(1)
                    .fontSize($r('app.float.orca_meta_size'))
                    .lineHeight($r('app.float.orca_meta_line'))
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1)
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.visibleDetailText().length > 0) {
          Text(this.visibleDetailText())
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight($r('app.float.orca_rowsubtitle_line'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: OrcaSpacing.XXS })
            .width('100%')
        }

        if (this.secondaryPromptText().length > 0) {
          Text(this.secondaryPromptText())
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight($r('app.float.orca_rowsubtitle_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: this.visibleDetailText().length > 0 ? OrcaSpacing.XS : OrcaSpacing.XXS })
            .width('100%')
        }
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: OrcaSpacing.MD,
        bottom: (this.hasQuickActions() || this.visibleContextText().length > 0) ? OrcaSpacing.SM : OrcaSpacing.MD
      })
      .alignItems(HorizontalAlign.Start)
      .stateStyles({
        normal: {
          .backgroundColor(this.hovered ? $r('app.color.orca_accent') : (this.embedded ? Color.Transparent : $r('app.color.orca_card')))
        },
        pressed: {
          .backgroundColor($r('app.color.orca_pressed'))
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .hoverEffect(HoverEffect.Highlight)
      .onHover((isHover: boolean) => {
        this.hovered = isHover;
      })
      .accessibilityGroup(true)
      .accessibilityText(this.accessibilitySummary())
      .onClick(() => {
        systemKits.haptics.impact('selection');
        this.onOpenBody();
      })

      if (this.visibleContextText().length > 0) {
        Column({ space: OrcaSpacing.XS }) {
          if (this.isApprovalContext()) {
            Text(this.visibleContextText())
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontSize($r('app.float.orca_codedense_size'))
              .lineHeight($r('app.float.orca_codedense_line'))
              .fontColor($r('app.color.orca_answer_card_text_secondary'))
              .maxLines(this.contextExpanded ? 200 : 4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          } else {
            Text(this.visibleContextText())
              .fontSize($r('app.float.orca_footnote_size'))
              .lineHeight($r('app.float.orca_footnote_line'))
              .fontColor($r('app.color.orca_answer_card_text_secondary'))
              .maxLines(this.contextExpanded ? 200 : 4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }

          if (isFeedContextLong(this.visibleContextText())) {
            Row({ space: OrcaSpacing.XXS }) {
              Text(
                this.contextExpanded
                  ? t('home.feed.collapseContext')
                  : t('home.feed.expandContext')
              )
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
              SymbolGlyph(this.contextExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                .fontSize(OrcaIconSize.XS)
                .fontColor([$r('app.color.orca_blue')])
            }
            .padding({ top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
            .responseRegion({ x: -8, y: -10, width: '120%', height: OrcaTouch.ICON_BUTTON })
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.contextExpanded = !this.contextExpanded;
            })
          }
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .margin({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: this.hasQuickActions() ? OrcaSpacing.SM : OrcaSpacing.MD
        })
        .backgroundColor($r('app.color.orca_answer_card_inset'))
        .borderRadius(OrcaRadius.CONTROL)
        .alignItems(HorizontalAlign.Start)
      }

      // Seamless quick-action pills inside the same continuous rounded card
      if (this.hasQuickActions() && this.item.actionStrip !== null) {
        this.quickActionPills(this.item.actionStrip)
      }
    }
    .width('100%')
    .backgroundColor(this.embedded ? Color.Transparent : $r('app.color.orca_card'))
    .borderRadius(this.embedded ? 0 : $r('app.float.orca_radius_card'))
    .border(this.embedded ? { width: 0 } : { width: 0.5, color: $r('app.color.orca_border') })
    .clip(!this.embedded)
  }
}
