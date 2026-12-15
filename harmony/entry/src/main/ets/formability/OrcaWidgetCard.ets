const widgetStorage: LocalStorage = new LocalStorage();

const WIDGET_HERO_FP: number = 34;
const WIDGET_TITLE_COMPACT_FP: number = 12;
const WIDGET_TITLE_FP: number = 13;
const WIDGET_ITEM_TITLE_FP: number = 13;
const WIDGET_EMPTY_TITLE_FP: number = 14;
const WIDGET_BODY_FP: number = 11;
const WIDGET_MICRO_FP: number = 10;

@Entry(widgetStorage)
@Component
struct OrcaWidgetCard {
  @LocalStorageProp('title') title: string = 'PodPilot';
  @LocalStorageProp('hostCount') hostCount: number = 0;
  @LocalStorageProp('onlineHostCount') onlineHostCount: number = 0;
  @LocalStorageProp('activeAgents') activeAgents: number = 0;
  @LocalStorageProp('pendingApprovals') pendingApprovals: number = 0;
  @LocalStorageProp('heroNumber') heroNumber: string = '';
  @LocalStorageProp('heroLabel') heroLabel: string = '';
  @LocalStorageProp('heroTone') heroTone: string = 'offline';
  @LocalStorageProp('headerBadge') headerBadge: string = '';
  @LocalStorageProp('onlineBadge') onlineBadge: string = '';
  @LocalStorageProp('statusText') statusText: string = '';
  @LocalStorageProp('updatedAt') updatedAt: string = '';
  @LocalStorageProp('dimension') dimension: number = 3;
  @LocalStorageProp('itemCount') itemCount: number = 0;

  @LocalStorageProp('item0Title') item0Title: string = '';
  @LocalStorageProp('item0Subtitle') item0Subtitle: string = '';
  @LocalStorageProp('item0Tone') item0Tone: string = 'idle';
  @LocalStorageProp('item0Badge') item0Badge: string = '';
  @LocalStorageProp('item0HostId') item0HostId: string = '';
  @LocalStorageProp('item0WorktreeId') item0WorktreeId: string = '';
  @LocalStorageProp('item0PaneKey') item0PaneKey: string = '';
  @LocalStorageProp('item0TargetTab') item0TargetTab: string = 'feed';

  @LocalStorageProp('item1Title') item1Title: string = '';
  @LocalStorageProp('item1Subtitle') item1Subtitle: string = '';
  @LocalStorageProp('item1Tone') item1Tone: string = 'idle';
  @LocalStorageProp('item1Badge') item1Badge: string = '';
  @LocalStorageProp('item1HostId') item1HostId: string = '';
  @LocalStorageProp('item1WorktreeId') item1WorktreeId: string = '';
  @LocalStorageProp('item1PaneKey') item1PaneKey: string = '';
  @LocalStorageProp('item1TargetTab') item1TargetTab: string = 'feed';

  @LocalStorageProp('emptyTitle') emptyTitle: string = '';
  @LocalStorageProp('emptySubtitle') emptySubtitle: string = '';
  @LocalStorageProp('openActionLabel') openActionLabel: string = '';
  @LocalStorageProp('openActionTab') openActionTab: string = 'feed';

  private isCompact(): boolean {
    return this.dimension === 2;
  }

  private openTab(targetTab: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        source: 'form_widget',
        targetTab,
        targetUri: `orca://tab/${targetTab}`
      }
    });
  }

  private requestSilentRefresh(): void {
    postCardAction(this, {
      action: 'call',
      abilityName: 'EntryAbility',
      params: {
        method: 'refreshWidget'
      }
    });
  }

  private openFocusItem(index: number): void {
    const hostId = index === 0 ? this.item0HostId : this.item1HostId;
    const worktreeId = index === 0 ? this.item0WorktreeId : this.item1WorktreeId;
    const paneKey = index === 0 ? this.item0PaneKey : this.item1PaneKey;
    const targetTab = index === 0 ? this.item0TargetTab : this.item1TargetTab;

    if (hostId && (worktreeId || paneKey)) {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: {
          source: 'form_widget',
          hostId,
          worktreeId,
          paneKey
        }
      });
      return;
    }
    this.openTab(targetTab || 'feed');
  }

  private toneDotColor(tone: string): Resource {
    if (tone === 'attention') {
      return $r('app.color.orca_question');
    }
    if (tone === 'running') {
      return $r('app.color.orca_blue');
    }
    if (tone === 'ready' || tone === 'done') {
      return $r('app.color.orca_done');
    }
    return $r('app.color.orca_text_tertiary');
  }

  private toneBadgeFg(tone: string): Resource {
    if (tone === 'attention') {
      return $r('app.color.orca_question_text');
    }
    if (tone === 'running') {
      return $r('app.color.orca_skill_token');
    }
    if (tone === 'ready' || tone === 'done') {
      return $r('app.color.orca_done');
    }
    return $r('app.color.orca_muted');
  }

  private toneSurfaceBg(tone: string): Resource {
    if (tone === 'attention') {
      return $r('app.color.orca_question_tint');
    }
    if (tone === 'running') {
      return $r('app.color.orca_skill_token_bg');
    }
    return $r('app.color.orca_translucent_fill');
  }

  @Builder
  private focusRow(
    index: number,
    rowTitle: string,
    rowSubtitle: string,
    rowTone: string,
    rowBadge: string
  ) {
    Row({ space: 10 }) {
      Column()
        .width(6)
        .height(6)
        .borderRadius(3)
        .backgroundColor(this.toneDotColor(rowTone))

      Column({ space: 2 }) {
        Text(rowTitle)
          .fontSize(WIDGET_ITEM_TITLE_FP)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (rowSubtitle) {
          Text(rowSubtitle)
            .fontSize(WIDGET_BODY_FP)
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (rowBadge) {
        Text(rowBadge)
          .fontSize(WIDGET_MICRO_FP)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.toneBadgeFg(rowTone))
          .maxLines(1)
      }

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(11)
        .fontColor([$r('app.color.orca_text_tertiary')])
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .borderRadius(12)
    .backgroundColor(this.toneSurfaceBg(rowTone))
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.openFocusItem(index);
    })
  }

  @Builder
  private buildCompactCard() {
    Column() {
      // Top row: indicator + brand + online status
      Row({ space: 6 }) {
        Column()
          .width(7)
          .height(7)
          .borderRadius(4)
          .backgroundColor(this.toneDotColor(this.heroTone))

        Text(this.title)
          .fontSize(WIDGET_TITLE_COMPACT_FP)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.onlineBadge) {
          Text(this.onlineBadge)
            .fontSize(WIDGET_MICRO_FP)
            .fontColor($r('app.color.orca_text_tertiary'))
            .maxLines(1)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Blank()

      // Middle hero anchor
      if (this.heroNumber) {
        Row({ space: 6 }) {
          Text(this.heroNumber)
            .fontSize(WIDGET_HERO_FP)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.toneBadgeFg(this.heroTone))
            .lineHeight(38)
            .maxLines(1)
          Text(this.heroLabel)
            .fontSize(WIDGET_TITLE_COMPACT_FP)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.toneBadgeFg(this.heroTone))
            .margin({ bottom: 4 })
            .maxLines(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
      } else {
        Row({ space: 6 }) {
          SymbolGlyph(this.heroTone === 'ready'
            ? $r('sys.symbol.checkmark_circle_fill')
            : $r('sys.symbol.dot_grid_2x2'))
            .fontSize(18)
            .fontColor([this.heroTone === 'ready' ? $r('app.color.orca_done') : $r('app.color.orca_muted')])
          Text(this.heroLabel || this.title)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      Blank()

      // Bottom single-line focus cue
      Row({ space: 5 }) {
        if (this.itemCount > 0 && this.item0Title) {
          Column()
            .width(5)
            .height(5)
            .borderRadius(3)
            .backgroundColor(this.toneDotColor(this.item0Tone))
          Text(this.item0Title)
            .fontSize(WIDGET_BODY_FP)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        } else {
          Text(this.statusText)
            .fontSize(WIDGET_BODY_FP)
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding(14)
    .backgroundColor(Color.Transparent)
    .onClick(() => {
      if (this.itemCount > 0 && this.item0Title) {
        this.openFocusItem(0);
      } else {
        this.openTab(this.openActionTab || 'feed');
      }
    })
  }

  @Builder
  private buildWideCard() {
    Column({ space: 10 }) {
      // Minimal top header
      Row({ space: 7 }) {
        Column()
          .width(7)
          .height(7)
          .borderRadius(4)
          .backgroundColor(this.toneDotColor(this.heroTone))

        Text(this.title)
          .fontSize(WIDGET_TITLE_FP)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.headerBadge) {
          Text(this.headerBadge)
            .fontSize(WIDGET_MICRO_FP)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.toneBadgeFg(this.heroTone))
            .maxLines(1)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(10)
            .backgroundColor(this.toneSurfaceBg(this.heroTone))
        }

        if (this.updatedAt) {
          Row({ space: 3 }) {
            Text(this.updatedAt)
              .fontSize(WIDGET_MICRO_FP)
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxLines(1)
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(10)
              .fontColor([$r('app.color.orca_text_tertiary')])
          }
          .padding({ left: 4, right: 2, top: 2, bottom: 2 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.requestSilentRefresh();
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.itemCount > 0 && this.item0Title) {
        Column({ space: 7 }) {
          this.focusRow(0, this.item0Title, this.item0Subtitle, this.item0Tone, this.item0Badge)
          if (this.itemCount > 1 && this.item1Title) {
            this.focusRow(1, this.item1Title, this.item1Subtitle, this.item1Tone, this.item1Badge)
          }
        }
        .width('100%')
        .layoutWeight(1)
      } else {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph(this.heroTone === 'ready'
              ? $r('sys.symbol.checkmark_circle_fill')
              : $r('sys.symbol.dot_grid_2x2'))
              .fontSize(20)
              .fontColor([this.heroTone === 'ready' ? $r('app.color.orca_done') : $r('app.color.orca_blue')])
          }
          .width(40)
          .height(40)
          .borderRadius(12)
          .backgroundColor(this.toneSurfaceBg(this.heroTone === 'ready' ? 'running' : this.heroTone))

          Column({ space: 3 }) {
            Text(this.emptyTitle || this.heroLabel || this.title)
              .fontSize(WIDGET_EMPTY_TITLE_FP)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.emptySubtitle || this.statusText)
              .fontSize(WIDGET_BODY_FP)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.openActionLabel) {
            Text(this.openActionLabel)
              .fontSize(WIDGET_BODY_FP)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_button_primary_fg'))
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(14)
              .backgroundColor($r('app.color.orca_blue'))
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .borderRadius(12)
        .backgroundColor($r('app.color.orca_translucent_fill'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .padding(14)
    .backgroundColor(Color.Transparent)
    .onClick(() => {
      if (this.itemCount > 0 && this.item0Title) {
        this.openFocusItem(0);
      } else {
        this.openTab(this.openActionTab || 'feed');
      }
    })
  }

  build() {
    if (this.isCompact()) {
      this.buildCompactCard();
    } else {
      this.buildWideCard();
    }
  }
}
