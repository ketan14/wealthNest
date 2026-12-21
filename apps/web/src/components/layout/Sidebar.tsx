import { Link, NavLink } from 'react-router-dom';
import {
  LayoutDashboard,
  PieChart,
  ArrowLeftRight,
  TrendingUp,
  Target,
  Settings,
  ShieldCheck,
  ShieldAlert,
  Landmark,
  FolderLock,
  Building2,
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { useAdmin } from '@/lib/admin/admin-context';

interface NavItem {
  title: string;
  href: string;
  icon: React.ComponentType<{ className?: string }>;
}

const navItems: NavItem[] = [
  { title: 'System Overview', href: '/', icon: LayoutDashboard },
  { title: 'Portfolio', href: '/portfolio', icon: PieChart },
  { title: 'Real Estate', href: '/real-estate', icon: Building2 },
  { title: 'Loans & Liabilities', href: '/liabilities', icon: Landmark },
  { title: 'Transactions', href: '/transactions', icon: ArrowLeftRight },
  { title: 'Analytics', href: '/analytics', icon: TrendingUp },
  { title: 'Goals & Targets', href: '/goals', icon: Target },
  { title: 'Documents Vault', href: '/documents', icon: FolderLock },
  { title: 'Settings', href: '/settings', icon: Settings },
];

export function Sidebar() {
  const { isAnyAdmin, currentAdminRole } = useAdmin();

  return (
    <aside
      data-testid="desktop-sidebar"
      className="hidden md:flex md:w-64 border-r border-border bg-card/60 backdrop-blur-md flex-col h-full shrink-0 select-none"
    >
      {/* Brand Logo & Title — aligned with 64px Header bar & nav column */}
      <div className="h-16 px-5 border-b border-border flex items-center shrink-0">
        <Link to="/" className="flex items-center gap-3 min-w-0 group">
          <img
            src="/icon-192.png"
            alt="WealthNest logo"
            width={36}
            height={36}
            className="w-9 h-9 rounded-xl object-contain shrink-0 shadow-md shadow-emerald-500/15 group-hover:scale-105 transition-transform duration-150"
          />
          <div className="min-w-0 flex flex-col justify-center">
            <h1 className="font-bold text-base leading-none tracking-tight text-foreground truncate">
              WealthNest
            </h1>
            <p className="text-[11px] text-muted-foreground font-mono leading-none mt-1">
              v0.1.0-alpha
            </p>
          </div>
        </Link>
      </div>

      <div className="flex-1 flex flex-col justify-between p-4 overflow-y-auto min-h-0">
        {/* Navigation Items */}
        <nav className="space-y-1">
          {navItems.map((item) => (
            <NavLink
              key={item.href}
              to={item.href}
              className={({ isActive }) =>
                cn(
                  'flex items-center gap-3 px-3 py-2.5 rounded-lg text-sm font-medium transition-all duration-150',
                  isActive
                    ? 'bg-primary/15 text-primary border border-primary/20 shadow-sm'
                    : 'text-muted-foreground hover:bg-accent hover:text-foreground'
                )
              }
            >
              <item.icon className="w-4 h-4" />
              <span>{item.title}</span>
            </NavLink>
          ))}

          {isAnyAdmin && (
            <div className="pt-2 mt-2 border-t border-border/40">
              <NavLink
                to="/admin"
                className={({ isActive }) =>
                  cn(
                    'flex items-center justify-between px-3 py-2 rounded-lg text-xs font-semibold uppercase tracking-wider transition-all duration-150',
                    isActive
                      ? 'bg-cyan-500/15 text-cyan-400 border border-cyan-500/30 shadow-sm'
                      : 'text-cyan-400/90 hover:bg-cyan-500/10 hover:text-cyan-300'
                  )
                }
              >
                <div className="flex items-center gap-2.5">
                  <ShieldAlert className="w-4 h-4" />
                  <span>Admin Portal</span>
                </div>
                <span className="text-[9px] px-1.5 py-0.5 rounded bg-cyan-500/20 text-cyan-300 font-mono">
                  {currentAdminRole}
                </span>
              </NavLink>
            </div>
          )}
        </nav>

        {/* Vault Security Badge */}
      <div className="mt-4 p-3 rounded-lg bg-accent/50 border border-border/60 text-xs text-muted-foreground shrink-0">
        <div className="flex items-center gap-1.5 font-medium text-foreground mb-1">
          <ShieldCheck className="w-3.5 h-3.5 text-emerald-400" />
          <span>Private Vault</span>
        </div>
        <p className="text-[11px] leading-relaxed">
          Client-side encrypted storage with exact paise ledger precision.
        </p>
      </div>
      </div>
    </aside>
  );
}
