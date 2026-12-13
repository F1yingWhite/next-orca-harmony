import { DefaultAgentViewPreference } from '../../persistence/settings-store';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTypography } from '../../ui/OrcaTheme';

@ComponentV2
export struct DefaultAgentViewCard {
  @Param selected: DefaultAgentViewPreference = 'terminal';
  @Param language: string = 'en';
  @Event onSelect: (next: DefaultAgentViewPreference) => void = () => {};

  private isZh(): boolean {
    return this.language.toLowerCase().startsWith('zh');
  }

  private titleText(): string {
    return this.isZh() ? '智能体默认视图' : 'Default agent view';
  }

  private chatLabel(): string {
    return this.isZh() ? '聊天界面' : 'Chat UI';
  }

  private tuiLabel(): string {
    return 'TUI';
  }

  private descriptionText(): string {
    if (this.selected === 'chat') {
      return this.isZh()
        ? '阅读排版清晰的消息和代码。'
        : 'Read formatted messages and code.';
    }
    return this.isZh()
      ? '在终端中操控智能体。'
      : 'Control the agent in the terminal.';
  }

  @Builder
  private segmentOption(value: DefaultAgentViewPreference, label: string, icon: Resource) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph(icon)
          .fontSize(OrcaIconSize.MD)
          .fontColor([
            this.selected === value
              ? $r('app.color.orca_foreground')
              : $r('app.color.orca_muted')
          ])
        Text(label)
          .fontSize($r('app.float.orca_buttoncompact_size'))
          .fontWeight(this.selected === value ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(
            this.selected === value
              ? $r('app.color.orca_foreground')
              : $r('app.color.orca_muted')
          )
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      }
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.Center)
    }
    .layoutWeight(1)
    .height(40)
    .borderRadius(OrcaRadius.CONTROL)
    .backgroundColor(
      this.selected === value
        ? $r('app.color.orca_card')
        : Color.Transparent
    )
    .border(
      this.selected === value
        ? { width: 0.5, color: $r('app.color.orca_border') }
        : { width: 0, color: Color.Transparent }
    )
    .stateEffect(false)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .accessibilityText(label)
    .accessibilitySelected(this.selected === value)
    .onClick(() => {
      if (this.selected !== value) {
        systemKits.haptics.impact('selection');
        this.onSelect(value);
      }
    })
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      Text(this.titleText())
        .fontSize($r('app.float.orca_rowtitle_size'))
        .lineHeight($r('app.float.orca_rowtitle_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_foreground'))
        .width('100%')

      Row({ space: 4 }) {
        this.segmentOption('chat', this.chatLabel(), OrcaIcons.CHAT)
        this.segmentOption('terminal', this.tuiLabel(), OrcaIcons.TUI)
      }
      .width('100%')
      .padding(4)
      .borderRadius(OrcaRadius.SURFACE)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 0.5, color: $r('app.color.orca_border') })

      Text(this.descriptionText())
        .fontSize($r('app.float.orca_rowsubtitle_size'))
        .lineHeight($r('app.float.orca_rowsubtitle_line'))
        .fontColor($r('app.color.orca_muted'))
        .width('100%')
    }
    .width('100%')
    .padding({
      left: OrcaSpacing.LG,
      right: OrcaSpacing.LG,
      top: OrcaSpacing.MD,
      bottom: OrcaSpacing.MD
    })
    .alignItems(HorizontalAlign.Start)
  }
}
