import { LengthMetrics } from '@kit.ArkUI';
import { Workspace } from '../../application/agent-catalog-service';
import { t } from '../../i18n/harmony-i18n';
import { ChatAgent, chatAgents, HomeRow } from '../../mobile/orca-mobile';
import { PairedHost } from '../../persistence/host-store';
import { AgentSessionMode } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner, OrcaSelectRow } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaTextArea
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';

@ComponentV2
export struct NewAgentSessionSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param targetWorkspace: Workspace | null = null;
  @Param initialHostId: string = '';
  @Event onClose: () => void = () => {};
  @Event onRequestNewWorkspace: (hostId: string) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private selectedHostId: string = '';
  @Local private selectedWorktreeId: string = '';
  @Local private mode: AgentSessionMode = 'chat';
  @Local private selectedAgentId: string = chatAgents.length > 0 ? chatAgents[0].id : 'claude';
  @Local private initialPrompt: string = '';
  @Local private submitting: boolean = false;
  @Local private errorText: string = '';

  @Computed
  private get trackedHosts(): PairedHost[] {
    return this.store.hosts;
  }

  aboutToAppear(): void {
    this.mode = this.store.settingsState.defaultAgentView === 'terminal' ? 'terminal' : 'chat';
    if (this.targetWorkspace) {
      this.selectedHostId = this.initialHostId;
      this.selectedWorktreeId = this.targetWorkspace.id;
      this.selectedAgentId = this.store.defaultAgentForHost(this.selectedHostId);
      this.ensureValidSelectedAgent();
      return;
    }
    const hostId = this.resolveDefaultHostId();
    if (hostId) {
      this.selectHost(hostId);
    } else {
      this.ensureValidSelectedAgent();
    }
  }

  @Monitor('trackedHosts')
  private onHostsChanged(): void {
    if (this.targetWorkspace) {
      this.ensureValidSelectedAgent();
      return;
    }
    if (!this.selectedHostId) {
      const hostId = this.resolveDefaultHostId();
      if (hostId) {
        this.selectHost(hostId);
      }
    } else if (!this.selectedWorktreeId) {
      const list = this.workspacesForHost(this.selectedHostId);
      if (list.length > 0) {
        this.selectedWorktreeId = list[0].id;
      }
    }
    this.ensureValidSelectedAgent();
  }

  private chatAgentsForHost(): string[] {
    return this.store.enabledAgentsForHost(this.selectedHostId)
      .filter((agent: ChatAgent) => this.store.canAgentUseChat(this.selectedHostId, agent.id))
      .map((agent: ChatAgent) => agent.id);
  }

  private ensureValidSelectedAgent(): void {
    if (this.mode === 'chat' && this.chatAgentsForHost().length === 0) {
      this.mode = 'terminal';
    }
    const choices = this.agentChoices();
    if (!choices.includes(this.selectedAgentId)) {
      const def = this.store.defaultAgentForHost(this.selectedHostId);
      this.selectedAgentId = choices.includes(def) ? def : choices[0];
    }
  }

  private resolveDefaultHostId(): string {
    if (this.initialHostId && this.store.hosts.some((h: PairedHost) => h.id === this.initialHostId)) {
      return this.initialHostId;
    }
    if (this.store.catalogHost && this.store.hosts.some((h: PairedHost) => h.id === this.store.catalogHost)) {
      return this.store.catalogHost;
    }
    if (this.store.connectedIds.length > 0) {
      return this.store.connectedIds[0];
    }
    return this.store.hosts[0]?.id ?? '';
  }

  private workspacesForHost(hostId: string): Workspace[] {
    const rawList = this.store.hostCatalogs.get(hostId) ?? [];
    const botRows = this.store.hostBotsByHost.get(hostId) ?? [];
    const botWorkspaceIds: Set<string> = new Set();
    for (const row of botRows as HomeRow[]) {
      if (row.workspace) {
        botWorkspaceIds.add(row.workspace);
      }
    }
    const filtered = rawList.filter((ws: Workspace) => {
      if (ws.raw['isArchived'] === true) {
        return false;
      }
      if (botWorkspaceIds.has(ws.id)) {
        return false;
      }
      return true;
    });
    filtered.sort((a: Workspace, b: Workspace) => {
      const aPinned = a.raw['isPinned'] === true ? 1 : 0;
      const bPinned = b.raw['isPinned'] === true ? 1 : 0;
      if (bPinned !== aPinned) {
        return bPinned - aPinned;
      }
      const aActive = a.raw['isActive'] === true ? 1 : 0;
      const bActive = b.raw['isActive'] === true ? 1 : 0;
      if (bActive !== aActive) {
        return bActive - aActive;
      }
      return a.name.localeCompare(b.name);
    });
    return filtered;
  }

  private selectHost(hostId: string): void {
    this.selectedHostId = hostId;
    this.errorText = '';
    const list = this.workspacesForHost(hostId);
    if (this.store.selectedWorkspace && list.some((ws: Workspace) => ws.id === this.store.selectedWorkspace)) {
      this.selectedWorktreeId = this.store.selectedWorkspace;
    } else {
      this.selectedWorktreeId = list[0]?.id ?? '';
    }
    this.ensureValidSelectedAgent();
  }

  private agentChoices(): string[] {
    if (this.mode === 'chat') {
      return this.chatAgentsForHost();
    }
    const ids: string[] = ['__blank__'];
    for (const agent of this.store.enabledAgentsForHost(this.selectedHostId)) {
      ids.push(agent.id);
    }
    return ids;
  }

  private agentLabel(agentId: string): string {
    if (agentId === '__blank__') {
      return t('home.createSession.shellOnly');
    }
    const matched = chatAgents.find((a: ChatAgent) => a.id === agentId);
    return matched ? matched.label : agentId;
  }

  private canSubmit(): boolean {
    return this.selectedHostId.length > 0 &&
      this.selectedWorktreeId.length > 0 &&
      this.agentChoices().includes(this.selectedAgentId) &&
      (!this.targetWorkspace || this.store.hosts.some((host: PairedHost) => host.id === this.selectedHostId)) &&
      !this.submitting &&
      !this.store.creatingAgentSession;
  }

  private async submitCreate(): Promise<void> {
    if (!this.canSubmit()) {
      return;
    }
    this.submitting = true;
    this.errorText = '';
    systemKits.haptics.impact('medium');
    try {
      const ok = await this.store.createAgentSession({
        hostId: this.selectedHostId,
        worktreeId: this.selectedWorktreeId,
        mode: this.mode,
        agentId: this.selectedAgentId,
        initialPrompt: this.initialPrompt.trim()
      });
      if (ok) {
        systemKits.haptics.notify('success');
        showToastMessage(
          t('home.createSession.sessionStarted'),
          1800,
          this.getUIContext()
        );
        this.onClose();
        this.store.openRoute({
          kind: 'session',
          hostId: this.selectedHostId,
          worktreeId: this.selectedWorktreeId,
          sessionKey: this.store.currentSession?.id ?? ''
        });
      } else {
        const errMsg = this.store.bannerMessage || t('home.createSession.startFailed');
        this.errorText = errMsg;
        showHarmonySnackBar(this.getUIContext(), errMsg, true);
      }
    } finally {
      this.submitting = false;
    }
  }

  @Builder
  private targetSelectors() {
    // 1. Target Device Selector
    OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
      Column({ space: 10 }) {
        Text(t('home.createSession.targetDevice'))
          .fontSize($r('app.float.orca_sectionheader_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .width('100%')

        if (this.store.hosts.length === 0) {
          Text(t('home.createSession.pairFirst'))
            .fontSize($r('app.float.orca_footnote_size'))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
        } else {
          OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group'), showBorder: false }) {
            ForEach(this.store.hosts, (host: PairedHost, idx: number) => {
              OrcaSelectRow({
                title: this.store.displayHostName(host.id, host.name),
                subtitle: this.store.connectedIds.includes(host.id)
                  ? t('home.createSession.connected')
                  : t('home.createSession.offline'),
                selected: this.selectedHostId === host.id,
                leadingSymbol: $r('sys.symbol.desktop'),
                leadingSymbolColor: this.store.connectedIds.includes(host.id)
                  ? $r('app.color.orca_done')
                  : $r('app.color.orca_muted'),
                grouped: true,
                showDivider: idx < this.store.hosts.length - 1,
                onTap: () => {
                  if (this.selectedHostId !== host.id) {
                    this.selectHost(host.id);
                  }
                }
              })
            }, (host: PairedHost) => `session-host:${host.id}`)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

    // 2. Workspace Selector + "New Workspace..." shortcut
    OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
      Column({ space: 10 }) {
        Row() {
          Text(t('home.createSession.workspace'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .layoutWeight(1)

          Button({ type: ButtonType.Capsule }) {
            Row({ space: OrcaSpacing.XS }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_blue')])
              Text(t('home.createSession.newWorkspaceEllipsis'))
                .fontSize($r('app.float.orca_buttoncompact_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
            }
            .alignItems(VerticalAlign.Center)
          }
          .height(36)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
          .backgroundColor($r('app.color.orca_accent'))
          .enabled(this.selectedHostId.length > 0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onRequestNewWorkspace(this.selectedHostId);
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.workspacesForHost(this.selectedHostId).length === 0) {
          Text(t('home.createSession.noWorkspacesHint'))
            .fontSize($r('app.float.orca_footnote_size'))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
            .padding({ top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
        } else {
          OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group'), showBorder: false }) {
            ForEach(this.workspacesForHost(this.selectedHostId), (ws: Workspace, idx: number) => {
              OrcaSelectRow({
                title: ws.name,
                subtitle: [ws.repo, ws.path].filter((part: string) => !!part).join(' · '),
                selected: this.selectedWorktreeId === ws.id,
                grouped: true,
                showDivider: idx < this.workspacesForHost(this.selectedHostId).length - 1,
                onTap: () => {
                  this.selectedWorktreeId = ws.id;
                }
              })
            }, (ws: Workspace) => `session-ws:${this.selectedHostId}:${ws.id}`)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: this.targetWorkspace ? t('home.createSession.emptyTitle') : t('home.createSession.title'),
        cancelLabel: this.targetWorkspace ? '' : t('common.cancel'),
        actionLabel: this.targetWorkspace ? '' : (this.submitting ? t('home.createSession.starting') : t('home.createSession.start')),
        actionEnabled: this.canSubmit(),
        onCancel: () => this.onClose(),
        onAction: () => {
          void this.submitCreate();
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.LG }) {
          if (this.errorText.length > 0) {
            OrcaInlineBanner({
              message: this.errorText,
              tone: 'error',
              cardRadius: OrcaRadius.SURFACE
            })
          }

          if (this.targetWorkspace) {
            Column({ space: OrcaSpacing.XS }) {
              Text(this.targetWorkspace.name)
                .fontSize($r('app.float.orca_navtitle_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(t('home.createSession.emptyPrompt'))
                .fontSize($r('app.float.orca_code_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
          } else {
            this.targetSelectors()
          }

          // 3. Session Mode: Chat vs TUI
          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
            Column({ space: OrcaSpacing.MD }) {
              Text(t('home.createSession.sessionMode'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')

              Row({ space: OrcaSpacing.SM }) {
                Column() {
                  OrcaFilterChip({
                    label: t('home.createSession.modeChat'),
                    leadingSymbol: OrcaIcons.CHAT,
                    selected: this.mode === 'chat',
                    fullWidth: true,
                    onTap: () => {
                      this.mode = 'chat';
                      this.ensureValidSelectedAgent();
                    }
                  })
                }
                .layoutWeight(1)
                .enabled(this.chatAgentsForHost().length > 0)
                .opacity(this.chatAgentsForHost().length > 0 ? 1 : 0.45)

                Column() {
                  OrcaFilterChip({
                    label: 'TUI',
                    leadingSymbol: OrcaIcons.TUI,
                    selected: this.mode === 'terminal',
                    fullWidth: true,
                    onTap: () => {
                      this.mode = 'terminal';
                    }
                  })
                }
                .layoutWeight(1)
              }
              .width('100%')

              Text(
                this.mode === 'chat'
                  ? t('home.createSession.selectAgentChat')
                  : ((this.chatAgentsForHost().length === 0)
                    ? t('home.createSession.chatUnavailable')
                    : t('home.createSession.selectAgentTui'))
              )
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
                .width('100%')

              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) } }) {
                ForEach(this.agentChoices(), (agentId: string) => {
                  OrcaFilterChip({
                    label: this.agentLabel(agentId),
                    selected: this.selectedAgentId === agentId,
                    onTap: () => {
                      this.selectedAgentId = agentId;
                    }
                  })
                }, (agentId: string) => `session-agent:${this.mode}:${agentId}`)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 4. Initial Prompt / Note (optional)
          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
            OrcaTextArea({
              label: t('home.createSession.initialPrompt'),
              value: this.initialPrompt,
              placeholder: t('home.createSession.initialPromptPlaceholder'),
              areaHeight: 92,
              maxLength: 2000,
              fieldRadius: OrcaRadius.SURFACE,
              fieldBg: $r('app.color.orca_sheet_group'),
              onChange: (value: string) => {
                this.initialPrompt = value;
              }
            })
          }
        }
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.LG, bottom: OrcaSpacing.LGX })
        .width('100%')
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)

      Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)

      Row({ space: OrcaSpacing.MD }) {
        Column() {
          OrcaSecondaryButton({
            label: t('common.cancel'),
            onTap: () => this.onClose()
          })
        }
        .layoutWeight(1)

        Column() {
          OrcaPrimaryButton({
            label: this.submitting ? t('home.createSession.starting') : t('home.createSession.startSession'),
            isEnabled: this.canSubmit(),
            loading: this.submitting,
            onTap: () => {
              void this.submitCreate();
            }
          })
        }
        .layoutWeight(1.4)
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.LG)
      })
      .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_sheet_surface'))
  }
}
