import { ConfigurationConstant } from '@kit.AbilityKit';
import {
  BotGroupMessageRecord,
  BotGroupRecord,
  BotGroupRemoteAskRecord,
  BotGroupThreadRecord,
  BotGroupTurnRecord,
  collectGroupMemberNames,
  extractGroupMentionCandidates,
  insertGroupMention,
  isTurnActive
} from '../../application/bot-group-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaIconButton,
  OrcaSecondaryButton,
  OrcaSkeletonCard,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import {
  horizontalInset,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  contentMaxWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView, EmptyStateView, PageHeaderBar } from '../../ui/StatusViews';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';

function trailingMentionQuery(draft: string): string {
  const match = /(?:^|\s)@([^\s@]*)$/.exec(draft);
  return match ? match[1] : '';
}

function hasTrailingAtToken(draft: string): boolean {
  return /(?:^|\s)@[^\s@]*$/.test(draft);
}

@ComponentV2
export struct BotGroupRoomScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param groupId: string = '';
  @Param executionHostId: string = '';
  @Param threadId: string = '';
  @Event onBack: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();
  @Local private showAllMembersForMention: boolean = false;

  aboutToAppear(): void {
    const targetHostId = this.hostId || this.store.botGroupStore.activeHostId;
    const targetGroupId = this.groupId || this.store.botGroupStore.activeGroupId;
    if (targetHostId && targetGroupId) {
      void this.store.botGroupStore.openGroup(
        targetHostId,
        targetGroupId,
        this.executionHostId,
        this.threadId
      );
    }
  }

  aboutToDisappear(): void {
    this.store.botGroupStore.closeGroup();
  }

  private isDarkTheme(): boolean {
    if (this.store.themeIndex === 2) {
      return true;
    }
    if (this.store.themeIndex === 1) {
      return false;
    }
    return this.store.context?.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  private resolvedGroup(): BotGroupRecord | null {
    return this.store.botGroupStore.activeGroup;
  }

  private resolvedHostId(): string {
    return this.store.botGroupStore.activeHostId || this.hostId;
  }

  private memberCount(): number {
    const group = this.resolvedGroup();
    if (!group) {
      return 0;
    }
    return group.members.length + group.remoteMembers.length;
  }

  private headerSubtitle(): string {
    const group = this.resolvedGroup();
    if (!group) {
      return '';
    }
    const count = this.memberCount();
    const p: I18nParams = {};
    p['count'] = count;
    const countText = t(count === 1 ? 'bots.groups.memberAgents_one' : 'bots.groups.memberAgents_other', p);
    let modeLabel = t('bots.groups.allBots');
    if (group.replyModeKind === 'mentions') {
      modeLabel = t('bots.groups.onlyWhenMentioned');
    } else if (group.replyModeKind === 'bot' && group.replyModeBotId) {
      const targetName =
        this.store.botGroupStore.botNamesByIdForHost(this.resolvedHostId()).get(group.replyModeBotId) ??
        group.replyModeBotId;
      modeLabel = `@${targetName}`;
    }
    return `${countText} · ${modeLabel}`;
  }

  private mentionCandidates(): string[] {
    const group = this.resolvedGroup();
    if (!group) {
      return [];
    }
    const names = this.store.botGroupStore.botNamesByIdForHost(this.resolvedHostId());
    const draft = this.store.botGroupStore.composerDraft;
    if (hasTrailingAtToken(draft)) {
      return extractGroupMentionCandidates(group, trailingMentionQuery(draft), names);
    }
    if (this.showAllMembersForMention) {
      return collectGroupMemberNames(group, names);
    }
    return [];
  }

  private pickMention(memberName: string): void {
    systemKits.haptics.impact('selection');
    this.store.botGroupStore.composerDraft = insertGroupMention(
      this.store.botGroupStore.composerDraft,
      memberName
    );
    this.showAllMembersForMention = false;
  }

  private triggerSend(): void {
    const text = this.store.botGroupStore.composerDraft.trim();
    if (!text || this.store.botGroupStore.sending) {
      return;
    }
    systemKits.haptics.impact('light');
    this.showAllMembersForMention = false;
    void this.store.botGroupStore.sendMessage(text).then((ok: boolean) => {
      if (ok && this.store.botGroupStore.messages.length > 0) {
        this.listScroller.scrollToIndex(this.store.botGroupStore.messages.length - 1, true, ScrollAlign.END);
      }
    });
  }

  private turnDisplayName(turn: BotGroupTurnRecord): string {
    if (turn.botName) {
      return turn.botName;
    }
    const names = this.store.botGroupStore.botNamesByIdForHost(this.resolvedHostId());
    return names.get(turn.botId) || turn.botId;
  }

  private turnMarkdownText(turn: BotGroupTurnRecord): string {
    if (turn.reply && turn.reply.length > 0) {
      return turn.reply;
    }
    return turn.answer;
  }

  private remoteAskStatusText(ask: BotGroupRemoteAskRecord): string {
    if (ask.stopped) {
      return t('bots.groups.remoteAskStopped');
    }
    if (ask.state === 'failed') {
      return ask.error || t('bots.groups.remoteAskFailed');
    }
    if (ask.state === 'sending') {
      return t('bots.groups.remoteAskSending');
    }
    return ask.answerText || ask.error || '';
  }

  @Builder
  private headerTrailing() {
    OrcaIconButton({
      symbol: $r('sys.symbol.arrow_clockwise'),
      iconSize: OrcaIconSize.LG,
      a11yLabel: t('common.refresh'),
      onTap: () => {
        void this.store.botGroupStore.refreshActiveRoom(false);
      }
    })
  }

  @Builder
  private threadChip(label: string, targetThreadId: string, selected: boolean) {
    Button({ type: ButtonType.Capsule }) {
      Text(label)
        .fontSize($r('app.float.orca_buttoncompact_size'))
        .lineHeight($r('app.float.orca_buttoncompact_line'))
        .fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(selected ? $r('app.color.orca_primary_foreground') : $r('app.color.orca_foreground'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
    }
    .height(30)
    .backgroundColor(selected ? $r('app.color.orca_primary') : $r('app.color.orca_card'))
    .border({
      width: selected ? 0 : 0.5,
      color: $r('app.color.orca_border')
    })
    .onClick(() => {
      systemKits.haptics.impact('selection');
      void this.store.botGroupStore.switchThread(targetThreadId);
    })
  }

  @Builder
  private threadBar() {
    Scroll() {
      Row({ space: OrcaSpacing.SM }) {
        this.threadChip(
          t('bots.groups.mainRoom'),
          '',
          this.store.botGroupStore.activeThreadId === ''
        )

        ForEach(
          this.resolvedGroup()?.threads ?? [],
          (thread: BotGroupThreadRecord) => {
            this.threadChip(
              thread.title || t('bots.groups.threadTitleFallback'),
              thread.id,
              this.store.botGroupStore.activeThreadId === thread.id
            )
          },
          (thread: BotGroupThreadRecord) => `${thread.id}:${thread.title}`
        )

        Button({ type: ButtonType.Capsule }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(OrcaIconSize.XS)
              .fontColor([$r('app.color.orca_foreground')])
            Text(t('bots.groups.newThread'))
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .lineHeight($r('app.float.orca_buttoncompact_line'))
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
          }
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
        }
        .height(30)
        .enabled(!this.store.botGroupStore.creatingThread)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .onClick(() => {
          systemKits.haptics.impact('light');
          void this.store.botGroupStore.startNewThread();
        })
      }
      .padding({
        left: horizontalInset(this.metrics.windowBreakpoint),
        right: horizontalInset(this.metrics.windowBreakpoint),
        top: OrcaSpacing.XS,
        bottom: OrcaSpacing.XS
      })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private ownerMessageBubble(msg: BotGroupMessageRecord) {
    Row() {
      Blank()
      Column({ space: OrcaSpacing.XS }) {
        Text(msg.text)
          .fontSize($r('app.float.orca_chatbody_size'))
          .lineHeight($r('app.float.orca_chatbody_line'))
          .fontColor($r('app.color.orca_foreground'))
          .copyOption(CopyOptions.LocalDevice)
      }
      .constraintSize({ maxWidth: '82%' })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .backgroundColor($r('app.color.orca_chat_user_surface'))
      .borderRadius(OrcaRadius.CARD)
      .border({ width: 0.5, color: $r('app.color.orca_chat_user_border') })
    }
    .width('100%')
  }

  @Builder
  private botTurnCard(turn: BotGroupTurnRecord) {
    Column({ space: OrcaSpacing.SM }) {
      Row({ space: OrcaSpacing.SM }) {
        BotAvatarView({
          avatarUri: this.store.botGroupStore.findBotRow(this.resolvedHostId(), turn.botId)?.avatarUri ?? '',
          uploadBotId: this.store.botGroupStore.findBotRow(this.resolvedHostId(), turn.botId)?.uploadBotId ?? '',
          avatarVersion: this.store.botGroupStore.findBotRow(this.resolvedHostId(), turn.botId)?.avatarVersion ?? '',
          mascot: this.store.botGroupStore.findBotRow(this.resolvedHostId(), turn.botId)?.mascot ?? turn.avatar,
          avatarColor: this.store.botGroupStore.findBotRow(this.resolvedHostId(), turn.botId)?.avatarColor ?? turn.avatarColor,
          avatarText: this.turnDisplayName(turn).slice(0, 1),
          avatarSize: 24
        })

        Text(this.turnDisplayName(turn))
          .fontSize($r('app.float.orca_chatauthor_size'))
          .lineHeight($r('app.float.orca_chatauthor_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (turn.revoked) {
          OrcaStatusPill({
            label: t('bots.groups.revoked'),
            tone: 'muted'
          })
        } else if (turn.error) {
          OrcaStatusPill({
            label: t('common.errorDetailsTitle'),
            tone: 'destructive'
          })
        } else if (isTurnActive(turn)) {
          OrcaStatusPill({
            label: t('bots.groups.running'),
            tone: 'working'
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (turn.error) {
        Text(turn.error)
          .width('100%')
          .fontSize($r('app.float.orca_body_size'))
          .lineHeight($r('app.float.orca_body_line'))
          .fontColor($r('app.color.orca_destructive'))
      }

      if (this.turnMarkdownText(turn).length > 0 && !turn.revoked) {
        MarkdownMessageView({
          content: this.turnMarkdownText(turn),
          isDark: this.isDarkTheme(),
          fontSize: 15,
          role: 'assistant',
          isBot: true,
          showBubble: false
        })
      }
    }
    .width('100%')
    .padding(OrcaSpacing.MD)
    .backgroundColor($r('app.color.orca_card'))
    .borderRadius(OrcaRadius.CARD)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
  }

  @Builder
  private remoteAskCard(ask: BotGroupRemoteAskRecord) {
    Row({ space: OrcaSpacing.SM }) {
      Column({ space: 2 }) {
        Text(ask.computer ? `${ask.name} (${ask.computer})` : ask.name)
          .fontSize($r('app.float.orca_rowtitle_size'))
          .lineHeight($r('app.float.orca_rowtitle_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
        if (this.remoteAskStatusText(ask).length > 0) {
          Text(this.remoteAskStatusText(ask))
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor(ask.state === 'failed' ? $r('app.color.orca_destructive') : $r('app.color.orca_muted'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .backgroundColor($r('app.color.orca_card'))
    .borderRadius(OrcaRadius.CONTROL)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
  }

  @Builder
  private messageBlock(msg: BotGroupMessageRecord) {
    Column({ space: OrcaSpacing.SM }) {
      if (msg.text.trim().length > 0) {
        if (msg.authorKind === 'owner') {
          this.ownerMessageBubble(msg)
        } else {
          Column({ space: OrcaSpacing.XS }) {
            Text(msg.authorName)
              .fontSize($r('app.float.orca_chatauthor_size'))
              .lineHeight($r('app.float.orca_chatauthor_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
            MarkdownMessageView({
              content: msg.text,
              isDark: this.isDarkTheme(),
              fontSize: 15,
              role: 'assistant',
              isBot: true,
              showBubble: false
            })
          }
          .width('100%')
          .padding(OrcaSpacing.MD)
          .backgroundColor($r('app.color.orca_card'))
          .borderRadius(OrcaRadius.CARD)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
        }
      }

      ForEach(
        msg.turns,
        (turn: BotGroupTurnRecord) => {
          this.botTurnCard(turn)
        },
        (turn: BotGroupTurnRecord, idx: number) => `${msg.id}:turn:${idx}:${turn.operationId}:${turn.reply?.length ?? 0}:${turn.answer.length}:${turn.liveRunning ? 1 : 0}:${turn.error}`
      )

      ForEach(
        msg.remoteAsks,
        (ask: BotGroupRemoteAskRecord) => {
          this.remoteAskCard(ask)
        },
        (ask: BotGroupRemoteAskRecord, idx: number) => `${msg.id}:ask:${idx}:${ask.requestId}:${ask.state}:${ask.stopped ? 1 : 0}:${ask.answerText.length}`
      )
    }
    .width('100%')
    .constraintSize({ maxWidth: contentMaxWidth(this.metrics.windowBreakpoint) })
  }

  build() {
    Column() {
      PageHeaderBar({
        title: this.resolvedGroup()?.name || t('bots.groups.sectionTitle'),
        subtitle: this.headerSubtitle(),
        showBack: true,
        onBack: () => {
          this.onBack();
        },
        trailing: () => {
          this.headerTrailing();
        }
      })

      this.threadBar()

      if (this.store.botGroupStore.roomError.length > 0) {
        Column() {
          OrcaInlineBanner({
            message: this.store.botGroupStore.roomError,
            tone: 'error',
            actionLabel: t('common.retry'),
            onAction: () => {
              void this.store.botGroupStore.refreshActiveRoom(false);
            }
          })
        }
        .width('100%')
        .padding({
          left: horizontalInset(this.metrics.windowBreakpoint),
          right: horizontalInset(this.metrics.windowBreakpoint),
          bottom: OrcaSpacing.XS
        })
      }

      Column() {
        if (this.store.botGroupStore.loadingRoom && this.store.botGroupStore.messages.length === 0) {
          Column({ space: OrcaSpacing.MD }) {
            OrcaSkeletonCard({ rowCount: 4 })
          }
          .width('100%')
          .padding({
            left: horizontalInset(this.metrics.windowBreakpoint),
            right: horizontalInset(this.metrics.windowBreakpoint),
            top: OrcaSpacing.MD
          })
        } else if (this.store.botGroupStore.messages.length === 0) {
          Column() {
            EmptyStateView({
              symbolIcon: OrcaIcons.CHAT,
              title: this.resolvedGroup()?.name || t('bots.groups.sectionTitle'),
              subtitle: t('bots.groups.emptyRoom')
            })
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        } else {
          List({ scroller: this.listScroller, space: OrcaSpacing.MD }) {
            if (this.store.botGroupStore.hasEarlier) {
              ListItem() {
                Row() {
                  OrcaSecondaryButton({
                    label: t('bots.groups.loadEarlier'),
                    fullWidth: false,
                    isEnabled: !this.store.botGroupStore.loadingEarlier,
                    onTap: () => {
                      void this.store.botGroupStore.loadEarlierMessages();
                    }
                  })
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: OrcaSpacing.SM })
              }
            }

            ForEach(
              this.store.botGroupStore.messages,
              (msg: BotGroupMessageRecord) => {
                ListItem() {
                  this.messageBlock(msg)
                }
                .width('100%')
              },
              (msg: BotGroupMessageRecord) => `${msg.id}:${msg.sequence}:${msg.turns.length}:${msg.remoteAsks.length}`
            )
          }
          .alignListItem(ListItemAlign.Center)
          .width('100%')
          .height('100%')
          .padding({
            left: horizontalInset(this.metrics.windowBreakpoint),
            right: horizontalInset(this.metrics.windowBreakpoint),
            top: OrcaSpacing.SM,
            bottom: OrcaSpacing.SM
          })
        }
      }
      .width('100%')
      .layoutWeight(1)

      Column({ space: OrcaSpacing.XS }) {
        if (this.mentionCandidates().length > 0) {
          Scroll() {
            Row({ space: OrcaSpacing.XS }) {
              ForEach(
                this.mentionCandidates(),
                (name: string) => {
                  Button({ type: ButtonType.Capsule }) {
                    Text(`@${name}`)
                      .fontSize($r('app.float.orca_buttoncompact_size'))
                      .lineHeight($r('app.float.orca_buttoncompact_line'))
                      .fontColor($r('app.color.orca_foreground'))
                      .maxLines(1)
                      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
                  }
                  .height(28)
                  .backgroundColor($r('app.color.orca_card'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .onClick(() => this.pickMention(name))
                },
                (name: string) => `mention:${name}`
              )
            }
            .padding({
              left: horizontalInset(this.metrics.windowBreakpoint),
              right: horizontalInset(this.metrics.windowBreakpoint),
              top: OrcaSpacing.XS
            })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        Row({ space: OrcaSpacing.SM }) {
          Button({ type: ButtonType.Circle }) {
            Text('@')
              .fontSize($r('app.float.orca_body_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
          }
          .width(36)
          .height(36)
          .backgroundColor($r('app.color.orca_composer_control'))
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.showAllMembersForMention = !this.showAllMembersForMention;
          })

          TextArea({
            placeholder: t('bots.groups.composerPlaceholder'),
            text: this.store.botGroupStore.composerDraft
          })
            .layoutWeight(1)
            .constraintSize({ minHeight: 40, maxHeight: 120 })
            .fontSize($r('app.float.orca_field_size'))
            .fontColor($r('app.color.orca_foreground'))
            .placeholderColor($r('app.color.orca_muted'))
            .backgroundColor($r('app.color.orca_composer_control'))
            .borderRadius(OrcaRadius.CONTROL)
            .onChange((val: string) => {
              this.store.botGroupStore.composerDraft = val;
            })
            .onSubmit(() => {
              this.triggerSend();
            })

          if (this.store.botGroupStore.isRoomRunning()) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph(OrcaIcons.VOICE_STOP)
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_primary_foreground')])
            }
            .width(36)
            .height(36)
            .enabled(!this.store.botGroupStore.stopping)
            .backgroundColor($r('app.color.orca_destructive'))
            .accessibilityText(t('bots.groups.stop'))
            .onClick(() => {
              systemKits.haptics.impact('light');
              void this.store.botGroupStore.stopRoom();
            })
          }

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.arrow_up'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_primary_foreground')])
          }
          .width(36)
          .height(36)
          .enabled(
            !this.store.botGroupStore.sending &&
            this.store.botGroupStore.composerDraft.trim().length > 0
          )
          .opacity(
            (!this.store.botGroupStore.sending && this.store.botGroupStore.composerDraft.trim().length > 0)
              ? 1
              : 0.45
          )
          .backgroundColor($r('app.color.orca_primary'))
          .accessibilityText(t('bots.groups.send'))
          .onClick(() => {
            this.triggerSend();
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: contentMaxWidth(this.metrics.windowBreakpoint), minHeight: OrcaTouch.MIN_TARGET })
        .alignItems(VerticalAlign.Bottom)
        .padding({
          left: horizontalInset(this.metrics.windowBreakpoint),
          right: horizontalInset(this.metrics.windowBreakpoint),
          top: OrcaSpacing.XS,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.SM)
        })
      }
      .width('100%')
      .backgroundColor($r('app.color.orca_composer_surface'))
      .border({ width: { top: 0.5 }, color: $r('app.color.orca_composer_border') })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_chat_canvas'))
  }
}
