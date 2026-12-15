import { LengthMetrics } from '@kit.ArkUI';
import {
  BotGroupRecord,
  createBotGroupOnHost
} from '../../application/bot-groups-service';
import { t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaRadius,
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView } from '../../ui/StatusViews';

@ComponentV2
export struct NewBotGroupSheet {
  @Param store: AppStore = new AppStore();
  @Param initialHostId: string = '';
  @Event onClose: () => void = () => {};
  @Event onCreated: (group: BotGroupRecord) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private selectedHostId: string = '';
  @Local private groupName: string = '';
  @Local private selectedBotIds: string[] = [];
  @Local private submitting: boolean = false;
  @Local private errorText: string = '';

  aboutToAppear(): void {
    this.selectedHostId = this.resolveDefaultHostId();
  }

  private connectedHosts(): PairedHost[] {
    return this.store.catalogStore.hosts.filter((h: PairedHost) =>
      this.store.catalogStore.connectedIds.includes(h.id)
    );
  }

  private resolveDefaultHostId(): string {
    const online = this.connectedHosts();
    if (this.initialHostId && online.some((h: PairedHost) => h.id === this.initialHostId)) {
      return this.initialHostId;
    }
    if (this.store.catalogStore.catalogHost &&
      online.some((h: PairedHost) => h.id === this.store.catalogStore.catalogHost)) {
      return this.store.catalogStore.catalogHost;
    }
    return online.length > 0 ? online[0].id : (this.store.catalogStore.hosts[0]?.id ?? '');
  }

  private botsOnSelectedHost(): HomeRow[] {
    if (!this.selectedHostId) {
      return [];
    }
    const raw = this.store.catalogStore.hostBotsByHost.get(this.selectedHostId) ?? [];
    const out: HomeRow[] = [];
    for (let i = 0; i < raw.length; i++) {
      const row = raw[i];
      if (row.botId && !row.executionHostId) {
        out.push(row);
      }
    }
    return out;
  }

  private toggleBot(botId: string): void {
    if (this.selectedBotIds.includes(botId)) {
      this.selectedBotIds = this.selectedBotIds.filter((id: string) => id !== botId);
    } else {
      this.selectedBotIds = this.selectedBotIds.concat([botId]);
    }
    this.errorText = '';
  }

  private canSubmit(): boolean {
    return !this.submitting &&
      this.selectedHostId.length > 0 &&
      this.groupName.trim().length > 0 &&
      this.selectedBotIds.length > 0;
  }

  private async handleCreate(): Promise<void> {
    if (!this.canSubmit() || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.submitting = true;
    this.errorText = '';
    try {
      const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === this.selectedHostId);
      const hostName = host ? this.store.displayHostName(host.id, host.name) : this.selectedHostId;
      const client = this.store.service.client(this.selectedHostId);
      const created = await createBotGroupOnHost(
        client,
        this.selectedHostId,
        hostName,
        this.groupName.trim(),
        this.selectedBotIds
      );
      showToastMessage(
        t('bots.harmony.groups.createdToast', { 'name': created.name }),
        1800,
        uiContext
      );
      this.onCreated(created);
    } catch (error) {
      const msg = (error as Error).message || t('bots.harmony.groups.createFailed');
      this.errorText = msg;
      showHarmonySnackBar(uiContext, msg, true);
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('bots.harmony.groups.createTitle'),
        cancelLabel: t('common.cancel'),
        actionLabel: this.submitting
          ? t('bots.harmony.groups.creating')
          : t('bots.harmony.groups.create'),
        actionEnabled: this.canSubmit(),
        onCancel: () => this.onClose(),
        onAction: () => {
          void this.handleCreate();
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.errorText.length > 0) {
            OrcaInlineBanner({
              message: this.errorText,
              tone: 'error',
              cardRadius: OrcaRadius.SURFACE
            })
          }

          if (this.connectedHosts().length > 1) {
            OrcaGroupedCard() {
              Column({ space: OrcaSpacing.SM }) {
                Text(t('home.bots.newGroupOn'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted'))
                Flex({
                  wrap: FlexWrap.Wrap,
                  space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
                }) {
                  ForEach(this.connectedHosts(), (host: PairedHost) => {
                    OrcaFilterChip({
                      label: this.store.displayHostName(host.id, host.name),
                      selected: this.selectedHostId === host.id,
                      onTap: () => {
                        if (this.selectedHostId !== host.id) {
                          this.selectedHostId = host.id;
                          this.selectedBotIds = [];
                        }
                      }
                    })
                  }, (host: PairedHost) => host.id)
                }
                .width('100%')
              }
              .width('100%')
              .padding(OrcaSpacing.MD)
              .alignItems(HorizontalAlign.Start)
            }
          }

          OrcaGroupedCard() {
            Column({ space: OrcaSpacing.SM }) {
              OrcaTextField({
                label: t('bots.harmony.groups.groupName'),
                placeholder: t('bots.harmony.groups.groupNamePlaceholder'),
                value: this.groupName,
                maxLength: 60,
                onChange: (val: string) => {
                  this.groupName = val;
                  this.errorText = '';
                }
              })
            }
            .width('100%')
            .padding(OrcaSpacing.MD)
          }

          OrcaGroupedCard() {
            Column({ space: OrcaSpacing.SM }) {
              Row() {
                Text(t('bots.harmony.groups.selectMembers'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted'))
                  .layoutWeight(1)
                OrcaStatusPill({
                  label: `${this.selectedBotIds.length}`,
                  tone: this.selectedBotIds.length > 0 ? 'accent' : 'muted'
                })
              }
              .width('100%')

              if (this.botsOnSelectedHost().length === 0) {
                Text(t('bots.harmony.groups.noBotsOnDevice'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
              } else {
                Column({ space: OrcaSpacing.XS }) {
                  ForEach(this.botsOnSelectedHost(), (bot: HomeRow) => {
                    Row({ space: OrcaSpacing.SM }) {
                      BotAvatarView({
                        mascot: bot.mascot ?? '',
                        avatarColor: bot.avatarColor ?? '',
                        avatarUri: bot.avatarUri ?? '',
                        avatarText: bot.avatarText ?? bot.title,
                        avatarSize: 34
                      })
                      Column({ space: 2 }) {
                        Text(bot.title)
                          .fontSize($r('app.float.orca_body_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_foreground'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (bot.botAgent) {
                          Text(bot.botAgent)
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontColor($r('app.color.orca_muted'))
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      Checkbox()
                        .select(this.selectedBotIds.includes(bot.botId ?? ''))
                        .selectedColor($r('app.color.orca_blue'))
                        .onChange(() => {
                          if (bot.botId) {
                            this.toggleBot(bot.botId);
                          }
                        })
                    }
                    .width('100%')
                    .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                    .borderRadius(OrcaRadius.CONTROL)
                    .backgroundColor(
                      this.selectedBotIds.includes(bot.botId ?? '')
                        ? $r('app.color.orca_selected')
                        : Color.Transparent
                    )
                    .alignItems(VerticalAlign.Center)
                    .attributeModifier(orcaPointLight('row'))
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.985 })
                    .onClick(() => {
                      if (bot.botId) {
                        this.toggleBot(bot.botId);
                      }
                    })
                  }, (bot: HomeRow) => `${bot.botId ?? bot.key ?? bot.title}:${this.selectedBotIds.includes(bot.botId ?? '') ? 1 : 0}`)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(OrcaSpacing.MD)
            .alignItems(HorizontalAlign.Start)
          }

          OrcaPrimaryButton({
            label: this.submitting
              ? t('bots.harmony.groups.creating')
              : t('bots.harmony.groups.createButton'),
            isEnabled: this.canSubmit(),
            loading: this.submitting,
            onTap: () => {
              void this.handleCreate();
            }
          })
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.SM,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp) + OrcaSpacing.LG
        })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
    }
    .width('100%')
    .height('100%')
  }
}
