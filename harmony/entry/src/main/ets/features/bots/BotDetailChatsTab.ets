import {
  BotChatSearchOutcome,
  filterBotChatsLocally,
  searchBotChatsOnHost
} from '../../application/bot-management-service';
import { getHarmonyLocale, t } from '../../i18n/harmony-i18n';
import { BotChatEntry, HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { getActiveAppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaMotion } from '../../ui/OrcaMotion';
import { OrcaGroupedCard, OrcaStatusPill, OrcaTextField } from '../../ui/OrcaPrimitives';
import { OrcaActivityGlyph } from '../../ui/OrcaStatusIndicator';
import {
  horizontalInset,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView, EmptyStateView } from '../../ui/StatusViews';

@ComponentV2
export struct BotDetailChatsTab {
  @Param chats: BotChatEntry[] = [];
  @Param chatsSupported: boolean = true;
  @Param activeBot: HomeRow | null = null;
  @Param botMascot: string = '';
  @Param botAvatarColor: string = '';
  @Param windowBreakpoint: BreakpointType = 'sm';

  @Event onOpenHomeChat: () => void = () => {};
  @Event onOpenChatThread: (chat: BotChatEntry) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private searchQuery: string = '';
  @Local private searching: boolean = false;
  @Local private searchResults: BotChatEntry[] | null = null;
  @Local private searchMoreCount: number = 0;
  @Local private searchError: string = '';
  @Local private searchFromHost: boolean = false;
  private searchTimer: number = -1;
  private searchSeq: number = 0;
  private lastBotId: string = '';

  aboutToAppear(): void {
    this.lastBotId = this.resolvedBotId();
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  @Monitor('activeBot')
  private onBotChanged(): void {
    const nextId = this.resolvedBotId();
    if (nextId !== this.lastBotId) {
      this.lastBotId = nextId;
      this.clearSearch();
    }
  }

  private isZh(): boolean {
    return getHarmonyLocale().toLowerCase().startsWith('zh');
  }

  private resolvedBotId(): string {
    const fromRow = this.activeBot?.botId ?? '';
    if (fromRow) {
      return fromRow;
    }
    const store = getActiveAppStore();
    return store?.activeBotId ?? '';
  }

  private resolveBotClient(): DirectTransport | null {
    const store = getActiveAppStore();
    if (!store || !store.service) {
      return null;
    }
    const hostId = this.activeBot?.hostId || store.activeBotHostId || store.currentHost?.id || '';
    if (!hostId || !store.connectedIds.includes(hostId)) {
      return null;
    }
    const execHost = this.activeBot?.executionHostId || store.botDetailStore.activeBotExecutionHost || '';
    return store.service.clientForExecutionHost(hostId, execHost);
  }

  private clearSearch(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    this.searchSeq++;
    this.searchQuery = '';
    this.searching = false;
    this.searchResults = null;
    this.searchMoreCount = 0;
    this.searchError = '';
    this.searchFromHost = false;
  }

  private scheduleSearch(nextQuery: string): void {
    this.searchQuery = nextQuery;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    const trimmed = nextQuery.trim();
    if (!trimmed) {
      this.searchSeq++;
      this.searching = false;
      this.searchResults = null;
      this.searchMoreCount = 0;
      this.searchError = '';
      this.searchFromHost = false;
      return;
    }
    // Instant local feedback while waiting for debounced host RPC
    this.searchResults = filterBotChatsLocally(this.chats, trimmed);
    this.searchError = '';
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      void this.executeHostSearch(trimmed);
    }, 240);
  }

  private async executeHostSearch(query: string): Promise<void> {
    const seq = ++this.searchSeq;
    const trimmed = query.trim();
    if (!trimmed) {
      return;
    }
    const client = this.resolveBotClient();
    const botId = this.resolvedBotId();
    if (!client || !botId) {
      this.searchResults = filterBotChatsLocally(this.chats, trimmed);
      this.searchMoreCount = 0;
      this.searchError = '';
      this.searchFromHost = false;
      this.searching = false;
      return;
    }
    this.searching = true;
    try {
      const outcome: BotChatSearchOutcome = await searchBotChatsOnHost(client, botId, trimmed, this.chats);
      if (seq !== this.searchSeq) {
        return;
      }
      this.searchResults = outcome.chats;
      this.searchMoreCount = outcome.more;
      this.searchError = outcome.error;
      this.searchFromHost = outcome.fromHost;
    } finally {
      if (seq === this.searchSeq) {
        this.searching = false;
      }
    }
  }

  @Computed
  private get displayedChats(): BotChatEntry[] {
    if (this.searchQuery.trim().length > 0 && this.searchResults !== null) {
      return this.searchResults;
    }
    return this.chats;
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.MD }) {
        if (this.chatsSupported && (this.chats.length > 0 || this.searchQuery.length > 0)) {
          Column({ space: OrcaSpacing.XS }) {
            Row({ space: OrcaSpacing.SM }) {
              Column() {
                OrcaTextField({
                  value: this.searchQuery,
                  placeholder: this.isZh() ? '搜索对话和子任务…' : 'Search chats and workers…',
                  fieldHeight: 40,
                  fieldRadius: OrcaRadius.CONTROL,
                  fieldBg: $r('app.color.orca_card'),
                  showClearButton: true,
                  onChange: (val: string) => {
                    this.scheduleSearch(val);
                  },
                  onSubmit: () => {
                    if (this.searchQuery.trim().length > 0) {
                      void this.executeHostSearch(this.searchQuery.trim());
                    }
                  }
                })
              }
              .layoutWeight(1)

              if (this.searching) {
                OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.searchError.length > 0) {
              Row({ space: OrcaSpacing.SM }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_question')])
                Text(this.isZh() ? '主机搜索失败，仅显示本地匹配' : "Couldn't search host; showing local matches")
                  .layoutWeight(1)
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.isZh() ? '重试' : 'Try again')
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_blue'))
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    void this.executeHostSearch(this.searchQuery);
                  })
              }
              .width('100%')
              .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
              .alignItems(VerticalAlign.Center)
            } else if (this.searchQuery.trim().length > 0 && !this.searching) {
              Row({ space: OrcaSpacing.XS }) {
                Text(
                  this.searchMoreCount > 0
                    ? (this.isZh()
                      ? `已找到 ${this.displayedChats.length} 条（还有 ${this.searchMoreCount} 条更多匹配）`
                      : `${this.displayedChats.length} results (+${this.searchMoreCount} more)`)
                    : (this.isZh()
                      ? `共 ${this.displayedChats.length} 条匹配${this.searchFromHost ? '' : '（本地）'}`
                      : `${this.displayedChats.length} match${this.displayedChats.length === 1 ? '' : 'es'}`)
                )
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                Blank()
              }
              .width('100%')
              .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
            }
          }
          .width('100%')
        }

        if (!this.chatsSupported) {
          EmptyStateView({
            title: t('bots.harmony.detailScreen.chatsUnsupportedTitle'),
            subtitle: t('bots.harmony.detailScreen.chatsUnsupportedSub'),
            actionLabel: t('bots.harmony.detailScreen.openBotChat'),
            onAction: () => this.onOpenHomeChat()
          })
        } else if (this.chats.length === 0 && this.searchQuery.trim().length === 0) {
          EmptyStateView({
            title: t('bots.harmony.chatsSheet.emptyTitle'),
            subtitle: t('bots.harmony.detailScreen.noChatsSub'),
            actionLabel: t('bots.harmony.detailScreen.openBotChat'),
            onAction: () => this.onOpenHomeChat()
          })
        } else if (this.displayedChats.length === 0) {
          EmptyStateView({
            title: this.isZh() ? '未找到匹配的对话' : 'No matching chats',
            subtitle: this.isZh() ? '换个关键词试试，或清空搜索查看全部对话。' : 'Try a different keyword or clear the search.',
            actionLabel: this.isZh() ? '清空搜索' : 'Clear search',
            onAction: () => {
              this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                this.clearSearch();
              });
            }
          })
        } else {
          Column() {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              ForEach(this.displayedChats, (chat: BotChatEntry, index: number) => {
                if (index > 0) {
                  Divider().color($r('app.color.orca_border')).strokeWidth(0.5).margin({ left: 56 })
                }
                Row({ space: OrcaSpacing.MD }) {
                  if (chat.home && (this.activeBot || this.botMascot)) {
                    BotAvatarView({
                      avatarUri: this.activeBot?.avatarUri ?? '',
                      mascot: this.botMascot || this.activeBot?.mascot || '',
                      avatarColor: this.botAvatarColor || this.activeBot?.avatarColor || '',
                      avatarText: this.activeBot?.avatarText ?? '',
                      avatarSize: 34
                    })
                  } else {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph(OrcaIcons.CHAT)
                        .fontSize(OrcaIconSize.MD)
                        .fontColor([
                          chat.lastAsked
                            ? $r('app.color.orca_question_text')
                            : (chat.closed ? $r('app.color.orca_muted') : $r('app.color.orca_blue'))
                        ])
                    }
                    .width(34)
                    .height(34)
                    .borderRadius(OrcaRadius.CONTROL)
                    .backgroundColor($r('app.color.orca_accent'))
                  }
                  Column({ space: OrcaSpacing.XS }) {
                    Row({ space: OrcaSpacing.SM }) {
                      Text(
                        chat.title || (chat.home
                          ? t('bots.chat.home')
                          : t('bots.harmony.chatsSheet.chat'))
                      )
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .fontWeight(chat.lastAsked ? FontWeight.Bold : FontWeight.Medium)
                        .fontColor(chat.closed ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
                        .opacity(chat.closed ? 0.72 : 1)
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
                          .fontColor($r('app.color.orca_muted'))
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    if (chat.lastAsked || chat.lastSaid) {
                      Text(chat.lastAsked || chat.lastSaid)
                        .width('100%')
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .lineHeight($r('app.float.orca_rowsubtitle_line'))
                        .fontColor(chat.lastAsked ? $r('app.color.orca_question_text') : $r('app.color.orca_muted'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width('100%')
                .constraintSize({ minHeight: 64 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                .hoverEffect(HoverEffect.Highlight)
                .accessibilityGroup(true)
                .accessibilityText(
                  `${chat.title || t('bots.harmony.chatsSheet.chat')}, ${chat.lastAsked || chat.lastSaid || ''}, ${chat.age || ''}`
                )
                .onClick(() => {
                  this.onOpenChatThread(chat);
                })
              }, (chat: BotChatEntry) => `${chat.id}:${chat.lastActivityAt}:${chat.closed ? 1 : 0}:${chat.title}`)
            }
          }
          .width('100%')
          .borderRadius(OrcaRadius.CARD)
          .attributeModifier(orcaPointLight('card'))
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
