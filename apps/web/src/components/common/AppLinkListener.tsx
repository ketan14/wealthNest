import { useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { Capacitor } from '@capacitor/core';
import { App as CapApp, URLOpenListenerEvent } from '@capacitor/app';
import { supabase } from '@/lib/supabase/client';

/**
 * Handles incoming native Android App Links & Custom URL schemes.
 * When a user taps an email verification, password reset, PKCE OAuth callback,
 * or household invite link, Android routes the intent to WealthNest.
 */
export function AppLinkListener() {
  const navigate = useNavigate();

  useEffect(() => {
    if (!Capacitor.isNativePlatform()) {
      return;
    }

    const handleAppUrlOpen = async (event: URLOpenListenerEvent) => {
      try {
        const url = new URL(event.url);
        const pkceCode = url.searchParams.get('code');

        // AUTH-04: Exchange PKCE authorization code cleanly before navigating
        if (pkceCode && url.pathname.startsWith('/auth/')) {
          const { error } = await supabase.auth.exchangeCodeForSession(pkceCode);
          if (error) {
            console.error('Failed to exchange PKCE auth code:', error.message);
          }
          navigate('/', { replace: true });
          return;
        }

        // Extracts pathname + search + hash (e.g. /reset-password#access_token=... or /invite?token=...)
        const targetPath = `${url.pathname}${url.search}${url.hash}`;
        if (targetPath && targetPath !== '/') {
          navigate(targetPath, { replace: true });
        }
      } catch (err) {
        console.error('Error handling native App Link URL:', err);
      }
    };

    const listenerPromise = CapApp.addListener('appUrlOpen', handleAppUrlOpen);

    return () => {
      listenerPromise.then((handle) => handle.remove()).catch(() => {});
    };
  }, [navigate]);

  return null;
}
