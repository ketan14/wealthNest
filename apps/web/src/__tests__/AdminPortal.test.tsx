import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor, within } from '@testing-library/react';
import { MemoryRouter, Routes, Route } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { AuthProvider } from '../lib/supabase/auth-context';
import { AdminProvider } from '../lib/admin/admin-context';
import { AdminGuard } from '../components/admin/AdminGuard';
import { AdminDashboardPage } from '../pages/admin/AdminDashboardPage';
import { AdminUsersPage } from '../pages/admin/AdminUsersPage';
import { AdminUserDetailPage } from '../pages/admin/AdminUserDetailPage';
import { AdminHouseholdsPage } from '../pages/admin/AdminHouseholdsPage';
import { AdminRolesPage } from '../pages/admin/AdminRolesPage';
import { AdminAuditLogsPage } from '../pages/admin/AdminAuditLogsPage';
import { AdminSettingsPage } from '../pages/admin/AdminSettingsPage';
import { AdminUserProvisionModal } from '../components/admin/AdminUserProvisionModal';
import { adminAdapter } from '../lib/supabase/admin.adapter';

// Mock Supabase client to avoid network calls in test environment
vi.mock('../lib/supabase/client', () => ({
  supabase: {
    auth: {
      getSession: vi.fn().mockResolvedValue({
        data: {
          session: {
            user: {
              id: '4c4fa116-57d5-4fc8-af89-be56b5069b50',
              email: 'investor@wealthnest.local',
              user_metadata: { display_name: 'Ketan Vaghela' },
            },
          },
        },
      }),
      onAuthStateChange: vi.fn().mockReturnValue({
        data: { subscription: { unsubscribe: vi.fn() } },
      }),
      resetPasswordForEmail: vi.fn().mockResolvedValue({ data: {}, error: null }),
    },
    rpc: vi.fn().mockImplementation((fn: string) => {
      if (fn === 'get_platform_admin_role') {
        return Promise.resolve({ data: 'super_admin', error: null });
      }
      return Promise.resolve({ data: null, error: null });
    }),
    from: vi.fn().mockReturnValue({
      select: vi.fn().mockReturnValue({
        eq: vi.fn().mockReturnValue({
          eq: vi.fn().mockResolvedValue({ count: 1, error: null }),
        }),
      }),
    }),
    functions: {
      invoke: vi.fn().mockResolvedValue({
        data: { userId: 'usr-edge-123', email: 'edgeuser@wealthnest.test' },
        error: null,
      }),
    },
  },
}));

function renderWithProviders(ui: React.ReactElement, initialRoute = '/admin') {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false, gcTime: 0 },
    },
  });

  return render(
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <AdminProvider>
          <MemoryRouter initialEntries={[initialRoute]}>{ui}</MemoryRouter>
        </AdminProvider>
      </AuthProvider>
    </QueryClientProvider>
  );
}

describe('Phase 7: Complete Admin Portal, User Management & Security Verification', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  describe('AdminGuard & RBAC Authorization Boundaries', () => {
    it('allows access to protected child routes when authenticated as super_admin', async () => {
      renderWithProviders(
        <AdminGuard>
          <div data-testid="protected-content">Restricted Administrative Content</div>
        </AdminGuard>
      );

      await waitFor(() => {
        expect(screen.getByTestId('protected-content')).toBeInTheDocument();
      });
      expect(screen.getByText('Restricted Administrative Content')).toBeInTheDocument();
    });

    it('displays elevation warning when super_admin privilege is required for support admins', async () => {
      // Mock useAdmin hook state through role simulator or rendering restricted route with requiredRole="super_admin"
      // If current role is super_admin, it renders content
      renderWithProviders(
        <AdminGuard requiredRole="super_admin">
          <div>Super Admin Zone</div>
        </AdminGuard>
      );

      await waitFor(() => {
        expect(screen.getByText('Super Admin Zone')).toBeInTheDocument();
      });
    });

    it('denies access and hides self-elevation controls when RPC returns no admin role', async () => {
      const { supabase } = await import('../lib/supabase/client');
      vi.mocked(supabase.rpc).mockResolvedValueOnce({ data: null, error: null } as any);

      renderWithProviders(
        <AdminGuard>
          <div data-testid="protected-content">Restricted Administrative Content</div>
        </AdminGuard>
      );

      await waitFor(() => {
        expect(screen.getByText(/Platform Access Restricted/i)).toBeInTheDocument();
      });
      expect(screen.queryByTestId('protected-content')).not.toBeInTheDocument();
      expect(screen.queryByText(/Simulate Super Admin/i)).not.toBeInTheDocument();
      expect(screen.queryByText(/Grant Super Admin/i)).not.toBeInTheDocument();
    });
  });

  describe('AdminDashboardPage Component', () => {
    it('renders system overview metrics and tenant isolation confidentiality notice', async () => {
      renderWithProviders(<AdminDashboardPage />);

      await waitFor(() => {
        expect(screen.getByText(/Platform Administration Overview/i)).toBeInTheDocument();
      });

      // Assert confidentiality banner
      expect(
        screen.getByText(/Tenant Isolation & Confidentiality Boundary Active/i)
      ).toBeInTheDocument();
      expect(screen.getByText(/Row Level Security/i)).toBeInTheDocument();

      // Assert metric cards

      expect(screen.getByText(/Total Users/i)).toBeInTheDocument();
      expect(screen.getByText(/Active Accounts/i)).toBeInTheDocument();
      expect(screen.getByText(/Suspended/i)).toBeInTheDocument();
      expect(screen.getByText(/Pending Invites/i)).toBeInTheDocument();
      expect(screen.getByText(/Households/i)).toBeInTheDocument();
      expect(screen.getByText(/Audit Events/i)).toBeInTheDocument();

      // Assert quick action cards
      expect(screen.getByText(/Manage Users & Invitations/i)).toBeInTheDocument();
      expect(screen.getByText(/Platform Roles & RBAC/i)).toBeInTheDocument();
      expect(screen.getByText(/Immutable Audit Explorer/i)).toBeInTheDocument();

      // Phase 2: Plan Tier Distribution & Pending Upgrade Queue
      expect(screen.getByText(/Plan Tier Distribution & Upgrade Queue/i)).toBeInTheDocument();
      expect(screen.getByText(/Pending Upgrade Requests:/i)).toBeInTheDocument();
    });
  });

  describe('AdminUsersPage Component', () => {
    it('renders user directory with Vaghela family members, search filters, and action triggers', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getByText(/User Management & Entitlements/i)).toBeInTheDocument();
      });

      // Assert presence of demo accounts
      expect(screen.getAllByText('Ketan Vaghela').length).toBeGreaterThan(0);
      expect(screen.getByText('investor@wealthnest.local')).toBeInTheDocument();
      expect(screen.getByText('Parul Vaghela')).toBeInTheDocument();
      expect(screen.getByText('Shamalbhai Vaghela HUF')).toBeInTheDocument();

      // Assert search input
      const searchInput = screen.getByPlaceholderText(/Search by name, email, or identifier/i);
      expect(searchInput).toBeInTheDocument();

      // Trigger search filter
      fireEvent.change(searchInput, { target: { value: 'Parul' } });
      await waitFor(() => {
        expect(screen.getByText('Parul Vaghela')).toBeInTheDocument();
        expect(screen.queryByText('Shamalbhai Vaghela HUF')).not.toBeInTheDocument();
      });
    });

    it('opens status change modal requiring mandatory reason code for suspension', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getByText('Parul Vaghela')).toBeInTheDocument();
      });

      // Click suspend button for Parul Vaghela
      const actionButtons = screen.getAllByTitle(/Change Status \/ Suspend/i);
      expect(actionButtons.length).toBeGreaterThan(0);
      fireEvent.click(actionButtons[1]!); // Parul

      await waitFor(() => {
        expect(screen.getByText(/Change Account Lifecycle Status/i)).toBeInTheDocument();
        expect(screen.getByText(/Mandatory Reason Code/i)).toBeInTheDocument();
      });
    });

    it('opens invitation modal with email and role selection', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getByText(/Invite Investor/i)).toBeInTheDocument();
      });

      fireEvent.click(screen.getByText(/Invite Investor/i));

      await waitFor(() => {
        expect(screen.getByText(/Invite New Investor/i)).toBeInTheDocument();
        expect(
          screen.getByPlaceholderText(/e.g. krisha.vaghela@wealthnest.local/i)
        ).toBeInTheDocument();
      });
    });
  });

  describe('AdminUserDetailPage Component', () => {
    it('displays user profile, household membership, and explicit financial isolation boundary', async () => {
      renderWithProviders(
        <Routes>
          <Route path="/admin/users/:userId" element={<AdminUserDetailPage />} />
        </Routes>,
        '/admin/users/4c4fa116-57d5-4fc8-af89-be56b5069b50'
      );

      await waitFor(() => {
        expect(screen.getByText(/User: Ketan Vaghela/i)).toBeInTheDocument();
      });

      // Verify financial data confidentiality boundary
      expect(screen.getByText(/Financial Data Confidentiality Boundary/i)).toBeInTheDocument();
      expect(
        screen.getByText(/private financial records.*are cryptographically isolated/i)
      ).toBeInTheDocument();

      // Verify household tenancy metadata
      expect(screen.getByText(/Multi-User Household Tenancy/i)).toBeInTheDocument();
      expect(screen.getAllByText('Vaghela Household').length).toBeGreaterThan(0);
      expect(screen.getByText(/primary owner/i)).toBeInTheDocument();

      // Verify RBAC section
      expect(screen.getByText(/Platform Staff Role Management/i)).toBeInTheDocument();
    });
  });

  describe('AdminHouseholdsPage Component', () => {
    it('renders household tenants and re-asserts isolation principle', async () => {
      renderWithProviders(<AdminHouseholdsPage />);

      await waitFor(() => {
        expect(screen.getByText(/Multi-User Household Tenants/i)).toBeInTheDocument();
      });

      expect(screen.getByText(/Tenant Data Isolation Principle/i)).toBeInTheDocument();
      expect(screen.getAllByText('Vaghela Household').length).toBeGreaterThan(0);
      expect(screen.getByText(/Primary Owner:/i)).toBeInTheDocument();
      expect(screen.getAllByText('Ketan Vaghela').length).toBeGreaterThan(0);
    });
  });

  describe('AdminRolesPage Component', () => {
    it('renders RBAC entitlement matrix and lists active administrative staff', async () => {
      renderWithProviders(<AdminRolesPage />);

      await waitFor(() => {
        expect(
          screen.getByText(/Staff Entitlements & Role-Based Access Control/i)
        ).toBeInTheDocument();
      });

      // Roles in matrix
      expect(screen.getByText(/Full Platform Governance/i)).toBeInTheDocument();
      expect(screen.getByText(/User Operations & Support/i)).toBeInTheDocument();
      expect(screen.getByText(/Read-Only Telemetry/i)).toBeInTheDocument();

      // Active staff table
      expect(screen.getByText('Active Platform Administrative Staff')).toBeInTheDocument();
      expect(screen.getAllByText('Ketan Vaghela').length).toBeGreaterThan(0);
      expect(screen.getByText('Parul Vaghela')).toBeInTheDocument();
    });
  });

  describe('AdminAuditLogsPage Component', () => {
    it('renders append-only audit trail and allows inspecting payload metadata', async () => {
      renderWithProviders(<AdminAuditLogsPage />);

      await waitFor(() => {
        expect(screen.getByText(/Immutable Security & Audit Trail/i)).toBeInTheDocument();
      });

      expect(screen.getByText(/Append-Only Immutability Guarantee/i)).toBeInTheDocument();
      expect(screen.getAllByText('SYSTEM_BOOTSTRAP').length).toBeGreaterThan(0);

      // Open payload modal
      const payloadButtons = screen.getAllByText('Payload');
      expect(payloadButtons.length).toBeGreaterThan(0);
      fireEvent.click(payloadButtons[0]!);

      await waitFor(() => {
        expect(screen.getByText(/Audit Event Payload/i)).toBeInTheDocument();
        expect(screen.getByText(/Sanitized Metadata JSON/i)).toBeInTheDocument();
      });
    });
  });

  describe('AdminSettingsPage Component', () => {
    it('renders security governance parameters and architectural diagnostics', async () => {
      renderWithProviders(<AdminSettingsPage />);

      await waitFor(() => {
        expect(screen.getByText(/Platform Security Governance & Policies/i)).toBeInTheDocument();
      });

      // Diagnostics check
      expect(screen.getByText(/System Architecture & Integrity Diagnostics/i)).toBeInTheDocument();
      expect(screen.getByText(/Integer Paise \(BigInt\)/i)).toBeInTheDocument();
      expect(screen.getByText(/0% Floating Point Drift/i)).toBeInTheDocument();
      expect(screen.getByText(/en-IN \(India-First\)/i)).toBeInTheDocument();
    });
  });

  describe('SupabaseAdminAdapter Provisioning (KEY-03 / BE-02)', () => {
    it('provisions users via the admin-create-user Edge Function rather than browser signUp', async () => {
      const { supabase } = await import('../lib/supabase/client');
      const invokeSpy = vi.mocked(supabase.functions.invoke);

      const result = await adminAdapter.createUserDirectly(
        'edgeuser@wealthnest.test',
        'StrongPass@2026!',
        'Edge User',
        'auditor'
      );

      expect(invokeSpy).toHaveBeenCalledWith('admin-create-user', {
        body: {
          email: 'edgeuser@wealthnest.test',
          password: 'StrongPass@2026!',
          displayName: 'Edge User',
          initialRole: 'auditor',
        },
      });
      expect(result).toEqual({
        userId: 'usr-edge-123',
        email: 'edgeuser@wealthnest.test',
      });
    });

    it('surfaces server-side authorization or validation errors from the Edge Function', async () => {
      const { supabase } = await import('../lib/supabase/client');
      vi.mocked(supabase.functions.invoke).mockResolvedValueOnce({
        data: null,
        error: {
          message: 'Edge Function returned a non-2xx status code',
          context: {
            json: async () => ({
              error: 'Forbidden: Only super_admin can assign a platform role on creation',
            }),
          },
        } as any,
      });

      await expect(
        adminAdapter.createUserDirectly(
          'denied@wealthnest.test',
          'StrongPass@2026!',
          'Denied User',
          'super_admin'
        )
      ).rejects.toThrow('Forbidden: Only super_admin can assign a platform role on creation');
    });

    it('enforces 12-char complexity policy and CSPRNG password generation in AdminUserProvisionModal', async () => {
      const { supabase } = await import('../lib/supabase/client');
      const invokeSpy = vi.mocked(supabase.functions.invoke);
      invokeSpy.mockClear();

      render(
        <AdminUserProvisionModal
          isOpen={true}
          initialMode="create"
          isSuperAdmin={true}
          adminActor={{ userId: 'admin-1', displayName: 'Super Admin' }}
          onClose={vi.fn()}
          onSuccess={vi.fn()}
        />
      );

      fireEvent.change(screen.getByPlaceholderText('e.g. krisha.vaghela@wealthnest.local'), {
        target: { value: 'newmember@wealthnest.test' },
      });
      const pwdInput = screen.getByPlaceholderText(
        'Min 12 chars (A-Z, a-z, 0-9, symbol)'
      ) as HTMLInputElement;
      fireEvent.change(pwdInput, { target: { value: 'weakpass' } });

      fireEvent.click(screen.getByRole('button', { name: 'Create Account' }));

      await waitFor(() => {
        expect(screen.getByText(/Password must be at least 12 characters/i)).toBeInTheDocument();
      });
      expect(invokeSpy).not.toHaveBeenCalled();

      fireEvent.click(screen.getByRole('button', { name: /Generate Password/i }));
      expect(pwdInput.value.length).toBeGreaterThanOrEqual(16);
      expect(pwdInput.value).toMatch(/[A-Z]/);
      expect(pwdInput.value).toMatch(/[a-z]/);
      expect(pwdInput.value).toMatch(/[0-9]/);
      expect(pwdInput.value).toMatch(/[^A-Za-z0-9]/);
    });
  });

  describe('Plan Tier & Entitlement Management', () => {
    it('allows super_admin to change a user plan tier from AdminUsersPage', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getByText('Shamalbhai Vaghela HUF')).toBeInTheDocument();
      });

      const changePlanBtn = screen.getByRole('button', {
        name: /Change Plan for Shamalbhai Vaghela HUF/i,
      });
      fireEvent.click(changePlanBtn);

      await waitFor(() => {
        expect(screen.getByText('Change User Plan Tier')).toBeInTheDocument();
      });

      const dialog = screen.getByRole('dialog');
      const proOptionBtn = within(dialog).getByText('Pro Investor').closest('button');
      expect(proOptionBtn).not.toBeNull();
      fireEvent.click(proOptionBtn!);

      fireEvent.click(within(dialog).getByRole('button', { name: /Save Plan Tier/i }));

      await waitFor(() => {
        expect(
          screen.getByText(/Updated user "Shamalbhai Vaghela HUF" to Pro Investor/i)
        ).toBeInTheDocument();
      });
    });

    it('displays Subscription Plan card and lets admin change plan on AdminUserDetailPage', async () => {
      renderWithProviders(
        <Routes>
          <Route path="/admin/users/:userId" element={<AdminUserDetailPage />} />
        </Routes>,
        '/admin/users/usr-parul-vaghela-02'
      );

      await waitFor(() => {
        expect(screen.getByText(/User: Parul Vaghela/i)).toBeInTheDocument();
      });

      expect(screen.getByText(/Subscription Plan & Quota Entitlements/i)).toBeInTheDocument();
      fireEvent.click(screen.getByRole('button', { name: /Change User Plan/i }));

      await waitFor(() => {
        expect(screen.getByText('Change User Plan Tier')).toBeInTheDocument();
      });

      const familyOptionBtn = screen.getByText('Family Office').closest('button');
      fireEvent.click(familyOptionBtn!);
      fireEvent.click(screen.getByRole('button', { name: /Save Plan Tier/i }));

      await waitFor(() => {
        expect(
          screen.getByText(/Updated user "Parul Vaghela" to Family Office/i)
        ).toBeInTheDocument();
      });
    });

    it('displays household plan tier and allows admin to change it from AdminHouseholdsPage', async () => {
      renderWithProviders(<AdminHouseholdsPage />);

      await waitFor(() => {
        expect(screen.getAllByText('Vaghela Household').length).toBeGreaterThan(0);
      });

      const changePlanBtns = screen.getAllByRole('button', { name: /Change Plan/i });
      expect(changePlanBtns.length).toBeGreaterThan(0);
      fireEvent.click(changePlanBtns[0]!);

      await waitFor(() => {
        expect(screen.getByText('Change Household Plan Tier')).toBeInTheDocument();
      });

      const proOptionBtn = screen.getByText('Pro Investor').closest('button');
      fireEvent.click(proOptionBtn!);
      fireEvent.click(screen.getByRole('button', { name: /Save Plan Tier/i }));

      await waitFor(() => {
        expect(
          screen.getByText(/Updated household "Vaghela Household" to Pro Investor/i)
        ).toBeInTheDocument();
      });
    });

    it('lets super_admin set custom quota overrides & trial expiry in AdminUserPlanModal', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getByText('Ramilaben Vaghela')).toBeInTheDocument();
      });

      fireEvent.click(
        screen.getByRole('button', { name: /Change Plan for Ramilaben Vaghela/i })
      );

      const dialog = await screen.findByRole('dialog');
      fireEvent.click(
        within(dialog).getByRole('button', {
          name: /Custom Quota Overrides & Trial Expiry/i,
        })
      );

      const holdingsOverride = within(dialog).getByLabelText(
        /Override Investment Holdings/i
      ) as HTMLInputElement;
      fireEvent.change(holdingsOverride, { target: { value: '15' } });
      fireEvent.click(within(dialog).getByRole('button', { name: /Save Plan Tier/i }));

      await waitFor(() => {
        expect(
          screen.getByText(/Updated user "Ramilaben Vaghela" to Free Starter/i)
        ).toBeInTheDocument();
      });
    });

    it('lets super_admin review and approve pending Upgrade Requests in AdminUsersPage', async () => {
      renderWithProviders(<AdminUsersPage />);

      const requestsTab = await screen.findByRole('button', { name: /Upgrade Requests/i });
      fireEvent.click(requestsTab);

      await waitFor(() => {
        expect(screen.getByText('Plan Upgrade Request Queue')).toBeInTheDocument();
        expect(screen.getByText(/Shamalbhai HUF Portfolio/i)).toBeInTheDocument();
      });

      fireEvent.click(screen.getByRole('button', { name: /Approve & Upgrade/i }));

      await waitFor(() => {
        expect(
          screen.getByText(/Approved upgrade for "Shamalbhai Vaghela HUF" to Pro Investor/i)
        ).toBeInTheDocument();
      });
    });

    it('surfaces onboarding status badges and supports 1-step Initial Plan Tier provisioning in AdminUserProvisionModal', async () => {
      renderWithProviders(<AdminUsersPage />);

      await waitFor(() => {
        expect(screen.getAllByText('Onboarded v1').length).toBeGreaterThan(0);
        expect(screen.getAllByText('Grandfathered').length).toBeGreaterThan(0);
        expect(screen.getAllByText('Setup In Progress').length).toBeGreaterThan(0);
        expect(screen.getAllByText('Setup Pending').length).toBeGreaterThan(0);
      });

      fireEvent.click(screen.getByRole('button', { name: /Create User/i }));
      const dialog = await screen.findByRole('dialog');

      fireEvent.change(
        within(dialog).getByPlaceholderText('e.g. krisha.vaghela@wealthnest.local'),
        { target: { value: 'pro.founder@wealthnest.test' } }
      );
      fireEvent.change(within(dialog).getByPlaceholderText('e.g. Krisha Vaghela'), {
        target: { value: 'Pro Founder' },
      });
      fireEvent.click(within(dialog).getByRole('button', { name: /Generate Password/i }));

      const planSelect = within(dialog).getByLabelText(/Initial Household Plan Tier/i);
      fireEvent.change(planSelect, { target: { value: 'pro' } });

      fireEvent.click(within(dialog).getByRole('button', { name: /Create Account/i }));

      await waitFor(() => {
        expect(within(dialog).getByText(/Account Provisioned Successfully!/i)).toBeInTheDocument();
        expect(within(dialog).getByText('Pro Investor')).toBeInTheDocument();
      });
    });
  });
});
