import { bundleManager } from '@kit.AbilityKit';
import BuildProfile from 'BuildProfile';
import { BUILD_VERSION_CODE, BUILD_VERSION_NAME } from './build-version.generated';

function readSelfBundleInfo(): bundleManager.BundleInfo | undefined {
  try {
    return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
  } catch {
    return undefined;
  }
}

function resolveAppVersionName(): string {
  const versionName = readSelfBundleInfo()?.versionName?.trim();
  return versionName && versionName.length > 0 ? versionName : BUILD_VERSION_NAME;
}

function resolveAppVersionCode(): number {
  const versionCode = readSelfBundleInfo()?.versionCode;
  return typeof versionCode === 'number' && versionCode > 0 ? versionCode : BUILD_VERSION_CODE;
}

function resolveAppBundleName(): string {
  const name = readSelfBundleInfo()?.name?.trim();
  return name && name.length > 0 ? name : BuildProfile.BUNDLE_NAME;
}

export const APP_VERSION: string = resolveAppVersionName();
export const APP_VERSION_CODE: number = resolveAppVersionCode();
export const APP_BUNDLE_NAME: string = resolveAppBundleName();
export const BUILD_MODE_NAME: string = BuildProfile.BUILD_MODE_NAME;
export const IS_DEBUG_BUILD: boolean = BuildProfile.DEBUG;
// Demo Mode is compiled in only for local debug builds and hard-disabled in release/test builds.
export const DEMO_MODE_AVAILABLE: boolean = BuildProfile.DEBUG && BuildProfile.ENABLE_DEMO_MODE;
export const ORCA_BASELINE = '7e91e1e0';
export const HARMONY_API_VERSION = 26;
export const MOBILE_PROTOCOL = 3;
