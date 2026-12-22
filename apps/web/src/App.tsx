import { Suspense, lazy } from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { BrowserRouter, Routes, Route, Navigate, useLocation } from 'react-router-dom';
import { isOnboardingRequired } from '@wealthnest/domain';
import { AppShell } from '@/components/layout/AppShell';
import { HomePage } from '@/pages/HomePage';
import { NotFoundPage } from '@/pages/NotFoundPage';

import { AdminLayout } from '@/components/admin/AdminLayout';
import { SignUpPage } from '@/pages/SignUpPage';
import { LoginPage } from '@/pages/LoginPage';
import { ResetPasswordPage } from '@/pages/ResetPasswordPage';
import { InviteAcceptPage } from '@/pages/InviteAcceptPage';
import { AppLinkListener } from '@/components/common/AppLinkListener';
import { AndroidBackHandler } from '@/components/common/AndroidBackHandler';
import { EnterpriseUpdateBanner } from '@/components/common/EnterpriseUpdateBanner';
import { BiometricLockGate } from '@/components/security/BiometricLockGate';
import { Skeleton } from '@/components/ui/Skeleton';

const PortfolioPage = lazy(() =>
  import('@/pages/PortfolioPage').then((m) => ({ default: m.PortfolioPage }))
);
const RealEstatePage = lazy(() =>
  import('@/pages/RealEstatePage').then((m) => ({ default: m.RealEstatePage }))
);
const LiabilitiesPage = lazy(() =>
  import('@/pages/LiabilitiesPage').then((m) => ({ default: m.LiabilitiesPage }))
);
const TransactionsPage = lazy(() =>
  import('@/pages/TransactionsPage').then((m) => ({ default: m.TransactionsPage }))
);
const AnalyticsPage = lazy(() =>
  import('@/pages/AnalyticsPage').then((m) => ({ default: m.AnalyticsPage }))
);
const GoalsPage = lazy(() => import('@/pages/GoalsPage').then((m) => ({ default: m.GoalsPage })));
const DocumentsPage = lazy(() =>
  import('@/pages/DocumentsPage').then((m) => ({ default: m.DocumentsPage }))
);
const SettingsPage = lazy(() =>
  import('@/pages/SettingsPage').then((m) => ({ default: m.SettingsPage }))
);
const OnboardingPage = lazy(() =>
  import('@/pages/OnboardingPage').then((m) => ({ default: m.OnboardingPage }))
);

const AdminDashboardPage = lazy(() =>
  import('@/pages/admin/AdminDashboardPage').then((m) => ({ default: m.AdminDashboardPage }))
);
const AdminUsersPage = lazy(() =>
  import('@/pages/admin/AdminUsersPage').then((m) => ({ default: m.AdminUsersPage }))
);
const AdminUserDetailPage = lazy(() =>
  import('@/pages/admin/AdminUserDetailPage').then((m) => ({ default: m.AdminUserDetailPage }))
);
const AdminHouseholdsPage = lazy(() =>
  import('@/pages/admin/AdminHouseholdsPage').then((m) => ({ default: m.AdminHouseholdsPage }))
);
const AdminRolesPage = lazy(() =>
  import('@/pages/admin/AdminRolesPage').then((m) => ({ default: m.AdminRolesPage }))
);
const AdminAuditLogsPage = lazy(() =>
  import('@/pages/admin/AdminAuditLogsPage').then((m) => ({ default: m.AdminAuditLogsPage }))
);
const AdminSettingsPage = lazy(() =>
  import('@/pages/admin/AdminSettingsPage').then((m) => ({ default: m.AdminSettingsPage }))
);

function RouteLoadingFallback() {
  return (
    <div className="space-y-6 p-2 sm:p-4" aria-label="Loading view">
      <div className="space-y-2">
        <Skeleton className="h-7 w-48" />
        <Skeleton className="h-4 w-72 max-w-full" />
      </div>
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        <Skeleton className="h-28 rounded-2xl" />
        <Skeleton className="h-28 rounded-2xl" />
        <Skeleton className="h-28 rounded-2xl hidden sm:block" />
        <Skeleton className="h-28 rounded-2xl hidden lg:block" />
      </div>
      <Skeleton className="h-64 rounded-2xl" />
    </div>
  );
}

import { AuthProvider, useAuth } from '@/lib/supabase/auth-context';
import { RepositoryProvider } from '@/lib/persistence/repository-context';
import { HouseholdProvider } from '@/lib/supabase/household-context';
import { AdminProvider } from '@/lib/admin/admin-context';
import { SupportSessionProvider } from '@/lib/admin/support-session-context';
import { PreferencesProvider, usePreferences } from '@/lib/preferences/preferences-context';
import { PrivacyProvider } from '@/lib/preferences/privacy-context';
import { FamilyProvider } from '@/lib/family/family-context';
import { ToastProvider } from '@/components/ui/Toast';
import { toValidUuidOrNull } from '@/lib/supabase/uuid-utils';

function ProtectedRoute({ children }: { children: React.ReactNode }) {
  const { user, isLoading, isPasswordRecovery } = useAuth();
  const { onboardingStatus, isLoading: prefsLoading } = usePreferences();
  const location = useLocation();
  const hasLiveUuidUser = Boolean(toValidUuidOrNull(user?.id));

  if (isLoading || (hasLiveUuidUser && prefsLoading)) {
    return <RouteLoadingFallback />;
  }

  if (isPasswordRecovery) {
    return <Navigate to="/reset-password" replace />;
  }

  if (!user) {
    return <Navigate to="/login" replace />;
  }

  if (
    hasLiveUuidUser &&
    isOnboardingRequired(onboardingStatus) &&
    !location.pathname.startsWith('/settings')
  ) {
    return <Navigate to="/onboarding" replace />;
  }

  return <BiometricLockGate>{children}</BiometricLockGate>;
}

function OnboardingRoute({ children }: { children: React.ReactNode }) {
  const { user, isLoading, isPasswordRecovery } = useAuth();
  const { onboardingStatus, isLoading: prefsLoading } = usePreferences();
  const hasLiveUuidUser = Boolean(toValidUuidOrNull(user?.id));

  if (isLoading || (hasLiveUuidUser && prefsLoading)) {
    return <RouteLoadingFallback />;
  }

  if (isPasswordRecovery) {
    return <Navigate to="/reset-password" replace />;
  }

  if (!user) {
    return <Navigate to="/login" replace />;
  }

  if (hasLiveUuidUser && !isOnboardingRequired(onboardingStatus)) {
    return <Navigate to="/" replace />;
  }

  return <>{children}</>;
}

// Initialize TanStack Query client with production-ready defaults
const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      refetchOnWindowFocus: false,
      staleTime: 1000 * 60 * 5, // 5 minutes
      retry: 1,
    },
  },
});

export function App() {
  return (
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <RepositoryProvider>
          <HouseholdProvider>
            <AdminProvider>
              <SupportSessionProvider>
                <PreferencesProvider>
                  <PrivacyProvider>
                    <FamilyProvider>
                      <ToastProvider>
                        <BrowserRouter>
                          <AppLinkListener />
                          <AndroidBackHandler />
                          <EnterpriseUpdateBanner />
                          <Suspense fallback={<RouteLoadingFallback />}>
                            <Routes>
                              {/* Dedicated Authentication & Invitation Routes */}
                              <Route path="/signup" element={<SignUpPage />} />
                              <Route path="/login" element={<LoginPage />} />
                              <Route path="/reset-password" element={<ResetPasswordPage />} />
                              <Route path="/invite" element={<InviteAcceptPage />} />
                              <Route
                                path="/onboarding"
                                element={
                                  <OnboardingRoute>
                                    <OnboardingPage />
                                  </OnboardingRoute>
                                }
                              />

                              {/* Investor App Shell (Authenticated) */}
                              <Route
                                path="/"
                                element={
                                  <ProtectedRoute>
                                    <AppShell />
                                  </ProtectedRoute>
                                }
                              >
                                <Route index element={<HomePage />} />
                                <Route path="portfolio" element={<PortfolioPage />} />
                                <Route path="real-estate" element={<RealEstatePage />} />
                                <Route path="liabilities" element={<LiabilitiesPage />} />
                                <Route path="transactions" element={<TransactionsPage />} />
                                <Route
                                  path="cashflow"
                                  element={<Navigate to="/transactions" replace />}
                                />
                                <Route path="analytics" element={<AnalyticsPage />} />
                                <Route path="goals" element={<GoalsPage />} />
                                <Route path="documents" element={<DocumentsPage />} />
                                <Route path="settings" element={<SettingsPage />} />
                                <Route path="*" element={<NotFoundPage />} />
                              </Route>

                              {/* Dedicated Platform Admin Portal */}
                              <Route path="/admin" element={<AdminLayout />}>
                                <Route index element={<AdminDashboardPage />} />
                                <Route path="users" element={<AdminUsersPage />} />
                                <Route path="users/:userId" element={<AdminUserDetailPage />} />
                                <Route path="households" element={<AdminHouseholdsPage />} />
                                <Route path="roles" element={<AdminRolesPage />} />
                                <Route path="audit-logs" element={<AdminAuditLogsPage />} />
                                <Route path="settings" element={<AdminSettingsPage />} />
                              </Route>
                            </Routes>
                          </Suspense>
                        </BrowserRouter>
                      </ToastProvider>
                    </FamilyProvider>
                  </PrivacyProvider>
                </PreferencesProvider>
              </SupportSessionProvider>
            </AdminProvider>
          </HouseholdProvider>
        </RepositoryProvider>
      </AuthProvider>
    </QueryClientProvider>
  );
}

export default App;
