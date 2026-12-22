import { describe, it, expect } from 'vitest';
import { isNewerVersion } from '../lib/capacitor/app-update-checker';

describe('Enterprise APK Update Checker', () => {
  it('correctly compares semantic versions', () => {
    expect(isNewerVersion('1.0.1', '1.0.0')).toBe(true);
    expect(isNewerVersion('1.2.0', '1.1.9')).toBe(true);
    expect(isNewerVersion('2.0.0', '1.9.9')).toBe(true);
    expect(isNewerVersion('v1.1.0', '1.0.0')).toBe(true);
    expect(isNewerVersion('1.0.0', '1.0.0')).toBe(false);
    expect(isNewerVersion('1.2.0', '1.10.0')).toBe(false);
  });
});
