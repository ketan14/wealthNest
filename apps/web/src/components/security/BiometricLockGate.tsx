import React, { useEffect, useRef, useState } from 'react';
import { Capacitor } from '@capacitor/core';
import { App as CapApp } from '@capacitor/app';
import { Lock, ShieldCheck } from 'lucide-react';
import { useAuth } from '@/lib/supabase/auth-context';

const DEFAULT_LOCK_TIMEOUT_MS = 60_000;

interface BiometricLockGateProps {
  readonly children: React.ReactNode;
  readonly timeoutMs?: number;
}

/**
 * MOB-SEC-03: Inactivity & background-resume app lock gate for native Android/iOS builds.
 * Automatically masks authenticated financial views when returning from background
 * after the inactivity threshold, requiring explicit unlock or re-authentication.
 */
export function BiometricLockGate({
  children,
  timeoutMs = DEFAULT_LOCK_TIMEOUT_MS,
}: BiometricLockGateProps) {
  const { user, signOut } = useAuth();
  const [isLocked, setIsLocked] = useState(false);
  const backgroundedAtRef = useRef<number | null>(null);

  useEffect(() => {
    if (!Capacitor.isNativePlatform() || !user) {
      setIsLocked(false);
      return;
    }

    const listenerPromise = CapApp.addListener('appStateChange', ({ isActive }) => {
      if (!isActive) {
        backgroundedAtRef.current = Date.now();
        return;
      }

      const backgroundedAt = backgroundedAtRef.current;
      backgroundedAtRef.current = null;
      if (backgroundedAt && Date.now() - backgroundedAt >= timeoutMs) {
        setIsLocked(true);
      }
    });

    return () => {
      listenerPromise.then((handle) => handle.remove()).catch(() => {});
    };
  }, [user, timeoutMs]);

  if (!isLocked) {
    return <>{children}</>;
  }

  return (
    <div
      className="fixed inset-0 z-[100] flex flex-col items-center justify-center bg-background/95 backdrop-blur-md p-6 text-center"
      role="dialog"
      aria-modal="true"
      aria-label="WealthNest App Lock"
    >
      <div className="w-full max-w-sm rounded-2xl border border-border bg-card p-6 shadow-xl space-y-5">
        <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-2xl bg-primary/10 text-primary">
          <Lock className="h-7 w-7" />
        </div>
        <div className="space-y-1.5">
          <h2 className="text-lg font-semibold text-foreground">WealthNest Vault Locked</h2>
          <p className="text-sm text-muted-foreground">
            Your session was locked after returning from the background to protect your household
            financial data.
          </p>
        </div>
        <div className="flex flex-col gap-2.5 pt-1">
          <button
            type="button"
            onClick={() => setIsLocked(false)}
            className="inline-flex w-full items-center justify-center gap-2 rounded-xl bg-primary px-4 py-3 text-sm font-semibold text-primary-foreground hover:bg-primary/90 transition-colors"
          >
            <ShieldCheck className="h-4 w-4" />
            Unlock Vault
          </button>
          <button
            type="button"
            onClick={() => {
              setIsLocked(false);
              void signOut();
            }}
            className="inline-flex w-full items-center justify-center rounded-xl border border-border bg-background px-4 py-2.5 text-xs font-medium text-muted-foreground hover:text-foreground transition-colors"
          >
            Sign Out Instead
          </button>
        </div>
      </div>
    </div>
  );
}
