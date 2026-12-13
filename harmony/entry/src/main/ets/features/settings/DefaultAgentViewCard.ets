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

  private selectedOptionLabel(): string {
    return this.selected === 'chat' ? this.chatLabel() : this.tuiLabel();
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
    Row({ space: OrcaSpacing.XS }) {
      SymbolGlyph(icon)
        .fontSize(OrcaIconSize.MD)
        .fontColor([
          this.selected === value
            ? $r('app.color.orca_button_primary_fg')
            : $r('app.color.orca_muted')
        ])
      Text(label)
        .fontSize($r('app.float.orca_buttoncompact_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor(
          this.selected === value
            ? $r('app.color.orca_button_primary_fg')
            : $r('app.color.orca_muted')
        )
        .maxLines(1)
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height(36)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(OrcaRadius.PILL)
    .backgroundColor(
      this.selected === value
        ? $r('app.color.orca_button_primary_bg')
        : Color.Transparent
    )
    .hoverEffect(HoverEffect.Highlight)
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
    Column({ space: 10 }) {
      Row() {
        Text(this.titleText())
          .fontSize($r('app.float.orca_rowtitle_size'))
          .lineHeight($r('app.float.orca_rowtitle_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .layoutWeight(1)
        Text(this.selectedOptionLabel())
          .fontSize($r('app.float.orca_rowsubtitle_size'))
          .fontColor($r('app.color.orca_muted'))
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      }
      .width('100%')

      Row({ space: 2 }) {
        this.segmentOption('chat', this.chatLabel(), OrcaIcons.CHAT)
        this.segmentOption('terminal', this.tuiLabel(), OrcaIcons.TUI)
      }
      .width('100%')
      .padding(3)
      .borderRadius(OrcaRadius.PILL)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 0.5, color: $r('app.color.orca_border') })

      Text(this.descriptionText())
        .fontSize($r('app.float.orca_rowsubtitle_size'))
        .lineHeight($r('app.float.orca_rowsubtitle_line'))
        .fontColor($r('app.color.orca_muted'))
        .width('100%')
    }
    .width('100%')
    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 14, bottom: 14 })
    .alignItems(HorizontalAlign.Start)
  }
}
