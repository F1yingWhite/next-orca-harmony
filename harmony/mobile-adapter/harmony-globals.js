import cryptoFramework from '@ohos.security.cryptoFramework'
import systemDateTime from '@ohos.systemDateTime'
import util from '@ohos.util'
export { default as structuredClone } from 'lodash/cloneDeep'

export const crypto = {
  getRandomValues(target) {
    if (globalThis.crypto && typeof globalThis.crypto.getRandomValues === 'function') {
      return globalThis.crypto.getRandomValues(target)
    }
    const bytes = cryptoFramework.createRandom().generateRandomSync(target.byteLength).data
    const view = new Uint8Array(target.buffer, target.byteOffset, target.byteLength)
    view.set(bytes)
    return target
  }
}

export const navigator = { userAgent: 'HarmonyOS', platform: 'HarmonyOS' }
export class TextEncoder {
  encode(value) {
    return value ? new util.TextEncoder().encodeInto(value) : new Uint8Array(0)
  }
}

export const performance = { now: () => systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) }
export function queueMicrotask(task) {
  Promise.resolve().then(task)
}

export class TextDecoder {
  constructor(encoding = 'utf-8', options = {}) {
    this.decoder = util.TextDecoder.create(encoding, options)
  }
  decode(bytes = new Uint8Array(0), options = {}) {
    return this.decoder.decodeToString(bytes, options)
  }
}

import url from '@ohos.url'
function parseHarmonyUrl(input, base) {
  if (typeof url.URL.parseURL === 'function') {
    return base !== undefined
      ? url.URL.parseURL(String(input), typeof base === 'string' ? base : String(base))
      : url.URL.parseURL(String(input))
  }
  return base !== undefined ? new url.URL(input, base) : new url.URL(input)
}
function HarmonyURL(input, base) {
  return parseHarmonyUrl(input, base)
}
HarmonyURL.parseURL = parseHarmonyUrl
HarmonyURL.prototype = url.URL.prototype
export const URL = HarmonyURL
export const URLSearchParams = url.URLParams ?? globalThis.URLSearchParams

const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

export function btoa(input) {
  if (typeof globalThis.btoa === 'function') {
    return globalThis.btoa(input)
  }
  const str = String(input)
  let out = ''
  for (let i = 0; i < str.length; i += 3) {
    const a = str.charCodeAt(i) & 0xff
    const hasB = i + 1 < str.length
    const hasC = i + 2 < str.length
    const b = hasB ? str.charCodeAt(i + 1) & 0xff : 0
    const c = hasC ? str.charCodeAt(i + 2) & 0xff : 0
    out += B64_CHARS[a >> 2]
    out += B64_CHARS[((a & 3) << 4) | (b >> 4)]
    out += hasB ? B64_CHARS[((b & 15) << 2) | (c >> 6)] : '='
    out += hasC ? B64_CHARS[c & 63] : '='
  }
  return out
}

export function atob(input) {
  if (typeof globalThis.atob === 'function') {
    return globalThis.atob(input)
  }
  const str = String(input)
    .replace(/[\t\n\f\r ]+/g, '')
    .replace(/=+$/, '')
  let out = ''
  for (let i = 0; i < str.length; i += 4) {
    const a = B64_CHARS.indexOf(str[i])
    const b = B64_CHARS.indexOf(str[i + 1])
    const c = i + 2 < str.length ? B64_CHARS.indexOf(str[i + 2]) : -1
    const d = i + 3 < str.length ? B64_CHARS.indexOf(str[i + 3]) : -1
    if (a === -1 || b === -1) {
      continue
    }
    out += String.fromCharCode((a << 2) | (b >> 4))
    if (c >= 0) {
      out += String.fromCharCode(((b & 15) << 4) | (c >> 2))
    }
    if (d >= 0) {
      out += String.fromCharCode(((c & 3) << 6) | d)
    }
  }
  return out
}

class HarmonyAbortSignal {
  constructor() {
    this.aborted = false
    this._listeners = new Set()
  }
  addEventListener(type, listener) {
    if (type !== 'abort' || typeof listener !== 'function') {
      return
    }
    if (this.aborted) {
      listener()
      return
    }
    this._listeners.add(listener)
  }
  removeEventListener(type, listener) {
    if (type === 'abort') {
      this._listeners.delete(listener)
    }
  }
  _dispatchAbort() {
    if (this.aborted) {
      return
    }
    this.aborted = true
    const list = Array.from(this._listeners)
    this._listeners.clear()
    for (const fn of list) {
      try {
        fn()
      } catch {
        // Ignore listener error
      }
    }
  }
}

export class AbortController {
  constructor() {
    this.signal = new HarmonyAbortSignal()
  }
  abort() {
    this.signal._dispatchAbort()
  }
}
