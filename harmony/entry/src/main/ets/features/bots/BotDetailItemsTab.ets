import { util } from '@kit.ArkTS';
import {
  botItemQuestionSummary,
  filterOpenBotItems,
  isClosedBotItemStatus
} from '../../application/bot-management-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { BotItemEntry, HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { SystemKitsFacade } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import {
  horizontalInset,
  OrcaFeedback,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView, EmptyStateView } from '../../ui/StatusViews';
import { BotItemStatusPill } from './BotItemStatusPill';
import { BotVoiceDictationController } from './bot-voice-dictation';

@ComponentV2
export struct BotDetailItemsTab {
  @Param items: BotItemEntry[] = [];
  @Param itemsSupported: boolean = true;
  @Param actionBusy: boolean = false;
  @Param botRow: HomeRow | null = null;
  @Param botMascot: string = '';
  @Param botAvatarColor: string = '';
  @Param windowBreakpoint: BreakpointType = 'sm';
  @Param kits: SystemKitsFacade | null = null;
  @Param keepScreenOn: boolean = false;

  @Event onOpenHomeChat: () => void = () => {};
  @Event onOpenLinkedChat: (chatId: string) => void = () => {};
  @Event onItemAction: (
    item: BotItemEntry,
    action: string,
    reply?: string,
    requestId?: string
  ) => Promise<boolean> = async () => false;
  @Event onDictationError: (message: string) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private readonly dictation: BotVoiceDictationController = new BotVoiceDictationController();
  @Local private showClosedItems: boolean = false;
  @Local private replyingItemUid: string = '';
  @Local private replyDraft: string = '';
  @Local private isDictating: boolean = false;
  private pendingRequestKey: string = '';
  private pendingRequestId: string = '';

  aboutToDisappear(): void {
    void this.dictation.stop(this.kits, this.keepScreenOn);
  }

  private supportsDictation(): boolean {
    return this.dictation.isAvailable(this.kits);
  }

  private handleToggleDictation(): void {
    systemKits.haptics.impact('selection');
    void this.dictation.toggle(this.kits, this.keepScreenOn, {
      getBaseDraft: () => this.replyDraft,
      onDraftChange: (nextText: string) => {
        this.replyDraft = nextText;
      },
      onListeningChange: (listening: boolean) => {
        this.isDictating = listening;
      },
      onError: (message: string) => {
        this.onDictationError(message);
      }
    });
  }

  private stopDictationIfActive(): void {
    if (this.isDictating || this.dictation.isListening()) {
      void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
        this.isDictating = listening;
      });
    }
  }

  @Computed
  private get activeItems(): BotItemEntry[] {
    const active = filterOpenBotItems(this.items);
    active.sort((a: BotItemEntry, b: BotItemEntry) => {
      const aNeed = a.needsYou || a.status === 'needs_you' ? 1 : 0;
      const bNeed = b.needsYou || b.status === 'needs_you' ? 1 : 0;
      if (bNeed !== aNeed) {
        return bNeed - aNeed;
      }
      return b.updatedAt - a.updatedAt;
    });
    return active;
  }

  @Computed
  private get closedItems(): BotItemEntry[] {
    const activeIds: string[] = this.activeItems.map((item: BotItemEntry) => item.uid);
    return this.items.filter((item: BotItemEntry) => !activeIds.includes(item.uid));
  }

  @Computed
  private get displayedItems(): BotItemEntry[] {
    if (!this.showClosedItems) {
      return this.activeItems;
    }
    return this.activeItems.concat(this.closedItems);
  }

  private showClosedLabel(): string {
    const p: I18nParams = {};
    p['count'] = this.closedItems.length;
    return t('bots.harmony.detailScreen.showClosedCount', p);
  }

  private waitingOnText(wait: string): string {
    const p: I18nParams = {};
    p['wait'] = wait;
    return t('bots.harmony.detailScreen.waitingOnPrefix', p);
  }

  private stableRequestIdFor(itemUid: string, questionId: string, replyText: string): string {
    const key = `${itemUid}|${questionId}|${replyText}`;
    if (this.pendingRequestKey !== key || !this.pendingRequestId) {
      this.pendingRequestKey = key;
      this.pendingRequestId = util.generateRandomUUID();
    }
    return this.pendingRequestId;
  }

  private async triggerAction(item: BotItemEntry, action: string, reply?: string): Promise<void> {
    this.stopDictationIfActive();
    const requestId = action === 'reply'
      ? this.stableRequestIdFor(item.uid, item.question?.eventId ?? '', (reply ?? '').trim())
      : undefined;
    const ok = await this.onItemAction(item, action, reply, requestId);
    if (ok) {
      this.pendingRequestKey = '';
      this.pendingRequestId = '';
      if (this.replyingItemUid === item.uid) {
        this.replyingItemUid = '';
        this.replyDraft = '';
      }
    }
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.MD }) {
        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
          Row({ space: OrcaSpacing.MD }) {
            BotAvatarView({
              avatarUri: this.botRow?.avatarUri ?? '',
              mascot: this.botMascot || this.botRow?.mascot || '',
              avatarColor: this.botAvatarColor || this.botRow?.avatarColor || '',
              avatarText: this.botRow?.avatarText ?? '',
              avatarSize: 36
            })
            Column({ space: OrcaSpacing.XXS }) {
              Text(t('bots.harmony.detailScreen.openBotChat'))
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
              Text(t('bots.harmony.detailScreen.openBotChatSub'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityGroup(true)
          .accessibilityText(t('bots.harmony.detailScreen.openBotChat'))
          .onClick(() => this.onOpenHomeChat())
        }

        if (!this.itemsSupported) {
          EmptyStateView({
            title: t('bots.harmony.itemsSheet.unsupportedTitle'),
            subtitle: t('bots.harmony.detailScreen.itemsUnsupportedSub')
          })
        } else if (this.displayedItems.length === 0) {
          EmptyStateView({
            title: t('bots.harmony.detailScreen.noOpenItemsTitle'),
            subtitle: t('bots.harmony.detailScreen.noOpenItemsSub')
          })
          if (this.closedItems.length > 0) {
            OrcaFilterChip({
              label: this.showClosedLabel(),
              selected: false,
              chipHeight: 36,
              onTap: () => {
                this.showClosedItems = true;
              }
            })
          }
        } else {
          if (this.closedItems.length > 0) {
            Row() {
              OrcaFilterChip({
                label: this.showClosedItems
                  ? t('bots.harmony.detailScreen.activeOnly')
                  : this.showClosedLabel(),
                selected: this.showClosedItems,
                chipHeight: 34,
                onTap: () => {
                  this.showClosedItems = !this.showClosedItems;
                }
              })
            }
            .width('100%')
          }

          ForEach(this.displayedItems, (item: BotItemEntry) => {
            Column({ space: 10 }) {
              Row({ space: OrcaSpacing.SM }) {
                BotItemStatusPill({ item: item })
                Blank()
                if (item.age) {
                  Text(item.age)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              .width('100%')

              Text(item.title || t('bots.harmony.detailScreen.pendingItemFallback'))
                .width('100%')
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))

              if ((item.needsYou || item.status === 'needs_you') && botItemQuestionSummary(item).length > 0) {
                Text(botItemQuestionSummary(item))
                  .width('100%')
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight($r('app.float.orca_rowsubtitle_line'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_question_text'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (item.wait && item.wait.trim().length > 0) {
                Text(this.waitingOnText(item.wait))
                  .width('100%')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (item.description) {
                Text(item.description)
                  .width('100%')
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight($r('app.float.orca_rowsubtitle_line'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (!isClosedBotItemStatus(item.status)) {
                Row({ space: OrcaSpacing.SM }) {
                  Button(t('bots.harmony.status.done'), { type: ButtonType.Capsule })
                    .layoutWeight(1)
                    .height(OrcaTouch.COMPACT_CHIP)
                    .padding({ left: 10, right: 10 })
                    .fontSize($r('app.float.orca_buttoncompact_size'))
                    .fontWeight(FontWeight.Medium)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .fontColor($r('app.color.orca_button_primary_fg'))
                    .backgroundColor($r('app.color.orca_merge_green'))
                    .enabled(!this.actionBusy)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                    .onClick(() => {
                      void this.triggerAction(item, 'done');
                    })

                  Column() {
                    OrcaSecondaryButton({
                      label: t('bots.harmony.status.snooze1h'),
                      buttonHeight: OrcaTouch.COMPACT_CHIP,
                      horizontalPadding: 10,
                      isEnabled: !this.actionBusy,
                      onTap: () => {
                        void this.triggerAction(item, 'snooze');
                      }
                    })
                  }
                  .layoutWeight(1)

                  Column() {
                    OrcaSecondaryButton({
                      label: t('bots.harmony.detailScreen.reply'),
                      buttonHeight: OrcaTouch.COMPACT_CHIP,
                      horizontalPadding: 10,
                      isEnabled: !this.actionBusy,
                      onTap: () => {
                        this.stopDictationIfActive();
                        this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                          if (this.replyingItemUid === item.uid) {
                            this.replyingItemUid = '';
                          } else {
                            this.replyingItemUid = item.uid;
                            this.replyDraft = '';
                            this.pendingRequestKey = '';
                            this.pendingRequestId = '';
                          }
                        });
                      }
                    })
                  }
                  .layoutWeight(1)
                }
                .width('100%')
              }

              if (!isClosedBotItemStatus(item.status) && this.replyingItemUid === item.uid) {
                Row({ space: OrcaSpacing.SM }) {
                  Column() {
                    OrcaTextField({
                      value: this.replyDraft,
                      placeholder: this.isDictating
                        ? t('bots.harmony.itemDetail.listeningPlaceholder')
                        : t('bots.harmony.detailScreen.typeReply'),
                      fieldHeight: OrcaTouch.ICON_BUTTON,
                      fieldRadius: OrcaRadius.SURFACE,
                      fieldBg: $r('app.color.orca_accent'),
                      onChange: (val: string) => {
                        this.replyDraft = val;
                      },
                      onSubmit: () => {
                        if (this.replyDraft.trim().length > 0 && !this.actionBusy) {
                          void this.triggerAction(item, 'reply', this.replyDraft.trim());
                        }
                      }
                    })
                  }
                  .layoutWeight(1)

                  if (this.supportsDictation()) {
                    Button({ type: ButtonType.Circle }) {
                      Stack({ alignContent: Alignment.Center }) {
                        SymbolGlyph(this.isDictating ? OrcaIcons.VOICE_STOP : OrcaIcons.VOICE)
                          .fontSize(this.isDictating ? OrcaIconSize.SM : OrcaIconSize.LG)
                          .fontColor([
                            this.isDictating
                              ? $r('app.color.orca_on_destructive')
                              : $r('app.color.orca_foreground')
                          ])
                          .symbolEffect(new PulseSymbolEffect(), this.isDictating)
                      }
                      .width('100%')
                      .height('100%')
                    }
                    .width(OrcaTouch.ICON_BUTTON)
                    .height(OrcaTouch.ICON_BUTTON)
                    .padding(0)
                    .backgroundColor(
                      this.isDictating
                        ? $r('app.color.orca_destructive')
                        : $r('app.color.orca_accent')
                    )
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .enabled(!this.actionBusy)
                    .opacity(!this.actionBusy ? 1 : OrcaFeedback.DISABLED_OPACITY)
                    .accessibilityText(
                      this.isDictating
                        ? t('bots.harmony.itemDetail.stopVoiceInput')
                        : t('bots.harmony.itemDetail.voiceInput')
                    )
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                    .onClick(() => {
                      this.handleToggleDictation();
                    })
                  }

                  OrcaPrimaryButton({
                    label: t('bots.harmony.itemDetail.send'),
                    fullWidth: false,
                    buttonHeight: OrcaTouch.ICON_BUTTON,
                    isEnabled: this.replyDraft.trim().length > 0 && !this.actionBusy,
                    onTap: () => {
                      void this.triggerAction(item, 'reply', this.replyDraft.trim());
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }

              if (item.chatId) {
                OrcaSecondaryButton({
                  label: t('bots.harmony.detailScreen.openLinkedChat'),
                  buttonHeight: OrcaTouch.COMPACT_CHIP,
                  onTap: () => {
                    systemKits.haptics.impact('selection');
                    this.onOpenLinkedChat(item.chatId);
                  }
                })
              }
            }
            .width('100%')
            .padding(OrcaSpacing.LG)
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({
              width: item.needsYou ? 1 : 0.5,
              color: item.needsYou ? $r('app.color.orca_question') : $r('app.color.orca_border')
            })
          }, (item: BotItemEntry) => `${item.uid}:${item.updatedAt}:${item.status}`)
        }
      }
      .width('100%')
      .padding({
        left: horizontalInset(this.metrics.windowBreakpoint),
        right: horizontalInset(this.metrics.windowBreakpoint),
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XL)
      })
    }
    .align(Alignment.TopStart)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .edgeEffect(EdgeEffect.Spring)
  }
}
