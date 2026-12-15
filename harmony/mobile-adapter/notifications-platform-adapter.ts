export {
  mobilePushAlertContent,
  allowsMobilePushDelivery,
  mapPushAgentState,
  isAgentNeedsInputAlert
} from '../../src/shared/notifications/mobile-push-alert'
export {
  NOTIFICATION_COOLDOWN_MS,
  reserveNotificationCooldown
} from '../../src/shared/notifications/notification-burst-cooldown'
export {
  readPushNotificationIdentity,
  type PushNotificationIdentity
} from '../../mobile/src/notifications/payload-identity/push-notification-identity'
export {
  DEFAULT_NOTIFICATION_DELIVERY,
  notificationPreferencesFilter,
  type NotificationDeliveryPreferences
} from '../../mobile/src/notifications/delivery-policy/notification-delivery-preferences'
export {
  mobileFileExtensionForMime,
  mobilePickedFileFallbackName,
  isPickedImageMime
} from '../../mobile/src/platform/media-picking/mobile-picked-file-name'
export { MOBILE_PICKED_FILE_MAX_BYTES } from '../../mobile/src/platform/media-picking/media-picker-contract'
export {
  matchUiLocaleParts,
  normalizeUiLocaleTag,
  detectUiLanguage
} from '../../src/shared/i18n/ui-locale'
import { normalizeSupportedUiLocale } from '../../src/shared/i18n/ui-locale'
import { activateMobileUiLocale, translate } from '../../mobile/src/i18n/mobile-i18n'

export { getMobileUiLocale } from '../../mobile/src/i18n/mobile-i18n'
export { translate }
export {
  registerLocaleCatalog,
  setLocaleCatalogLoader,
  type LocaleCatalog,
  type LocaleCatalogLoader
} from './locale-catalog'
export function setLanguage(locale: string) {
  return activateMobileUiLocale(normalizeSupportedUiLocale(locale))
}
export {
  insertDictationText,
  splitDraftForDictation,
  type MobileDictationAnchor
} from '../../mobile/src/dictation/mobile-dictation-text-insertion'
