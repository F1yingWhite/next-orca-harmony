import { LengthMetrics } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { AgentGroupByPreference, AgentsFilterPreference } from '../../platform/contracts';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaFilterChip, OrcaGroupedCard, OrcaSecondaryButton } from '../../ui/OrcaPrimitives';
import { filterSheetPadding, OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';
import { countUnreadAgentRows } from './HomeTabControlStrip';

const AGENT_GROUP_IDS: AgentGroupByPreference[] = ['status', 'workspace', 'project', 'agent', 'desktop'];
const AGENT_FILTER_IDS: AgentsFilterPreference[] = ['all', 'needs-you', 'running', 'unread'];

function agentsFilterLabel(filter: AgentsFilterPreference): string {
  if (filter === 'needs-you') {
    return t('home.agentsFilter.needsYou');
  }
  if (filter === 'running') {
    return t('home.agentsFilter.running');
  }
  if (filter === 'unread') {
    return t('home.agentsFilter.unread');
  }
  return t('home.agentsFilter.all');
}

function agentGroupByLabel(id: AgentGroupByPreference): string {
  if (id === 'workspace') {
    return t('home.agentsFilter.groupWorkspace');
  }
  if (id === 'project') {
    return t('home.agentsFilter.groupProject');
  }
  if (id === 'agent') {
    return t('home.agentsFilter.groupAgent');
  }
  if (id === 'desktop') {
    return t('home.agentsFilter.groupDevice');
  }
  return t('home.agentsFilter.groupStatus');
}

@ComponentV2
export struct AgentsFilterSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Computed
  private get unreadAgentCount(): number {
    return countUnreadAgentRows(this.store.agentCatalog(this.store.catalogHost));
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('agents.filterSheet.title'),
        cancelLabel: this.store.activeAgentFilterCount() > 0 ? t('home.harmony.reset') : '',
        actionLabel: t('home.harmony.done'),
        onCancel: () => {
          this.store.resetAgentFilters();
        },
        onAction: () => {
          this.onClose();
        }
      })

      Scroll() {
        Column({ space: this.metrics.windowBreakpoint === 'sm' ? OrcaSpacing.SM : 14 }) {
          Text(t('home.agentsFilter.status'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) } }) {
            ForEach(AGENT_FILTER_IDS, (filterId: AgentsFilterPreference) => {
              OrcaFilterChip({
                label: agentsFilterLabel(filterId),
                selected: this.store.agentsFilter === filterId,
                onTap: () => {
                  this.store.setAgentsFilter(filterId);
                }
              })
            }, (filterId: AgentsFilterPreference) => `agent-status-filter:${filterId}`)
          }
          .width('100%')

          Text(t('agents.filterSheet.groupBy'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          if (this.metrics.windowBreakpoint === 'sm') {
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) } }) {
              ForEach(AGENT_GROUP_IDS, (groupId: AgentGroupByPreference) => {
                OrcaFilterChip({
                  label: agentGroupByLabel(groupId),
                  selected: this.store.groupBy === groupId,
                  onTap: () => {
                    this.store.setAgentGroupBy(groupId);
                  }
                })
              }, (groupId: AgentGroupByPreference) => `agent-group:${groupId}`)
            }
            .width('100%')
          } else {
            OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
              ForEach(AGENT_GROUP_IDS, (groupId: AgentGroupByPreference, idx: number) => {
                OrcaSelectRow({
                  title: agentGroupByLabel(groupId),
                  selected: this.store.groupBy === groupId,
                  grouped: true,
                  showDivider: idx < AGENT_GROUP_IDS.length - 1,
                  onTap: () => {
                    this.store.setAgentGroupBy(groupId);
                  }
                })
              }, (groupId: AgentGroupByPreference) => `agent-group:${groupId}`)
            }
          }

          OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
            OrcaToggleRow({
              title: t('agents.filterSheet.showWorkers'),
              isOn: this.store.showWorkers,
              grouped: true,
              showDivider: true,
              onChange: (v: boolean) => {
                this.store.setAgentShowWorkers(v);
              }
            })

            OrcaToggleRow({
              title: t('agents.filterSheet.unreadOnly'),
              isOn: this.store.unreadOnly,
              grouped: true,
              showDivider: false,
              onChange: (v: boolean) => {
                this.store.setAgentUnreadOnly(v);
              }
            })
          }

          if (this.unreadAgentCount > 0) {
            OrcaSecondaryButton({
              label: `${t('home.harmony.markAllRead')} (${this.unreadAgentCount})`,
              leadingSymbol: $r('sys.symbol.checkmark'),
              onTap: () => {
                this.onClose();
                void this.store.markAllAgentsRead();
              }
            })
          }

          OrcaSecondaryButton({
            label: t('home.harmony.clearFinishedSessions'),
            destructive: true,
            onTap: () => {
              this.onClose();
              void this.store.clearAllFinishedAgents();
            }
          })
        }
        .padding(filterSheetPadding(this.metrics))
        .width('100%')
      }
      .align(Alignment.TopStart)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
  }
}
