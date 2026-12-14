import { t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';

export interface ComposerQuote {
  text: string;
  sourceLabel: string;
  rowId?: string;
}

const QUOTE_MENU_ID: TextMenuItemId = TextMenuItemId.of('orca_quote_reply');

export function normalizeQuotedText(raw: string, maxChars: number = 1200): string {
  const collapsed = raw.replace(/\r\n?/g, '\n').trim().replace(/\n{3,}/g, '\n\n');
  if (collapsed.length <= maxChars) {
    return collapsed;
  }
  return `${collapsed.slice(0, Math.max(1, maxChars - 1)).trimEnd()}…`;
}

export function formatQuotedPrompt(quote: ComposerQuote, followUp: string): string {
  const normalized = normalizeQuotedText(quote.text);
  const body = followUp.trim();
  if (!normalized) {
    return body;
  }
  const quoteLines = normalized
    .split('\n')
    .map((line: string) => (line.length > 0 ? `> ${line}` : '>'))
    .join('\n');
  if (!body) {
    return quoteLines;
  }
  return `${quoteLines}\n\n${body}`;
}

export function createQuoteEditMenuOptions(
  plainText: string,
  enabled: boolean,
  onQuote: (selected: string) => void
): EditMenuOptions {
  return {
    onCreateMenu: (menuItems: Array<TextMenuItem>): Array<TextMenuItem> => {
      if (!enabled || plainText.trim().length === 0) {
        return menuItems;
      }
      const quoteItem: TextMenuItem = {
        content: t('session.markdown.quoteReply'),
        id: QUOTE_MENU_ID
      };
      return [quoteItem].concat(menuItems);
    },
    onMenuItemClick: (menuItem: TextMenuItem, range: TextRange): boolean => {
      if (!enabled || !menuItem.id.equals(QUOTE_MENU_ID)) {
        return false;
      }
      const start = Math.max(0, range.start ?? 0);
      const end = Math.min(plainText.length, range.end ?? plainText.length);
      const selected = (end > start ? plainText.slice(start, end) : plainText).trim();
      systemKits.haptics.impact('selection');
      if (selected.length > 0) {
        onQuote(selected);
      }
      return true;
    }
  };
}
