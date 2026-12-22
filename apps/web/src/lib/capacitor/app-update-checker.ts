import { Capacitor } from '@capacitor/core';
import { App as CapApp } from '@capacitor/app';

export interface EnterpriseVersionManifest {
  readonly version: string;
  readonly minSupportedVersion?: string;
  readonly apkDownloadUrl: string;
  readonly releaseNotes?: string;
}

export interface UpdateCheckResult {
  readonly hasUpdate: boolean;
  readonly isMandatory: boolean;
  readonly currentVersion: string;
  readonly latestVersion: string;
  readonly downloadUrl: string;
  readonly releaseNotes?: string;
}

/**
 * Compares two dot-separated semantic versions (e.g. "1.2.0" vs "1.1.9").
 * Returns true if `candidate` is strictly newer than `current`.
 */
export function isNewerVersion(candidate: string, current: string): boolean {
  const parse = (v: string) =>
    v
      .replace(/^v/i, '')
      .split('-')[0]!
      .split('.')
      .map((n) => parseInt(n, 10) || 0);

  const a = parse(candidate);
  const b = parse(current);
  const len = Math.max(a.length, b.length, 3);

  for (let i = 0; i < len; i++) {
    const av = a[i] ?? 0;
    const bv = b[i] ?? 0;
    if (av > bv) return true;
    if (av < bv) return false;
  }
  return false;
}

const DEFAULT_MANIFEST_URL =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_UPDATE_MANIFEST_URL?.trim()) ||
  'https://wealthnest.vaghela-ketan.workers.dev/version.json';

/**
 * Checks whether a newer enterprise Android APK is available.
 * No-ops on standard web browsers.
 */
export async function checkForEnterpriseApkUpdate(
  manifestUrl: string = DEFAULT_MANIFEST_URL
): Promise<UpdateCheckResult | null> {
  if (!Capacitor.isNativePlatform() || Capacitor.getPlatform() !== 'android') {
    return null;
  }

  try {
    const [appInfo, response] = await Promise.all([
      CapApp.getInfo(),
      fetch(manifestUrl, { cache: 'no-store' }),
    ]);

    if (!response.ok) return null;
    const manifest = (await response.json()) as EnterpriseVersionManifest;
    if (!manifest?.version || !manifest?.apkDownloadUrl) return null;

    const currentVersion = appInfo.version || '1.0.0';
    const hasUpdate = isNewerVersion(manifest.version, currentVersion);
    const isMandatory = Boolean(
      manifest.minSupportedVersion && isNewerVersion(manifest.minSupportedVersion, currentVersion)
    );

    return {
      hasUpdate,
      isMandatory,
      currentVersion,
      latestVersion: manifest.version,
      downloadUrl: manifest.apkDownloadUrl,
      releaseNotes: manifest.releaseNotes,
    };
  } catch {
    return null;
  }
}
