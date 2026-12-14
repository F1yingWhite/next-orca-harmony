import { LengthMetrics } from '@kit.ArkUI';
import { TaskItemEntry } from '../../mobile/orca-mobile';
import {
  normalizeOrcaLiveState,
  OrcaActivityPill
} from '../../ui/OrcaStatusIndicator';
import { OrcaRadius, OrcaSpacing, OrcaTypography } from '../../ui/OrcaTheme';
import { StatusDot } from '../../ui/StatusViews';

const EMPTY_TASK_ITEM: TaskItemEntry = {
  key: '',
  provider: 'github',
  itemId: '',
  itemType: '',
  number: 0,
  identifier: '',
  title: '',
  subtitle: '',
  status: '',
  statusColor: '',
  state: '',
  repoId: '',
  repoName: '',
  url: '',
  labels: [],
  priority: 0,
  assigneeName: '',
  branchName: '',
  workspaceId: '',
  updatedAt: '',
  age: ''
};

export function taskProviderLabel(provider: string): string {
  if (provider === 'gitlab' || provider === 'gitlabTodo') {
    return 'GitLab';
  }
  if (provider === 'linear') {
    return 'Linear';
  }
  if (provider === 'jira') {
    return 'Jira';
  }
  return 'GitHub';
}

function itemKeyLabel(item: TaskItemEntry): string {
  if (item.identifier) {
    return item.identifier;
  }
  if (item.number > 0) {
    return `#${item.number}`;
  }
  return '';
}

function itemStatusDotState(item: TaskItemEntry): string {
  const st = (item.state || item.status || '').toLowerCase();
  if (st === 'merged' || st === 'done' || st === 'completed') {
    return 'completed';
  }
  if (st === 'closed' || st === 'canceled' || st === 'cancelled') {
    return 'idle';
  }
  if (st === 'started' || st === 'in_progress' || st === 'indeterminate') {
    return 'working';
  }
  return 'active';
}

@ComponentV2
export struct TaskRowCard {
  @Param item: TaskItemEntry = EMPTY_TASK_ITEM;
  @Param embedded: boolean = false;
  @Param bare: boolean = false;
  @Event onTap: () => void = () => {};

  private visibleLabels(): string[] {
    return this.item.labels.slice(0, 3);
  }

  build() {
    Column({ space: OrcaSpacing.XSM }) {
      Row({ space: OrcaSpacing.XSM }) {
        StatusDot({ state: itemStatusDotState(this.item), dotSize: 8 })

        Text(taskProviderLabel(this.item.provider))
          .fontSize($r('app.float.orca_badge_size'))
          .lineHeight($r('app.float.orca_badge_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
          .backgroundColor($r('app.color.orca_accent'))
          .borderRadius(OrcaRadius.PILL)

        if (itemKeyLabel(this.item)) {
          Text(itemKeyLabel(this.item))
            .fontSize($r('app.float.orca_badge_size'))
            .lineHeight($r('app.float.orca_badge_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .flexShrink(1)
            .constraintSize({ minWidth: 0 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        }

        if (this.item.status) {
          Row() {
            OrcaActivityPill({
              state: normalizeOrcaLiveState(this.item.state || this.item.status),
              label: this.item.status,
              compact: true
            })
          }
          .flexShrink(1)
          .constraintSize({ minWidth: 0 })
        }

        Blank()

        if (this.item.age) {
          Text(this.item.age)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.item.title)
        .fontSize($r('app.float.orca_rowtitle_size'))
        .lineHeight($r('app.float.orca_rowtitle_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_foreground'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (this.item.subtitle || this.item.assigneeName) {
        Row({ space: OrcaSpacing.XSM }) {
          if (this.item.subtitle) {
            Text(this.item.subtitle)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .lineHeight($r('app.float.orca_rowsubtitle_line'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          if (this.item.assigneeName) {
            Text(this.item.assigneeName)
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
      }

      if (this.visibleLabels().length > 0) {
        Flex({
          wrap: FlexWrap.Wrap,
          space: { main: LengthMetrics.vp(5), cross: LengthMetrics.vp(5) }
        }) {
          ForEach(this.visibleLabels(), (lbl: string) => {
            Text(lbl)
              .fontSize($r('app.float.orca_badge_size'))
              .lineHeight($r('app.float.orca_badge_line'))
              .fontColor($r('app.color.orca_muted'))
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
              .backgroundColor($r('app.color.orca_panel'))
              .borderRadius(OrcaRadius.PILL)
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .maxLines(1)
          }, (lbl: string, idx: number) => `row-lbl:${this.item.key}:${idx}:${lbl}`)
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(
      this.bare
        ? 0
        : (this.embedded
          ? { left: 14, right: 14, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD }
          : { left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 13, bottom: 13 })
    )
    .backgroundColor((this.embedded || this.bare) ? Color.Transparent : $r('app.color.orca_card'))
    .borderRadius((this.embedded || this.bare) ? 0 : OrcaRadius.CARD)
    .border((this.embedded || this.bare) ? { width: 0 } : { width: 0.5, color: $r('app.color.orca_border') })
    .clickEffect(this.bare ? undefined : { level: ClickEffectLevel.LIGHT, scale: 0.985 })
    .hoverEffect(this.bare ? HoverEffect.None : HoverEffect.Highlight)
    .accessibilityGroup(!this.bare)
    .accessibilityText(this.bare ? '' : this.item.title)
    .onClick(this.bare ? undefined : () => this.onTap())
  }
}
