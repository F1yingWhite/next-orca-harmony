import { preferences } from '@kit.ArkData';
import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { compareActivityRows } from '../../application/activity-ranking';
import {
  BOTS_GROUPS_RUNTIME_CAPABILITY,
  BotGroupRecord as LegacyBotGroupRecord,
  listBotGroupsOnHost,
  reorderBotGroupOnHost,
  reorderBotOnHost
} from '../../application/bot-groups-service';
import {
  formatBotCountBadge,
  matchesBotSearchText,
  normalizeBotSearchQuery
} from '../../application/bot-management-service';
import { selectInlineBotChats } from '../../application/bot-chat-tree';
import {
  BotGroupRecord,
  formatGroupLatestPreview
} from '../../application/bot-group-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { BotChatEntry, HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore, BotComputerGroup } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  orcaPointLight,
  orcaStatusGlow
} from '../../ui/OrcaImmersiveLight';
import { OrcaMotion, orcaContextMenuOptions } from '../../ui/OrcaMotion';
import {
  OrcaFilterChip,
  OrcaIconButton,
  OrcaSkeletonCard,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  contentMaxWidth,
  floatingTabBottomClearance,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import {
  BotAvatarView,
  EmptyStateView,
  OrcaPullRefreshIndicator,
  OrcaPullRefreshState,
  SectionHeaderView,
  orcaEmptyRefreshBuilder
} from '../../ui/StatusViews';
import { BotGroupRoomSheet } from '../bots/BotGroupRoomSheet';
import { BotRowCard } from '../bots/BotRowCard';
import { NewBotGroupSheet } from '../bots/NewBotGroupSheet';
import { BotGroupSettingsSheet } from '../bots/BotGroupSettingsSheet';
import { HOME_TAB_BOTS } from './HomeTabConfig';
import {
  HomeTabControlStrip,
  resolveSelectedHostName
} from './HomeTabControlStrip';

const BOT_ORDER_PREFS_NAME = 'orca_bot_manual_order_v1';
const BOT_ORDER_PREFS_KEY = 'orders_by_host';

interface BotReorderEntry {
  key: string;
  id: string;
  kind: 'bot' | 'group';
  name: string;
  botRow: HomeRow | null;
  memberCount: number;
}

function botRowRenderKey(hostId: string, connected: boolean, row: HomeRow, idx: number, orderRev: number): string {
  const idPart = row.botId || `${row.workspace}:${row.pane}`;
  return `bot:${hostId}:${row.executionHostId ?? ''}:${idPart}:${idx}:${orderRev}:${connected ? 1 : 0}:${row.paused ? 1 : 0}:${row.state ?? ''}:${row.dot ?? ''}:${row.unread ? 1 : 0}:${row.needsYou ?? 0}:${row.mascot ?? ''}:${row.avatarVersion ?? ''}:${row.avatarUri ? 1 : 0}:${row.detail.length}:${row.title}`;
}

function sortBotsByOrder(rows: HomeRow[], savedKeys: string[]): HomeRow[] {
  const rankMap: Map<string, number> = new Map();
  for (let i = 0; i < savedKeys.length; i++) {
    rankMap.set(savedKeys[i], i);
  }
  const hasExplicitOrder = savedKeys.length > 0 || rows.some((r: HomeRow) => typeof r.sidebarOrder === 'number');
  if (!hasExplicitOrder) {
    return rows.sort((a: HomeRow, b: HomeRow) => compareActivityRows(a, b, true));
  }
  return rows.sort((a: HomeRow, b: HomeRow) => {
    const aKey = a.botId ? `bot:${a.botId}` : '';
    const bKey = b.botId ? `bot:${b.botId}` : '';
    const aRank = aKey && rankMap.has(aKey) ? (rankMap.get(aKey) as number) : -1;
    const bRank = bKey && rankMap.has(bKey) ? (rankMap.get(bKey) as number) : -1;
    if (aRank >= 0 && bRank >= 0 && aRank !== bRank) {
      return aRank - bRank;
    }
    if (aRank >= 0 && bRank < 0) {
      return -1;
    }
    if (bRank >= 0 && aRank < 0) {
      return 1;
    }
    const aOrder = typeof a.sidebarOrder === 'number' ? a.sidebarOrder : Number.MAX_SAFE_INTEGER;
    const bOrder = typeof b.sidebarOrder === 'number' ? b.sidebarOrder : Number.MAX_SAFE_INTEGER;
    if (aOrder !== bOrder) {
      return aOrder - bOrder;
    }
    return compareActivityRows(a, b, true);
  });
}

function filterBotsForHost(rawBots: HomeRow[], displayHost: string, store: AppStore): HomeRow[] {
  const words = normalizeBotSearchQuery(store.catalogStore.botQuery);
  const filter = store.catalogStore.botsFilter;
  const demoFiltered = store.catalogStore.filterHomeRowsForDemo(rawBots);
  return demoFiltered.filter((row: HomeRow) => {
    if (filter === 'needs-you' && (row.needsYou ?? 0) <= 0) {
      return false;
    }
    if (filter === 'active' && row.paused) {
      return false;
    }
    if (filter === 'paused' && !row.paused) {
      return false;
    }
    if (!words) {
      return true;
    }
    return matchesBotSearchText(row.title, words) ||
      matchesBotSearchText(displayHost, words) ||
      matchesBotSearchText(row.detail, words) ||
      matchesBotSearchText(row.botAgent ?? '', words);
  });
}

function filterBotGroupsForHost(rawGroups: BotGroupRecord[], displayHost: string, store: AppStore): BotGroupRecord[] {
  const words = normalizeBotSearchQuery(store.catalogStore.botQuery);
  const filter = store.catalogStore.botsFilter;
  if (filter === 'needs-you' || filter === 'paused') {
    return [];
  }
  if (!words) {
    return rawGroups.slice();
  }
  return rawGroups.filter((group: BotGroupRecord) => {
    const preview = group.latest?.text ?? '';
    return matchesBotSearchText(group.name, words) ||
      matchesBotSearchText(displayHost, words) ||
      matchesBotSearchText(preview, words);
  });
}

@ComponentV2
struct BotGroupSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param fallbackHostName: string = '';
  @Param groupConnected: boolean = false;
  @Param isRemoteGroup: boolean = false;
  @Param botCount: number = 0;
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Event onCreateGroup: (hostId: string) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get isConnected(): boolean {
    if (this.isRemoteGroup) {
      return this.groupConnected;
    }
    return this.store.catalogStore.connectedIds.includes(this.hostId);
  }

  @Computed
  get resolvedHostName(): string {
    if (this.isRemoteGroup) {
      return this.fallbackHostName;
    }
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === this.hostId);
    if (host) {
      return this.store.displayHostName(host.id, host.name);
    }
    return this.store.displayHostName(this.hostId, this.fallbackHostName);
  }

  @Computed
  get totalCount(): number {
    if (this.isRemoteGroup) {
      return this.botCount;
    }
    const rawGroups = this.store.botGroupStore.groupsForHost(this.hostId);
    const groupRowsCount = filterBotGroupsForHost(rawGroups, this.resolvedHostName, this.store).length;
    return this.botCount + groupRowsCount;
  }

  @Computed
  get canCreateGroup(): boolean {
    if (!this.isConnected || !this.store.botGroupStore.supportsGroups(this.hostId)) {
      return false;
    }
    const rawBots = this.store.catalogStore.hostBotsByHost.get(this.hostId) ?? [];
    return rawBots.some((r: HomeRow) => !!(r.botId ?? ''));
  }

  build() {
    if (this.store.catalogStore.catalogHost === '' || !this.isConnected || this.canCreateGroup) {
      Column() {
        Column() {
          SectionHeaderView({
            title: this.isConnected
              ? this.resolvedHostName
              : `${this.resolvedHostName} · ${t('home.harmony.offline')}`,
            countText: formatBotCountBadge(this.totalCount),
            actionLabel: !this.isRemoteGroup && this.canCreateGroup ? t('bots.groups.newGroup') : '',
            onAction: () => {
              if (!this.isRemoteGroup && this.canCreateGroup) {
                this.onCreateGroup(this.hostId);
              }
            }
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
  }
}

@ComponentV2
struct BotHostCardList {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param fallbackHostName: string = '';
  @Param groupConnected: boolean = false;
  @Param isRemoteGroup: boolean = false;
  @Param bots: HomeRow[] = [];
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Param focusedIndex: number = -1;
  @Param flatBotRows: HomeRow[] = [];
  @Param duplicateBotTitleSet: Set<string> = new Set();
  @Param orderRevision: number = 0;
  @Event onOpenBotRow: (row: HomeRow) => void = () => {};
  @Event onOpenBotDetail: (hostId: string, botId: string) => void = () => {};
  @Event onOpenBotGroup: (group: BotGroupRecord) => void = () => {};
  @Event onOpenBotChatThread: (row: HomeRow, chat: BotChatEntry) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  @Computed
  private get chatsCacheRev(): number {
    return this.store.botDetailStore.botChatsCacheRev;
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get isConnected(): boolean {
    if (this.isRemoteGroup) {
      return this.groupConnected;
    }
    return this.store.catalogStore.connectedIds.includes(this.hostId);
  }

  @Computed
  get resolvedHostName(): string {
    if (this.isRemoteGroup) {
      return this.fallbackHostName;
    }
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === this.hostId);
    if (host) {
      return this.store.displayHostName(host.id, host.name);
    }
    return this.store.displayHostName(this.hostId, this.fallbackHostName);
  }

  @Computed
  get groups(): BotGroupRecord[] {
    if (this.isRemoteGroup) {
      return [];
    }
    const rawGroups = this.store.botGroupStore.groupsForHost(this.hostId);
    return filterBotGroupsForHost(rawGroups, this.resolvedHostName, this.store);
  }

  private groupMemberCountText(group: BotGroupRecord): string {
    const count = group.members.length + group.remoteMembers.length;
    const p: I18nParams = {};
    p['count'] = count;
    return t(count === 1 ? 'bots.groups.memberAgents_one' : 'bots.groups.memberAgents_other', p);
  }
  private activeBotId(): string {
    return this.store.activeBotRow?.botId ?? this.store.activeBotId ?? '';
  }

  private activeBotHostId(): string {
    return this.store.activeBotRow?.hostId ?? this.store.activeBotHostId ?? '';
  }

  private isBotRowSelected(row: HomeRow): boolean {
    const curBotId = this.activeBotId();
    if (!curBotId || !row.botId || row.botId !== curBotId) {
      return false;
    }
    const curHostId = this.activeBotHostId();
    if (curHostId && row.hostId && row.hostId !== curHostId) {
      return false;
    }
    return true;
  }

  private isBotRowFocused(row: HomeRow): boolean {
    if (this.focusedIndex < 0 || this.focusedIndex >= this.flatBotRows.length) {
      return false;
    }
    const target = this.flatBotRows[this.focusedIndex];
    return target === row || (!!row.botId && target.botId === row.botId && target.hostId === row.hostId);
  }

  private botRowExpandKey(row: HomeRow, idx: number): string {
    const base = botRowRenderKey(row.hostId || this.hostId, this.isConnected, row, idx, this.orderRevision);
    const botId = row.botId ?? '';
    if (!botId) {
      return base;
    }
    const expanded = this.store.isBotChatsExpanded(this.hostId, botId);
    if (!expanded) {
      return `${base}:c`;
    }
    const loading = this.store.isBotChatsLoading(this.hostId, botId);
    const unsupported = this.store.isBotChatsUnsupported(this.hostId, botId);
    const chats = this.store.cachedBotChats(this.hostId, botId);
    const top = chats.length > 0 ? chats[0] : undefined;
    const activeSid = this.store.currentSession?.id ?? '';
    return `${base}:e:${loading ? 1 : 0}:${unsupported ? 1 : 0}:${chats.length}:${top?.id ?? ''}:${top?.lastActivityAt ?? 0}:${top?.title ?? ''}:${activeSid}:${this.chatsCacheRev}`;
  }

  private inlineSelection(botId: string) {
    return selectInlineBotChats(this.store.cachedBotChats(this.hostId, botId), 5);
  }

  @Builder
  private inlineBotChatsList(row: HomeRow) {
    Column() {
      if (this.store.isBotChatsLoading(this.hostId, row.botId ?? '') && this.store.cachedBotChats(this.hostId, row.botId ?? '').length === 0) {
        Row({ space: OrcaSpacing.SM }) {
          LoadingProgress()
            .width(OrcaIconSize.SM)
            .height(OrcaIconSize.SM)
            .color($r('app.color.orca_muted'))
          Text(t('bots.harmony.row.loadingChats'))
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      } else if (this.store.isBotChatsUnsupported(this.hostId, row.botId ?? '')) {
        Text(t('bots.harmony.detailScreen.chatsUnsupportedTitle'))
          .width('100%')
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight($r('app.float.orca_meta_line'))
          .fontColor($r('app.color.orca_muted'))
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      } else if (this.inlineSelection(row.botId ?? '').visible.length === 0) {
        Row({ space: OrcaSpacing.SM }) {
          Text(t('bots.harmony.row.noChats'))
            .layoutWeight(1)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
          Text(t('home.harmony.viewBotDetails'))
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_blue'))
            .onClick(() => {
              if (row.botId) {
                this.onOpenBotDetail(this.hostId, row.botId);
              }
            })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      } else {
        ForEach(
          this.inlineSelection(row.botId ?? '').visible,
          (chat: BotChatEntry, cIdx: number) => {
            Column() {
              if (cIdx > 0) {
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)
              }
              Row({ space: OrcaSpacing.SM }) {
                Row()
                  .width(6)
                  .height(6)
                  .borderRadius(3)
                  .backgroundColor(
                    chat.lastAsked
                      ? $r('app.color.orca_question')
                      : (chat.closed ? $r('app.color.orca_muted') : $r('app.color.orca_blue'))
                  )

                Column({ space: 2 }) {
                  Row({ space: OrcaSpacing.XSM }) {
                    Text(
                      chat.title || (chat.home
                        ? t('bots.chat.home')
                        : t('bots.harmony.chatsSheet.chat'))
                    )
                      .layoutWeight(1)
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .lineHeight($r('app.float.orca_rowsubtitle_line'))
                      .fontWeight(chat.lastAsked ? FontWeight.Bold : FontWeight.Medium)
                      .fontColor(chat.closed ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    if (chat.home) {
                      OrcaStatusPill({
                        label: t('bots.harmony.chatsSheet.home'),
                        tone: 'accent'
                      })
                    }

                    if (chat.age) {
                      Text(chat.age)
                        .fontSize($r('app.float.orca_meta_size'))
                        .lineHeight($r('app.float.orca_meta_line'))
                        .fontColor($r('app.color.orca_text_tertiary'))
                        .maxLines(1)
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  if (chat.lastAsked || chat.lastSaid) {
                    Text(chat.lastAsked || chat.lastSaid)
                      .width('100%')
                      .fontSize($r('app.float.orca_meta_size'))
                      .lineHeight($r('app.float.orca_meta_line'))
                      .fontColor(chat.lastAsked ? $r('app.color.orca_question_text') : $r('app.color.orca_muted'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_text_tertiary')])
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
              .alignItems(VerticalAlign.Center)
              .backgroundColor(
                this.store.currentSession?.id === chat.id
                  ? $r('app.color.orca_selected')
                  : Color.Transparent
              )
              .stateStyles({
                normal: {
                  .backgroundColor(
                    this.store.currentSession?.id === chat.id
                      ? $r('app.color.orca_selected')
                      : Color.Transparent
                  )
                },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .onClick(() => this.onOpenBotChatThread(row, chat))
            }
            .width('100%')
          },
          (chat: BotChatEntry) => `inline-chat:${row.botId ?? ''}:${chat.id}:${chat.lastActivityAt}:${chat.closed ? 1 : 0}:${chat.title}`
        )

        if (this.inlineSelection(row.botId ?? '').hiddenCount > 0) {
          Row() {
            Text(t('bots.harmony.row.viewAllChats', buildI18nParams('count', this.store.cachedBotChats(this.hostId, row.botId ?? '').length)))
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_blue'))
          }
          .width('100%')
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.SM })
          .onClick(() => {
            if (row.botId) {
              this.onOpenBotDetail(this.hostId, row.botId);
            }
          })
        }
      }
    }
    .width('100%')
    .padding({ left: 32, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XS })
    .backgroundColor($r('app.color.orca_panel'))
  }

  @Builder
  private botRowContextMenu(row: HomeRow) {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.CHAT)
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: t('home.harmony.openChat')
      })
        .onClick(() => this.onOpenBotRow(row))

      if (row.hostId && row.botId) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(
            row.paused ? $r('sys.symbol.play_circle') : $r('sys.symbol.pause')
          )
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_foreground')]),
          content: row.paused ? t('home.harmony.resumeBot') : t('home.harmony.pauseBot')
        })
          .enabled(!this.store.botDetailStore.botActionBusy)
          .onClick(() => {
            void this.store.updateBotSettings(row.hostId!, row.botId!, { paused: !row.paused });
          })

        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.ITEMS)
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_foreground')]),
          content: t('home.harmony.viewBotDetails')
        })
          .onClick(() => this.onOpenBotDetail(row.hostId!, row.botId!))
      }
    }
  }

  private hasNeedsYouBot(): boolean {
    if (!this.isConnected) {
      return false;
    }
    for (let i = 0; i < this.bots.length; i++) {
      if ((this.bots[i].needsYou ?? 0) > 0) {
        return true;
      }
    }
    return false;
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      if (this.groups.length > 0) {
        Column() {
          ForEach(
            this.groups,
            (group: BotGroupRecord, idx: number) => {
              Column() {
                if (idx > 0) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                }
                Row({ space: OrcaSpacing.MD }) {
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph(OrcaIcons.CHAT)
                      .fontSize(OrcaIconSize.MD)
                      .fontColor([$r('app.color.orca_blue')])
                  }
                  .width(32)
                  .height(32)
                  .borderRadius(OrcaRadius.PILL)
                  .backgroundColor($r('app.color.orca_composer_control'))

                  Column({ space: 3 }) {
                    Row({ space: OrcaSpacing.XS }) {
                      Text(group.name)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .lineHeight($r('app.float.orca_rowtitle_line'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.isConnected ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.groupMemberCountText(group))
                        .fontSize($r('app.float.orca_meta_size'))
                        .lineHeight($r('app.float.orca_meta_line'))
                        .fontColor($r('app.color.orca_text_tertiary'))
                        .maxLines(1)
                    }
                    .width('100%')

                    if (formatGroupLatestPreview(group, t('bots.groups.you')).length > 0) {
                      Text(formatGroupLatestPreview(group, t('bots.groups.you')))
                        .width('100%')
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .lineHeight($r('app.float.orca_rowsubtitle_line'))
                        .fontColor($r('app.color.orca_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_text_tertiary')])
                }
                .width('100%')
                .constraintSize({ minHeight: 54 })
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                .alignItems(VerticalAlign.Center)
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .onClick(() => this.onOpenBotGroup(group))
              }
              .width('100%')
            },
            (group: BotGroupRecord, idx: number) => `bot-group-row:${this.hostId}:${group.executionHostId}:${group.id}:${idx}:${group.latest?.at ?? 0}`
          )
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_card'))
        .borderRadius(OrcaRadius.CARD)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clip(true)
      }

      if (this.bots.length > 0) {
        Column() {
          ForEach(
            this.bots,
            (row: HomeRow, idx: number) => {
              Column() {
                if (idx > 0) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                }
                BotRowCard({
                  row: row,
                  showComputerSubtitle: !this.store.catalogStore.catalogHost && this.duplicateBotTitleSet.has(row.title.trim().normalize('NFC').toLowerCase()),
                  computerSubtitleOverride: this.resolvedHostName,
                  first: idx === 0,
                  last: idx === this.bots.length - 1,
                  embedded: true,
                  dimmed: !this.isConnected,
                  useHostOffline: true,
                  hostOffline: !this.isConnected,
                  isSelected: this.isBotRowSelected(row) || this.isBotRowFocused(row),
                  breakpoint: this.effectiveBreakpoint(),
                  expandable: !!row.botId,
                  expanded: !!row.botId && this.store.isBotChatsExpanded(this.hostId, row.botId),
                  expandLoading: !!row.botId && this.store.isBotChatsLoading(this.hostId, row.botId),
                  onSelect: () => this.onOpenBotRow(row),
                  onToggleExpand: () => {
                    if (row.botId) {
                      this.store.toggleBotChatsExpanded(this.hostId, row.botId);
                    }
                  }
                })
                  .bindContextMenu(this.botRowContextMenu(row), ResponseType.LongPress, orcaContextMenuOptions())

                if (row.botId && this.store.isBotChatsExpanded(this.hostId, row.botId)) {
                  this.inlineBotChatsList(row)
                }
              }
              .width('100%')
            },
            (row: HomeRow, idx: number) => this.botRowExpandKey(row, idx)
          )
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_card'))
        .borderRadius(OrcaRadius.CARD)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clip(true)
        .attributeModifier(this.hasNeedsYouBot() ? orcaStatusGlow('needs_you') : orcaPointLight('card'))
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
  }
}

@ComponentV2
export struct BotsTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param topHeaderInsetVp: number = 0;
  @Event onOpenSession: () => void = () => {};

  @Local private refreshing: boolean = false;
  private readonly pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  private refreshInFlight: boolean = false;
  @Local private focusedIndex: number = -1;
  @Local private chatGroups: LegacyBotGroupRecord[] = [];
  @Local private showNewGroupSheet: boolean = false;
  @Local private activeRoomGroup: LegacyBotGroupRecord | null = null;
  @Local private showGroupRoomSheet: boolean = false;
  @Local private showCreateGroupSheet: boolean = false;
  @Local private createGroupHostId: string = '';
  @Local private showReorderSheet: boolean = false;
  @Local private reorderHostId: string = '';
  @Local private reorderEntries: BotReorderEntry[] = [];
  @Local private reorderSaving: boolean = false;
  @Local private orderRevision: number = 0;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();
  private groupsLoadSeq: number = 0;
  private manualOrderByHost: Map<string, string[]> = new Map();

  aboutToAppear(): void {
    void this.loadSavedBotOrder();
    void this.loadBotGroups();
  }

  @Monitor('rev')
  onRevChanged(): void {
    if (this.chatGroups.length === 0 && this.hasGroupCapableHost()) {
      void this.loadBotGroups();
    }
  }

  private async loadSavedBotOrder(): Promise<void> {
    if (!this.store.context) {
      return;
    }
    try {
      const prefs = await preferences.getPreferences(this.store.context, BOT_ORDER_PREFS_NAME);
      const raw = await prefs.get(BOT_ORDER_PREFS_KEY, '');
      if (typeof raw !== 'string' || !raw) {
        return;
      }
      const parsed = JSON.parse(raw) as Record<string, Object>;
      if (!parsed || typeof parsed !== 'object') {
        return;
      }
      const next: Map<string, string[]> = new Map();
      const keys = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const hostId = keys[i];
        const arr = parsed[hostId];
        if (Array.isArray(arr)) {
          const list: string[] = [];
          const items = arr as Object[];
          for (let j = 0; j < items.length; j++) {
            if (typeof items[j] === 'string') {
              list.push(items[j] as string);
            }
          }
          if (list.length > 0) {
            next.set(hostId, list);
          }
        }
      }
      this.manualOrderByHost = next;
      this.orderRevision++;
    } catch {
      // Ignore malformed local order preferences
    }
  }

  private async persistSavedBotOrder(): Promise<void> {
    if (!this.store.context) {
      return;
    }
    try {
      const obj: Record<string, string[]> = {};
      this.manualOrderByHost.forEach((order: string[], hostId: string) => {
        obj[hostId] = order;
      });
      const prefs = await preferences.getPreferences(this.store.context, BOT_ORDER_PREFS_NAME);
      await prefs.put(BOT_ORDER_PREFS_KEY, JSON.stringify(obj));
      await prefs.flush();
    } catch {
      // Best-effort local persistence
    }
  }

  private orderKeysForHost(hostId: string): string[] {
    return this.manualOrderByHost.get(hostId) ?? [];
  }

  private resolveGroupMemberBots(group: LegacyBotGroupRecord): HomeRow[] {
    const raw = this.store.catalogStore.hostBotsByHost.get(group.hostId) ?? [];
    const out: HomeRow[] = [];
    for (let i = 0; i < group.members.length; i++) {
      const memberId = group.members[i].botId;
      for (let j = 0; j < raw.length; j++) {
        if (raw[j].botId === memberId) {
          out.push(raw[j]);
          break;
        }
      }
    }
    return out;
  }

  private reorderableHosts(): PairedHost[] {
    const hosts = this.store.catalogStore.hosts;
    const connectedIds = this.store.catalogStore.connectedIds;
    const out: PairedHost[] = [];
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (!connectedIds.includes(host.id)) {
        continue;
      }
      const bots = (this.store.catalogStore.hostBotsByHost.get(host.id) ?? []).filter(
        (r: HomeRow) => Boolean(r.botId) && !r.executionHostId
      );
      const groups = this.chatGroups.filter((g: LegacyBotGroupRecord) => g.hostId === host.id);
      if (bots.length + groups.length >= 2) {
        out.push(host);
      }
    }
    return out;
  }

  private canReorderAnyHost(): boolean {
    return !this.store.demoModeEnabled && this.reorderableHosts().length > 0;
  }

  private buildReorderEntriesForHost(hostId: string): BotReorderEntry[] {
    const rawBots = (this.store.catalogStore.hostBotsByHost.get(hostId) ?? []).filter(
      (r: HomeRow) => Boolean(r.botId) && !r.executionHostId
    );
    const savedKeys = this.orderKeysForHost(hostId);
    const sortedBots = sortBotsByOrder(rawBots.slice(), savedKeys);
    const hostGroups = this.chatGroups.filter((g: LegacyBotGroupRecord) => g.hostId === hostId);
    const entries: BotReorderEntry[] = [];
    for (let i = 0; i < sortedBots.length; i++) {
      const bot = sortedBots[i];
      if (bot.botId) {
        entries.push({
          key: `bot:${bot.botId}`,
          id: bot.botId,
          kind: 'bot',
          name: bot.title,
          botRow: bot,
          memberCount: 0
        });
      }
    }
    for (let i = 0; i < hostGroups.length; i++) {
      const g = hostGroups[i];
      entries.push({
        key: `group:${g.id}`,
        id: g.id,
        kind: 'group',
        name: g.name,
        botRow: null,
        memberCount: g.members.length
      });
    }
    if (savedKeys.length > 0) {
      const rankMap: Map<string, number> = new Map();
      for (let i = 0; i < savedKeys.length; i++) {
        rankMap.set(savedKeys[i], i);
      }
      entries.sort((a: BotReorderEntry, b: BotReorderEntry) => {
        const ra = rankMap.has(a.key) ? (rankMap.get(a.key) as number) : Number.MAX_SAFE_INTEGER;
        const rb = rankMap.has(b.key) ? (rankMap.get(b.key) as number) : Number.MAX_SAFE_INTEGER;
        return ra - rb;
      });
    }
    return entries;
  }

  private openReorderSheet(): void {
    const hosts = this.reorderableHosts();
    if (hosts.length === 0) {
      return;
    }
    const preferred = this.store.catalogStore.catalogHost;
    const match = hosts.find((h: PairedHost) => h.id === preferred);
    const hostId = match ? match.id : hosts[0].id;
    this.reorderHostId = hostId;
    this.reorderEntries = this.buildReorderEntriesForHost(hostId);
    this.showReorderSheet = true;
  }

  private moveReorderEntry(index: number, delta: number): void {
    const target = index + delta;
    if (target < 0 || target >= this.reorderEntries.length) {
      return;
    }
    this.store.kits?.haptics.impact('selection');
    const next = this.reorderEntries.slice();
    const moved = next[index];
    next[index] = next[target];
    next[target] = moved;
    try {
      this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
        this.reorderEntries = next;
      });
    } catch {
      this.reorderEntries = next;
    }
  }

  private async saveReorderEntries(): Promise<void> {
    if (this.reorderSaving || !this.reorderHostId) {
      return;
    }
    const uiContext = this.getUIContext();
    this.reorderSaving = true;
    try {
      const hostId = this.reorderHostId;
      const keys = this.reorderEntries.map((entry: BotReorderEntry) => entry.key);
      this.manualOrderByHost.set(hostId, keys);
      this.orderRevision++;
      await this.persistSavedBotOrder();

      if (this.store.service && this.store.catalogStore.connectedIds.includes(hostId)) {
        const client = this.store.service.client(hostId);
        const tasks: Promise<void>[] = [];
        for (let i = 0; i < this.reorderEntries.length; i++) {
          const entry = this.reorderEntries[i];
          if (entry.kind === 'bot') {
            tasks.push(reorderBotOnHost(client, entry.id, i).catch(() => {}));
          } else {
            tasks.push(reorderBotGroupOnHost(client, entry.id, i).catch(() => {}));
          }
        }
        await Promise.all(tasks);
      }

      // Apply group order immediately in chatGroups list
      const groupRank: Map<string, number> = new Map();
      for (let i = 0; i < keys.length; i++) {
        if (keys[i].startsWith('group:')) {
          groupRank.set(keys[i].slice('group:'.length), i);
        }
      }
      if (groupRank.size > 0) {
        this.chatGroups = this.chatGroups.slice().sort((a: LegacyBotGroupRecord, b: LegacyBotGroupRecord) => {
          if (a.hostId === hostId && b.hostId === hostId) {
            const ra = groupRank.has(a.id) ? (groupRank.get(a.id) as number) : Number.MAX_SAFE_INTEGER;
            const rb = groupRank.has(b.id) ? (groupRank.get(b.id) as number) : Number.MAX_SAFE_INTEGER;
            if (ra !== rb) {
              return ra - rb;
            }
          }
          const aAt = a.latest?.at ?? a.createdAt;
          const bAt = b.latest?.at ?? b.createdAt;
          return bAt - aAt;
        });
      }

      this.store.kits?.haptics.notify('success');
      showToastMessage(t('bots.harmony.reorder.saved'), 1600, uiContext);
      this.showReorderSheet = false;
      void this.store.refreshAllHosts();
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message || t('bots.harmony.reorder.failed'), true);
    } finally {
      this.reorderSaving = false;
    }
  }

  private hasGroupCapableHost(): boolean {
    if (!this.store.service) {
      return false;
    }
    const connectedIds = this.store.catalogStore.connectedIds;
    for (let i = 0; i < connectedIds.length; i++) {
      const caps = this.store.service.capabilities.get(connectedIds[i]) ?? [];
      if (caps.includes(BOTS_GROUPS_RUNTIME_CAPABILITY)) {
        return true;
      }
    }
    return false;
  }

  private async loadBotGroups(): Promise<void> {
    if (!this.store.service) {
      return;
    }
    const seq = ++this.groupsLoadSeq;
    const hosts = this.store.catalogStore.hosts;
    const connectedIds = this.store.catalogStore.connectedIds;
    const collected: LegacyBotGroupRecord[] = [];
    const seenGroupKeys = new Set<string>();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (!connectedIds.includes(host.id)) {
        continue;
      }
      const caps = this.store.service.capabilities.get(host.id) ?? [];
      if (!caps.includes(BOTS_GROUPS_RUNTIME_CAPABILITY)) {
        continue;
      }
      try {
        const client = this.store.service.client(host.id);
        const hostName = this.store.displayHostName(host.id, host.name);
        const installScope = this.store.catalogStore.directHostInstallationId(host.id) || host.id;
        const listed = await listBotGroupsOnHost(client, host.id, hostName);
        for (let j = 0; j < listed.length; j++) {
          const dedupKey = `${installScope}:${listed[j].id}`;
          if (!seenGroupKeys.has(dedupKey)) {
            seenGroupKeys.add(dedupKey);
            collected.push(listed[j]);
          }
        }
      } catch {
        // Ignore transient host read errors so remaining hosts still render.
      }
    }
    if (seq !== this.groupsLoadSeq) {
      return;
    }
    collected.sort((a: LegacyBotGroupRecord, b: LegacyBotGroupRecord) => {
      const aAt = a.latest?.at ?? a.createdAt;
      const bAt = b.latest?.at ?? b.createdAt;
      return bAt - aAt;
    });
    this.chatGroups = collected;
  }

  @Computed
  get filteredChatGroups(): LegacyBotGroupRecord[] {
    const catalogHost = this.store.catalogStore.catalogHost;
    const words = normalizeBotSearchQuery(this.store.catalogStore.botQuery);
    return this.chatGroups.filter((g: LegacyBotGroupRecord) => {
      if (catalogHost && g.hostId !== catalogHost) {
        return false;
      }
      if (!words) {
        return true;
      }
      return matchesBotSearchText(g.name, words) ||
        matchesBotSearchText(g.hostName, words) ||
        matchesBotSearchText(g.latest?.text ?? '', words);
    });
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private async handleRefresh(): Promise<void> {
    if (this.refreshInFlight) {
      return;
    }
    this.refreshInFlight = true;
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
      await this.loadBotGroups();
      await this.store.refreshExpandedBotChats();
    } finally {
      this.refreshInFlight = false;
      this.refreshing = false;
      this.pullState.reset();
    }
  }

  @Computed
  get botsFilterCount(): number {
    return this.store.activeBotsFilterCount();
  }

  @Computed
  get botGroups(): BotComputerGroup[] {
    const _orderRev = this.orderRevision;
    const catalogHost = this.store.catalogStore.catalogHost;
    const merged = this.store.catalogStore.mergedBotGroups(catalogHost);
    const groups: BotComputerGroup[] = [];
    for (let i = 0; i < merged.length; i++) {
      const g = merged[i];
      const filtered = filterBotsForHost(g.bots, g.hostName, this.store);
      const filteredGroups = g.isRemoteGroup
        ? []
        : filterBotGroupsForHost(this.store.botGroupStore.groupsForHost(g.hostId), g.hostName, this.store);
      if (filtered.length > 0 || filteredGroups.length > 0) {
        const ordered = sortBotsByOrder(
          filtered,
          g.isRemoteGroup ? [] : this.orderKeysForHost(g.hostId)
        );
        groups.push({
          groupKey: g.groupKey,
          isRemoteGroup: g.isRemoteGroup,
          hostId: g.hostId,
          hostName: g.hostName,
          connected: g.connected,
          offlineSince: g.offlineSince,
          bots: ordered
        });
      }
    }
    return _orderRev >= 0 ? groups : groups;
  }

  @Computed
  get duplicateBotTitleSet(): Set<string> {
    const rows = this.store.botsCatalog();
    const counts: Map<string, number> = new Map();
    for (const row of rows) {
      const key = row.title.trim().normalize('NFC').toLowerCase();
      if (!key) {
        continue;
      }
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    const dupes: Set<string> = new Set();
    counts.forEach((count: number, key: string) => {
      if (count > 1) {
        dupes.add(key);
      }
    });
    return dupes;
  }

  @Computed
  get flatBotRows(): HomeRow[] {
    const flat: HomeRow[] = [];
    for (const group of this.botGroups) {
      for (const row of group.bots) {
        flat.push(row);
      }
    }
    return flat;
  }

  private handleListKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    const flat = this.flatBotRows;
    if (flat.length === 0) {
      return;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      const next = this.focusedIndex < 0 ? 0 : Math.min(flat.length - 1, this.focusedIndex + 1);
      this.focusedIndex = next;
      const groupIdx = this.groupIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      const next = this.focusedIndex <= 0 ? 0 : this.focusedIndex - 1;
      this.focusedIndex = next;
      const groupIdx = this.groupIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER) {
      const targetIdx = this.focusedIndex >= 0 && this.focusedIndex < flat.length ? this.focusedIndex : 0;
      this.openBotRow(flat[targetIdx]);
    }
  }

  private groupIndexForFlatIndex(flatIdx: number): number {
    let offset = 0;
    const groups = this.botGroups;
    for (let i = 0; i < groups.length; i++) {
      const nextOffset = offset + groups[i].bots.length;
      if (flatIdx < nextOffset) {
        return i;
      }
      offset = nextOffset;
    }
    return -1;
  }

  private openBotRow(row: HomeRow): void {
    const hostId = row.hostId || this.store.catalogStore.catalogHost || this.store.catalogStore.connectedIds[0] || this.store.catalogStore.hosts[0]?.id || '';
    this.store.kits?.haptics.impact('selection');
    if (hostId && row.botId) {
      this.store.activeBotHostId = hostId;
      this.store.activeBotId = row.botId;
      this.store.activeBotRow = row;
      void this.store.loadBotDetail(hostId, row.botId);
    }
    void this.store.openCatalogRow(row);
    this.onOpenSession();
  }

  private openBotDetail(hostId: string, botId: string): void {
    this.store.kits?.haptics.impact('selection');
    void this.store.openBotDetail(hostId, botId);
    this.store.openRoute({ kind: 'bot-detail', hostId: hostId, botId: botId });
  }

  private openBotChatThread(row: HomeRow, chat: BotChatEntry): void {
    const hostId = row.hostId || this.store.catalogStore.catalogHost || this.store.catalogStore.connectedIds[0] || this.store.catalogStore.hosts[0]?.id || '';
    const botId = row.botId ?? '';
    this.store.kits?.haptics.impact('selection');
    if (hostId && botId) {
      this.store.activeBotHostId = hostId;
      this.store.activeBotId = botId;
      this.store.activeBotRow = row;
    }
    const threadRow: HomeRow = {
      title: chat.title || row.title,
      detail: chat.lastAsked || chat.lastSaid || row.detail,
      workspace: row.workspace || (botId ? `bot:${botId}` : ''),
      pane: chat.id || row.pane || '',
      hostId: hostId,
      executionHostId: row.executionHostId ?? '',
      botId: botId,
      botSession: chat.id || row.botSession || '',
      botAgent: row.botAgent ?? '',
      avatarUri: row.avatarUri ?? '',
      mascot: row.mascot ?? '',
      avatarColor: row.avatarColor ?? '',
      avatarText: row.avatarText ?? ''
    };
    void this.store.openCatalogRow(threadRow);
    this.onOpenSession();
  }

  private openBotGroup(group: BotGroupRecord): void {
    this.store.kits?.haptics.impact('selection');
    this.store.openRoute({
      kind: 'bot-group',
      hostId: group.hostId,
      groupId: group.id,
      executionHostId: group.executionHostId
    });
  }

  @Builder
  private newGroupSheetContent() {
    NewBotGroupSheet({
      store: this.store,
      initialHostId: this.store.catalogStore.catalogHost,
      onClose: () => {
        this.showNewGroupSheet = false;
      },
      onCreated: (group: LegacyBotGroupRecord) => {
        this.showNewGroupSheet = false;
        this.chatGroups = [group].concat(this.chatGroups.filter((g: LegacyBotGroupRecord) =>
          !(g.hostId === group.hostId && g.id === group.id)
        ));
        this.activeRoomGroup = group;
        this.showGroupRoomSheet = true;
      }
    })
  }

  @Builder
  private groupRoomSheetContent() {
    if (this.activeRoomGroup) {
      BotGroupRoomSheet({
        store: this.store,
        initialGroup: this.activeRoomGroup,
        onClose: () => {
          this.showGroupRoomSheet = false;
          void this.loadBotGroups();
        },
        onGroupUpdated: (updated: LegacyBotGroupRecord) => {
          this.activeRoomGroup = updated;
          this.chatGroups = this.chatGroups.map((g: LegacyBotGroupRecord) =>
            (g.hostId === updated.hostId && g.id === updated.id) ? updated : g
          );
        },
        onGroupDeleted: (hostId: string, groupId: string) => {
          this.showGroupRoomSheet = false;
          this.activeRoomGroup = null;
          this.chatGroups = this.chatGroups.filter((g: LegacyBotGroupRecord) =>
            !(g.hostId === hostId && g.id === groupId)
          );
        }
      })
    }
  }

  @Builder
  private groupAvatarStack(group: LegacyBotGroupRecord) {
    if (this.resolveGroupMemberBots(group).length > 0) {
      Row() {
        ForEach(this.resolveGroupMemberBots(group).slice(0, 3), (bot: HomeRow, idx: number) => {
          Stack({ alignContent: Alignment.Center }) {
            BotAvatarView({
              mascot: bot.mascot ?? '',
              avatarColor: bot.avatarColor ?? '',
              avatarUri: bot.avatarUri ?? '',
              avatarText: bot.avatarText ?? bot.title,
              avatarSize: 26
            })
          }
          .width(29)
          .height(29)
          .borderRadius(15)
          .backgroundColor($r('app.color.orca_card'))
          .border({ width: 1.5, color: $r('app.color.orca_card') })
          .margin({ left: idx === 0 ? 0 : -10 })
          .zIndex(3 - idx)
        }, (bot: HomeRow, idx: number) => `stack:${group.id}:${bot.botId ?? idx}:${bot.avatarVersion ?? ''}`)
        if (group.members.length > 3) {
          Stack({ alignContent: Alignment.Center }) {
            Text(`+${group.members.length - 3}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_muted'))
          }
          .width(24)
          .height(24)
          .borderRadius(12)
          .backgroundColor($r('app.color.orca_accent'))
          .border({ width: 1.5, color: $r('app.color.orca_card') })
          .margin({ left: -8 })
        }
      }
      .alignItems(VerticalAlign.Center)
    } else {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.person_2_fill'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_blue')])
      }
      .width(36)
      .height(36)
      .borderRadius(12)
      .backgroundColor($r('app.color.orca_accent'))
    }
  }

  @Builder
  private reorderSheetContent() {
    Column() {
      OrcaSheetHeader({
        title: t('bots.harmony.reorder.title'),
        cancelLabel: t('common.cancel'),
        actionLabel: this.reorderSaving
          ? t('bots.harmony.reorder.saving')
          : t('common.save'),
        actionEnabled: !this.reorderSaving && this.reorderEntries.length > 1,
        onCancel: () => {
          this.showReorderSheet = false;
        },
        onAction: () => {
          void this.saveReorderEntries();
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          Text(t('bots.harmony.reorder.subtitle'))
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          if (this.reorderableHosts().length > 1) {
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
            }) {
              ForEach(this.reorderableHosts(), (host: PairedHost) => {
                OrcaFilterChip({
                  label: this.store.displayHostName(host.id, host.name),
                  selected: this.reorderHostId === host.id,
                  onTap: () => {
                    if (this.reorderHostId !== host.id) {
                      this.reorderHostId = host.id;
                      this.reorderEntries = this.buildReorderEntriesForHost(host.id);
                    }
                  }
                })
              }, (host: PairedHost) => host.id)
            }
            .width('100%')
          }

          if (this.reorderEntries.length === 0) {
            Text(t('bots.harmony.reorder.empty'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .padding({ top: OrcaSpacing.LG })
          } else {
            Column() {
              ForEach(this.reorderEntries, (entry: BotReorderEntry, idx: number) => {
                Column() {
                  if (idx > 0) {
                    Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                  }
                  Row({ space: OrcaSpacing.SM }) {
                    if (entry.kind === 'bot' && entry.botRow !== null) {
                      BotAvatarView({
                        mascot: entry.botRow.mascot ?? '',
                        avatarColor: entry.botRow.avatarColor ?? '',
                        avatarUri: entry.botRow.avatarUri ?? '',
                        avatarText: entry.botRow.avatarText ?? entry.name,
                        avatarSize: 34
                      })
                    } else {
                      Stack({ alignContent: Alignment.Center }) {
                        SymbolGlyph($r('sys.symbol.person_2_fill'))
                          .fontSize(OrcaIconSize.MD)
                          .fontColor([$r('app.color.orca_blue')])
                      }
                      .width(34)
                      .height(34)
                      .borderRadius(10)
                      .backgroundColor($r('app.color.orca_accent'))
                    }

                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize($r('app.float.orca_body_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (entry.kind === 'group') {
                        OrcaStatusPill({
                          label: t('bots.harmony.reorder.groupBadge'),
                          tone: 'accent'
                        })
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Row({ space: OrcaSpacing.XS }) {
                      OrcaIconButton({
                        symbol: $r('sys.symbol.chevron_up'),
                        iconSize: OrcaIconSize.MD,
                        buttonSize: 34,
                        glass: true,
                        isEnabled: idx > 0 && !this.reorderSaving,
                        a11yLabel: t('bots.harmony.reorder.moveUp'),
                        onTap: () => this.moveReorderEntry(idx, -1)
                      })
                      OrcaIconButton({
                        symbol: $r('sys.symbol.chevron_down'),
                        iconSize: OrcaIconSize.MD,
                        buttonSize: 34,
                        glass: true,
                        isEnabled: idx < this.reorderEntries.length - 1 && !this.reorderSaving,
                        a11yLabel: t('bots.harmony.reorder.moveDown'),
                        onTap: () => this.moveReorderEntry(idx, 1)
                      })
                    }
                  }
                  .width('100%')
                  .padding({
                    left: OrcaSpacing.MD,
                    right: OrcaSpacing.SM,
                    top: OrcaSpacing.SM,
                    bottom: OrcaSpacing.SM
                  })
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
              }, (entry: BotReorderEntry, idx: number) => `${entry.key}:${idx}`)
            }
            .width('100%')
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .clip(true)
            .attributeModifier(orcaPointLight('card'))
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.SM,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private botGroupHeader(group: BotComputerGroup) {
    BotGroupSectionHeader({
      store: this.store,
      hostId: group.hostId,
      fallbackHostName: group.hostName,
      groupConnected: group.connected,
      isRemoteGroup: group.isRemoteGroup,
      botCount: group.bots.length,
      fallbackBreakpoint: this.breakpoint,
      onCreateGroup: (targetHostId: string) => {
        this.createGroupHostId = targetHostId;
        this.showCreateGroupSheet = true;
      }
    })
  }

  @Builder
  private createGroupSheetBuilder() {
    BotGroupSettingsSheet({
      store: this.store,
      mode: 'create',
      hostId: this.createGroupHostId,
      onClose: () => {
        this.showCreateGroupSheet = false;
      },
      onSaved: (created: BotGroupRecord | null) => {
        if (created) {
          this.openBotGroup(created);
        }
      }
    })
  }

  build() {
    Column() {
      HomeTabControlStrip({
        store: this.store,
        hostCount: this.store.catalogStore.hosts.length,
        connectedCount: this.store.catalogStore.connectedIds.length,
        catalogHost: this.store.catalogStore.catalogHost,
        selectedHostName: resolveSelectedHostName(this.store.catalogStore.hosts, this.store.catalogStore.catalogHost),
        onRetry: () => void this.handleRefresh()
      })

      if (this.store.catalogStore.hosts.length === 0) {
        Column() {
          EmptyStateView({
            icon: $r('app.media.orca_laptop'),
            title: this.store.emptyTitle(HOME_TAB_BOTS),
            subtitle: t('home.emptyState.openSettingsMobile')
          })
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: this.topHeaderInsetVp, bottom: 84 })
      } else {
        Stack({ alignContent: Alignment.Top }) {
          Refresh({ refreshing: this.refreshing!!, builder: orcaEmptyRefreshBuilder }) {
          List({ scroller: this.listScroller }) {
            if (!this.store.demoModeEnabled && (this.filteredChatGroups.length > 0 || this.hasGroupCapableHost() || this.canReorderAnyHost())) {
              ListItem() {
                Column({ space: OrcaSpacing.XS }) {
                  Row({ space: OrcaSpacing.SM }) {
                    if (this.filteredChatGroups.length > 0) {
                      Text(t('bots.harmony.groups.sectionTitle'))
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_muted'))
                        .layoutWeight(1)
                    } else {
                      Blank()
                    }
                    if (this.canReorderAnyHost()) {
                      Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                        Row({ space: 4 }) {
                          SymbolGlyph($r('sys.symbol.list_bullet'))
                            .fontSize(OrcaIconSize.XS)
                            .fontColor([$r('app.color.orca_foreground')])
                          Text(t('bots.harmony.reorder.button'))
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_foreground'))
                        }
                      }
                      .height(30)
                      .padding({ left: 10, right: 10 })
                      .backgroundColor($r('app.color.orca_accent'))
                      .border({ width: 0.5, color: $r('app.color.orca_border') })
                      .responseRegion({ x: 0, y: -6, width: '100%', height: OrcaTouch.ICON_BUTTON })
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                      .onClick(() => {
                        this.store.kits?.haptics.impact('light');
                        this.openReorderSheet();
                      })
                    }
                    if (this.hasGroupCapableHost()) {
                      Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                        Row({ space: 4 }) {
                          SymbolGlyph($r('sys.symbol.plus'))
                            .fontSize(OrcaIconSize.XS)
                            .fontColor([$r('app.color.orca_blue')])
                          Text(t('bots.harmony.groups.newGroup'))
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_blue'))
                        }
                      }
                      .height(30)
                      .padding({ left: 10, right: 10 })
                      .backgroundColor($r('app.color.orca_selected'))
                      .border({ width: 0.5, color: $r('app.color.orca_border') })
                      .responseRegion({ x: 0, y: -6, width: '100%', height: OrcaTouch.ICON_BUTTON })
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                      .onClick(() => {
                        this.store.kits?.haptics.impact('light');
                        this.showNewGroupSheet = true;
                      })
                    }
                  }
                  .width('100%')
                  .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.XXS })
                  .alignItems(VerticalAlign.Center)

                  if (this.filteredChatGroups.length > 0) {
                    Column() {
                      ForEach(
                        this.filteredChatGroups,
                        (group: LegacyBotGroupRecord, idx: number) => {
                          Column() {
                            if (idx > 0) {
                              Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                            }
                            Row({ space: OrcaSpacing.MD }) {
                              this.groupAvatarStack(group)

                              Column({ space: 3 }) {
                                Row({ space: OrcaSpacing.XSM }) {
                                  Text(group.name)
                                    .fontSize($r('app.float.orca_body_size'))
                                    .fontWeight(FontWeight.Medium)
                                    .fontColor($r('app.color.orca_foreground'))
                                    .maxLines(1)
                                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                                    .layoutWeight(1)
                                  OrcaStatusPill({
                                    label: t('bots.harmony.groups.memberCount', { 'count': group.members.length }),
                                    tone: 'muted'
                                  })
                                }
                                .width('100%')

                                Text(group.latest?.text
                                  ? (group.latest.authorName
                                    ? `${group.latest.authorName}: ${group.latest.text}`
                                    : group.latest.text)
                                  : group.hostName)
                                  .fontSize($r('app.float.orca_meta_size'))
                                  .fontColor($r('app.color.orca_muted'))
                                  .maxLines(1)
                                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                              }
                              .layoutWeight(1)
                              .alignItems(HorizontalAlign.Start)

                              SymbolGlyph($r('sys.symbol.chevron_right'))
                                .fontSize(OrcaIconSize.SM)
                                .fontColor([$r('app.color.orca_text_tertiary')])
                            }
                            .width('100%')
                            .padding({
                              left: OrcaSpacing.MD,
                              right: OrcaSpacing.MD,
                              top: OrcaSpacing.SM,
                              bottom: OrcaSpacing.SM
                            })
                            .alignItems(VerticalAlign.Center)
                            .attributeModifier(orcaPointLight('row'))
                            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.985 })
                            .onClick(() => {
                              this.store.kits?.haptics.impact('selection');
                              this.activeRoomGroup = group;
                              this.showGroupRoomSheet = true;
                            })
                          }
                          .width('100%')
                        },
                        (group: LegacyBotGroupRecord) => `group:${group.hostId}:${group.id}:${group.revision}:${group.latest?.at ?? 0}:${this.orderRevision}`
                      )
                    }
                    .width('100%')
                    .backgroundColor($r('app.color.orca_card'))
                    .borderRadius(OrcaRadius.CARD)
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .clip(true)
                    .attributeModifier(orcaPointLight('card'))
                  }
                }
                .width('100%')
                .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
              }
              .width('100%')
            }

            if (this.store.catalogStore.catalogLoading && this.botGroups.length === 0) {
              ListItem() {
                Column({ space: OrcaSpacing.MD }) {
                  OrcaSkeletonCard({ rowCount: 4 })
                }
                .width('100%')
                .padding({
                  left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
                  right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
                  top: OrcaSpacing.MD
                })
              }
            } else if (this.botGroups.length === 0) {
              ListItem() {
                EmptyStateView({
                  title: this.store.emptyTitle(HOME_TAB_BOTS),
                  subtitle: t('home.harmony.pullToRefreshBot'),
                  actionLabel: (!!this.store.catalogStore.botQuery.trim() || this.botsFilterCount > 0)
                    ? t('home.bots.clearSearchAndFilters')
                    : '',
                  onAction: () => {
                    this.store.setBotQuery('');
                    this.store.setBotsFilter('all');
                    if (this.store.catalogStore.catalogHost) {
                      this.store.selectDevice('');
                    }
                  }
                })
              }
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
            } else {
              ForEach(
                this.botGroups,
                (group: BotComputerGroup) => {
                  ListItemGroup({
                    header: this.botGroupHeader(group)
                  }) {
                    ListItem() {
                      BotHostCardList({
                        store: this.store,
                        hostId: group.hostId,
                        fallbackHostName: group.hostName,
                        groupConnected: group.connected,
                        isRemoteGroup: group.isRemoteGroup,
                        bots: group.bots,
                        fallbackBreakpoint: this.breakpoint,
                        focusedIndex: this.focusedIndex,
                        flatBotRows: this.flatBotRows,
                        duplicateBotTitleSet: this.duplicateBotTitleSet,
                        orderRevision: this.orderRevision,
                        onOpenBotRow: (row: HomeRow) => this.openBotRow(row),
                        onOpenBotDetail: (hostId: string, botId: string) => this.openBotDetail(hostId, botId),
                        onOpenBotGroup: (group: BotGroupRecord) => this.openBotGroup(group),
                        onOpenBotChatThread: (row: HomeRow, chat: BotChatEntry) => this.openBotChatThread(row, chat)
                      })
                    }
                    .width('100%')
                  }
                },
                (group: BotComputerGroup) => `bot-group:${group.groupKey}:${group.connected ? 1 : 0}:${group.bots.length}:${this.store.catalogStore.catalogHost === '' ? 1 : 0}:${this.orderRevision}`
              )
            }
          }
          .cachedCount(6)
          .contentStartOffset(this.topHeaderInsetVp + OrcaSpacing.XS)
          .contentEndOffset(floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) + 48)
          .alignListItem(ListItemAlign.Center)
          .chainAnimation(true)
          .width('100%')
          .height('100%')
          .padding({
            left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
            right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane)
          })
          .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .fadingEdge(false)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .focusable(true)
          .onKeyEvent((event: KeyEvent) => this.handleListKeyEvent(event))
        }
        .width('100%')
        .height('100%')
        .refreshOffset(64)
        .onOffsetChange((offset: number) => {
          this.pullState.update(offset, this.refreshing);
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onRefreshing(() => void this.handleRefresh())

          OrcaPullRefreshIndicator({
            topInsetVp: this.topHeaderInsetVp,
            pullState: this.pullState,
            refreshing: this.refreshing
          })
        }
        .layoutWeight(1)
        .width('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
      // Dedicated 0x0 sheet anchors so each bindSheet has its own node
      Column().width(0).height(0)
        .bindSheet(
          this.showNewGroupSheet!!,
          this.newGroupSheetContent(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
        )
      Column().width(0).height(0)
        .bindSheet(
          this.showGroupRoomSheet!!,
          this.groupRoomSheetContent(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
        )
      Column().width(0).height(0)
        .bindSheet(
          this.showReorderSheet!!,
          this.reorderSheetContent(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
        )
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .bindSheet(
      this.showCreateGroupSheet!!,
      this.createGroupSheetBuilder(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
    )
  }
}
