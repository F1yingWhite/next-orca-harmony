import { ChatRow } from '../../application/chat-transcript';
import { t } from '../../i18n/harmony-i18n';
import { NormalizedChatTask, NormalizedChatTaskList } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { SPRING_SMOOTH } from '../../ui/OrcaMotion';
import { OrcaActivityGlyph } from '../../ui/OrcaStatusIndicator';
import { OrcaIconSize, OrcaRadius, OrcaSpacing } from '../../ui/OrcaTheme';

const MAX_REMEMBERED_SESSIONS = 64;
const openStateByConversation: Map<string, boolean> = new Map();

function getRememberedDockedOpen(key: string): boolean {
  if (!key) {
    return false;
  }
  return openStateByConversation.get(key) ?? false;
}

function setRememberedDockedOpen(key: string, open: boolean): void {
  if (!key) {
    return;
  }
  openStateByConversation.delete(key);
  openStateByConversation.set(key, open);
  if (openStateByConversation.size > MAX_REMEMBERED_SESSIONS) {
    const oldest = openStateByConversation.keys().next().value as string | undefined;
    if (oldest !== undefined) {
      openStateByConversation.delete(oldest);
    }
  }
}

function isTaskListFinished(list: NormalizedChatTaskList): boolean {
  for (let i = 0; i < list.tasks.length; i++) {
    const status = list.tasks[i].status;
    if (status === 'pending' || status === 'in_progress') {
      return false;
    }
  }
  return true;
}

/**
 * Resolves the latest task list (TodoWrite / update_plan / update_steps) to dock above the composer.
 * Keeps active checklists across turns and drops finished checklists once a newer user turn opens.
 */
export function resolveDockedChatTaskList(rows: readonly ChatRow[]): NormalizedChatTaskList | null {
  let afterLaterTurn = false;
  for (let i = rows.length - 1; i >= 0; i--) {
    const row = rows[i];
    if (row.role === 'user' && !row.pending && !row.deliveryFailed) {
      afterLaterTurn = true;
      continue;
    }
    const tools = row.tools;
    if (!tools || tools.length === 0) {
      continue;
    }
    for (let tIdx = tools.length - 1; tIdx >= 0; tIdx--) {
      const tool = tools[tIdx];
      if (tool.state === 'failed' || tool.isError) {
        continue;
      }
      const list = tool.taskList;
      if (!list) {
        continue;
      }
      if (tool.state === 'running' && list.tasks.length === 0) {
        continue;
      }
      if (list.tasks.length === 0) {
        return null;
      }
      if (afterLaterTurn && isTaskListFinished(list)) {
        return null;
      }
      return list;
    }
  }
  return null;
}

const EMPTY_TASK_LIST: NormalizedChatTaskList = {
  tasks: [],
  completedCount: 0
};

@ComponentV2
export struct DockedChatTaskListView {
  @Param taskList: NormalizedChatTaskList = EMPTY_TASK_LIST;
  @Param conversationKey: string = '';
  @Param maskText: (raw: string) => string = (raw: string) => raw;

  @Local private expanded: boolean = false;
  private trackedKey: string = '';

  aboutToAppear(): void {
    this.trackedKey = this.conversationKey;
    this.expanded = getRememberedDockedOpen(this.conversationKey);
  }

  @Monitor('conversationKey')
  onConversationKeyChanged(): void {
    if (this.conversationKey !== this.trackedKey) {
      this.trackedKey = this.conversationKey;
      this.expanded = getRememberedDockedOpen(this.conversationKey);
    }
  }

  private activeTask(): NormalizedChatTask | null {
    for (let i = 0; i < this.taskList.tasks.length; i++) {
      if (this.taskList.tasks[i].status === 'in_progress') {
        return this.taskList.tasks[i];
      }
    }
    return null;
  }

  private isAllDone(): boolean {
    return this.taskList.tasks.length > 0 && this.taskList.completedCount === this.taskList.tasks.length;
  }

  private leadTitle(): string {
    const active = this.activeTask();
    if (!this.expanded && active) {
      return this.maskText(active.label);
    }
    return t('session.screen.taskListEmpty').includes('任务') ? '任务清单' : 'Tasks';
  }

  private toggleExpanded(): void {
    systemKits.haptics.impact('light');
    const next = !this.expanded;
    setRememberedDockedOpen(this.conversationKey, next);
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.expanded = next;
      });
    } catch {
      this.expanded = next;
    }
  }

  build() {
    if (this.taskList.tasks.length > 0) {
      Column({ space: 0 }) {
        Row({ space: OrcaSpacing.SM }) {
          if (this.activeTask() !== null) {
            OrcaActivityGlyph({ state: 'working', glyphSize: 13 })
          } else {
            SymbolGlyph($r('sys.symbol.list_checkmask'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([this.isAllDone() ? $r('app.color.orca_green') : $r('app.color.orca_blue')])
          }

          Text(this.leadTitle())
            .layoutWeight(1)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`${this.taskList.completedCount}/${this.taskList.tasks.length}`)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .fontFeature('"tnum" on')

          SymbolGlyph(
            $r(this.expanded ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_up')
          )
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .constraintSize({ minHeight: 36 })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => this.toggleExpanded())

        if (this.expanded) {
          Divider()
            .color($r('app.color.orca_border'))
            .strokeWidth(0.5)
            .margin({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })

          Scroll() {
            Column({ space: OrcaSpacing.XSM }) {
              ForEach(this.taskList.tasks, (task: NormalizedChatTask, idx: number) => {
                Row({ space: OrcaSpacing.SM }) {
                  if (task.status === 'in_progress') {
                    OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
                  } else if (task.status === 'completed') {
                    SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_green')])
                  } else if (task.status === 'failed') {
                    SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_destructive')])
                  } else if (task.status === 'skipped') {
                    SymbolGlyph($r('sys.symbol.minus_circle'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_muted')])
                  } else {
                    SymbolGlyph($r('sys.symbol.circle'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_muted')])
                  }

                  Text(this.maskText(task.label))
                    .layoutWeight(1)
                    .fontSize($r('app.float.orca_footnote_size'))
                    .lineHeight($r('app.float.orca_footnote_line'))
                    .fontWeight(task.status === 'in_progress' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(
                      task.status === 'failed'
                        ? $r('app.color.orca_destructive')
                        : (task.status === 'completed' || task.status === 'skipped'
                          ? $r('app.color.orca_muted')
                          : $r('app.color.orca_foreground'))
                    )
                    .decoration(
                      task.status === 'completed'
                        ? { type: TextDecorationType.LineThrough, color: $r('app.color.orca_muted') }
                        : { type: TextDecorationType.None }
                    )

                  if (task.status === 'skipped') {
                    Text(t('session.screen.skipped'))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                  } else if (task.status === 'failed') {
                    Text(t('session.screen.taskFailed'))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_destructive'))
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (task: NormalizedChatTask, idx: number) => `dock-task:${idx}:${task.status}:${task.label}`)

              if (this.taskList.explanation) {
                Text(this.maskText(this.taskList.explanation))
                  .width('100%')
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_muted'))
                  .padding({ top: OrcaSpacing.XXS })
              }
            }
            .width('100%')
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
            .alignItems(HorizontalAlign.Start)
          }
          .constraintSize({ maxHeight: 180 })
          .scrollBar(BarState.Auto)
          .width('100%')
        }
      }
      .width('100%')
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .clip(true)
    }
  }
}
