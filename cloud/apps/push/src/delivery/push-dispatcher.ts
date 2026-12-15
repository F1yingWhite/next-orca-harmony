import type { ApnsClient } from '../providers/apns/apns-client.js'
import type { PushDeviceRegistryStore } from '../devices/device-registry-store.js'
import type { FcmClient } from '../providers/fcm/fcm-client.js'
import type { HmsClient } from '../providers/hms/hms-client.js'
import { fingerprintLogPrefix } from '../host-auth/host-fingerprint.js'
import type { PushDelivery } from './push-delivery-message.js'
import type { PushProviderOutcome } from '../providers/push-provider-outcome.js'

export type PushDispatcherOptions = {
  devices: PushDeviceRegistryStore
  apns?: ApnsClient
  fcm?: FcmClient
  hms?: HmsClient
  onOutcome?: (outcome: PushProviderOutcome['status']) => void
}

// Retires the registration when the provider says the token is gone.
export class PushDispatcher {
  constructor(private readonly options: PushDispatcherOptions) {}

  async sendOnce(delivery: PushDelivery): Promise<PushProviderOutcome> {
    const device = await this.options.devices.findById(delivery.registrationId)
    if (!device || device.dead) return { status: 'dead', reason: 'registration_unavailable' }
    // Android and HarmonyOS launchers count notifications themselves; only iOS has an icon badge push.
    if (delivery.orca.kind === 'badge' && device.platform !== 'ios') {
      return { status: 'sent' }
    }
    if (delivery.orca.kind === 'live-view' && device.platform !== 'harmony') {
      return { status: 'sent' }
    }
    let outcome: PushProviderOutcome
    if (device.platform === 'ios') {
      outcome = this.options.apns
        ? await this.options.apns.send(delivery, {
            token: device.token,
            apnsEnvironment: device.apnsEnvironment ?? 'production'
          })
        : { status: 'error', reason: 'apns_not_configured' }
    } else if (device.platform === 'harmony') {
      outcome = this.options.hms
        ? await this.options.hms.send(delivery, { token: device.token })
        : { status: 'error', reason: 'hms_not_configured' }
    } else {
      outcome = this.options.fcm
        ? await this.options.fcm.send(delivery, { token: device.token })
        : { status: 'error', reason: 'fcm_not_configured' }
    }
    this.options.onOutcome?.(outcome.status)
    if (outcome.status === 'dead') {
      await this.options.devices.markDead(device)
    }
    if (outcome.status !== 'sent') {
      console.warn(
        JSON.stringify({
          event: 'orca_push_delivery_failed',
          platform: device.platform,
          status: outcome.status,
          reason: outcome.reason,
          host: fingerprintLogPrefix(delivery.hostFingerprint)
        })
      )
    }
    return outcome
  }
}
