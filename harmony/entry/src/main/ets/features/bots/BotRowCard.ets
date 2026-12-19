import { sanitizeActivityDetail } from '../../application/activity-ranking';
import { formatBotCountBadge } from '../../application/bot-management-service';
import { stripMarkdownPreview } from '../home/FeedActionCard';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaStatusPill } from '../../ui/OrcaPrimitives';
import { OrcaActivityPill, normalizeOrcaLiveState } from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  responsiveRowTitleLine,
  responsiveRowTitleSize,
  responsiveSecondaryLine,
  responsiveSecondarySize
} from '../../ui/OrcaTheme';
import { BotAvatarView, StatusDot } from '../../ui/StatusViews';

const EMPTY_BOT_ROW: HomeRow = {
  title: '',
  detail: '',
  workspace: '',
  pane: ''
};

@ComponentV2
export struct BotRowCard {
  @Param row: HomeRow = EMPTY_BOT_ROW;
  @Param showComputerSubtitle: boolean = false;
  @Param computerSubtitleOverride: string = '';
  @Param first: boolean = false;
  @Param last: boolean = false;
  @Param embedded: boolean = false;
  @Param dimmed: boolean = false;
  @Param useHostOffline: boolean = false;
  @Param hostOffline: boolean = false;
  @Param isSelected: boolean = false;
  @Param breakpoint: BreakpointType = 'sm';
  @Param expandable: boolean = false;
  @Param expanded: boolean = false;
  @Param expandLoading: boolean = false;
  @Event onSelect: () => void = () => {};
  @Event onLongPress: () => void = () => {};
  @Event onToggleExpand: () => void = () => {};
  @Local private hovered: boolean = false;

  private isRowOffline(): boolean {
    return this.useHostOffline ? this.hostOffline : (this.dimmed || this.row.offline === true);
  }

  private isRowDimmed(): boolean {
    return this.isRowOffline() || this.row.paused === true;
  }

  private resolvedDotState(): string {
    const raw = this.row.dot || this.row.state || '';
    if (!raw || raw === 'active' || raw === 'done' || raw === 'idle' || raw === 'inactive') {
      return '';
    }
    return raw;
  }

  private isActiveRunning(): boolean {
    if (this.isRowOffline() || this.row.paused) {
      return false;
    }
    const raw = (this.row.state || this.row.dot || '').toLowerCase();
    return raw === 'working' || raw === 'monitoring' || raw === 'running';
  }

  private computerSubtitle(): string {
    if (!this.showComputerSubtitle) {
      return '';
    }
    return this.computerSubtitleOverride || this.row.desktopName || this.row.place || '';
  }

  private resolvedBotAgent(): string {
    return (this.row.botAgent || this.row.agentType || '').trim();
  }

  private metadataLine(): string {
    const parts: string[] = [];
    const agent = this.resolvedBotAgent();
    if (agent) {
      parts.push(agent);
    }
    const hostLabel = this.computerSubtitle();
    if (hostLabel) {
      parts.push(hostLabel);
    }
    return parts.join(' · ');
  }

  private visibleStateWord(): string {
    const word = (this.row.stateWord || '').trim();
    if (!word) {
      return '';
    }
    if (!this.isRowOffline() &&
      (word === 'Offline' || word === t('bots.harmony.row.offline'))) {
      return '';
    }
    return word;
  }

  private isIdleFallback(): boolean {
    return !this.isActiveRunning() &&
      !(this.row.detail && this.row.detail.trim().length > 0) &&
      !this.row.paused &&
      !this.isRowOffline() &&
      this.visibleStateWord().length === 0;
  }

  private resolvedAgentIcon(): Resource | undefined {
    return resolveAgentIcon(this.resolvedBotAgent());
  }

  private previewText(): string {
    const rowOffline = this.isRowOffline();
    const pausedPillShown = this.row.paused === true && !((this.row.needsYou ?? 0) > 0 && !rowOffline);
    const runningPillShown = this.isActiveRunning() && (this.row.needsYou ?? 0) <= 0;
    const pillLabel = runningPillShown ? (this.row.stateWord || t('common.status.working')) : '';
    const detail = stripMarkdownPreview(sanitizeActivityDetail(this.row.detail, pillLabel, runningPillShown));
    if (detail.length > 0) {
      if (pausedPillShown) {
        const lower = detail.trim().toLowerCase();
        if (lower === 'paused' || lower === t('bots.harmony.row.paused').trim().toLowerCase()) {
          return '';
        }
      }
      return detail;
    }
    if (this.row.paused) {
      return pausedPillShown ? '' : t('bots.harmony.row.paused');
    }
    if (rowOffline) {
      return t('bots.harmony.row.offline');
    }
    if (runningPillShown) {
      return '';
    }
    const stateWord = this.visibleStateWord();
    if (stateWord.length > 0) {
      return stateWord;
    }
    return t('common.status.idle');
  }

  private combinedAccessibilityText(): string {
    const rowOffline = this.isRowOffline();
    const parts: string[] = [];
    if (this.row.title) {
      parts.push(this.row.title);
    }
    const meta = this.metadataLine();
    if (meta) {
      parts.push(meta);
    }
    if (this.row.paused) {
      parts.push(t('bots.harmony.row.paused'));
    } else if (rowOffline) {
      parts.push(t('bots.harmony.row.offline'));
    }
    if ((this.row.needsYou ?? 0) > 0 && !rowOffline) {
      const p: I18nParams = {};
      p['count'] = this.row.needsYou ?? 0;
      parts.push(t('bots.harmony.row.needsYouCount', p));
    }
    if (this.row.unread) {
      parts.push(t('bots.harmony.row.unread'));
    }
    const preview = this.previewText();
    if (preview) {
      parts.push(preview);
    }
    if (this.row.age) {
      parts.push(this.row.age);
    }
    return parts.join(', ');
  }

  build() {
    Row({ space: OrcaSpacing.MD }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        BotAvatarView({
          avatarUri: this.row.avatarUri ?? '',
          uploadBotId: this.row.uploadBotId ?? '',
          avatarVersion: this.row.avatarVersion ?? '',
          mascot: this.row.mascot ?? '',
          avatarColor: this.row.avatarColor ?? '',
          avatarText: this.row.avatarText ?? '',
          avatarSize: 32
        })
          .opacity(this.isRowDimmed() ? 0.55 : 1)

        if (this.resolvedDotState().length > 0) {
          Stack({ alignContent: Alignment.Center }) {
            StatusDot({
              state: this.resolvedDotState(),
              dotSize: 8
            })
          }
          .width(14)
          .height(14)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_card'))
          .border({ width: 1.5, color: $r('app.color.orca_card') })
          .translate({ x: 3, y: 3 })
        }
      }
      .width(34)
      .height(34)
      .margin({ top: OrcaSpacing.XXS })

      Column({ space: 3 }) {
        Row({ space: OrcaSpacing.XSM }) {
          if (this.row.unread && !this.isRowDimmed()) {
            Row()
              .width(7)
              .height(7)
              .borderRadius(99)
              .backgroundColor($r('app.color.orca_blue'))
          }

          Text(this.row.title)
            .layoutWeight(1)
            .fontSize(responsiveRowTitleSize(this.breakpoint))
            .lineHeight(responsiveRowTitleLine(this.breakpoint))
            .fontWeight(this.row.unread ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.isRowDimmed() ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
            .opacity(this.isRowDimmed() ? 0.78 : 1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.row.age && this.row.age.length > 0) {
            Text(this.row.age)
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .opacity(this.isRowDimmed() ? 0.7 : 1)
          }

          if ((this.row.needsYou ?? 0) > 0 && !this.isRowOffline()) {
            OrcaActivityPill({
              state: 'needs_you',
              label: formatBotCountBadge(this.row.needsYou ?? 0),
              solid: true,
              compact: true
            })
          } else if (this.row.paused) {
            OrcaStatusPill({
              label: t('bots.harmony.row.paused'),
              tone: 'muted'
            })
          } else if (this.isActiveRunning()) {
            OrcaActivityPill({
              state: normalizeOrcaLiveState(this.row.state || this.row.dot || 'working'),
              label: this.row.stateWord || '',
              compact: true
            })
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 22 })
        .alignItems(VerticalAlign.Center)

        if (this.previewText().length > 0) {
          Text(this.previewText())
            .width('100%')
            .fontSize(responsiveSecondarySize(this.breakpoint))
            .lineHeight(responsiveSecondaryLine(this.breakpoint))
            .fontColor(
              this.row.asking && !this.isRowDimmed()
                ? $r('app.color.orca_question_text')
                : (this.row.unread && !this.isRowDimmed()
                  ? $r('app.color.orca_foreground')
                  : (this.isIdleFallback()
                    ? $r('app.color.orca_text_tertiary')
                    : $r('app.color.orca_muted')))
            )
            .fontWeight(
              (this.row.asking || this.row.unread) && !this.isRowDimmed()
                ? FontWeight.Medium
                : FontWeight.Normal
            )
            .opacity(this.isRowDimmed() ? 0.7 : 1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        if (this.metadataLine().length > 0) {
          Row({ space: OrcaSpacing.XSM }) {
            if (this.resolvedAgentIcon() !== undefined) {
              Image(this.resolvedAgentIcon() as Resource)
                .width(OrcaIconSize.SM)
                .height(OrcaIconSize.SM)
                .opacity(this.isRowDimmed() ? 0.7 : 1)
            }
            Text(this.metadataLine())
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontColor($r('app.color.orca_muted'))
              .opacity(this.isRowDimmed() ? 0.7 : 1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.expandable) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.expandLoading) {
            LoadingProgress()
              .width(OrcaIconSize.SM)
              .height(OrcaIconSize.SM)
              .color($r('app.color.orca_muted'))
          } else {
            SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([$r('app.color.orca_muted')])
          }
        }
        .width(28)
        .height(28)
        .borderRadius(OrcaRadius.PILL)
        .backgroundColor(this.expanded ? $r('app.color.orca_accent') : Color.Transparent)
        .margin({ top: OrcaSpacing.XXS })
        .responseRegion({ x: -8, y: -8, width: 44, height: 44 })
        .accessibilityText(this.expanded ? t('bots.harmony.row.collapseChats') : t('bots.harmony.row.expandChats'))
        .onClick(() => {
          systemKits.haptics.impact('selection');
          this.onToggleExpand();
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: this.breakpoint === 'sm' ? 56 : 62 })
    .padding({
      left: this.isSelected ? (this.breakpoint === 'sm' ? 9 : 13) : (this.breakpoint === 'sm' ? OrcaSpacing.MD : OrcaSpacing.LG),
      right: this.breakpoint === 'sm' ? OrcaSpacing.MD : OrcaSpacing.LG,
      top: this.breakpoint === 'sm' ? OrcaSpacing.SM : 10,
      bottom: this.breakpoint === 'sm' ? OrcaSpacing.SM : 10
    })
    .backgroundColor(
      this.isSelected
        ? $r('app.color.orca_selected')
        : (this.hovered ? $r('app.color.orca_accent') : (this.embedded ? Color.Transparent : $r('app.color.orca_card')))
    )
    .borderWidth({
      left: this.isSelected ? 3 : 0,
      right: 0,
      top: 0,
      bottom: 0
    })
    .borderColor(this.isSelected ? $r('app.color.orca_blue') : Color.Transparent)
    .borderRadius(this.embedded ? 0 : {
      topLeft: this.first ? OrcaRadius.CARD : 0,
      topRight: this.first ? OrcaRadius.CARD : 0,
      bottomLeft: this.last ? OrcaRadius.CARD : 0,
      bottomRight: this.last ? OrcaRadius.CARD : 0
    })
    .alignItems(VerticalAlign.Top)
    .stateStyles({
      normal: {
        .backgroundColor(
          this.isSelected
            ? $r('app.color.orca_selected')
            : (this.hovered ? $r('app.color.orca_accent') : (this.embedded ? Color.Transparent : $r('app.color.orca_card')))
        )
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .hoverEffect(HoverEffect.Highlight)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .accessibilityGroup(true)
    .accessibilityText(this.combinedAccessibilityText())
    .onClick(() => {
      systemKits.haptics.impact('selection');
      this.onSelect();
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: 420 })
        .onAction(() => {
          systemKits.haptics.impact('medium');
          this.onLongPress();
        })
    )
  }
}
