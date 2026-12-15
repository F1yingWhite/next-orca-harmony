interface LiveViewCardSessionRow {
  t: string;
  s: string;
  p: string;
  a: string;
  h: string;
}

@Entry({ useSharedStorage: true })
@Component
struct LiveViewCardPage {
  @LocalStorageProp('ohos.extra.param.key.colorMode') private colorMode: string = 'light';
  @LocalStorageProp('ohos.extra.param.key.fontColor') private systemFontColor: string = '';
  @LocalStorageProp('ohos.extra.param.key.contentWidth') private contentWidthRaw: string = '';

  @LocalStorageProp('phase') private phase: string = 'running';
  @LocalStorageProp('phaseLabel') private phaseLabel: string = 'Running';
  @LocalStorageProp('agentName') private agentName: string = 'PodPilot';
  @LocalStorageProp('hostName') private hostName: string = '';
  @LocalStorageProp('showProgress') private showProgress: string = '0';
  @LocalStorageProp('progress') private progressRaw: string = '';
  @LocalStorageProp('accentColor') private accentColor: string = '#FF225BE3';
  @LocalStorageProp('sessionsJson') private sessionsJson: string = '';
  @LocalStorageProp('totalCount') private totalCountRaw: string = '0';
  @LocalStorageProp('overflowCount') private overflowCountRaw: string = '0';

  @State private sharedColorMode: string = '';
  @State private sharedFontColor: string = '';
  @State private sharedContentWidth: string = '';
  @State private sharedSessionsJson: string = '';
  @State private sharedTotalCount: string = '';
  @State private sharedOverflowCount: string = '';
  @State private availableHeightVp: number = 0;

  aboutToAppear(): void {
    try {
      const storage = this.getUIContext().getSharedLocalStorage();
      if (!storage) {
        return;
      }
      const modeVal = storage.get<string>('ohos.extra.param.key.colorMode');
      if (modeVal && modeVal.trim().length > 0) {
        this.sharedColorMode = modeVal;
      }
      const fontVal = storage.get<string>('ohos.extra.param.key.fontColor');
      if (fontVal && fontVal.trim().length > 0) {
        this.sharedFontColor = fontVal;
      }
      const widthVal = storage.get<string>('ohos.extra.param.key.contentWidth');
      if (widthVal && widthVal.trim().length > 0) {
        this.sharedContentWidth = widthVal;
      }
      const sessionsVal = storage.get<string>('sessionsJson');
      if (sessionsVal && sessionsVal.trim().length > 0) {
        this.sharedSessionsJson = sessionsVal;
      }
      const totalVal = storage.get<string>('totalCount');
      if (totalVal && totalVal.trim().length > 0) {
        this.sharedTotalCount = totalVal;
      }
      const overflowVal = storage.get<string>('overflowCount');
      if (overflowVal && overflowVal.trim().length > 0) {
        this.sharedOverflowCount = overflowVal;
      }
    } catch {
      // Fallback to @LocalStorageProp defaults when shared storage is unavailable
    }
  }

  private effectiveColorMode(): string {
    const shared = (this.sharedColorMode || '').trim();
    if (shared.length > 0) {
      return shared.toLowerCase();
    }
    return (this.colorMode || '').trim().toLowerCase();
  }

  private effectiveFontColor(): string {
    const shared = (this.sharedFontColor || '').trim();
    if (shared.length > 0) {
      return shared;
    }
    return (this.systemFontColor || '').trim();
  }

  private effectiveContentWidth(): string {
    const shared = (this.sharedContentWidth || '').trim();
    if (shared.length > 0) {
      return shared;
    }
    return (this.contentWidthRaw || '').trim();
  }

  private isValidHexColor(raw: string): boolean {
    return /^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$/.test(raw);
  }

  private rgbLuminance(raw: string): number {
    if (!this.isValidHexColor(raw)) {
      return -1;
    }
    const hex = raw.length === 9 ? raw.slice(3) : raw.slice(1);
    const r = Number.parseInt(hex.slice(0, 2), 16);
    const g = Number.parseInt(hex.slice(2, 4), 16);
    const b = Number.parseInt(hex.slice(4, 6), 16);
    if (isNaN(r) || isNaN(g) || isNaN(b)) {
      return -1;
    }
    return 0.299 * r + 0.587 * g + 0.114 * b;
  }

  private isDark(): boolean {
    const mode = this.effectiveColorMode();
    if (mode === 'dark' || mode === '0' || mode === 'color_mode_dark') {
      return true;
    }
    const lum = this.rgbLuminance(this.effectiveFontColor());
    if (lum >= 140) {
      return true;
    }
    if (lum >= 0 && lum <= 100) {
      return false;
    }
    return false;
  }

  private resolvedPrimaryColor(): string {
    const dark = this.isDark();
    const sysColor = this.effectiveFontColor();
    const lum = this.rgbLuminance(sysColor);
    if (lum >= 0 && ((dark && lum >= 140) || (!dark && lum <= 110))) {
      return sysColor;
    }
    return dark ? '#FFFFFFFF' : '#E6000000';
  }

  private resolvedMutedColor(): string {
    return this.isDark() ? '#CCFFFFFF' : '#99000000';
  }

  private resolvedTrackColor(): string {
    return this.isDark() ? '#33FFFFFF' : '#1F000000';
  }

  private badgeBgForPhase(phase: string): string {
    if (phase === 'approval') {
      return this.isDark() ? '#52EA580C' : '#1FEA580C';
    }
    if (phase === 'error') {
      return this.isDark() ? '#52DC2626' : '#1FE40014';
    }
    if (phase === 'completed') {
      return this.isDark() ? '#4D059669' : '#1A147638';
    }
    return this.isDark() ? '#4D2563EB' : '#1A225BE3';
  }

  private badgeBorderForPhase(phase: string): string {
    if (phase === 'approval') {
      return this.isDark() ? '#73FBBF24' : '#4DEA580C';
    }
    if (phase === 'error') {
      return this.isDark() ? '#73F87171' : '#4DE40014';
    }
    if (phase === 'completed') {
      return this.isDark() ? '#6634D399' : '#40147638';
    }
    return this.isDark() ? '#6660A5FA' : '#40225BE3';
  }

  private dotHaloForPhase(phase: string): string {
    if (phase === 'approval') {
      return this.isDark() ? '#4DFBBF24' : '#33EA580C';
    }
    if (phase === 'error') {
      return this.isDark() ? '#4DF87171' : '#33E40014';
    }
    if (phase === 'completed') {
      return this.isDark() ? '#4034D399' : '#26147638';
    }
    return this.isDark() ? '#4D60A5FA' : '#2E225BE3';
  }

  private dotColorForPhase(phase: string): string {
    if (phase === 'approval') {
      return this.isDark() ? '#FFFBBF24' : '#FFEA580C';
    }
    if (phase === 'error') {
      return this.isDark() ? '#FFF87171' : '#FFE40014';
    }
    if (phase === 'completed') {
      return this.isDark() ? '#FF34D399' : '#FF147638';
    }
    return this.isDark() ? '#FF60A5FA' : '#FF225BE3';
  }

  private badgeTextColorForPhase(phase: string): string {
    if (phase === 'approval') {
      return this.isDark() ? '#FFFEF3C7' : '#FFC2410C';
    }
    if (phase === 'error') {
      return this.isDark() ? '#FFFEE2E2' : '#FFB91C1C';
    }
    if (phase === 'completed') {
      return this.isDark() ? '#FFD1FAE5' : '#FF15803D';
    }
    return this.isDark() ? '#FFDBEAFE' : '#FF1D4ED8';
  }

  private resolvedBarColor(): string {
    if (this.phase === 'approval' || this.phase === 'error' || this.phase === 'completed' || this.phase === 'running') {
      return this.dotColorForPhase(this.phase);
    }
    const raw = (this.accentColor || '').trim();
    if (this.isValidHexColor(raw)) {
      return raw;
    }
    return this.dotColorForPhase('running');
  }

  private hasExplicitProgress(): boolean {
    if (this.showProgress !== '1') {
      return false;
    }
    const parsed = Number.parseInt(this.progressRaw, 10);
    return !isNaN(parsed) && isFinite(parsed);
  }

  private resolvedProgress(): number {
    const parsed = Number.parseInt(this.progressRaw, 10);
    if (!isNaN(parsed) && isFinite(parsed)) {
      return Math.max(0, Math.min(100, parsed));
    }
    return 35;
  }

  private isCompactWidth(): boolean {
    const parsed = Number.parseFloat(this.effectiveContentWidth());
    return !isNaN(parsed) && parsed > 0 && parsed < 240;
  }

  private isWideCard(): boolean {
    const parsed = Number.parseFloat(this.effectiveContentWidth());
    return !isNaN(parsed) && parsed >= 260;
  }

  private rowMetaText(row: LiveViewCardSessionRow): string {
    const parts: string[] = [];
    if (row.a && row.a !== row.t) {
      parts.push(row.a);
    }
    if (row.h && row.h !== row.a) {
      parts.push(row.h);
    }
    return parts.join(' · ');
  }

  private shouldShowHostName(): boolean {
    return (this.hostName || '').trim().length > 0 && !this.isCompactWidth();
  }

  private parsedOverflowCount(): number {
    const raw = (this.sharedOverflowCount || this.overflowCountRaw || '0').trim();
    const parsed = Number.parseInt(raw, 10);
    return !isNaN(parsed) && parsed > 0 ? parsed : 0;
  }

  private parsedTotalCount(): number {
    const raw = (this.sharedTotalCount || this.totalCountRaw || '0').trim();
    const parsed = Number.parseInt(raw, 10);
    return !isNaN(parsed) && parsed > 0 ? parsed : 0;
  }

  private maxVisibleRows(): number {
    return this.availableHeightVp >= 72 ? 3 : 2;
  }

  private decodedSessionRows(): LiveViewCardSessionRow[] {
    const raw = (this.sharedSessionsJson || this.sessionsJson || '').trim();
    if (!raw) {
      return [];
    }
    try {
      const decoded = JSON.parse(raw) as Object[];
      if (!Array.isArray(decoded)) {
        return [];
      }
      const rows: LiveViewCardSessionRow[] = [];
      for (let i = 0; i < decoded.length && rows.length < 3; i++) {
        const entry = decoded[i] as Record<string, Object>;
        if (!entry || typeof entry !== 'object') {
          continue;
        }
        const title = typeof entry['t'] === 'string' ? (entry['t'] as string).trim() : '';
        const status = typeof entry['s'] === 'string' ? (entry['s'] as string).trim() : '';
        const phase = typeof entry['p'] === 'string' ? (entry['p'] as string).trim() : 'running';
        const agent = typeof entry['a'] === 'string' ? (entry['a'] as string).trim() : '';
        const host = typeof entry['h'] === 'string' ? (entry['h'] as string).trim() : '';
        if (!title && !agent) {
          continue;
        }
        rows.push({
          t: title || agent,
          s: status || this.phaseLabel,
          p: phase,
          a: agent,
          h: host
        });
      }
      return rows;
    } catch {
      return [];
    }
  }

  private parsedSessionRows(): LiveViewCardSessionRow[] {
    return this.decodedSessionRows().slice(0, this.maxVisibleRows());
  }

  private effectiveOverflowCount(): number {
    const visibleLen = this.parsedSessionRows().length;
    const total = this.parsedTotalCount();
    if (total > 0) {
      return Math.max(0, total - visibleLen);
    }
    const decodedLen = this.decodedSessionRows().length;
    const fallbackTotal = decodedLen + this.parsedOverflowCount();
    return Math.max(0, fallbackTotal - visibleLen);
  }

  private shouldShowInlineOverflow(idx: number): boolean {
    return idx === this.parsedSessionRows().length - 1 && this.effectiveOverflowCount() > 0;
  }

  build() {
    if (this.parsedSessionRows().length > 1) {
      Column({ space: 3 }) {
        ForEach(
          this.parsedSessionRows(),
          (row: LiveViewCardSessionRow, idx: number) => {
            Row({ space: 6 }) {
              Stack({ alignContent: Alignment.Center }) {
                if (row.p === 'approval' || row.p === 'running') {
                  Row()
                    .width(10)
                    .height(10)
                    .borderRadius(999)
                    .backgroundColor(this.dotHaloForPhase(row.p))
                }
                Row()
                  .width(6)
                  .height(6)
                  .borderRadius(999)
                  .backgroundColor(this.dotColorForPhase(row.p))
              }
              .width(10)
              .height(10)
              .flexShrink(0)

              Text(row.t)
                .fontSize(12)
                .fontWeight(row.p === 'approval' ? FontWeight.Bold : FontWeight.Medium)
                .maxFontScale(1.15)
                .fontColor(this.resolvedPrimaryColor())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .constraintSize({ minWidth: 0 })

              if (this.isWideCard() && this.rowMetaText(row).length > 0) {
                Text(this.rowMetaText(row))
                  .fontSize(10)
                  .maxFontScale(1.15)
                  .fontColor(this.resolvedMutedColor())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: '28%' })
                  .flexShrink(1)
              }

              Text(row.s)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .maxFontScale(1.15)
                .fontColor(this.badgeTextColorForPhase(row.p))
                .backgroundColor(this.badgeBgForPhase(row.p))
                .border({ width: 0.5, color: this.badgeBorderForPhase(row.p) })
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(999)
                .maxLines(1)
                .flexShrink(0)

              if (this.shouldShowInlineOverflow(idx)) {
                Text(`+${this.effectiveOverflowCount()}`)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontFeature('"tnum" 1')
                  .maxFontScale(1.15)
                  .fontColor(this.resolvedMutedColor())
                  .backgroundColor(this.resolvedTrackColor())
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .borderRadius(999)
                  .maxLines(1)
                  .flexShrink(0)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .backgroundColor(
              row.p === 'approval'
                ? (this.isDark() ? '#29EA580C' : '#14EA580C')
                : Color.Transparent
            )
            .border(
              row.p === 'approval'
                ? { width: 0.75, color: this.badgeBorderForPhase('approval') }
                : { width: 0 }
            )
            .borderRadius(row.p === 'approval' ? 9 : 0)
            .padding(
              row.p === 'approval'
                ? { left: 6, right: 6, top: 2.5, bottom: 2.5 }
                : { left: 2, right: 2, top: 1, bottom: 1 }
            )
          },
          (row: LiveViewCardSessionRow, idx: number) => `${idx}:${row.t}:${row.p}:${row.s}:${row.a}:${row.h}:${this.shouldShowInlineOverflow(idx) ? this.effectiveOverflowCount() : 0}`
        )
      }
      .width('100%')
      .padding({ top: 1, bottom: 1 })
      .alignItems(HorizontalAlign.Start)
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        if (typeof newArea.height === 'number' && isFinite(newArea.height) && newArea.height > 0) {
          if (Math.abs(this.availableHeightVp - newArea.height) >= 1) {
            this.availableHeightVp = newArea.height;
          }
        }
      })
    } else {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Row({ space: 5 }) {
            Stack({ alignContent: Alignment.Center }) {
              if (this.phase === 'approval' || this.phase === 'running') {
                Row()
                  .width(10)
                  .height(10)
                  .borderRadius(999)
                  .backgroundColor(this.dotHaloForPhase(this.phase))
              }
              Row()
                .width(6)
                .height(6)
                .borderRadius(999)
                .backgroundColor(this.dotColorForPhase(this.phase))
            }
            .width(10)
            .height(10)
            .flexShrink(0)

            Text(this.phaseLabel)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .maxFontScale(1.15)
              .fontColor(this.badgeTextColorForPhase(this.phase))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ minWidth: 0 })
          }
          .backgroundColor(this.badgeBgForPhase(this.phase))
          .border({ width: 0.5, color: this.badgeBorderForPhase(this.phase) })
          .padding({ left: 7, right: 9, top: 3, bottom: 3 })
          .borderRadius(999)
          .alignItems(VerticalAlign.Center)
          .flexShrink(0)
          .constraintSize({ maxWidth: '44%' })

          Text(this.agentName || 'PodPilot')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .maxFontScale(1.15)
            .fontColor(this.resolvedPrimaryColor())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })

          if (this.shouldShowHostName()) {
            Text(this.hostName.trim())
              .fontSize(12)
              .maxFontScale(1.15)
              .fontColor(this.resolvedMutedColor())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '34%' })
              .flexShrink(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.hasExplicitProgress()) {
          Row({ space: 8 }) {
            Progress({ value: this.resolvedProgress(), total: 100, type: ProgressType.Linear })
              .color(this.resolvedBarColor())
              .backgroundColor(this.resolvedTrackColor())
              .height(5)
              .style({ strokeWidth: 4, enableSmoothEffect: true })
              .layoutWeight(1)

            Text(`${this.resolvedProgress()}%`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontFeature('"tnum" 1')
              .maxFontScale(1.15)
              .fontColor(this.resolvedMutedColor())
              .maxLines(1)
              .flexShrink(0)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .padding({ top: 2, bottom: 2 })
      .alignItems(HorizontalAlign.Start)
    }
  }
}
