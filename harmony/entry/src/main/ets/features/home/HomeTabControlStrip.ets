import { t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';
import { OfflineBanner } from '../../ui/StatusViews';

export function countUnreadAgentRows(rows: HomeRow[]): number {
  let count = 0;
  const visit = (row: HomeRow): void => {
    if (row.unread && !row.offline) {
      count++;
    }
    if (row.workers && row.workers.length > 0) {
      for (const worker of row.workers) {
        visit(worker);
      }
    }
  };
  for (const row of rows) {
    visit(row);
  }
  return count;
}

export function resolveSelectedHostName(hosts: PairedHost[], catalogHost: string): string {
  if (!catalogHost) {
    return '';
  }
  const found = hosts.find((h: PairedHost) => h.id === catalogHost);
  return found?.name ?? '';
}

@ComponentV2
export struct HomeTabControlStrip {
  @Param store: AppStore = new AppStore();
  @Param hostCount: number = 0;
  @Param connectedCount: number = 0;
  @Param catalogHost: string = '';
  @Param selectedHostName: string = '';
  @Event onRetry: () => void = () => {};

  @Local private chipHovered: boolean = false;

  build() {
    Column() {
      Column() {
        OfflineBanner({
          visible: !this.store.demoModeEnabled && this.hostCount > 0 && this.connectedCount === 0,
          message: t('home.harmony.allOfflineReconnecting'),
          retryLabel: t('home.harmony.retry'),
          inset: false,
          onRetry: () => this.onRetry()
        })
      }
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      .width('100%')

      if (this.catalogHost && this.selectedHostName) {
        Row({ space: OrcaSpacing.XSM }) {
          Image($r('app.media.orca_laptop'))
            .width(OrcaIconSize.SM)
            .height(OrcaIconSize.SM)
            .opacity(0.75)
          Text(this.store.displayHostName(this.catalogHost, this.selectedHostName))
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .flexShrink(1)
            .constraintSize({ minWidth: 0 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(OrcaIconSize.XS)
            .fontColor([$r('app.color.orca_muted')])
        }
        .constraintSize({ minHeight: 36, maxWidth: '100%' })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
        .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, bottom: OrcaSpacing.SM })
        .borderRadius(OrcaRadius.PILL)
        .backgroundColor(this.chipHovered ? $r('app.color.orca_pressed') : $r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.ICON_BUTTON })
        .stateStyles({
          normal: { .backgroundColor(this.chipHovered ? $r('app.color.orca_pressed') : $r('app.color.orca_card')) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .hoverEffect(HoverEffect.Highlight)
        .onHover((hovered: boolean) => {
          this.chipHovered = hovered;
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.store.kits?.haptics.impact('selection');
          this.store.selectDevice('');
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
