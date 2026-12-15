import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { i18n } from '@kit.LocalizationKit';
import {
  getMobileUiLocale,
  matchUiLocaleParts,
  normalizeUiLocaleTag,
  registerLocaleCatalog,
  setLanguage,
  setLocaleCatalogLoader
} from '../mobile/orca-mobile';
import { HARMONY_I18N_EN, HarmonyI18nKey } from './i18n-keys.generated';

export type { HarmonyI18nKey } from './i18n-keys.generated';

export type I18nParamValue = string | number | boolean;
export type I18nParams = Record<string, I18nParamValue>;

export const HARMONY_SUPPORTED_LOCALES: ReadonlyArray<string> = [
  'en',
  'zh',
  'zh-Hant',
  'ko',
  'ja',
  'es',
  'fr',
  'pt',
  'ru',
  'tr',
  'de'
];

export const HARMONY_LOCALE_AUTONYMS: Record<string, string> = {
  'en': 'English',
  'zh': '中文（简体）',
  'zh-Hant': '繁體中文（台灣）',
  'ko': '한국어',
  'ja': '日本語',
  'es': 'Español',
  'fr': 'Français',
  'pt': 'Português (Brasil)',
  'ru': 'Русский',
  'tr': 'Türkçe',
  'de': 'Deutsch'
};

export function getHarmonyLocaleNativeName(locale: string): string {
  return HARMONY_LOCALE_AUTONYMS[locale] ?? locale;
}

const PLURAL_SUFFIX_RE = /^(.*)_(zero|one|two|few|many|other)$/;
const INTERPOLATION_RE = /\{\{\s*([a-zA-Z0-9_.-]+)\s*\}\}/g;

let activeLocale: string = 'en';
let hasExplicitLocale: boolean = false;
let isApplyingPreferredLanguage: boolean = false;
let lastAppliedPreferredLanguageTag: string = '';
let boundContext: common.Context | null = null;
let mobileCatalogLoaderInstalled: boolean = false;
const catalogCache: Map<string, Map<string, string>> = new Map();
const rawCatalogCache: Map<string, Record<string, Object>> = new Map();
const pluralRulesCache: Map<string, Intl.PluralRules> = new Map();

function isSupportedLocale(locale: string): boolean {
  return HARMONY_SUPPORTED_LOCALES.includes(locale);
}

function toSystemPreferredLanguageTag(locale: string): string {
  if (locale === 'zh') {
    return 'zh-Hans';
  }
  if (locale === 'pt') {
    return 'pt-BR';
  }
  return locale;
}

function parseLocaleFromTag(rawTag: string): string {
  const normalized = normalizeUiLocaleTag(rawTag);
  if (normalized) {
    const parts = normalized.split('-');
    const matched = matchUiLocaleParts({
      language: parts[0] ?? 'en',
      script: parts.length > 1 && parts[1].length === 4 ? parts[1] : null,
      region: parts.find((part: string) => part.length === 2 && part === part.toUpperCase()) ?? null
    });
    if (matched) {
      return matched;
    }
  }
  const lower = rawTag.trim().toLowerCase().replace(/_/g, '-');
  if (lower.startsWith('zh')) {
    if (lower.includes('hant') || lower.includes('-tw') || lower.includes('-hk') || lower.includes('-mo')) {
      return 'zh-Hant';
    }
    return 'zh';
  }
  const base = lower.split('-')[0] ?? 'en';
  return isSupportedLocale(base) ? base : 'en';
}

export function resolveHarmonySystemLocale(systemTag?: string): string {
  if (systemTag && systemTag.trim().length > 0) {
    return parseLocaleFromTag(systemTag);
  }
  try {
    const raw = (i18n.System.getSystemLanguage() || '').trim();
    if (raw.length > 0) {
      return parseLocaleFromTag(raw);
    }
  } catch {
    // Fallback to English if LocalizationKit is unavailable
  }
  return 'en';
}

export function resolveHarmonyLocale(preference?: string, systemTag?: string): string {
  const trimmed = (preference ?? '').trim();
  if (!trimmed || trimmed === 'system') {
    return resolveHarmonySystemLocale(systemTag);
  }
  if (trimmed === 'zh-CN' || trimmed === 'zh-Hans' || trimmed === 'zh_CN') {
    return 'zh';
  }
  if (trimmed === 'zh_Hant' || trimmed === 'zh-TW' || trimmed === 'zh-HK' || trimmed === 'zh-MO') {
    return 'zh-Hant';
  }
  if (isSupportedLocale(trimmed)) {
    return trimmed;
  }
  return parseLocaleFromTag(trimmed);
}

function flattenCatalogObject(obj: Record<string, Object>, prefix: string, out: Map<string, string>): void {
  const keys = Object.keys(obj);
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const value = obj[key];
    const fullKey = prefix.length > 0 ? `${prefix}.${key}` : key;
    if (typeof value === 'string') {
      out.set(fullKey, value);
    } else if (typeof value === 'object' && value !== null && !Array.isArray(value)) {
      flattenCatalogObject(value as Record<string, Object>, fullKey, out);
    }
  }
}

function registerMobileLocaleCatalogSafe(locale: string, catalog: Record<string, Object>): void {
  try {
    registerLocaleCatalog(locale, catalog);
  } catch {
    // Ignore unsupported locale or adapter catalog registration failures
  }
}

function loadRawfileCatalogObjectSync(context: common.Context, locale: string): Record<string, Object> | null {
  const existing = rawCatalogCache.get(locale);
  if (existing) {
    return existing;
  }
  try {
    const bytes = context.resourceManager.getRawFileContentSync(`i18n/${locale}.json`);
    const text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    const parsed = JSON.parse(text) as Record<string, Object>;
    rawCatalogCache.set(locale, parsed);
    if (!catalogCache.has(locale)) {
      const flat = new Map<string, string>();
      flattenCatalogObject(parsed, '', flat);
      catalogCache.set(locale, flat);
    }
    registerMobileLocaleCatalogSafe(locale, parsed);
    return parsed;
  } catch {
    return null;
  }
}

function loadRawfileCatalogSync(context: common.Context, locale: string): Map<string, string> | null {
  const cached = catalogCache.get(locale);
  if (cached) {
    return cached;
  }
  const parsed = loadRawfileCatalogObjectSync(context, locale);
  if (!parsed) {
    return null;
  }
  return catalogCache.get(locale) ?? null;
}

function installMobileLocaleCatalogLoader(): void {
  if (mobileCatalogLoaderInstalled) {
    return;
  }
  mobileCatalogLoaderInstalled = true;
  try {
    setLocaleCatalogLoader((locale: string): object => {
      const cached = rawCatalogCache.get(locale);
      if (cached) {
        return cached;
      }
      if (boundContext) {
        const loaded = loadRawfileCatalogObjectSync(boundContext, locale);
        if (loaded) {
          return loaded;
        }
      }
      const emptyCatalog: Record<string, Object> = {};
      return emptyCatalog;
    });
  } catch {
    mobileCatalogLoaderInstalled = false;
  }
}

function getPluralRules(locale: string): Intl.PluralRules {
  const existing = pluralRulesCache.get(locale);
  if (existing) {
    return existing;
  }
  let created: Intl.PluralRules;
  try {
    created = new Intl.PluralRules(locale);
  } catch {
    created = new Intl.PluralRules('en');
  }
  pluralRulesCache.set(locale, created);
  return created;
}

function lookupActiveEntry(locale: string, key: string): string | undefined {
  if (locale === 'en') {
    return HARMONY_I18N_EN[key];
  }
  let catalog = catalogCache.get(locale);
  if (!catalog && boundContext) {
    catalog = loadRawfileCatalogSync(boundContext, locale) ?? undefined;
  }
  return catalog?.get(key);
}

function resolvePluralEntry(locale: string, key: string, count: number): string | undefined {
  const match = PLURAL_SUFFIX_RE.exec(key);
  const baseKey = match ? match[1] : key;
  const category = getPluralRules(locale).select(count);
  return (
    lookupActiveEntry(locale, `${baseKey}_${category}`) ??
    lookupActiveEntry(locale, `${baseKey}_other`) ??
    lookupActiveEntry(locale, baseKey) ??
    lookupActiveEntry(locale, key)
  );
}

function interpolate(template: string, params?: I18nParams): string {
  if (!params) {
    return template;
  }
  return template.replace(INTERPOLATION_RE, (fullMatch: string, name: string): string => {
    const value = params[name];
    if (value === undefined || value === null) {
      return fullMatch;
    }
    return String(value);
  });
}

export function getHarmonyLocale(): string {
  if (hasExplicitLocale) {
    return activeLocale;
  }
  try {
    const mobileLocale = getMobileUiLocale();
    if (mobileLocale && isSupportedLocale(mobileLocale)) {
      return mobileLocale;
    }
  } catch {
    // Ignore before orca-mobile initialization
  }
  return activeLocale;
}

export function getHarmonyIntlLocale(locale?: string): string {
  const target = locale ?? getHarmonyLocale();
  if (target === 'zh') {
    return 'zh-Hans';
  }
  if (target === 'zh-Hant') {
    return 'zh-Hant-TW';
  }
  if (target === 'pt') {
    return 'pt-BR';
  }
  return target;
}

export function setHarmonyLocaleSync(
  preference?: string,
  context?: common.Context,
  syncAppPreferredLanguage: boolean = true
): string {
  if (context) {
    boundContext = context;
  }
  installMobileLocaleCatalogLoader();
  const resolved = resolveHarmonyLocale(preference);
  activeLocale = resolved;
  hasExplicitLocale = true;
  if (boundContext && resolved !== 'en') {
    const parsed = loadRawfileCatalogObjectSync(boundContext, resolved);
    if (parsed) {
      registerMobileLocaleCatalogSafe(resolved, parsed);
    }
  }
  const shouldSyncPreferred = syncAppPreferredLanguage && !isApplyingPreferredLanguage;
  if (shouldSyncPreferred) {
    const isSystemPreference = !preference || preference.trim().length === 0 || preference.trim() === 'system';
    const targetTag = isSystemPreference ? 'default' : toSystemPreferredLanguageTag(resolved);
    if (targetTag !== lastAppliedPreferredLanguageTag) {
      isApplyingPreferredLanguage = true;
      try {
        if (i18n.System.getAppPreferredLanguage() !== targetTag) {
          i18n.System.setAppPreferredLanguage(targetTag);
        }
        lastAppliedPreferredLanguageTag = targetTag;
      } catch {
        // FormExtension or previewer contexts may disallow setAppPreferredLanguage
      } finally {
        isApplyingPreferredLanguage = false;
      }
    }
  }
  return resolved;
}

export async function setHarmonyLocale(
  preference?: string,
  context?: common.Context,
  syncAppPreferredLanguage: boolean = true
): Promise<string> {
  const resolved = setHarmonyLocaleSync(preference, context, syncAppPreferredLanguage);
  try {
    await Promise.resolve(setLanguage(resolved === 'en' ? 'en' : resolved));
  } catch {
    // Keep ArkTS catalog active even if adapter falls back before rebuild
  }
  return resolved;
}

export async function initHarmonyI18n(context: common.Context, preference?: string): Promise<string> {
  boundContext = context;
  installMobileLocaleCatalogLoader();
  return await setHarmonyLocale(preference ?? 'system', context);
}

export function t(key: HarmonyI18nKey, params?: I18nParams): string {
  return tDynamic(key, params, HARMONY_I18N_EN[key] ?? key);
}

export function tDynamic(key: string, params?: I18nParams, fallback?: string): string {
  const locale = getHarmonyLocale();
  const count = params ? params['count'] : undefined;
  let raw: string | undefined;

  if (typeof count === 'number' && Number.isFinite(count)) {
    if (locale !== 'en') {
      raw = resolvePluralEntry(locale, key, count);
    }
    if (raw === undefined) {
      raw = resolvePluralEntry('en', key, count);
    }
  } else {
    if (locale !== 'en') {
      raw = lookupActiveEntry(locale, key);
    }
    if (raw === undefined) {
      raw = HARMONY_I18N_EN[key];
    }
  }

  const template = raw ?? fallback ?? key;
  return interpolate(template, params);
}
