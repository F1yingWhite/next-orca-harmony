import {
  BotGroupRecord,
  validateBotGroupDraft
} from '../../application/bot-group-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showConfirmDialog } from '../../ui/Feedback';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView } from '../../ui/StatusViews';

@ComponentV2
export struct BotGroupSettingsSheet {
  @Param store: AppStore = new AppStore();
  @Param mode: 'create' | 'edit' = 'create';
  @Param hostId: string = '';
  @Param executionHostId: string = '';
  @Param group: BotGroupRecord | null = null;
  @Event onClose: () => void = () => {};
  @Event onSaved: (group: BotGroupRecord | null) => void = () => {};
  @Event onDeleted: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private nameDraft: string = '';
  @Local private selectedBotIds: string[] = [];
  @Local private replyModeKind: 'all' | 'mentions' | 'bot' = 'all';
  @Local private replyModeBotId: string = '';

  aboutToAppear(): void {
    if (this.mode === 'edit' && this.group) {
      this.nameDraft = this.group.name;
      const ids: string[] = [];
      for (let i = 0; i < this.group.members.length; i++) {
        const botId = this.group.members[i].botId;
        if (botId && !ids.includes(botId)) {
          ids.push(botId);
        }
      }
      this.selectedBotIds = ids;
      this.replyModeKind = this.group.replyModeKind;
      this.replyModeBotId = this.group.replyModeBotId;
    } else {
      this.nameDraft = '';
      this.selectedBotIds = [];
      this.replyModeKind = 'all';
      this.replyModeBotId = '';
    }
  }

  private availableHostBots(): HomeRow[] {
    const targetExec = this.executionHostId || this.hostId;
    const allRows: HomeRow[] = this.store.catalogStore.hostBotsByHost.get(this.hostId) ?? [];
    return allRows.filter((row: HomeRow) => {
      if (!row.botId) {
        return false;
      }
      const rowExec = row.executionHostId || this.hostId;
      return !this.executionHostId || rowExec === targetExec;
    });
  }

  private toggleBotSelection(botId: string): void {
    if (!botId) {
      return;
    }
    systemKits.haptics.impact('selection');
    if (this.selectedBotIds.includes(botId)) {
      const next = this.selectedBotIds.filter((id: string) => id !== botId);
      this.selectedBotIds = next;
      if (this.replyModeKind === 'bot' && this.replyModeBotId === botId) {
        this.replyModeBotId = next[0] ?? '';
        if (!this.replyModeBotId) {
          this.replyModeKind = 'all';
        }
      }
    } else {
      const next = this.selectedBotIds.slice();
      next.push(botId);
      this.selectedBotIds = next;
    }
  }

  private canSubmit(): boolean {
    return !this.store.botGroupStore.mutatingGroup && validateBotGroupDraft(this.nameDraft, this.selectedBotIds);
  }

  private botDisplayName(botId: string): string {
    const hit = this.availableHostBots().find((r: HomeRow) => (r.botId ?? '') === botId);
    if (hit && hit.title) {
      return hit.title;
    }
    return this.store.botGroupStore.botNamesByIdForHost(this.hostId).get(botId) ?? botId;
  }

  private async submit(): Promise<void> {
    if (!this.canSubmit()) {
      return;
    }
    systemKits.haptics.impact('light');
    if (this.mode === 'create') {
      const created = await this.store.botGroupStore.createGroup(
        this.hostId,
        this.nameDraft.trim(),
        this.selectedBotIds,
        this.executionHostId
      );
      if (created) {
        this.onSaved(created);
        this.onClose();
      }
      return;
    }
    const ok = await this.store.botGroupStore.updateActiveGroup({
      name: this.nameDraft.trim(),
      botIds: this.selectedBotIds,
      replyModeKind: this.replyModeKind,
      replyModeBotId: this.replyModeKind === 'bot' ? (this.replyModeBotId || this.selectedBotIds[0] || '') : ''
    });
    if (ok) {
      this.onSaved(this.store.botGroupStore.activeGroup);
      this.onClose();
    }
  }

  private confirmDelete(): void {
    const titleParams: I18nParams = {};
    titleParams['name'] = this.group?.name ?? '';
    showConfirmDialog({
      title: t('bots.groups.deleteGroup'),
      message: t('bots.groups.deleteGroupConfirm'),
      confirmLabel: t('common.delete'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.store.botGroupStore.deleteActiveGroup().then((deleted: boolean) => {
          if (deleted) {
            this.onClose();
            this.onDeleted();
          }
        });
      }
    }, this.getUIContext());
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: this.mode === 'create' ? t('bots.groups.newGroup') : t('bots.groups.editGroup'),
        cancelLabel: t('common.cancel'),
        actionLabel: this.mode === 'create' ? t('bots.groups.create') : t('bots.groups.save'),
        actionEnabled: this.canSubmit(),
        onCancel: () => this.onClose(),
        onAction: () => {
          void this.submit();
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.LG }) {
          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
            Column({ space: OrcaSpacing.SM }) {
              Text(t('bots.groups.groupName'))
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_muted'))
              OrcaTextField({
                value: this.nameDraft,
                placeholder: t('bots.groups.groupNamePlaceholder'),
                onChange: (val: string) => {
                  this.nameDraft = val;
                },
                onSubmit: () => {
                  void this.submit();
                }
              })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          Column({ space: OrcaSpacing.SM }) {
            Row({ space: OrcaSpacing.XS }) {
              Text(t('bots.groups.members'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .layoutWeight(1)
              if (this.selectedBotIds.length === 0) {
                Text(t('bots.groups.selectAtLeastOneBot'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_destructive'))
              }
            }
            .width('100%')

            Column() {
              ForEach(
                this.availableHostBots(),
                (row: HomeRow, idx: number) => {
                  Column() {
                    if (idx > 0) {
                      Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                    }
                    Row({ space: OrcaSpacing.MD }) {
                      BotAvatarView({
                        avatarUri: row.avatarUri ?? '',
                        uploadBotId: row.uploadBotId ?? '',
                        avatarVersion: row.avatarVersion ?? '',
                        mascot: row.mascot ?? '',
                        avatarColor: row.avatarColor ?? '',
                        avatarText: row.avatarText ?? row.title.slice(0, 1),
                        avatarSize: 30
                      })
                      Text(row.title)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .lineHeight($r('app.float.orca_rowtitle_line'))
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      SymbolGlyph(
                        this.selectedBotIds.includes(row.botId ?? '')
                          ? $r('sys.symbol.checkmark_circle_fill')
                          : $r('sys.symbol.circle')
                      )
                        .fontSize(OrcaIconSize.LG)
                        .fontColor([
                          this.selectedBotIds.includes(row.botId ?? '')
                            ? $r('app.color.orca_primary')
                            : $r('app.color.orca_text_tertiary')
                        ])
                    }
                    .width('100%')
                    .constraintSize({ minHeight: OrcaTouch.MIN_TARGET })
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                    .alignItems(VerticalAlign.Center)
                    .onClick(() => {
                      this.toggleBotSelection(row.botId ?? '');
                    })
                  }
                  .width('100%')
                },
                (row: HomeRow, idx: number) => `group-member-pick:${row.botId ?? ''}:${idx}`
              )
            }
            .width('100%')
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .clip(true)
          }
          .width('100%')

          if (this.mode === 'edit') {
            Column({ space: OrcaSpacing.SM }) {
              Text(t('bots.groups.replyMode'))
                .width('100%')
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))

              Flex({ wrap: FlexWrap.Wrap, space: { main: { value: OrcaSpacing.SM, unit: 1 }, cross: { value: OrcaSpacing.SM, unit: 1 } } }) {
                OrcaFilterChip({
                  label: t('bots.groups.allBots'),
                  selected: this.replyModeKind === 'all',
                  onTap: () => {
                    this.replyModeKind = 'all';
                  }
                })
                OrcaFilterChip({
                  label: t('bots.groups.onlyWhenMentioned'),
                  selected: this.replyModeKind === 'mentions',
                  onTap: () => {
                    this.replyModeKind = 'mentions';
                  }
                })
                ForEach(
                  this.selectedBotIds,
                  (botId: string) => {
                    OrcaFilterChip({
                      label: `@${this.botDisplayName(botId)}`,
                      selected: this.replyModeKind === 'bot' && this.replyModeBotId === botId,
                      onTap: () => {
                        this.replyModeKind = 'bot';
                        this.replyModeBotId = botId;
                      }
                    })
                  },
                  (botId: string) => `reply-mode-bot:${botId}`
                )
              }
              .width('100%')
            }
            .width('100%')
          }

          OrcaPrimaryButton({
            label: this.mode === 'create' ? t('bots.groups.create') : t('bots.groups.save'),
            isEnabled: this.canSubmit(),
            onTap: () => {
              void this.submit();
            }
          })

          if (this.mode === 'edit') {
            OrcaSecondaryButton({
              label: t('bots.groups.deleteGroup'),
              leadingSymbol: $r('sys.symbol.trash'),
              destructive: true,
              isEnabled: !this.store.botGroupStore.mutatingGroup,
              onTap: () => {
                this.confirmDelete();
              }
            })
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.SM,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XL)
        })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_sheet_surface'))
  }
}
