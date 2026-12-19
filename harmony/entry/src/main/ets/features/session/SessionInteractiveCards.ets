import { LengthMetrics } from '@kit.ArkUI';
import {
  buildPairedServerAskOptions,
  PairedServerAskDecision,
  PairedServerAskEntry,
  pairedServerAskEntryKey,
  PairedServerAskOption,
  shouldHideCollapseFooterForAsk
} from '../../application/host-paired-server-asks-service';
import { t } from '../../i18n/harmony-i18n';
import {
  ApprovalCard,
  ApprovalChoice,
  QuestionAnswer,
  QuestionCard,
  QuestionField,
  QuestionOption
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaImmersiveSurface } from '../../ui/OrcaImmersiveLight';
import { CARD_APPEAR_TRANSITION, SPRING_SMOOTH } from '../../ui/OrcaMotion';
import { OrcaPrimaryButton, OrcaStatusPill, OrcaTextField } from '../../ui/OrcaPrimitives';
import {
  contentMaxWidth,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';

interface TwoButtonApprovalSplit {
  allow: ApprovalChoice;
  deny: ApprovalChoice;
  moreOptions: ApprovalChoice[];
}

interface ApprovalSubjectView {
  kind: 'standard' | 'plan' | 'url';
  planText: string;
  planFilePath: string;
  urlHref: string;
  urlHost: string;
  urlSecure: boolean;
}

interface ParsedApprovalUrl {
  href: string;
  host: string;
  secure: boolean;
}

function parseSafeHttpUrl(raw: string): ParsedApprovalUrl | null {
  const trimmed = raw.trim();
  const match = /^(https?):\/\/([^\/\s?#]+)(?:[^\s]*)?$/i.exec(trimmed);
  if (!match) {
    return null;
  }
  const scheme = match[1].toLowerCase();
  const host = match[2].trim();
  if (!host) {
    return null;
  }
  return {
    href: trimmed,
    host: host,
    secure: scheme === 'https'
  };
}

function extractUrlFromText(text: string): ParsedApprovalUrl | null {
  if (!text) {
    return null;
  }
  const lines = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const candidate = parseSafeHttpUrl(lines[i]);
    if (candidate) {
      return candidate;
    }
  }
  const inlineMatch = /https?:\/\/[^\s<>"')]+/i.exec(text);
  if (inlineMatch) {
    return parseSafeHttpUrl(inlineMatch[0]);
  }
  return null;
}

function isUrlOpenChoice(choice: ApprovalChoice): boolean {
  const id = normalizeApprovalSendId(choice.send).toLowerCase();
  return id === 'open';
}

function classifyApprovalSubject(card: ApprovalCard): ApprovalSubjectView {
  const empty: ApprovalSubjectView = {
    kind: 'standard',
    planText: '',
    planFilePath: '',
    urlHref: '',
    urlHost: '',
    urlSecure: false
  };
  const rawRec = card as Object as Record<string, Object | undefined>;
  const subjectObj = rawRec['subject'] as Record<string, Object | undefined> | undefined;
  if (subjectObj && typeof subjectObj === 'object') {
    const subjKind = typeof subjectObj['kind'] === 'string' ? (subjectObj['kind'] as string) : '';
    if (subjKind === 'plan') {
      const planText = typeof subjectObj['text'] === 'string' && (subjectObj['text'] as string).trim().length > 0
        ? (subjectObj['text'] as string)
        : (card.detail || '');
      const planFilePath = typeof subjectObj['filePath'] === 'string' ? (subjectObj['filePath'] as string).trim() : '';
      return {
        kind: 'plan',
        planText: planText,
        planFilePath: planFilePath,
        urlHref: '',
        urlHost: '',
        urlSecure: false
      };
    }
    if (subjKind === 'url') {
      const rawUrl = typeof subjectObj['url'] === 'string' ? (subjectObj['url'] as string) : '';
      const parsed = parseSafeHttpUrl(rawUrl) ?? extractUrlFromText(card.detail);
      if (parsed) {
        return {
          kind: 'url',
          planText: '',
          planFilePath: '',
          urlHref: parsed.href,
          urlHost: parsed.host,
          urlSecure: parsed.secure
        };
      }
    }
  }

  const hasOpenOption = card.options.some((opt: ApprovalChoice) => isUrlOpenChoice(opt));
  if (hasOpenOption) {
    const parsed = extractUrlFromText(card.detail) ?? extractUrlFromText(card.title);
    if (parsed) {
      return {
        kind: 'url',
        planText: '',
        planFilePath: '',
        urlHref: parsed.href,
        urlHost: parsed.host,
        urlSecure: parsed.secure
      };
    }
  }

  if (card.inlineAllowed === false && card.detail && card.detail.trim().length > 0) {
    const urlCandidate = extractUrlFromText(card.detail);
    const titleLower = (card.title || '').toLowerCase();
    const looksLikeUrlTitle = titleLower.includes('url') || titleLower.includes('link') || titleLower.includes('open ');
    if (urlCandidate && (looksLikeUrlTitle || card.detail.trim() === urlCandidate.href)) {
      return {
        kind: 'url',
        planText: '',
        planFilePath: '',
        urlHref: urlCandidate.href,
        urlHost: urlCandidate.host,
        urlSecure: urlCandidate.secure
      };
    }
    const looksLikePlan =
      titleLower.includes('plan') ||
      titleLower.includes('计划') ||
      titleLower.includes('方案') ||
      /(?:^|\n)#{1,4}\s+/.test(card.detail) ||
      (/(?:^|\n)(?:[-*]|\d+\.)\s+/.test(card.detail) && card.detail.length > 60);
    if (looksLikePlan) {
      return {
        kind: 'plan',
        planText: card.detail,
        planFilePath: '',
        urlHref: '',
        urlHost: '',
        urlSecure: false
      };
    }
  }
  return empty;
}

function normalizeApprovalSendId(send: string): string {
  const trimmed = send.trim();
  const colonIdx = trimmed.lastIndexOf(':');
  return colonIdx >= 0 ? trimmed.slice(colonIdx + 1) : trimmed;
}

function isDenyChoice(choice: ApprovalChoice): boolean {
  const id = normalizeApprovalSendId(choice.send).toLowerCase();
  return id === 'deny' || id === 'decline' || id === 'reject_once' || id === 'reject';
}

function splitTwoButtonApproval(card: ApprovalCard): TwoButtonApprovalSplit | null {
  if (card.options.length < 2 || card.options.length > 4) {
    return null;
  }
  let allow: ApprovalChoice | null = null;
  let deny: ApprovalChoice | null = null;
  const moreOptions: ApprovalChoice[] = [];
  for (let i = 0; i < card.options.length; i++) {
    const opt = card.options[i];
    const id = normalizeApprovalSendId(opt.send).toLowerCase();
    if (!allow && (id === 'allow' || id === 'accept' || id === 'allow_once')) {
      allow = opt;
    } else if (!deny && (id === 'deny' || id === 'decline' || id === 'reject_once')) {
      deny = opt;
    } else if (
      id === 'allowforsession' ||
      id === 'acceptforsession' ||
      id === 'allow_always' ||
      id === 'cancel'
    ) {
      moreOptions.push(opt);
    } else {
      return null;
    }
  }
  if (!allow || !deny) {
    return null;
  }
  return {
    allow: allow,
    deny: deny,
    moreOptions: moreOptions
  };
}

@ComponentV2
export struct InlineApprovalCardsView {
  @Param cards: ApprovalCard[] = [];
  @Param sending: boolean = false;
  @Param chatFence: number = -1;
  @Param breakpoint: BreakpointType = 'sm';
  @Param language: string = 'en';
  @Param isDark: boolean = false;

  @Event onAnswer: (card: ApprovalCard, choice: ApprovalChoice, feedback?: string) => void = () => {};
  @Event onOpenLink: (url: string) => void = () => {};

  @Local private expandedDetailKeys: string[] = [];
  @Local private feedbackCardKey: string = '';
  @Local private feedbackDraft: string = '';

  private isZh(): boolean {
    return this.language.toLowerCase().startsWith('zh');
  }

  private cardKey(card: ApprovalCard): string {
    return `${card.dispatch ?? ''}:${card.itemId}:${card.revision}`;
  }

  private isDetailLong(detail: string): boolean {
    if (detail.length > 140) {
      return true;
    }
    let lines = 1;
    for (let i = 0; i < detail.length; i++) {
      if (detail.charCodeAt(i) === 10) {
        lines++;
        if (lines > 4) {
          return true;
        }
      }
    }
    return false;
  }

  private isDetailExpanded(card: ApprovalCard): boolean {
    return this.expandedDetailKeys.includes(this.cardKey(card));
  }

  private toggleDetailExpanded(card: ApprovalCard): void {
    const key = this.cardKey(card);
    systemKits.haptics.impact('selection');
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        if (this.expandedDetailKeys.includes(key)) {
          this.expandedDetailKeys = this.expandedDetailKeys.filter((k: string) => k !== key);
        } else {
          this.expandedDetailKeys = this.expandedDetailKeys.concat(key);
        }
      });
    } catch {
      if (this.expandedDetailKeys.includes(key)) {
        this.expandedDetailKeys = this.expandedDetailKeys.filter((k: string) => k !== key);
      } else {
        this.expandedDetailKeys = this.expandedDetailKeys.concat(key);
      }
    }
  }

  private isFeedbackOpen(card: ApprovalCard): boolean {
    return this.feedbackCardKey === this.cardKey(card);
  }

  private findDenyChoice(card: ApprovalCard): ApprovalChoice | null {
    for (let i = 0; i < card.options.length; i++) {
      if (isDenyChoice(card.options[i])) {
        return card.options[i];
      }
    }
    return null;
  }

  private toggleFeedbackForCard(card: ApprovalCard): void {
    const key = this.cardKey(card);
    systemKits.haptics.impact('selection');
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        if (this.feedbackCardKey === key) {
          this.feedbackCardKey = '';
          this.feedbackDraft = '';
        } else {
          this.feedbackCardKey = key;
          this.feedbackDraft = '';
        }
      });
    } catch {
      if (this.feedbackCardKey === key) {
        this.feedbackCardKey = '';
        this.feedbackDraft = '';
      } else {
        this.feedbackCardKey = key;
        this.feedbackDraft = '';
      }
    }
  }

  private submitDeclineWithFeedback(card: ApprovalCard, denyChoice: ApprovalChoice): void {
    const note = this.feedbackDraft.trim();
    if (!note || this.sending || (!card.dispatch && this.chatFence < 0)) {
      return;
    }
    this.feedbackCardKey = '';
    this.feedbackDraft = '';
    systemKits.haptics.impact('medium');
    this.onAnswer(card, denyChoice, note);
  }

  @Builder
  private overflowActionsMenu(card: ApprovalCard, choices: ApprovalChoice[]) {
    Menu() {
      ForEach(choices, (choice: ApprovalChoice) => {
        MenuItem({ content: choice.label })
          .enabled(!this.sending && (!!card.dispatch || this.chatFence >= 0))
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.onAnswer(card, choice);
          })
      }, (choice: ApprovalChoice) => choice.send + ':' + choice.label)
    }
  }

  @Builder
  private approvalCardView(card: ApprovalCard, split: TwoButtonApprovalSplit | null, subject: ApprovalSubjectView) {
    Column({ space: OrcaSpacing.SM }) {
      // Flush title row aligned with card edges; overflow menu holds secondary choices
      Row({ space: OrcaSpacing.SM }) {
        if (subject.kind === 'plan') {
          SymbolGlyph(OrcaIcons.PLAN)
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_blue')])
        } else if (subject.kind === 'url') {
          SymbolGlyph($r('sys.symbol.discover'))
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_blue')])
        } else {
          SymbolGlyph($r('sys.symbol.exclamationmark_shield_fill'))
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_question')])
        }
        Text(card.title)
          .layoutWeight(1)
          .fontSize($r('app.float.orca_rowtitle_size'))
          .lineHeight($r('app.float.orca_rowtitle_line'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (subject.kind === 'plan') {
          OrcaStatusPill({
            label: this.isZh() ? '计划' : 'Plan',
            tone: 'accent'
          })
        } else if (subject.kind === 'url') {
          OrcaStatusPill({
            label: subject.urlSecure ? 'HTTPS' : 'HTTP',
            tone: subject.urlSecure ? 'accent' : 'question'
          })
        }
        if (split !== null && split.moreOptions.length > 0) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width(32)
          .height(32)
          .responseRegion({ x: -6, y: -6, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
          .backgroundColor(Color.Transparent)
          .stateEffect(false)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .bindMenu(this.overflowActionsMenu(card, split.moreOptions))
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 24 })
      .alignItems(VerticalAlign.Center)

      if (subject.kind === 'plan' && subject.planText.trim().length > 0) {
        Column({ space: OrcaSpacing.XS }) {
          if (subject.planFilePath.length > 0) {
            Row({ space: OrcaSpacing.XS }) {
              SymbolGlyph($r('sys.symbol.doc_text'))
                .fontSize(OrcaIconSize.XS)
                .fontColor([$r('app.color.orca_muted')])
              Text(subject.planFilePath)
                .layoutWeight(1)
                .fontFamily(OrcaTypography.MONO_FAMILY)
                .fontSize($r('app.float.orca_badge_size'))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          Scroll() {
            MarkdownMessageView({
              content: subject.planText,
              isDark: this.isDark,
              fontSize: 14,
              role: 'plan',
              showBubble: false,
              quoteEnabled: false,
              onOpenLink: (url: string) => this.onOpenLink(url)
            })
          }
          .align(Alignment.TopStart)
          .constraintSize({ maxHeight: this.isDetailExpanded(card) ? 400 : 190 })
          .width('100%')

          if (this.isDetailLong(subject.planText)) {
            Row() {
              Text(
                this.isDetailExpanded(card)
                  ? (this.isZh() ? '收起计划' : 'Show less')
                  : (this.isZh() ? '展开完整计划' : 'Show full plan')
              )
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
                .padding({ top: 2, bottom: 2 })
                .responseRegion({ x: -8, y: -12, width: '125%', height: OrcaTouch.ICON_BUTTON })
                .onClick(() => this.toggleDetailExpanded(card))
              Blank()
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .backgroundColor($r('app.color.orca_answer_card_inset'))
        .borderRadius(OrcaRadius.CONTROL)
      } else if (subject.kind === 'url' && subject.urlHref.length > 0) {
        Column({ space: OrcaSpacing.XS }) {
          Row({ space: OrcaSpacing.SM }) {
            SymbolGlyph(subject.urlSecure ? $r('sys.symbol.lock_fill') : $r('sys.symbol.exclamationmark_triangle'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([
                subject.urlSecure ? $r('app.color.orca_green') : $r('app.color.orca_question')
              ])
            Text(subject.urlHost)
              .layoutWeight(1)
              .fontSize($r('app.float.orca_footnote_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.isZh() ? '打开预览' : 'Preview')
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_blue'))
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.onOpenLink(subject.urlHref);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(subject.urlHref)
            .width('100%')
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontSize($r('app.float.orca_codedense_size'))
            .lineHeight($r('app.float.orca_codedense_line'))
            .fontColor($r('app.color.orca_answer_card_text_secondary'))
            .maxLines(this.isDetailExpanded(card) ? 8 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .backgroundColor($r('app.color.orca_answer_card_inset'))
        .borderRadius(OrcaRadius.CONTROL)
        .onClick(() => {
          systemKits.haptics.impact('selection');
          this.onOpenLink(subject.urlHref);
        })
      } else if (card.detail) {
        Column({ space: OrcaSpacing.XS }) {
          Scroll() {
            Text(card.detail)
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontSize($r('app.float.orca_codedense_size'))
              .lineHeight($r('app.float.orca_codedense_line'))
              .fontColor($r('app.color.orca_answer_card_text_secondary'))
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }
          .align(Alignment.TopStart)
          .constraintSize({ maxHeight: this.isDetailExpanded(card) ? 320 : 108 })
          .width('100%')

          if (this.isDetailLong(card.detail)) {
            Row() {
              Text(
                this.isDetailExpanded(card)
                  ? (this.isZh() ? '收起' : 'Show less')
                  : (this.isZh() ? '查看完整命令' : 'Show full')
              )
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
                .padding({ top: 2, bottom: 2 })
                .responseRegion({ x: -8, y: -12, width: '120%', height: OrcaTouch.ICON_BUTTON })
                .onClick(() => this.toggleDetailExpanded(card))
              Blank()
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .backgroundColor($r('app.color.orca_answer_card_inset'))
        .borderRadius(OrcaRadius.CONTROL)
      }

      if (split !== null) {
        Row({ space: OrcaSpacing.SM }) {
          Button(split.deny.label, { type: ButtonType.Capsule })
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .fontSize($r('app.float.orca_buttoncompact_size'))
            .fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.orca_answer_card_row'))
            .fontColor($r('app.color.orca_answer_card_destructive_text'))
            .enabled(!this.sending && (!!card.dispatch || this.chatFence >= 0))
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(1) },
              pressed: { .opacity(0.84) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onAnswer(card, split.deny);
            })

          Button(split.allow.label, { type: ButtonType.Capsule })
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .fontSize($r('app.float.orca_buttoncompact_size'))
            .fontWeight(FontWeight.Bold)
            .backgroundColor($r('app.color.orca_button_primary_bg'))
            .fontColor($r('app.color.orca_button_primary_fg'))
            .enabled(!this.sending && (!!card.dispatch || this.chatFence >= 0))
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(1) },
              pressed: { .opacity(0.84) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onAnswer(card, split.allow);
            })
        }
        .width('100%')
        .margin({ top: OrcaSpacing.XXS })
      } else {
        Column({ space: OrcaSpacing.SM }) {
          ForEach(card.options, (choice: ApprovalChoice, idx: number) => {
            Button(choice.label, { type: ButtonType.Capsule })
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .fontWeight(!isDenyChoice(choice) && idx === 0 ? FontWeight.Bold : FontWeight.Medium)
              .backgroundColor(
                !isDenyChoice(choice) && idx === 0
                  ? $r('app.color.orca_button_primary_bg')
                  : $r('app.color.orca_answer_card_row')
              )
              .fontColor(
                isDenyChoice(choice)
                  ? $r('app.color.orca_answer_card_destructive_text')
                  : (idx === 0 ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_foreground'))
              )
              .enabled(!this.sending && (!!card.dispatch || this.chatFence >= 0))
              .stateEffect(false)
              .stateStyles({
                normal: { .opacity(1) },
                pressed: { .opacity(0.84) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                systemKits.haptics.impact('light');
                if (subject.kind === 'url' && subject.urlHref.length > 0 && isUrlOpenChoice(choice)) {
                  this.onOpenLink(subject.urlHref);
                }
                this.onAnswer(card, choice);
              })
          }, (choice: ApprovalChoice) => choice.send + choice.label)
        }
        .width('100%')
        .margin({ top: OrcaSpacing.XXS })
      }

      if (!card.dispatch && this.findDenyChoice(card) !== null) {
        if (this.isFeedbackOpen(card)) {
          Row({ space: OrcaSpacing.SM }) {
            Column() {
              OrcaTextField({
                value: this.feedbackDraft,
                placeholder: this.isZh() ? '告诉智能体改做什么…' : 'Tell the agent what to do instead…',
                maxLength: 500,
                fieldRadius: OrcaRadius.CONTROL,
                fieldBg: $r('app.color.orca_answer_card_inset'),
                onChange: (val: string) => {
                  this.feedbackDraft = val;
                }
              })
            }
            .layoutWeight(1)

            Button(this.isZh() ? '拒绝并发送' : 'Decline', { type: ButtonType.Capsule })
              .height(40)
              .padding({ left: 14, right: 14 })
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_answer_card_row'))
              .fontColor($r('app.color.orca_answer_card_destructive_text'))
              .enabled(!this.sending && this.chatFence >= 0 && this.feedbackDraft.trim().length > 0)
              .onClick(() => {
                const deny = this.findDenyChoice(card);
                if (deny) {
                  this.submitDeclineWithFeedback(card, deny);
                }
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: OrcaSpacing.XS })
        } else {
          Row() {
            Text(this.isZh() ? '附带说明拒绝…' : 'Decline with note…')
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .padding({ top: 2, bottom: 2 })
              .responseRegion({ x: -8, y: -10, width: '125%', height: OrcaTouch.ICON_BUTTON })
              .onClick(() => this.toggleFeedbackForCard(card))
            Blank()
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .padding(OrcaSpacing.LG)
    .borderRadius(OrcaRadius.CARD)
    .attributeModifier(orcaImmersiveSurface('card', false, 'hero', 'needs_you'))
    .alignItems(HorizontalAlign.Start)
    .transition(CARD_APPEAR_TRANSITION)
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.SM }) {
        ForEach(this.cards, (card: ApprovalCard) => {
          this.approvalCardView(card, splitTwoButtonApproval(card), classifyApprovalSubject(card))
        }, (card: ApprovalCard) => `${card.dispatch ?? ''}:${card.itemId}:${card.revision}`)
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
    }
    .align(Alignment.Top)
    .constraintSize({ maxHeight: '60%' })
    .width('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}

@ComponentV2
export struct InlineQuestionCardsView {
  @Param questions: QuestionCard[] = [];
  @Param sending: boolean = false;
  @Param chatFence: number = -1;
  @Param breakpoint: BreakpointType = 'sm';

  @Event onSubmitAnswers: (card: QuestionCard, answers: QuestionAnswer[]) => Promise<void> = async () => {};

  @Local private questionSelections: Record<string, string[]> = {};
  @Local private questionCustomInputs: Record<string, string> = {};
  @Local private skippedFieldKeys: string[] = [];
  @Local private submittingQuestionId: string = '';

  private questionFieldKey(cardItemId: string, fieldId: string): string {
    return `${cardItemId}:${fieldId}`;
  }

  private isFieldSkipped(cardItemId: string, fieldId: string): boolean {
    return this.skippedFieldKeys.includes(this.questionFieldKey(cardItemId, fieldId));
  }

  private setFieldSkipped(cardItemId: string, fieldId: string, skipped: boolean): void {
    systemKits.haptics.impact('selection');
    const key = this.questionFieldKey(cardItemId, fieldId);
    if (skipped) {
      if (!this.skippedFieldKeys.includes(key)) {
        this.skippedFieldKeys = this.skippedFieldKeys.concat(key);
      }
      const nextSelections: Record<string, string[]> = {};
      for (const k of Object.keys(this.questionSelections)) {
        if (k !== key) {
          nextSelections[k] = this.questionSelections[k];
        }
      }
      this.questionSelections = nextSelections;
      const nextInputs: Record<string, string> = {};
      for (const k of Object.keys(this.questionCustomInputs)) {
        if (k !== key) {
          nextInputs[k] = this.questionCustomInputs[k];
        }
      }
      this.questionCustomInputs = nextInputs;
    } else {
      this.skippedFieldKeys = this.skippedFieldKeys.filter((item: string) => item !== key);
    }
  }

  private isQuestionOptionSelected(cardItemId: string, fieldId: string, optionId: string): boolean {
    const key = this.questionFieldKey(cardItemId, fieldId);
    const selected = this.questionSelections[key];
    return Array.isArray(selected) && selected.includes(optionId);
  }

  private toggleQuestionOption(card: QuestionCard, field: QuestionField, option: QuestionOption): void {
    systemKits.haptics.impact('selection');
    const key = this.questionFieldKey(card.itemId, field.id);
    const current = this.questionSelections[key] ?? [];
    let nextList: string[];
    if (field.multiSelect) {
      if (current.includes(option.id)) {
        nextList = current.filter((id: string) => id !== option.id);
      } else {
        nextList = current.concat(option.id);
      }
    } else {
      nextList = current.includes(option.id) ? [] : [option.id];
    }
    const nextMap: Record<string, string[]> = {};
    for (const k of Object.keys(this.questionSelections)) {
      if (k !== key) {
        nextMap[k] = this.questionSelections[k];
      }
    }
    nextMap[key] = nextList;
    this.questionSelections = nextMap;
    if (nextList.length > 0 && this.skippedFieldKeys.includes(key)) {
      this.skippedFieldKeys = this.skippedFieldKeys.filter((item: string) => item !== key);
    }
  }

  private updateQuestionCustomInput(cardItemId: string, fieldId: string, value: string): void {
    const key = this.questionFieldKey(cardItemId, fieldId);
    const nextMap: Record<string, string> = {};
    for (const k of Object.keys(this.questionCustomInputs)) {
      if (k !== key) {
        nextMap[k] = this.questionCustomInputs[k];
      }
    }
    nextMap[key] = value;
    this.questionCustomInputs = nextMap;
    if (value.trim().length > 0 && this.skippedFieldKeys.includes(key)) {
      this.skippedFieldKeys = this.skippedFieldKeys.filter((item: string) => item !== key);
    }
  }

  private canSubmitQuestionCard(card: QuestionCard): boolean {
    if (this.submittingQuestionId === card.itemId || this.sending || this.chatFence < 0) {
      return false;
    }
    let answeredCount = 0;
    for (const field of card.questions) {
      const key = this.questionFieldKey(card.itemId, field.id);
      const selected = this.questionSelections[key] ?? [];
      const custom = (this.questionCustomInputs[key] ?? '').trim();
      const skipped = this.skippedFieldKeys.includes(key) && field.skippable;
      if (selected.length > 0 || custom.length > 0) {
        answeredCount++;
      } else if (!field.skippable && !skipped) {
        return false;
      }
    }
    return card.questions.length > 0 && answeredCount > 0;
  }

  private fieldHasDetailedOptions(field: QuestionField): boolean {
    return field.options.some((opt: QuestionOption) => opt.description.trim().length > 0);
  }

  private async submitQuestionCard(card: QuestionCard): Promise<void> {
    if (this.chatFence < 0) {
      return;
    }
    const answers: QuestionAnswer[] = [];
    for (const field of card.questions) {
      const key = this.questionFieldKey(card.itemId, field.id);
      const selected = this.questionSelections[key] ?? [];
      const custom = (this.questionCustomInputs[key] ?? '').trim();
      if (selected.length === 0 && !custom && field.skippable) {
        continue;
      }
      const ans: QuestionAnswer = {
        questionId: field.id,
        optionIds: custom.length > 0 && !field.multiSelect ? [] : selected
      };
      if (custom.length > 0) {
        ans.other = custom;
      }
      answers.push(ans);
    }
    if (answers.length === 0) {
      return;
    }
    this.submittingQuestionId = card.itemId;
    systemKits.haptics.impact('medium');
    try {
      await this.onSubmitAnswers(card, answers);
    } finally {
      this.submittingQuestionId = '';
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        ForEach(this.questions, (card: QuestionCard) => {
          Column({ space: 10 }) {
            Row({ space: OrcaSpacing.SM }) {
              SymbolGlyph($r('sys.symbol.questionmark_circle_fill'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_blue')])
              OrcaStatusPill({
                label: t('session.screen.questionBadge'),
                tone: 'accent',
                solid: true
              })
              Text(card.question || t('session.screen.questionFallbackPrompt'))
                .layoutWeight(1)
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            ForEach(card.questions, (field: QuestionField) => {
              if (card.questions.length > 1 && field.skippable && this.isFieldSkipped(card.itemId, field.id)) {
                Row({ space: OrcaSpacing.SM }) {
                  SymbolGlyph($r('sys.symbol.minus'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_muted')])
                  Text(`${field.header || field.question}: ${t('session.screen.skipped')}`)
                    .layoutWeight(1)
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(t('session.screen.change'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_blue'))
                    .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                    .responseRegion({ x: -8, y: -12, width: '130%', height: OrcaTouch.ICON_BUTTON })
                    .onClick(() => this.setFieldSkipped(card.itemId, field.id, false))
                }
                .width('100%')
                .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
                .backgroundColor($r('app.color.orca_chat_panel'))
                .borderRadius(OrcaRadius.CONTROL)
                .alignItems(VerticalAlign.Center)
              } else {
                Column({ space: OrcaSpacing.SM }) {
                  if (card.questions.length > 1 || (field.question && field.question !== card.question)) {
                    Row({ space: OrcaSpacing.SM }) {
                      Text(field.question)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                      if (card.questions.length > 1 && field.skippable) {
                        Text(t('session.screen.skip'))
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_muted'))
                          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                          .borderRadius(OrcaRadius.PILL)
                          .backgroundColor($r('app.color.orca_composer_control'))
                          .responseRegion({ x: -6, y: -12, width: '120%', height: OrcaTouch.ICON_BUTTON })
                          .accessibilityText(t('session.screen.skipQuestion'))
                          .onClick(() => this.setFieldSkipped(card.itemId, field.id, true))
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }
                  if (this.fieldHasDetailedOptions(field)) {
                    Column({ space: OrcaSpacing.SM }) {
                      ForEach(field.options, (option: QuestionOption) => {
                        Row({ space: OrcaSpacing.MD }) {
                          if (field.multiSelect) {
                            Stack({ alignContent: Alignment.Center }) {
                              if (this.isQuestionOptionSelected(card.itemId, field.id, option.id)) {
                                SymbolGlyph($r('sys.symbol.checkmark'))
                                  .fontSize(OrcaIconSize.XS)
                                  .fontColor([$r('app.color.orca_button_primary_fg')])
                              }
                            }
                            .width(20)
                            .height(20)
                            .borderRadius(OrcaRadius.TILE)
                            .backgroundColor(
                              this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                                ? $r('app.color.orca_button_primary_bg')
                                : $r('app.color.orca_card')
                            )
                            .border({
                              width: this.isQuestionOptionSelected(card.itemId, field.id, option.id) ? 0 : 1,
                              color: $r('app.color.orca_border')
                            })
                          }

                          Column({ space: OrcaSpacing.XXS }) {
                            Row({ space: OrcaSpacing.XSM }) {
                              Text(option.label + (option.recommended ? t('session.screen.recommendedSuffix') : ''))
                                .fontSize($r('app.float.orca_buttoncompact_size'))
                                .lineHeight($r('app.float.orca_buttoncompact_line'))
                                .fontWeight(
                                  this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                                    ? FontWeight.Bold
                                    : FontWeight.Medium
                                )
                                .fontColor($r('app.color.orca_foreground'))
                                .layoutWeight(1)
                            }
                            .width('100%')

                            if (option.description.trim().length > 0) {
                              Text(option.description)
                                .fontSize($r('app.float.orca_meta_size'))
                                .lineHeight($r('app.float.orca_meta_line'))
                                .fontColor($r('app.color.orca_muted'))
                                .width('100%')
                            }
                          }
                          .layoutWeight(1)
                          .alignItems(HorizontalAlign.Start)

                          if (!field.multiSelect && this.isQuestionOptionSelected(card.itemId, field.id, option.id)) {
                            SymbolGlyph($r('sys.symbol.checkmark'))
                              .fontSize(OrcaIconSize.SM)
                              .fontColor([$r('app.color.orca_blue')])
                          }
                        }
                        .width('100%')
                        .constraintSize({ minHeight: OrcaTouch.ICON_BUTTON })
                        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                        .borderRadius(OrcaRadius.CONTROL)
                        .backgroundColor(
                          this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                            ? $r('app.color.orca_selected')
                            : $r('app.color.orca_composer_control')
                        )
                        .border({
                          width: (option.recommended || this.isQuestionOptionSelected(card.itemId, field.id, option.id)) ? 1 : 0.5,
                          color: (option.recommended || this.isQuestionOptionSelected(card.itemId, field.id, option.id))
                            ? $r('app.color.orca_blue')
                            : $r('app.color.orca_composer_border')
                        })
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                        .onClick(() => this.toggleQuestionOption(card, field, option))
                      }, (option: QuestionOption) => `${field.id}:d:${option.id}`)
                    }
                    .width('100%')
                  } else {
                    Flex({
                      wrap: FlexWrap.Wrap,
                      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
                    }) {
                      ForEach(field.options, (option: QuestionOption) => {
                        Button({ type: ButtonType.Capsule }) {
                          Row({ space: 5 }) {
                            if (this.isQuestionOptionSelected(card.itemId, field.id, option.id)) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(OrcaIconSize.SM)
                                .fontColor([$r('app.color.orca_button_primary_fg')])
                            }
                            Text(option.label + (option.recommended ? t('session.screen.recommendedSuffix') : ''))
                              .fontSize($r('app.float.orca_buttoncompact_size'))
                              .fontWeight(
                                this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                                  ? FontWeight.Bold
                                  : FontWeight.Medium
                              )
                              .fontColor(
                                this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                                  ? $r('app.color.orca_button_primary_fg')
                                  : $r('app.color.orca_foreground')
                              )
                              .flexShrink(1)
                              .constraintSize({ minWidth: 0 })
                          }
                          .alignItems(VerticalAlign.Center)
                        }
                        .constraintSize({ minHeight: 38, maxWidth: '100%' })
                        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                        .responseRegion({ x: 0, y: -3, width: '100%', height: OrcaTouch.ICON_BUTTON })
                        .backgroundColor(
                          this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                            ? $r('app.color.orca_button_primary_bg')
                            : $r('app.color.orca_composer_control')
                        )
                        .border({
                          width: option.recommended && !this.isQuestionOptionSelected(card.itemId, field.id, option.id) ? 1 : 0.5,
                          color: option.recommended || this.isQuestionOptionSelected(card.itemId, field.id, option.id)
                            ? $r('app.color.orca_blue')
                            : $r('app.color.orca_composer_border')
                        })
                        .stateEffect(false)
                        .stateStyles({
                          normal: { .opacity(1) },
                          pressed: { .opacity(0.84) }
                        })
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                        .onClick(() => this.toggleQuestionOption(card, field, option))
                      }, (option: QuestionOption) => `${field.id}:${option.id}`)
                    }
                    .width('100%')
                  }

                  if (field.freeTextSupported || field.options.length === 0) {
                    OrcaTextField({
                      value: this.questionCustomInputs[this.questionFieldKey(card.itemId, field.id)] ?? '',
                      placeholder: field.placeholder || t('session.screen.customAnswerPlaceholder'),
                      fieldHeight: 44,
                      fieldRadius: OrcaRadius.SURFACE,
                      onChange: (val: string) => this.updateQuestionCustomInput(card.itemId, field.id, val)
                    })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
            }, (field: QuestionField) => `${card.itemId}:${field.id}`)

            OrcaPrimaryButton({
              label: this.submittingQuestionId === card.itemId
                ? t('session.screen.submitting')
                : t('session.screen.submitAnswer'),
              buttonHeight: 44,
              isEnabled: this.canSubmitQuestionCard(card),
              loading: this.submittingQuestionId === card.itemId,
              onTap: () => {
                void this.submitQuestionCard(card);
              }
            })
          }
          .width('100%')
          .padding(14)
          .borderRadius(OrcaRadius.CARD)
          .attributeModifier(orcaImmersiveSurface('card', false, 'hero', 'needs_you'))
          .alignItems(HorizontalAlign.Start)
          .transition(CARD_APPEAR_TRANSITION)
        }, (card: QuestionCard) => card.itemId)
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
    }
    .align(Alignment.Top)
    .constraintSize({ maxHeight: '60%' })
    .width('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}

@ComponentV2
export struct InlinePairedServerAsksView {
  @Param entries: PairedServerAskEntry[] = [];
  @Param decidingKey: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param language: string = 'en';

  @Event onDecide: (entry: PairedServerAskEntry, decision: PairedServerAskDecision) => void = () => {};

  @Local private collapsedKeys: string[] = [];

  private isZh(): boolean {
    return this.language.toLowerCase().startsWith('zh');
  }

  private optionLabel(opt: PairedServerAskOption): string {
    if (!this.isZh()) {
      return opt.fallbackLabel;
    }
    if (opt.decision === 'once') {
      return '仅本次允许';
    }
    if (opt.decision === 'allow' || opt.decision === 'always') {
      return '始终允许';
    }
    if (opt.decision === 'not_now') {
      return '暂不处理';
    }
    if (opt.decision === 'deny') {
      return '拒绝';
    }
    return opt.fallbackLabel;
  }

  private isCollapsed(entry: PairedServerAskEntry): boolean {
    if (shouldHideCollapseFooterForAsk(entry.card)) {
      return false;
    }
    return this.collapsedKeys.includes(pairedServerAskEntryKey(entry.hostId, entry.card.messageId));
  }

  private toggleCollapse(entry: PairedServerAskEntry): void {
    const key = pairedServerAskEntryKey(entry.hostId, entry.card.messageId);
    systemKits.haptics.impact('selection');
    if (this.collapsedKeys.includes(key)) {
      this.collapsedKeys = this.collapsedKeys.filter((k: string) => k !== key);
    } else {
      this.collapsedKeys = this.collapsedKeys.concat(key);
    }
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.SM }) {
        ForEach(this.entries, (entry: PairedServerAskEntry) => {
          Column({ space: OrcaSpacing.SM }) {
            Row({ space: OrcaSpacing.SM }) {
              SymbolGlyph($r('sys.symbol.exclamationmark_shield_fill'))
                .fontSize(OrcaIconSize.MD)
                .fontColor([$r('app.color.orca_question')])
              Text(
                `${entry.card.botName || 'Bot'} · ${entry.card.sourceServerName || (this.isZh() ? '已配对设备' : 'Paired server')}`
              )
                .layoutWeight(1)
                .fontSize($r('app.float.orca_rowtitle_size'))
                .lineHeight($r('app.float.orca_rowtitle_line'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (entry.card.delivered === true) {
                OrcaStatusPill({
                  label: this.isZh() ? '已送达' : 'Delivered',
                  tone: 'done'
                })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (!this.isCollapsed(entry)) {
              if (entry.card.prompt) {
                Text(entry.card.prompt)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .lineHeight($r('app.float.orca_footnote_line'))
                  .fontColor($r('app.color.orca_answer_card_text_secondary'))
                  .copyOption(CopyOptions.LocalDevice)
                  .width('100%')
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                  .backgroundColor($r('app.color.orca_answer_card_inset'))
                  .borderRadius(OrcaRadius.CONTROL)
              }

              Flex({
                wrap: FlexWrap.Wrap,
                space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) }
              }) {
                ForEach(buildPairedServerAskOptions(entry.card), (opt: PairedServerAskOption) => {
                  Button(this.optionLabel(opt), { type: ButtonType.Capsule })
                    .flexGrow(1)
                    .constraintSize({ minHeight: 40, minWidth: 96 })
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                    .fontSize($r('app.float.orca_buttoncompact_size'))
                    .fontWeight(opt.tone === 'primary' ? FontWeight.Bold : FontWeight.Medium)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .backgroundColor(
                      opt.tone === 'primary'
                        ? $r('app.color.orca_button_primary_bg')
                        : $r('app.color.orca_answer_card_row')
                    )
                    .fontColor(
                      opt.tone === 'primary'
                        ? $r('app.color.orca_button_primary_fg')
                        : (opt.decision === 'deny'
                          ? $r('app.color.orca_answer_card_destructive_text')
                          : (opt.tone === 'neutral' ? $r('app.color.orca_muted') : $r('app.color.orca_foreground')))
                    )
                    .enabled(
                      this.decidingKey !== pairedServerAskEntryKey(entry.hostId, entry.card.messageId)
                    )
                    .stateEffect(false)
                    .stateStyles({
                      normal: { .opacity(1) },
                      pressed: { .opacity(0.84) }
                    })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                    .onClick(() => {
                      systemKits.haptics.impact('light');
                      this.onDecide(entry, opt.decision);
                    })
                }, (opt: PairedServerAskOption) => `${entry.hostId}:${entry.card.messageId}:${opt.decision}`)
              }
              .width('100%')
              .margin({ top: OrcaSpacing.XXS })
            }

            if (!shouldHideCollapseFooterForAsk(entry.card)) {
              Row() {
                Text(
                  this.isCollapsed(entry)
                    ? (this.isZh() ? '展开请求' : 'Show request')
                    : (this.isZh() ? '暂不处理' : 'Not now')
                )
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted'))
                  .padding({ top: 2, bottom: 2 })
                  .onClick(() => this.toggleCollapse(entry))
                Blank()
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(OrcaRadius.CARD)
          .attributeModifier(orcaImmersiveSurface('card', false, 'hero', 'needs_you'))
          .alignItems(HorizontalAlign.Start)
          .transition(CARD_APPEAR_TRANSITION)
        }, (entry: PairedServerAskEntry) => `${pairedServerAskEntryKey(entry.hostId, entry.card.messageId)}:${entry.card.delivered === true ? 'd' : 'p'}`)
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
    }
    .align(Alignment.Top)
    .constraintSize({ maxHeight: '60%' })
    .width('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}
