import { LengthMetrics } from '@kit.ArkUI';
import {
  BotHomeFileContent,
  BotMemoryHistoryEntry,
  BotModelOption,
  BotNotificationsPatchBase,
  BotSkillSummaryItem,
  BotToolsSummary,
  BotToolSummaryItem,
  BotWebhookSummaryItem,
  editBotMemoryFact,
  forgetBotMemoryFact,
  loadBotMemoryHistory,
  loadBotModelCatalog,
  loadBotSkillsSummary,
  loadBotToolsSummary,
  loadBotWebhooks,
  loadBotWorkspaceTarget,
  readBotHomeFile,
  sendBotWebhookSample,
  setBotHostMcpServers,
  setBotWebhookPaused,
  undoBotMemoryChange,
  writeBotHomeFile
} from '../../application/bot-management-service';
import { t } from '../../i18n/harmony-i18n';
import { ChatAgent } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore, getActiveAppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { OrcaLoadingBanner, OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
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

interface BotPermissionOption {
  id: string;
  labelEn: string;
  labelZh: string;
}

interface BotSettingsClientContext {
  store: AppStore;
  hostId: string;
  botId: string;
  client: DirectTransport;
  capabilities: string[];
}

const BOT_PERMISSION_MODES: BotPermissionOption[] = [
  { id: '', labelEn: 'Default', labelZh: '默认' },
  { id: 'own', labelEn: 'Own', labelZh: '独立' },
  { id: 'ask', labelEn: 'Ask', labelZh: '每次询问' },
  { id: 'accept-edits', labelEn: 'Accept edits', labelZh: '自动接受编辑' },
  { id: 'auto', labelEn: 'Auto', labelZh: '自动' },
  { id: 'full-access', labelEn: 'Full access', labelZh: '完全权限' }
];

type BotSubpageKind = 'none' | 'model' | 'soulMemory' | 'skills' | 'tools' | 'webhooks';

function parseMemoryFacts(content: string): string[] {
  const lines = content.split('\n');
  const facts: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      const fact = trimmed.slice(2).trim();
      if (fact.length > 0) {
        facts.push(fact);
      }
    }
  }
  return facts;
}

@ComponentV2
export struct BotDetailSettingsTab {
  @Param isPaused: boolean = false;
  @Param actionBusy: boolean = false;
  @Param notifyNeedsPermission: boolean = true;
  @Param notifyTaskComplete: boolean = true;
  @Param notifyCouldNotFinish: boolean = true;
  @Param editName: string = '';
  @Param editAgent: string = '';
  @Param editModel: string = '';
  @Param agents: ChatAgent[] = [];
  @Param windowBreakpoint: BreakpointType = 'sm';

  @Event onToggleActive: (active: boolean) => void = () => {};
  @Event onUpdateNotifications: (
    needsPermission: boolean,
    taskComplete: boolean,
    couldNotFinish: boolean,
    base: BotNotificationsPatchBase
  ) => void = () => {};
  @Event onEditNameChange: (value: string) => void = () => {};
  @Event onEditAgentChange: (agentId: string) => void = () => {};
  @Event onEditModelChange: (value: string) => void = () => {};
  @Event onSaveProfile: () => void = () => {};
  @Event onDeleteBot: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Local private activeSubpage: BotSubpageKind = 'none';
  @Local private subpageOpen: boolean = false;
  @Local private modelCatalog: BotModelOption[] = [];
  @Local private modelsLoading: boolean = false;
  @Local private permissionMode: string = '';
  @Local private permissionSaving: boolean = false;
  @Local private soulMemoryTab: 'soul' | 'memory' | 'history' = 'soul';
  @Local private soulContent: string = '';
  @Local private soulDiskSignature: string = '';
  @Local private soulLoading: boolean = false;
  @Local private soulSaving: boolean = false;
  @Local private soulMessage: string = '';
  @Local private memoryContent: string = '';
  @Local private memoryFacts: string[] = [];
  @Local private memoryNewFact: string = '';
  @Local private memoryHistory: BotMemoryHistoryEntry[] = [];
  @Local private memoryBusy: boolean = false;
  @Local private skillsList: BotSkillSummaryItem[] = [];
  @Local private skillsLoading: boolean = false;
  @Local private toolsSummary: BotToolsSummary | null = null;
  @Local private toolsLoading: boolean = false;
  @Local private toolsSaving: boolean = false;
  @Local private webhooksList: BotWebhookSummaryItem[] = [];
  @Local private webhooksLoading: boolean = false;
  @Local private webhookActionBusyId: string = '';
  @Local private subpageFeedback: string = '';
  private lastLoadedAgent: string = '';
  private lastLoadedBotId: string = '';

  aboutToAppear(): void {
    this.syncBotContext();
  }

  @Monitor('editAgent')
  private onAgentChanged(): void {
    if (this.editAgent && this.editAgent !== this.lastLoadedAgent) {
      void this.refreshModelCatalog(this.editAgent);
    }
  }

  private isZh(): boolean {
    const store = getActiveAppStore();
    return Boolean(store && store.language.toLowerCase().startsWith('zh'));
  }

  private resolveClientContext(): BotSettingsClientContext | null {
    const store = getActiveAppStore();
    if (!store || !store.service) {
      return null;
    }
    const hostId = store.activeBotHostId || store.currentHost?.id || '';
    const botId = store.activeBotId || '';
    if (!hostId || !botId || !store.connectedIds.includes(hostId)) {
      return null;
    }
    const execHost = store.botDetailStore.activeBotExecutionHost || store.selectedExecutionHost || '';
    const client = store.service.clientForExecutionHost(hostId, execHost);
    const caps = store.hostCapabilities(hostId);
    return { store, hostId, botId, client, capabilities: caps };
  }

  private syncBotContext(): void {
    const store = getActiveAppStore();
    if (store?.botDetailSettings) {
      this.permissionMode = store.botDetailSettings.permissionMode ?? '';
    }
    const ctx = this.resolveClientContext();
    if (!ctx) {
      return;
    }
    if (this.editAgent && this.editAgent !== this.lastLoadedAgent) {
      void this.refreshModelCatalog(this.editAgent);
    }
    if (ctx.botId !== this.lastLoadedBotId) {
      this.lastLoadedBotId = ctx.botId;
      void this.refreshCapabilitiesSummaries();
    }
  }

  private async refreshModelCatalog(agentId: string): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || !agentId) {
      return;
    }
    this.lastLoadedAgent = agentId;
    this.modelsLoading = true;
    try {
      const list = await loadBotModelCatalog(ctx.client, agentId, ctx.capabilities);
      if (this.editAgent === agentId) {
        this.modelCatalog = list;
      }
    } finally {
      this.modelsLoading = false;
    }
  }

  private async refreshCapabilitiesSummaries(): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx) {
      return;
    }
    this.skillsLoading = true;
    this.toolsLoading = true;
    this.webhooksLoading = true;
    try {
      const skillsTask = loadBotSkillsSummary(ctx.client, ctx.botId).then((items: BotSkillSummaryItem[]) => {
        this.skillsList = items;
      }).finally(() => {
        this.skillsLoading = false;
      });
      const toolsTask = loadBotToolsSummary(ctx.client, ctx.botId).then((summary: BotToolsSummary | null) => {
        this.toolsSummary = summary;
      }).finally(() => {
        this.toolsLoading = false;
      });
      const hooksTask = loadBotWebhooks(ctx.client, ctx.botId).then((hooks: BotWebhookSummaryItem[]) => {
        this.webhooksList = hooks;
      }).finally(() => {
        this.webhooksLoading = false;
      });
      await Promise.all([skillsTask, toolsTask, hooksTask]);
    } catch {
      this.skillsLoading = false;
      this.toolsLoading = false;
      this.webhooksLoading = false;
    }
  }

  private async resolveFolderWorkspaceKey(): Promise<string> {
    const ctx = this.resolveClientContext();
    if (!ctx) {
      return '';
    }
    const fromSettings = ctx.store.botDetailSettings?.folderWorkspaceId ?? '';
    if (fromSettings) {
      return fromSettings;
    }
    const target = await loadBotWorkspaceTarget(ctx.client, ctx.botId).catch(() => null);
    return target?.workspaceKey ?? '';
  }

  private async loadSoulAndMemory(): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx) {
      return;
    }
    this.soulLoading = true;
    this.soulMessage = '';
    this.subpageFeedback = '';
    try {
      const folderKey = await this.resolveFolderWorkspaceKey();
      if (folderKey) {
        const emptyFile: BotHomeFileContent = { content: '', diskSignature: '', exists: false };
        const soul = await readBotHomeFile(ctx.client, folderKey, 'SOUL.md').catch((): BotHomeFileContent => emptyFile);
        this.soulContent = soul.content;
        this.soulDiskSignature = soul.diskSignature;
        const mem = await readBotHomeFile(ctx.client, folderKey, 'MEMORY.md').catch((): BotHomeFileContent => emptyFile);
        this.memoryContent = mem.content;
        this.memoryFacts = parseMemoryFacts(mem.content);
      }
      this.memoryHistory = await loadBotMemoryHistory(ctx.client, ctx.botId);
    } finally {
      this.soulLoading = false;
    }
  }

  private async saveSoulFile(): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || this.soulSaving) {
      return;
    }
    this.soulSaving = true;
    this.soulMessage = '';
    try {
      const folderKey = await this.resolveFolderWorkspaceKey();
      if (!folderKey) {
        this.soulMessage = this.isZh() ? '未找到 Bot 主目录' : 'Bot home folder unavailable';
        return;
      }
      const outcome = await writeBotHomeFile(
        ctx.client,
        folderKey,
        'SOUL.md',
        this.soulContent,
        this.soulDiskSignature || undefined
      );
      if (outcome.ok) {
        this.soulMessage = this.isZh() ? '已保存 SOUL.md' : 'SOUL.md saved';
        systemKits.haptics.notify('success');
        const reloaded = await readBotHomeFile(ctx.client, folderKey, 'SOUL.md').catch(() => null);
        if (reloaded) {
          this.soulDiskSignature = reloaded.diskSignature;
        }
      } else {
        this.soulMessage = outcome.error || (this.isZh() ? '主机不支持直接写入，请在对话中让 Bot 修改' : 'Host refused write; ask the bot in chat to update SOUL.md');
      }
    } finally {
      this.soulSaving = false;
    }
  }

  private async handleAddMemoryFact(): Promise<void> {
    const ctx = this.resolveClientContext();
    const text = this.memoryNewFact.trim();
    if (!ctx || !text || this.memoryBusy) {
      return;
    }
    this.memoryBusy = true;
    this.subpageFeedback = '';
    try {
      await editBotMemoryFact(ctx.client, ctx.botId, text);
      this.memoryNewFact = '';
      systemKits.haptics.notify('success');
      await this.loadSoulAndMemory();
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '添加记忆失败' : 'Failed to add memory');
    } finally {
      this.memoryBusy = false;
    }
  }

  private async handleForgetMemoryFact(fact: string): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || !fact || this.memoryBusy) {
      return;
    }
    this.memoryBusy = true;
    this.subpageFeedback = '';
    try {
      await forgetBotMemoryFact(ctx.client, ctx.botId, fact);
      systemKits.haptics.impact('light');
      await this.loadSoulAndMemory();
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '删除记忆失败' : 'Failed to forget memory');
    } finally {
      this.memoryBusy = false;
    }
  }

  private async handleUndoMemory(changeId: string): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || !changeId || this.memoryBusy) {
      return;
    }
    this.memoryBusy = true;
    this.subpageFeedback = '';
    try {
      await undoBotMemoryChange(ctx.client, ctx.botId, changeId);
      systemKits.haptics.notify('success');
      await this.loadSoulAndMemory();
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '撤销失败' : 'Undo failed');
    } finally {
      this.memoryBusy = false;
    }
  }

  private async handlePickPermissionMode(nextMode: string): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || this.permissionSaving) {
      return;
    }
    const prev = this.permissionMode;
    this.permissionMode = nextMode;
    this.permissionSaving = true;
    try {
      const ok = await ctx.store.updateBotSettings(ctx.hostId, ctx.botId, { permissionMode: nextMode });
      if (!ok) {
        this.permissionMode = prev;
      } else {
        systemKits.haptics.impact('selection');
      }
    } finally {
      this.permissionSaving = false;
    }
  }

  private async handleToggleHostMcp(enabled: boolean): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || this.toolsSaving) {
      return;
    }
    this.toolsSaving = true;
    this.subpageFeedback = '';
    try {
      await setBotHostMcpServers(ctx.client, ctx.botId, enabled);
      if (this.toolsSummary) {
        this.toolsSummary = {
          own: this.toolsSummary.own,
          inherited: this.toolsSummary.inherited,
          hostMcpServers: enabled
        };
      }
      systemKits.haptics.impact('selection');
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '更新 MCP 设置失败' : 'Failed to update MCP setting');
    } finally {
      this.toolsSaving = false;
    }
  }

  private async handleToggleWebhookPaused(hook: BotWebhookSummaryItem): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || this.webhookActionBusyId) {
      return;
    }
    const nextPaused = hook.state !== 'paused';
    this.webhookActionBusyId = hook.hookId;
    this.subpageFeedback = '';
    try {
      await setBotWebhookPaused(ctx.client, hook.hookId, nextPaused);
      this.webhooksList = await loadBotWebhooks(ctx.client, ctx.botId);
      systemKits.haptics.impact('light');
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '操作 Webhook 失败' : 'Webhook update failed');
    } finally {
      this.webhookActionBusyId = '';
    }
  }

  private async handleSampleWebhook(hook: BotWebhookSummaryItem): Promise<void> {
    const ctx = this.resolveClientContext();
    if (!ctx || this.webhookActionBusyId) {
      return;
    }
    this.webhookActionBusyId = hook.hookId;
    this.subpageFeedback = '';
    try {
      await sendBotWebhookSample(ctx.client, hook.hookId);
      this.subpageFeedback = this.isZh() ? `已发送测试事件到 ${hook.automationName}` : `Sample sent to ${hook.automationName}`;
      systemKits.haptics.notify('success');
    } catch (err) {
      this.subpageFeedback = (err as Error)?.message || (this.isZh() ? '发送测试失败' : 'Sample failed');
    } finally {
      this.webhookActionBusyId = '';
    }
  }

  private openSubpage(kind: BotSubpageKind): void {
    this.activeSubpage = kind;
    this.subpageFeedback = '';
    this.subpageOpen = true;
    if (kind === 'model') {
      void this.refreshModelCatalog(this.editAgent);
    } else if (kind === 'soulMemory') {
      void this.loadSoulAndMemory();
    } else if (kind === 'skills' || kind === 'tools' || kind === 'webhooks') {
      void this.refreshCapabilitiesSummaries();
    }
  }

  private resolvedModelLabel(): string {
    if (!this.editModel.trim()) {
      return this.isZh() ? '默认模型（跟随 Agent）' : 'Default (Agent default)';
    }
    const found = this.modelCatalog.find((m: BotModelOption) => m.id === this.editModel);
    return found ? found.label : this.editModel;
  }

  private connectorsSummaryText(): string {
    const store = getActiveAppStore();
    const list = store?.botDetailSettings?.connectorsSummary ?? [];
    if (list.length === 0 && this.webhooksList.length === 0) {
      return this.isZh() ? '未配置' : 'None';
    }
    const parts: string[] = list.slice();
    if (this.webhooksList.length > 0) {
      parts.push(`${this.webhooksList.length} Webhook${this.webhooksList.length > 1 ? 's' : ''}`);
    }
    return parts.join(' · ');
  }

  private toolsSummaryText(): string {
    if (this.toolsLoading) {
      return '…';
    }
    if (!this.toolsSummary) {
      return this.isZh() ? '查看' : 'View';
    }
    const total = this.toolsSummary.own.length + this.toolsSummary.inherited.length;
    return this.isZh() ? `${total} 个工具` : `${total} tools`;
  }

  private currentBase(): BotNotificationsPatchBase {
    return {
      needsPermission: this.notifyNeedsPermission,
      taskComplete: this.notifyTaskComplete,
      couldNotFinish: this.notifyCouldNotFinish
    };
  }

  @Builder
  private subpageLinkRow(
    symbol: Resource,
    title: string,
    detail: string,
    showDivider: boolean,
    onTap: () => void
  ) {
    Column() {
      Row({ space: OrcaSpacing.MD }) {
        SymbolGlyph(symbol)
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_blue')])
        Text(title)
          .fontSize($r('app.float.orca_rowtitle_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .layoutWeight(1)
        if (detail) {
          Text(detail)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 160 })
        }
        SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: 50 })
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
      .stateStyles({
        normal: { .backgroundColor($r('app.color.orca_card')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .onClick(() => {
        systemKits.haptics.impact('selection');
        onTap();
      })

      if (showDivider) {
        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: 48 })
      }
    }
    .width('100%')
  }

  @Builder
  private subpageSheetBuilder() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.activeSubpage === 'model'
          ? (this.isZh() ? '选择模型' : 'Choose Model')
          : (this.activeSubpage === 'soulMemory'
            ? (this.isZh() ? '灵魂与记忆' : 'Soul & Memory')
            : (this.activeSubpage === 'skills'
              ? (this.isZh() ? '技能 (Skills)' : 'Skills')
              : (this.activeSubpage === 'tools'
                ? (this.isZh() ? '工具与 MCP' : 'Tools & MCP')
                : (this.isZh() ? 'Webhooks 与连接器' : 'Webhooks & Connectors')))),
        cancelLabel: t('session.composer.close'),
        onCancel: () => {
          this.subpageOpen = false;
        }
      })

      if (this.subpageFeedback) {
        Text(this.subpageFeedback)
          .fontSize($r('app.float.orca_meta_size'))
          .fontColor($r('app.color.orca_blue'))
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
          .width('100%')
      }

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.activeSubpage === 'model') {
            if (this.modelsLoading) {
              OrcaLoadingBanner({
                message: t('session.composer.loadingModels'),
                cardRadius: OrcaRadius.CARD
              })
            }
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              OrcaSelectRow({
                title: this.isZh() ? '默认模型（跟随 Agent）' : 'Default (Agent default)',
                selected: this.editModel.trim().length === 0,
                grouped: true,
                showDivider: this.modelCatalog.length > 0,
                onTap: () => {
                  this.onEditModelChange('');
                  this.subpageOpen = false;
                }
              })
              ForEach(this.modelCatalog, (model: BotModelOption, idx: number) => {
                OrcaSelectRow({
                  title: model.label,
                  subtitle: model.label !== model.id ? model.id : '',
                  selected: this.editModel === model.id,
                  grouped: true,
                  showDivider: idx < this.modelCatalog.length - 1,
                  onTap: () => {
                    this.onEditModelChange(model.id);
                    this.subpageOpen = false;
                  }
                })
              }, (model: BotModelOption) => model.id)
            }
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
              OrcaTextField({
                value: this.editModel,
                label: this.isZh() ? '或输入自定义模型 ID' : 'Or enter custom model ID',
                placeholder: t('bots.harmony.detailScreen.modelPlaceholder'),
                maxLength: 96,
                fieldRadius: OrcaRadius.SURFACE,
                fieldBg: $r('app.color.orca_accent'),
                onChange: (val: string) => {
                  this.onEditModelChange(val);
                }
              })
            }
          } else if (this.activeSubpage === 'soulMemory') {
            Row({ space: OrcaSpacing.SM }) {
              OrcaFilterChip({
                label: 'SOUL.md',
                selected: this.soulMemoryTab === 'soul',
                onTap: () => {
                  this.soulMemoryTab = 'soul';
                }
              })
              OrcaFilterChip({
                label: this.isZh() ? '记忆' : 'Memory',
                selected: this.soulMemoryTab === 'memory',
                onTap: () => {
                  this.soulMemoryTab = 'memory';
                }
              })
              OrcaFilterChip({
                label: this.isZh() ? '变更历史' : 'History',
                selected: this.soulMemoryTab === 'history',
                onTap: () => {
                  this.soulMemoryTab = 'history';
                }
              })
            }
            .width('100%')

            if (this.soulLoading) {
              OrcaLoadingBanner({
                message: this.isZh() ? '正在读取…' : 'Loading…',
                cardRadius: OrcaRadius.CARD
              })
            } else if (this.soulMemoryTab === 'soul') {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
                Column({ space: OrcaSpacing.SM }) {
                  TextArea({
                    text: this.soulContent,
                    placeholder: this.isZh() ? 'SOUL.md 为空，可在此编写 Bot 的角色与行为准则…' : 'SOUL.md is empty. Describe this bot\'s persona and instructions…'
                  })
                    .width('100%')
                    .height(240)
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontColor($r('app.color.orca_foreground'))
                    .backgroundColor($r('app.color.orca_accent'))
                    .borderRadius(OrcaRadius.SURFACE)
                    .padding(OrcaSpacing.SM)
                    .onChange((val: string) => {
                      this.soulContent = val;
                    })
                  if (this.soulMessage) {
                    Text(this.soulMessage)
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                  }
                  OrcaPrimaryButton({
                    label: this.soulSaving
                      ? (this.isZh() ? '保存中…' : 'Saving…')
                      : (this.isZh() ? '保存 SOUL.md' : 'Save SOUL.md'),
                    isEnabled: !this.soulSaving,
                    onTap: () => {
                      void this.saveSoulFile();
                    }
                  })
                }
                .width('100%')
              }
            } else if (this.soulMemoryTab === 'memory') {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
                Column({ space: OrcaSpacing.SM }) {
                  OrcaTextField({
                    value: this.memoryNewFact,
                    placeholder: this.isZh() ? '记住一条新事实…' : 'Remember something new…',
                    fieldHeight: 40,
                    fieldRadius: OrcaRadius.CONTROL,
                    showClearButton: true,
                    onChange: (val: string) => {
                      this.memoryNewFact = val;
                    }
                  })
                  OrcaPrimaryButton({
                    label: this.memoryBusy
                      ? (this.isZh() ? '保存中…' : 'Saving…')
                      : (this.isZh() ? '添加记忆' : 'Add Memory'),
                    isEnabled: !this.memoryBusy && this.memoryNewFact.trim().length > 0,
                    onTap: () => {
                      void this.handleAddMemoryFact();
                    }
                  })
                }
                .width('100%')
              }

              if (this.memoryFacts.length > 0) {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                  ForEach(this.memoryFacts, (fact: string, idx: number) => {
                    Column() {
                      Row({ space: OrcaSpacing.SM }) {
                        Text(fact)
                          .fontSize($r('app.float.orca_footnote_size'))
                          .fontColor($r('app.color.orca_foreground'))
                          .layoutWeight(1)
                        Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                          Text(this.isZh() ? '遗忘' : 'Forget')
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_destructive'))
                            .maxLines(1)
                        }
                          .height(28)
                          .padding({ left: 10, right: 10 })
                          .flexShrink(0)
                          .backgroundColor($r('app.color.orca_composer_control'))
                          .stateEffect(false)
                          .enabled(!this.memoryBusy)
                          .onClick(() => {
                            void this.handleForgetMemoryFact(fact);
                          })
                      }
                      .width('100%')
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                      .alignItems(VerticalAlign.Center)
                      if (idx < this.memoryFacts.length - 1) {
                        Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)
                      }
                    }
                  }, (fact: string, idx: number) => `${idx}:${fact}`)
                }
              } else if (this.memoryContent.trim().length > 0) {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
                  Text(this.memoryContent)
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontColor($r('app.color.orca_foreground'))
                    .width('100%')
                }
              } else {
                Text(this.isZh() ? '暂无保存的记忆条目。' : 'No facts saved in MEMORY.md yet.')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              }
            } else {
              if (this.memoryHistory.length === 0) {
                Text(this.isZh() ? '暂无记忆修改历史。' : 'No memory change history yet.')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              } else {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                  ForEach(this.memoryHistory, (entry: BotMemoryHistoryEntry, idx: number) => {
                    Column() {
                      Row({ space: OrcaSpacing.SM }) {
                        Column({ space: 2 }) {
                          Text(entry.fact || entry.action)
                            .fontSize($r('app.float.orca_footnote_size'))
                            .fontColor($r('app.color.orca_foreground'))
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(`${entry.action}${entry.atLabel ? ' · ' + entry.atLabel : ''}${entry.undone ? ' (undone)' : ''}`)
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontColor($r('app.color.orca_muted'))
                        }
                        .layoutWeight(1)
                        .alignItems(HorizontalAlign.Start)

                        if (!entry.undone) {
                          Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                            Text(this.isZh() ? '撤销' : 'Undo')
                              .fontSize($r('app.float.orca_badge_size'))
                              .fontWeight(FontWeight.Medium)
                              .fontColor($r('app.color.orca_blue'))
                              .maxLines(1)
                          }
                            .height(28)
                            .padding({ left: 10, right: 10 })
                            .flexShrink(0)
                            .backgroundColor($r('app.color.orca_composer_control'))
                            .stateEffect(false)
                            .enabled(!this.memoryBusy)
                            .onClick(() => {
                              void this.handleUndoMemory(entry.id);
                            })
                        }
                      }
                      .width('100%')
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                      .alignItems(VerticalAlign.Center)
                      if (idx < this.memoryHistory.length - 1) {
                        Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)
                      }
                    }
                  }, (entry: BotMemoryHistoryEntry) => entry.id)
                }
              }
            }
          } else if (this.activeSubpage === 'skills') {
            if (this.skillsLoading) {
              OrcaLoadingBanner({
                message: this.isZh() ? '正在扫描技能…' : 'Scanning skills…',
                cardRadius: OrcaRadius.CARD
              })
            } else if (this.skillsList.length === 0) {
              Text(this.isZh() ? '该 Bot 暂无自定义技能。' : 'No skills configured for this bot.')
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
            } else {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                ForEach(this.skillsList, (skill: BotSkillSummaryItem, idx: number) => {
                  Column({ space: 2 }) {
                    Row({ space: OrcaSpacing.XS }) {
                      Text(skill.name)
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .layoutWeight(1)
                      Text(skill.scope)
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                    .width('100%')
                    if (skill.description) {
                      Text(skill.description)
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontColor($r('app.color.orca_muted'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                    if (idx < this.skillsList.length - 1) {
                      Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ top: 8 })
                    }
                  }
                  .width('100%')
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                  .alignItems(HorizontalAlign.Start)
                }, (skill: BotSkillSummaryItem) => `${skill.scope}:${skill.name}`)
              }
            }
          } else if (this.activeSubpage === 'tools') {
            if (this.toolsLoading) {
              OrcaLoadingBanner({
                message: this.isZh() ? '正在加载工具…' : 'Loading tools…',
                cardRadius: OrcaRadius.CARD
              })
            } else if (this.toolsSummary) {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                OrcaToggleRow({
                  title: this.isZh() ? '使用宿主机 MCP 服务器' : 'Use host MCP servers',
                  subtitle: this.isZh()
                    ? '允许该 Bot 继承电脑上配置的 MCP 工具'
                    : 'Let this bot inherit MCP servers configured on the computer',
                  isOn: this.toolsSummary.hostMcpServers,
                  grouped: true,
                  isEnabled: !this.toolsSaving,
                  onChange: (next: boolean) => {
                    void this.handleToggleHostMcp(next);
                  }
                })
              }

              if (this.toolsSummary.own.length > 0 || this.toolsSummary.inherited.length > 0) {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                  ForEach(
                    this.toolsSummary.own.concat(this.toolsSummary.inherited),
                    (tool: BotToolSummaryItem, idx: number) => {
                      Column({ space: 2 }) {
                        Row({ space: OrcaSpacing.XS }) {
                          Text(tool.name)
                            .fontSize($r('app.float.orca_rowtitle_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_foreground'))
                            .layoutWeight(1)
                          Text(tool.source === 'own' ? (this.isZh() ? '专属' : 'Own') : (this.isZh() ? '继承' : 'Host'))
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontColor($r('app.color.orca_blue'))
                        }
                        .width('100%')
                        if (tool.status || tool.detail) {
                          Text([tool.status, tool.detail].filter((s: string) => s.length > 0).join(' · '))
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontColor($r('app.color.orca_muted'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                        }
                        if (idx < (this.toolsSummary ? this.toolsSummary.own.length + this.toolsSummary.inherited.length - 1 : 0)) {
                          Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ top: 8 })
                        }
                      }
                      .width('100%')
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                      .alignItems(HorizontalAlign.Start)
                    },
                    (tool: BotToolSummaryItem) => `${tool.source}:${tool.name}`
                  )
                }
              } else {
                Text(this.isZh() ? '暂无已配置的 MCP 工具。' : 'No MCP tools configured.')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              }
            }
          } else if (this.activeSubpage === 'webhooks') {
            if (this.webhooksLoading) {
              OrcaLoadingBanner({
                message: this.isZh() ? '正在加载 Webhooks…' : 'Loading webhooks…',
                cardRadius: OrcaRadius.CARD
              })
            } else {
              if ((getActiveAppStore()?.botDetailSettings?.connectorsSummary?.length ?? 0) > 0) {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
                  Column({ space: OrcaSpacing.XS }) {
                    Text(this.isZh() ? '已连接平台' : 'Connected Platforms')
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                    Text((getActiveAppStore()?.botDetailSettings?.connectorsSummary ?? []).join(' · '))
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .fontColor($r('app.color.orca_foreground'))
                      .width('100%')
                  }
                  .width('100%')
                }
              }

              if (this.webhooksList.length === 0) {
                Text(this.isZh() ? '暂无配置 Webhook。' : 'No webhooks configured for this bot.')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              } else {
                OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                  ForEach(this.webhooksList, (hook: BotWebhookSummaryItem, idx: number) => {
                    Column({ space: OrcaSpacing.XS }) {
                      Row({ space: OrcaSpacing.XS }) {
                        Text(hook.automationName)
                          .fontSize($r('app.float.orca_rowtitle_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_foreground'))
                          .layoutWeight(1)
                        Text(hook.state)
                          .fontSize($r('app.float.orca_badge_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor(hook.state === 'paused' ? $r('app.color.orca_question') : $r('app.color.orca_green'))
                      }
                      .width('100%')

                      if (hook.lastCallLabel || hook.adapter) {
                        Text([hook.adapter, hook.lastCallLabel].filter((s: string) => s.length > 0).join(' · '))
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontColor($r('app.color.orca_muted'))
                          .width('100%')
                      }

                      Row({ space: OrcaSpacing.SM }) {
                        Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                          Text(
                            hook.state === 'paused'
                              ? (this.isZh() ? '恢复' : 'Resume')
                              : (this.isZh() ? '暂停' : 'Pause')
                          )
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_foreground'))
                            .maxLines(1)
                        }
                          .height(28)
                          .padding({ left: 12, right: 12 })
                          .flexShrink(0)
                          .backgroundColor($r('app.color.orca_composer_control'))
                          .stateEffect(false)
                          .enabled(this.webhookActionBusyId !== hook.hookId)
                          .onClick(() => {
                            void this.handleToggleWebhookPaused(hook);
                          })
                        Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                          Text(this.isZh() ? '发送测试' : 'Test Sample')
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_blue'))
                            .maxLines(1)
                        }
                          .height(28)
                          .padding({ left: 12, right: 12 })
                          .flexShrink(0)
                          .backgroundColor($r('app.color.orca_composer_control'))
                          .stateEffect(false)
                          .enabled(this.webhookActionBusyId !== hook.hookId)
                          .onClick(() => {
                            void this.handleSampleWebhook(hook);
                          })
                      }
                      .width('100%')

                      if (idx < this.webhooksList.length - 1) {
                        Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ top: 6 })
                      }
                    }
                    .width('100%')
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                    .alignItems(HorizontalAlign.Start)
                  }, (hook: BotWebhookSummaryItem) => hook.hookId)
                }
              }
            }
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.LG }) {
        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
          OrcaToggleRow({
            title: t('bots.harmony.detailScreen.activeLabel'),
            subtitle: this.isPaused
              ? t('bots.harmony.detailScreen.pausedStatus')
              : t('bots.harmony.detailScreen.activeStatus'),
            isOn: !this.isPaused,
            grouped: true,
            isEnabled: !this.actionBusy,
            onChange: (isActive: boolean) => {
              this.onToggleActive(isActive);
            }
          })
        }

        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
          this.subpageLinkRow(
            $r('sys.symbol.AI_deep_thinking'),
            this.isZh() ? '灵魂与记忆' : 'Soul & Memory',
            'SOUL.md · MEMORY.md',
            true,
            () => this.openSubpage('soulMemory')
          )
          this.subpageLinkRow(
            OrcaIcons.AGENT,
            this.isZh() ? '技能 (Skills)' : 'Skills',
            this.skillsLoading ? '…' : `${this.skillsList.length}`,
            true,
            () => this.openSubpage('skills')
          )
          this.subpageLinkRow(
            $r('sys.symbol.wrench_and_screwdriver'),
            this.isZh() ? '工具与 MCP' : 'Tools & MCP',
            this.toolsSummaryText(),
            true,
            () => this.openSubpage('tools')
          )
          this.subpageLinkRow(
            $r('sys.symbol.link'),
            this.isZh() ? 'Webhooks 与连接器' : 'Webhooks & Connectors',
            this.connectorsSummaryText(),
            false,
            () => this.openSubpage('webhooks')
          )
        }

        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
          Column({ space: OrcaSpacing.SM }) {
            Text(this.isZh() ? '权限模式' : 'Permission Mode')
              .width('100%')
              .fontSize($r('app.float.orca_sectionheader_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))

            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              ForEach(BOT_PERMISSION_MODES, (mode: BotPermissionOption) => {
                OrcaFilterChip({
                  label: this.isZh() ? mode.labelZh : mode.labelEn,
                  selected: this.permissionMode === mode.id,
                  onTap: () => {
                    void this.handlePickPermissionMode(mode.id);
                  }
                })
              }, (mode: BotPermissionOption) => mode.id || 'default')
            }
            .width('100%')
          }
          .width('100%')
        }

        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
          Text(t('bots.harmony.detailScreen.notifications'))
            .width('100%')
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.XS })

          OrcaToggleRow({
            title: t('bots.harmony.detailScreen.notifyNeedsPermission'),
            subtitle: t('bots.harmony.detailScreen.notifyNeedsPermissionSub'),
            isOn: this.notifyNeedsPermission,
            grouped: true,
            showDivider: true,
            isEnabled: !this.actionBusy,
            onChange: (next: boolean) => {
              this.onUpdateNotifications(
                next,
                this.notifyTaskComplete,
                this.notifyCouldNotFinish,
                this.currentBase()
              );
            }
          })

          OrcaToggleRow({
            title: t('bots.harmony.detailScreen.notifyTaskComplete'),
            subtitle: t('bots.harmony.detailScreen.notifyTaskCompleteSub'),
            isOn: this.notifyTaskComplete,
            grouped: true,
            showDivider: true,
            isEnabled: !this.actionBusy,
            onChange: (next: boolean) => {
              this.onUpdateNotifications(
                this.notifyNeedsPermission,
                next,
                this.notifyCouldNotFinish,
                this.currentBase()
              );
            }
          })

          OrcaToggleRow({
            title: t('bots.harmony.detailScreen.notifyCouldNotFinish'),
            subtitle: t('bots.harmony.detailScreen.notifyCouldNotFinishSub'),
            isOn: this.notifyCouldNotFinish,
            grouped: true,
            showDivider: false,
            isEnabled: !this.actionBusy,
            onChange: (next: boolean) => {
              this.onUpdateNotifications(
                this.notifyNeedsPermission,
                this.notifyTaskComplete,
                next,
                this.currentBase()
              );
            }
          })
        }

        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
          Column({ space: OrcaSpacing.MD }) {
            Text(t('bots.harmony.detailScreen.botProfile'))
              .width('100%')
              .fontSize($r('app.float.orca_sectionheader_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))

            OrcaTextField({
              value: this.editName,
              label: t('bots.harmony.detailScreen.nameLabel'),
              placeholder: t('bots.harmony.detailScreen.namePlaceholder'),
              maxLength: 64,
              fieldRadius: OrcaRadius.SURFACE,
              fieldBg: $r('app.color.orca_accent'),
              onChange: (val: string) => {
                this.onEditNameChange(val);
              }
            })

            Text(t('bots.harmony.newSheet.agent'))
              .width('100%')
              .fontSize($r('app.float.orca_sectionheader_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))

            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              ForEach(this.agents, (agent: ChatAgent) => {
                OrcaFilterChip({
                  label: agent.label,
                  selected: this.editAgent === agent.id,
                  onTap: () => {
                    this.onEditAgentChange(agent.id);
                  }
                })
              }, (agent: ChatAgent) => agent.id)
            }
            .width('100%')

            Column({ space: OrcaSpacing.XS }) {
              Text(t('bots.harmony.detailScreen.modelLabel'))
                .width('100%')
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))

              Row({ space: OrcaSpacing.SM }) {
                SymbolGlyph(OrcaIcons.MODEL)
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.resolvedModelLabel())
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                  .fontSize(OrcaIconSize.SM)
                  .fontColor([$r('app.color.orca_text_tertiary')])
              }
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .backgroundColor($r('app.color.orca_accent'))
              .borderRadius(OrcaRadius.SURFACE)
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
              .onClick(() => {
                this.openSubpage('model');
              })
            }
            .width('100%')

            OrcaPrimaryButton({
              label: t('bots.harmony.detailScreen.saveChanges'),
              isEnabled: !this.actionBusy && this.editName.trim().length > 0,
              onTap: () => {
                this.onSaveProfile();
              }
            })
          }
          .width('100%')
        }

        Column({ space: OrcaSpacing.SM }) {
          OrcaSecondaryButton({
            label: t('bots.harmony.detailScreen.deleteTitle'),
            leadingSymbol: $r('sys.symbol.trash'),
            destructive: true,
            isEnabled: !this.actionBusy,
            a11yLabel: t('bots.harmony.detailScreen.deleteA11y'),
            onTap: () => {
              this.onDeleteBot();
            }
          })

          Text(t('bots.harmony.detailScreen.deleteHint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
        }
        .width('100%')
      }
      .width('100%')
      .padding({
        left: horizontalInset(this.metrics.windowBreakpoint),
        right: horizontalInset(this.metrics.windowBreakpoint),
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XXL)
      })
    }
    .align(Alignment.TopStart)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .edgeEffect(EdgeEffect.Spring)
    .bindSheet(
      this.subpageOpen!!,
      this.subpageSheetBuilder(),
      orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.LARGE)
    )
  }
}
