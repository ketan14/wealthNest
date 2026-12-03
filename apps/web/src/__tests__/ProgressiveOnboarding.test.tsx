import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import { MemoryRouter, Routes, Route } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import App from '../App';
import { OnboardingPage } from '../pages/OnboardingPage';
import { SettingsPage } from '../pages/SettingsPage';
import { GoalsPage } from '../pages/GoalsPage';
import { SupportSessionProvider } from '../lib/admin/support-session-context';
import { AuthProvider } from '../lib/supabase/auth-context';
import { RepositoryProvider } from '../lib/persistence/repository-context';
import { HouseholdProvider } from '../lib/supabase/household-context';
import { PreferencesProvider } from '../lib/preferences/preferences-context';
import { PrivacyProvider } from '../lib/preferences/privacy-context';
import { FamilyProvider } from '../lib/family/family-context';
import { ToastProvider } from '../components/ui/Toast';
import { supabase } from '../lib/supabase/client';

vi.mock('../lib/supabase/client', () => ({
  supabase: {
    auth: {
      getSession: vi.fn(),
      onAuthStateChange: vi.fn().mockReturnValue({
        data: { subscription: { unsubscribe: vi.fn() } },
      }),
      signOut: vi.fn().mockResolvedValue({ error: null }),
    },
    rpc: vi.fn(),
    from: vi.fn(),
  },
}));

const TEST_USER_UUID = '11111111-1111-4111-8111-111111111199';

function setupSupabaseTableMocks(options: {
  onboardingStatus: 'not_started' | 'in_progress' | 'completed';
  finProfile?: Record<string, any> | null;
}) {
  vi.mocked(supabase.from).mockImplementation((table: string) => {
    if (table === 'profiles') {
      return {
        select: vi.fn().mockReturnValue({
          eq: vi.fn().mockReturnValue({
            maybeSingle: vi.fn().mockResolvedValue({
              data: {
                id: TEST_USER_UUID,
                email: 'new.investor@wealthnest.in',
                display_name: 'Aarav Mehta',
                default_currency: 'INR',
                onboarding_status: options.onboardingStatus,
                onboarding_version: options.onboardingStatus === 'completed' ? 1 : 0,
              },
              error: null,
            }),
          }),
        }),
        update: vi.fn().mockReturnValue({
          eq: vi.fn().mockReturnValue({
            select: vi.fn().mockResolvedValue({ data: [{ id: TEST_USER_UUID }], error: null }),
          }),
        }),
      } as any;
    }

    if (table === 'user_preferences') {
      return {
        select: vi.fn().mockReturnValue({
          eq: vi.fn().mockReturnValue({
            maybeSingle: vi.fn().mockResolvedValue({
              data: {
                user_id: TEST_USER_UUID,
                number_format: 'en-IN',
                fiscal_year_start: '04-01',
                tax_regime: 'new',
                theme: 'dark',
                auto_refresh_market_data: true,
              },
              error: null,
            }),
          }),
        }),
        upsert: vi.fn().mockResolvedValue({ data: null, error: null }),
      } as any;
    }

    if (table === 'user_financial_profiles') {
      return {
        select: vi.fn().mockReturnValue({
          eq: vi.fn().mockReturnValue({
            maybeSingle: vi.fn().mockResolvedValue({
              data: options.finProfile ?? null,
              error: null,
            }),
          }),
        }),
        upsert: vi.fn().mockImplementation((payload: any) => ({
          select: vi.fn().mockReturnValue({
            single: vi.fn().mockResolvedValue({ data: payload, error: null }),
          }),
        })),
      } as any;
    }

    return {
      select: vi.fn().mockReturnValue({
        eq: vi.fn().mockReturnValue({
          order: vi.fn().mockResolvedValue({ data: [], error: null }),
          maybeSingle: vi.fn().mockResolvedValue({ data: null, error: null }),
        }),
        order: vi.fn().mockResolvedValue({ data: [], error: null }),
      }),
    } as any;
  });
}

describe('Phase 19: Progressive Onboarding Wizard, Route Gating & Settings Profile', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    window.localStorage.clear();
    window.history.pushState({}, '', '/');
  });

  it('redirects authenticated users with onboarding_status=not_started from / to /onboarding', async () => {
    vi.mocked(supabase.auth.getSession).mockResolvedValue({
      data: {
        session: {
          user: {
            id: TEST_USER_UUID,
            email: 'new.investor@wealthnest.in',
            user_metadata: { full_name: 'Aarav Mehta' },
          },
        },
      },
      error: null,
    } as any);

    setupSupabaseTableMocks({ onboardingStatus: 'not_started' });
    vi.mocked(supabase.rpc).mockImplementation((fnName: string) => {
      if (fnName === 'get_my_households') {
        return Promise.resolve({
          data: [
            {
              id: '22222222-2222-4222-8222-222222222299',
              name: 'Mehta Family Office',
              household_role: 'primary_owner',
              status: 'active',
              plan_tier: 'pro',
            },
          ],
          error: null,
        }) as any;
      }
      return Promise.resolve({ data: [], error: null }) as any;
    });

    render(<App />);

    await waitFor(() => {
      expect(window.location.pathname).toBe('/onboarding');
    });

    expect(await screen.findByText(/Personalize Your Wealth Engine/i)).toBeInTheDocument();
  });

  it('walks through the 3-step progressive wizard, saves draft, completes atomic RPC, and omits PII from localStorage', async () => {
    vi.mocked(supabase.auth.getSession).mockResolvedValue({
      data: {
        session: {
          user: {
            id: TEST_USER_UUID,
            email: 'new.investor@wealthnest.in',
            user_metadata: { full_name: 'Aarav Mehta' },
          },
        },
      },
      error: null,
    } as any);

    setupSupabaseTableMocks({ onboardingStatus: 'not_started' });
    vi.mocked(supabase.rpc).mockImplementation((fnName: string) => {
      if (fnName === 'save_onboarding_draft') {
        return Promise.resolve({
          data: { success: true, onboarding_status: 'in_progress' },
          error: null,
        }) as any;
      }
      if (fnName === 'complete_user_onboarding') {
        return Promise.resolve({
          data: {
            success: true,
            household_id: '22222222-2222-4222-8222-222222222299',
            household_role: 'primary_owner',
            onboarding_status: 'completed',
            onboarding_version: 1,
          },
          error: null,
        }) as any;
      }
      return Promise.resolve({ data: [], error: null }) as any;
    });

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });

    render(
      <QueryClientProvider client={queryClient}>
        <AuthProvider>
          <RepositoryProvider>
            <HouseholdProvider>
              <PreferencesProvider>
                <PrivacyProvider>
                  <FamilyProvider>
                    <ToastProvider>
                      <MemoryRouter initialEntries={['/onboarding']}>
                        <Routes>
                          <Route path="/onboarding" element={<OnboardingPage />} />
                          <Route path="/" element={<div>Dashboard Ready</div>} />
                        </Routes>
                      </MemoryRouter>
                    </ToastProvider>
                  </FamilyProvider>
                </PrivacyProvider>
              </PreferencesProvider>
            </HouseholdProvider>
          </RepositoryProvider>
        </AuthProvider>
      </QueryClientProvider>
    );

    // Step 1 validation check on empty submit
    const step1NextBtn = await screen.findByRole('button', { name: /Continue to Tax & Risk/i });
    fireEvent.click(step1NextBtn);
    expect(await screen.findByText(/Date of birth is required/i)).toBeInTheDocument();

    // Fill Step 1
    fireEvent.change(screen.getByLabelText(/Date of Birth/i), {
      target: { value: '1992-08-15' },
    });
    fireEvent.change(screen.getByLabelText(/Primary Occupation/i), {
      target: { value: 'business_owner' },
    });
    expect(
      await screen.findByText(/Recommended emergency buffer: 12 months/i)
    ).toBeInTheDocument();

    fireEvent.change(screen.getByLabelText(/Annual Income Band/i), {
      target: { value: '15l_30l' },
    });

    fireEvent.click(step1NextBtn);

    await waitFor(() => {
      expect(supabase.rpc).toHaveBeenCalledWith(
        'save_onboarding_draft',
        expect.objectContaining({
          p_date_of_birth: '1992-08-15',
          p_occupation_type: 'business_owner',
          p_residency_status: 'resident_indian',
          p_annual_income_band: '15l_30l',
        })
      );
    });

    // Step 2: Select Old Regime & Growth / Aggressive Risk
    fireEvent.click(await screen.findByLabelText(/Old Regime \(80C \/ 80D \/ 24b\)/i));
    fireEvent.click(screen.getByLabelText(/Growth \/ Aggressive/i));
    fireEvent.click(screen.getByRole('button', { name: /Continue to Household/i }));

    // Step 3: Customize Household Name & Complete
    const hhInput = await screen.findByLabelText(/Household Workspace Name/i);
    fireEvent.change(hhInput, { target: { value: 'Mehta Family Office' } });
    fireEvent.click(screen.getByRole('button', { name: /Complete Setup & Open Dashboard/i }));

    await waitFor(() => {
      expect(supabase.rpc).toHaveBeenCalledWith(
        'complete_user_onboarding',
        expect.objectContaining({
          p_date_of_birth: '1992-08-15',
          p_occupation_type: 'business_owner',
          p_residency_status: 'resident_indian',
          p_risk_profile: 'aggressive',
          p_tax_regime: 'old',
          p_annual_income_band: '15l_30l',
          p_household_name: 'Mehta Family Office',
        })
      );
    });

    expect(await screen.findByText('Dashboard Ready')).toBeInTheDocument();

    // Verify DPDP privacy invariant: DOB and income band are never persisted in localStorage
    const rawCachedProfile = window.localStorage.getItem('wealthnest_user_profile') || '';
    expect(rawCachedProfile).not.toContain('1992-08-15');
    expect(rawCachedProfile).not.toContain('15l_30l');
  });

  it('allows viewing and editing the Financial Planning Profile inside Settings', async () => {
    vi.mocked(supabase.auth.getSession).mockResolvedValue({
      data: {
        session: {
          user: {
            id: TEST_USER_UUID,
            email: 'new.investor@wealthnest.in',
            user_metadata: { full_name: 'Aarav Mehta' },
          },
        },
      },
      error: null,
    } as any);

    setupSupabaseTableMocks({
      onboardingStatus: 'completed',
      finProfile: {
        user_id: TEST_USER_UUID,
        date_of_birth: '1991-03-20',
        occupation_type: 'salaried',
        residency_status: 'resident_indian',
        annual_income_band: '15l_30l',
        risk_profile: 'moderate',
      },
    });
    vi.mocked(supabase.rpc).mockImplementation((fnName: string) => {
      if (fnName === 'get_my_households') {
        return Promise.resolve({
          data: [
            {
              id: '22222222-2222-4222-8222-222222222299',
              name: 'Mehta Family Office',
              household_role: 'primary_owner',
              status: 'active',
              plan_tier: 'pro',
            },
          ],
          error: null,
        }) as any;
      }
      return Promise.resolve({ data: [], error: null }) as any;
    });

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });

    render(
      <QueryClientProvider client={queryClient}>
        <AuthProvider>
          <RepositoryProvider>
            <HouseholdProvider>
              <PreferencesProvider>
                <PrivacyProvider>
                  <FamilyProvider>
                    <ToastProvider>
                      <MemoryRouter>
                        <SettingsPage />
                      </MemoryRouter>
                    </ToastProvider>
                  </FamilyProvider>
                </PrivacyProvider>
              </PreferencesProvider>
            </HouseholdProvider>
          </RepositoryProvider>
        </AuthProvider>
      </QueryClientProvider>
    );

    expect(await screen.findByText('Financial Planning Profile')).toBeInTheDocument();
    expect(await screen.findByText('1991-03-20')).toBeInTheDocument();
    expect(screen.getByText(/Salaried \(Private \/ Corporate\)/i)).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: /Edit Planning Profile/i }));
    fireEvent.change(await screen.findByLabelText('Risk Baseline'), {
      target: { value: 'aggressive' },
    });
    fireEvent.click(screen.getByRole('button', { name: /Save Planning Profile/i }));

    await waitFor(() => {
      expect(
        screen.queryByRole('dialog', { name: /Edit Financial Planning Profile/i })
      ).not.toBeInTheDocument();
    });

    expect(screen.getByText(/Growth \/ Aggressive/i)).toBeInTheDocument();
  });

  it('calibrates Emergency Runway to 12 months for business_owner and auto-sets age-60 Retirement target date in GoalsPage', async () => {
    vi.mocked(supabase.auth.getSession).mockResolvedValue({
      data: {
        session: {
          user: {
            id: TEST_USER_UUID,
            email: 'new.investor@wealthnest.in',
            user_metadata: { full_name: 'Aarav Mehta' },
          },
        },
      },
      error: null,
    } as any);

    setupSupabaseTableMocks({
      onboardingStatus: 'completed',
      finProfile: {
        user_id: TEST_USER_UUID,
        date_of_birth: '1991-03-20',
        occupation_type: 'business_owner',
        residency_status: 'resident_indian',
        annual_income_band: '30l_50l',
        risk_profile: 'aggressive',
      },
    });
    vi.mocked(supabase.rpc).mockImplementation((fnName: string) => {
      if (fnName === 'get_my_households') {
        return Promise.resolve({
          data: [
            {
              id: '22222222-2222-4222-8222-222222222299',
              name: 'Mehta Family Office',
              household_role: 'primary_owner',
              status: 'active',
              plan_tier: 'pro',
            },
          ],
          error: null,
        }) as any;
      }
      return Promise.resolve({ data: [], error: null }) as any;
    });

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });

    render(
      <QueryClientProvider client={queryClient}>
        <AuthProvider>
          <RepositoryProvider>
            <HouseholdProvider>
              <SupportSessionProvider>
                <PreferencesProvider>
                  <PrivacyProvider>
                    <FamilyProvider>
                      <ToastProvider>
                        <MemoryRouter>
                          <GoalsPage />
                        </MemoryRouter>
                      </ToastProvider>
                    </FamilyProvider>
                  </PrivacyProvider>
                </PreferencesProvider>
              </SupportSessionProvider>
            </HouseholdProvider>
          </RepositoryProvider>
        </AuthProvider>
      </QueryClientProvider>
    );

    // 12-month personalized emergency target for Business Owner
    expect(await screen.findByText(/12-Mo Target:/i)).toBeInTheDocument();
    expect(screen.getByText(/Calibrated: Business Owner \/ Entrepreneur \(12m\)/i)).toBeInTheDocument();

    // Open Create Goal modal and select Retirement / FIRE
    await waitFor(() => {
      const btns = screen.getAllByRole('button', { name: /Create Goal/i });
      expect(btns[0]).not.toBeDisabled();
    });
    fireEvent.click(screen.getAllByRole('button', { name: /Create Goal/i })[0]!);
    fireEvent.click(await screen.findByText(/Retirement \/ FIRE/i));

    const dateInput = screen.getByLabelText(/Target Maturity Date/i) as HTMLInputElement;
    expect(dateInput.value).toBe('2051-03-20');
    expect(
      screen.getByText(/Auto-calibrated to age 60 from your planning profile DOB/i)
    ).toBeInTheDocument();
  });
});
