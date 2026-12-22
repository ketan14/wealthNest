import { describe, it, expect } from 'vitest';
import { isEndpointOverrideAllowed } from '../lib/config/server-config';

describe('Stage 2: Android Native Security & Endpoint Lockdown', () => {
  it('allows runtime endpoint overrides in development mode', () => {
    expect(isEndpointOverrideAllowed({ isDev: true })).toBe(true);
  });

  it('blocks runtime endpoint overrides in production builds by default (NET-03)', () => {
    expect(isEndpointOverrideAllowed({ isDev: false, allowFlag: undefined })).toBe(false);
    expect(isEndpointOverrideAllowed({ isDev: false, allowFlag: 'false' })).toBe(false);
  });

  it('allows runtime endpoint overrides in production only when VITE_ALLOW_ENDPOINT_SWITCH=true', () => {
    expect(isEndpointOverrideAllowed({ isDev: false, allowFlag: 'true' })).toBe(true);
  });
});
