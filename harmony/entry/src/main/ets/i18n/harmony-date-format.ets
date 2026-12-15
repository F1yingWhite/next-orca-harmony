import { getHarmonyIntlLocale, I18nParams, t } from './harmony-i18n';

function countParam(count: number): I18nParams {
  const params: I18nParams = {};
  params['count'] = count;
  return params;
}

const MINUTE_MS = 60_000;
const DAY_MS = 24 * 60 * 60 * 1000;

function startOfDayMs(timestampMs: number): number {
  const day = new Date(timestampMs);
  day.setHours(0, 0, 0, 0);
  return day.getTime();
}

function padTwo(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

export function formatRelativeTime(timestampMs: number, nowMs: number = Date.now()): string {
  if (!Number.isFinite(timestampMs) || timestampMs <= 0) {
    return '';
  }
  const delta = Math.max(0, nowMs - timestampMs);
  if (delta < MINUTE_MS) {
    return t('worktree.agentRowDisplay.justNow');
  }
  const minutes = Math.floor(delta / MINUTE_MS);
  if (minutes < 60) {
    return t('worktree.agentRowDisplay.minutes_one', countParam(minutes));
  }
  const hours = Math.floor(minutes / 60);
  if (hours < 24) {
    return t('worktree.agentRowDisplay.hours_one', countParam(hours));
  }
  const days = Math.floor(hours / 24);
  if (days < 7) {
    return t('worktree.agentRowDisplay.days_one', countParam(days));
  }
  return formatShortDateTime(timestampMs, nowMs);
}

export function formatShortDateTime(timestampMs: number, nowMs: number = Date.now()): string {
  if (!Number.isFinite(timestampMs) || timestampMs <= 0) {
    return '';
  }
  const probe = new Date(timestampMs);
  if (Number.isNaN(probe.getTime())) {
    return '';
  }
  const intlLocale = getHarmonyIntlLocale();
  const daysAgo = Math.round((startOfDayMs(nowMs) - startOfDayMs(timestampMs)) / DAY_MS);
  try {
    if (daysAgo === 0) {
      return new Intl.DateTimeFormat(intlLocale, {
        hour: 'numeric',
        minute: '2-digit'
      }).format(probe);
    }
    if (daysAgo > 0 && daysAgo < 7) {
      return new Intl.DateTimeFormat(intlLocale, {
        weekday: 'short',
        hour: 'numeric',
        minute: '2-digit'
      }).format(probe);
    }
    const sameYear = probe.getFullYear() === new Date(nowMs).getFullYear();
    if (sameYear) {
      return new Intl.DateTimeFormat(intlLocale, {
        month: 'short',
        day: 'numeric'
      }).format(probe);
    }
    return new Intl.DateTimeFormat(intlLocale, {
      year: 'numeric',
      month: 'short',
      day: 'numeric'
    }).format(probe);
  } catch {
    return `${probe.getMonth() + 1}/${probe.getDate()} ${padTwo(probe.getHours())}:${padTwo(probe.getMinutes())}`;
  }
}

export function createClockFormatter(): Intl.DateTimeFormat | undefined {
  try {
    return new Intl.DateTimeFormat(getHarmonyIntlLocale(), {
      hour: '2-digit',
      minute: '2-digit',
      hour12: false
    });
  } catch {
    return undefined;
  }
}

export function formatClock(
  timestampMs: number = Date.now(),
  formatter?: Intl.DateTimeFormat
): string {
  if (!Number.isFinite(timestampMs)) {
    return '';
  }
  const date = new Date(timestampMs);
  if (Number.isNaN(date.getTime())) {
    return '';
  }
  try {
    const clock = formatter ?? createClockFormatter();
    if (clock) {
      return clock.format(date);
    }
  } catch {
    // Use the local clock when Intl cannot format the date.
  }
  return `${padTwo(date.getHours())}:${padTwo(date.getMinutes())}`;
}
