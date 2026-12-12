import { LengthMetrics } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { showToastMessage } from '../../ui/Feedback';
import { orcaContextMenuOptions } from '../../ui/OrcaMotion';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton
} from '../../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  chunkGridRows,
  contentMaxWidth,
  emptyGridSlotIndices,
  gridLanes,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  responsiveCardPadding,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { EmptyStateView, PageHeaderBar } from '../../ui/StatusViews';
import { OrcaSwipeActionButton } from '../../ui/SwipeRows';
import {
  buildHostDeviceOverflowMenu,
  HostDeviceCard,
  HostDeviceCardActions,
  HostDeviceCardUpper
} from './HostDeviceCard';
import { HostNetworkSheet } from './HostNetworkSheet';
import {
  confirmRemoveHostDialog,
  copyHostEndpoint,
  countConnectedHosts,
  reconnectHostWithFeedback,
  showHostDiagnosticsDialog
} from './host-device-actions';

@ComponentV2
export struct DevicesTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Event onBack: () => void = () => {};
  @Event onOpenPairSheet: () => void = () => {};

  private readonly listScroller: Scroller = new Scroller();

  @Local private refreshing: boolean = false;
  @Local private reconnectingIds: string[] = [];
  @Local private networkSheetOpen: boolean = false;
  @Local private networkSheetHostId: string = '';
  @Local private localWidthVp: number = 0;

  private effectiveBreakpoint(): BreakpointType {
    return getWindowMetrics().windowBreakpoint;
  }

  private effectiveLanes(): number {
    return gridLanes(this.effectiveBreakpoint(), this.inSplitPane, this.localWidthVp);
  }

  private connectedCount(): number {
    return countConnectedHosts(this.store.hosts, this.store.connectedIds);
  }

  private isHostReconnecting(hostId: string): boolean {
    return this.reconnectingIds.includes(hostId);
  }

  private openNetworkSettings(host: PairedHost): void {
    this.store.kits?.haptics.impact('selection');
    this.networkSheetHostId = host.id;
    this.networkSheetOpen = true;
  }

  private async handleRefreshAll(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
      if (!this.store.demoModeEnabled) {
        showToastMessage(
          t('hosts.tab.refreshed'),
          1800,
          this.getUIContext()
        );
      }
    } finally {
      this.refreshing = false;
    }
  }

  private async reconnectDevice(host: PairedHost): Promise<void> {
    if (this.isHostReconnecting(host.id)) {
      return;
    }
    this.store.kits?.haptics.impact('light');
    this.reconnectingIds = this.reconnectingIds.concat(host.id);
    try {
      await reconnectHostWithFeedback(this.store, host, this.getUIContext(), () => {});
    } finally {
      this.reconnectingIds = this.reconnectingIds.filter((id: string) => id !== host.id);
    }
  }

  private disconnectDevice(host: PairedHost): void {
    this.store.kits?.haptics.impact('light');
    this.store.disconnectHost(host.id);
  }

  @Builder
  private networkSheetBuilder() {
    HostNetworkSheet({
      store: this.store,
      rev: this.rev,
      hostId: this.networkSheetHostId,
      onClose: () => {
        this.networkSheetOpen = false;
      }
    })
  }

  @Builder
  private headerTrailing() {
    OrcaIconButton({
      symbol: $r('sys.symbol.plus'),
      iconSize: OrcaIconSize.LG,
      glass: true,
      iconColor: $r('app.color.orca_blue'),
      a11yLabel: t('hosts.tab.addDevice'),
      onTap: () => {
        this.store.kits?.haptics.impact('selection');
        this.onOpenPairSheet();
      }
    })
  }

  @Builder
  private deviceSwipeActions(host: PairedHost) {
    Row({ space: OrcaSpacing.XS }) {
      OrcaSwipeActionButton({
        symbol: $r('sys.symbol.arrow_clockwise'),
        label: t('hosts.devices.reconnect'),
        bgColor: $r('app.color.orca_blue'),
        fgColor: $r('app.color.orca_button_primary_fg'),
        a11yLabel: t('hosts.tab.reconnectDeviceA11y', buildI18nParams('name', this.store.displayHostName(host.id, host.name))),
        onTap: () => {
          void this.reconnectDevice(host);
        }
      })
      OrcaSwipeActionButton({
        symbol: $r('sys.symbol.gearshape'),
        label: t('hosts.tab.network'),
        bgColor: $r('app.color.orca_button_secondary_bg'),
        fgColor: $r('app.color.orca_button_secondary_fg'),
        a11yLabel: t('hosts.tab.networkSettingsA11y', buildI18nParams('name', this.store.displayHostName(host.id, host.name))),
        onTap: () => this.openNetworkSettings(host)
      })
    }
    .height('100%')
    .padding({ left: OrcaSpacing.SM })
  }

  @Builder
  private hostContextMenu(host: PairedHost) {
    buildHostDeviceOverflowMenu(
      this.store.hostSummary(host).connected,
      true,
      () => this.openNetworkSettings(host),
      () => void this.reconnectDevice(host),
      () => copyHostEndpoint(this.store, host, this.getUIContext()),
      () => this.disconnectDevice(host),
      () => showHostDiagnosticsDialog(this.store, host, this.store.hostSummary(host), this.getUIContext()),
      () => confirmRemoveHostDialog(this.store, host, this.getUIContext(), () => {})
    );
  }

  @Builder
  private summaryHeader() {
    Column() {
      Column() {
        this.summaryCard()
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.MD })
  }

  @Builder
  private summaryCard() {
    OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
      Column({ space: OrcaSpacing.MD }) {
        Row({ space: OrcaSpacing.MD }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.computer'))
              .fontSize(OrcaIconSize.XXL)
              .fontColor([this.connectedCount() > 0 ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
          }
          .width(44)
          .height(44)
          .borderRadius(14)
          .backgroundColor($r('app.color.orca_accent'))

          Column({ space: OrcaSpacing.XXS }) {
            Text(
              this.store.hosts.length === 0
                ? t('hosts.devices.noPaired')
                : t('hosts.tab.connectedProgress', buildI18nParams('connected', this.connectedCount(), 'total', this.store.hosts.length))
            )
              .fontSize($r('app.float.orca_navtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
            Text(t('hosts.tab.subtitle'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        Row({ space: 10 }) {
          Column() {
            OrcaSecondaryButton({
              label: this.refreshing
                ? t('hosts.tab.refreshing')
                : t('hosts.tab.refreshAll'),
              leadingSymbol: $r('sys.symbol.arrow_clockwise'),
              buttonHeight: OrcaTouch.COMPACT_CHIP,
              isEnabled: !this.refreshing && this.store.hosts.length > 0,
              onTap: () => {
                void this.handleRefreshAll();
              }
            })
          }
          .layoutWeight(1)

          Column() {
            OrcaPrimaryButton({
              label: t('hosts.tab.addDevice'),
              leadingSymbol: $r('sys.symbol.plus'),
              buttonHeight: OrcaTouch.COMPACT_CHIP,
              onTap: () => {
                this.onOpenPairSheet();
              }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('hosts.tab.myDevices'),
        subtitle: this.store.hosts.length > 0
          ? t('hosts.tab.connectedProgress', buildI18nParams('connected', this.connectedCount(), 'total', this.store.hosts.length))
          : '',
        showBack: true,
        backA11y: t('common.back'),
        onBack: () => this.onBack(),
        trailing: () => {
          this.headerTrailing();
        }
      })

      if (this.store.hosts.length === 0) {
        Column() {
          EmptyStateView({
            icon: $r('app.media.orca_laptop'),
            title: t('hosts.tab.noPairedDevices'),
            subtitle: t('home.emptyState.openSettingsMobile'),
            actionLabel: t('hosts.tab.addDevice'),
            actionSymbol: $r('sys.symbol.plus'),
            onAction: () => {
              this.onOpenPairSheet();
            }
          })
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          left: horizontalInset(this.effectiveBreakpoint()),
          right: horizontalInset(this.effectiveBreakpoint()),
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.XL)
        })
      } else {
        Refresh({ refreshing: this.refreshing!! }) {
          List({ space: OrcaSpacing.MD, scroller: this.listScroller }) {
            ListItemGroup({ header: this.summaryHeader(), space: OrcaSpacing.MD }) {
              if (this.effectiveLanes() <= 1) {
                ForEach(this.store.hosts, (host: PairedHost) => {
                  ListItem() {
                    Column() {
                      HostDeviceCard({
                        store: this.store,
                        host: host,
                        summary: this.store.hostSummary(host),
                        reconnecting: this.isHostReconnecting(host.id),
                        embedded: false,
                        showCopyAction: true,
                        useLongPressActionSheet: false,
                        breakpoint: this.effectiveBreakpoint(),
                        onOpenNetwork: () => this.openNetworkSettings(host),
                        onReconnect: () => void this.reconnectDevice(host),
                        onDisconnect: () => this.disconnectDevice(host),
                        onDiagnostics: () => showHostDiagnosticsDialog(this.store, host, this.store.hostSummary(host), this.getUIContext()),
                        onRemove: () => confirmRemoveHostDialog(this.store, host, this.getUIContext(), () => {}),
                        onCopyEndpoint: () => copyHostEndpoint(this.store, host, this.getUIContext())
                      })
                    }
                    .width('100%')
                    .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                  }
                  .width('100%')
                  .swipeAction({
                    end: {
                      builder: () => {
                        this.deviceSwipeActions(host);
                      }
                    },
                    edgeEffect: SwipeEdgeEffect.Spring
                  })
                }, (host: PairedHost) => `${host.id}:${this.isHostReconnecting(host.id) ? 1 : 0}:${this.effectiveBreakpoint()}`)
              } else {
                ForEach(
                  chunkGridRows(this.store.hosts, this.effectiveLanes()),
                  (row: PairedHost[]) => {
                    ListItem() {
                      Column() {
                        Flex({
                          direction: FlexDirection.Row,
                          alignItems: ItemAlign.Stretch,
                          space: { main: LengthMetrics.vp(OrcaSpacing.MD) }
                        }) {
                          ForEach(row, (host: PairedHost) => {
                            Column() {
                              HostDeviceCardUpper({
                                store: this.store,
                                host: host,
                                summary: this.store.hostSummary(host),
                                reconnecting: this.isHostReconnecting(host.id),
                                showCopyAction: true,
                                breakpoint: this.effectiveBreakpoint(),
                                onOpenNetwork: () => this.openNetworkSettings(host),
                                onReconnect: () => void this.reconnectDevice(host),
                                onDisconnect: () => this.disconnectDevice(host),
                                onDiagnostics: () => showHostDiagnosticsDialog(this.store, host, this.store.hostSummary(host), this.getUIContext()),
                                onRemove: () => confirmRemoveHostDialog(this.store, host, this.getUIContext(), () => {}),
                                onCopyEndpoint: () => copyHostEndpoint(this.store, host, this.getUIContext())
                              })

                              HostDeviceCardActions({
                                reconnecting: this.isHostReconnecting(host.id),
                                onOpenNetwork: () => this.openNetworkSettings(host),
                                onReconnect: () => void this.reconnectDevice(host)
                              })
                                .margin({ top: OrcaSpacing.MD })
                            }
                            .layoutWeight(1)
                            .justifyContent(FlexAlign.SpaceBetween)
                            .alignItems(HorizontalAlign.Start)
                            .padding(responsiveCardPadding(this.effectiveBreakpoint()))
                            .backgroundColor($r('app.color.orca_card'))
                            .borderRadius(OrcaRadius.CARD)
                            .border({ width: 0.5, color: $r('app.color.orca_border') })
                            .hoverEffect(HoverEffect.Highlight)
                            .accessibilityGroup(true)
                            .bindContextMenu(
                              this.hostContextMenu(host),
                              ResponseType.LongPress,
                              orcaContextMenuOptions()
                            )
                          }, (host: PairedHost) => `${host.id}:${this.isHostReconnecting(host.id) ? 1 : 0}:${this.effectiveBreakpoint()}`)

                          if (row.length < this.effectiveLanes()) {
                            ForEach(
                              emptyGridSlotIndices(this.effectiveLanes() - row.length),
                              (slotIdx: number) => {
                                Column()
                                  .layoutWeight(1)
                              },
                              (slotIdx: number) => `empty:${slotIdx}`
                            )
                          }
                        }
                        .width('100%')
                      }
                      .width('100%')
                      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                    }
                    .width('100%')
                  },
                  (row: PairedHost[]) => `${row.map((h: PairedHost) => `${h.id}:${this.isHostReconnecting(h.id) ? 1 : 0}`).join('|')}:${this.effectiveLanes()}:${this.effectiveBreakpoint()}`
                )
              }
            }
          }
          .alignListItem(ListItemAlign.Center)
          .cachedCount(6)
          .chainAnimation(true)
          .width('100%')
          .height('100%')
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.XL)
          })
          .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
          .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
          .fadingEdge(true)
          .edgeEffect(EdgeEffect.Spring)
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => void this.handleRefreshAll())
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .onAreaChange((_old: Area, area: Area) => {
      const nextWidth = Number(area.width);
      if (nextWidth > 0 && nextWidth !== this.localWidthVp) {
        this.localWidthVp = nextWidth;
      }
    })
    .bindSheet(this.networkSheetOpen!!, this.networkSheetBuilder(), orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE))
  }
}
