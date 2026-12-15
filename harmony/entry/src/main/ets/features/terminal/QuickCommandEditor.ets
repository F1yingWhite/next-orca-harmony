import { t } from '../../i18n/harmony-i18n';
import { ChatAgent, chatAgents, supportsTerminalAgentQuickCommand } from '../../mobile/orca-mobile';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaGroupedCard, OrcaPrimaryButton, OrcaTextArea, OrcaTextField } from '../../ui/OrcaPrimitives';
import { OrcaRadius, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';

export interface QuickCommandDraft {
  id: string;
  label: string;
  agent: string;
  body: string;
  appendEnter: boolean;
  projectScope: boolean;
  agentPromptMaxLength?: number | null;
}

@ComponentV2
export struct QuickCommandEditor {
  @Param busy: boolean = false;
  @Param cmdId: string = '';
  @Param initialLabel: string = '';
  @Param initialAgent: string = '';
  @Param initialBody: string = '';
  @Param initialAppendEnter: boolean = true;
  @Param initialProjectScope: boolean = false;
  @Param agentPromptMaxLength: number | null = null;

  @Event onSave: (draft: QuickCommandDraft) => void = () => {};

  @Local private cmdLabel: string = '';
  @Local private cmdAgent: string = '';
  @Local private cmdBody: string = '';
  @Local private cmdEnter: boolean = true;
  @Local private cmdProject: boolean = false;

  aboutToAppear(): void {
    this.cmdLabel = this.initialLabel;
    this.cmdAgent = this.initialAgent;
    this.cmdBody = this.initialBody;
    this.cmdEnter = this.initialAppendEnter;
    this.cmdProject = this.initialProjectScope;
  }

  private supportedAgents(): ChatAgent[] {
    return chatAgents.filter((agent: ChatAgent) => supportsTerminalAgentQuickCommand(agent.id));
  }

  private selectedAgentIndex(): number {
    const agents = this.supportedAgents();
    const idx = agents.findIndex((agent: ChatAgent) => agent.id === this.cmdAgent);
    return idx >= 0 ? idx : 0;
  }

  private selectedAgentLabel(): string {
    const agents = this.supportedAgents();
    const match = agents.find((agent: ChatAgent) => agent.id === this.cmdAgent);
    if (match) {
      return match.label;
    }
    return this.cmdAgent || (agents.length > 0 ? agents[0].label : '');
  }

  private effectivePromptLimit(): number {
    if (!this.cmdAgent) {
      return 0;
    }
    return this.agentPromptMaxLength !== null && this.agentPromptMaxLength > 0
      ? this.agentPromptMaxLength
      : 0;
  }

  private isPromptOverLimit(): boolean {
    const limit = this.effectivePromptLimit();
    return limit > 0 && this.cmdBody.trim().length > limit;
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaTextField({
        value: this.cmdLabel,
        placeholder: t('terminal.panels.quickLabelPlaceholder'),
        fieldHeight: OrcaTouch.ICON_BUTTON,
        onChange: (value: string) => {
          this.cmdLabel = value;
        }
      })

      Row({ space: 10 }) {
        Select([
          { value: t('terminal.panels.terminalCommand') },
          { value: t('terminal.panels.agentPrompt') }
        ])
          .layoutWeight(1)
          .selected(this.cmdAgent ? 1 : 0)
          .value(this.cmdAgent ? t('terminal.panels.agentPrompt') : t('terminal.panels.terminalCommand'))
          .attributeModifier(orcaPointLight('pill'))
          .onSelect((index: number) => {
            if (index === 1) {
              const agents = this.supportedAgents();
              this.cmdAgent = this.cmdAgent || (agents.length > 0 ? agents[0].id : 'codex');
            } else {
              this.cmdAgent = '';
            }
          })

        if (this.cmdAgent) {
          Select(this.supportedAgents().map((agent: ChatAgent): SelectOption => ({ value: agent.label })))
            .layoutWeight(1)
            .selected(this.selectedAgentIndex())
            .value(this.selectedAgentLabel())
            .attributeModifier(orcaPointLight('pill'))
            .onSelect((index: number) => {
              const agents = this.supportedAgents();
              if (index >= 0 && index < agents.length) {
                this.cmdAgent = agents[index].id;
              }
            })
        }
      }
      .width('100%')

      Column({ space: OrcaSpacing.XS }) {
        OrcaTextArea({
          value: this.cmdBody,
          placeholder: this.cmdAgent
            ? t('terminal.panels.promptPlaceholder')
            : t('terminal.panels.commandTextPlaceholder'),
          areaHeight: 92,
          onChange: (value: string) => {
            this.cmdBody = value;
          }
        })

        if (this.effectivePromptLimit() > 0) {
          Row() {
            Blank()
            Text(`${this.cmdBody.trim().length} / ${this.effectivePromptLimit()}`)
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor(this.isPromptOverLimit()
                ? $r('app.color.orca_destructive')
                : $r('app.color.orca_muted'))
          }
          .width('100%')
          .padding({ right: OrcaSpacing.XS })
        }
      }
      .width('100%')

      OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group') }) {
        OrcaToggleRow({
          title: t('terminal.panels.projectOnly'),
          isOn: this.cmdProject,
          grouped: true,
          showDivider: !this.cmdAgent,
          onChange: (value: boolean) => {
            this.cmdProject = value;
          }
        })
        if (!this.cmdAgent) {
          OrcaToggleRow({
            title: t('terminal.panels.appendEnter'),
            isOn: this.cmdEnter,
            grouped: true,
            showDivider: false,
            onChange: (value: boolean) => {
              this.cmdEnter = value;
            }
          })
        }
      }

      OrcaPrimaryButton({
        label: t('terminal.panels.saveQuickCommand'),
        isEnabled: !this.busy
          && this.cmdLabel.trim().length > 0
          && this.cmdBody.trim().length > 0
          && !this.isPromptOverLimit(),
        loading: this.busy,
        onTap: () => {
          const draft: QuickCommandDraft = {
            id: this.cmdId,
            label: this.cmdLabel.trim(),
            agent: this.cmdAgent,
            body: this.cmdBody,
            appendEnter: this.cmdEnter,
            projectScope: this.cmdProject,
            agentPromptMaxLength: this.agentPromptMaxLength
          };
          this.onSave(draft);
        }
      })
    }
    .width('100%')
  }
}
