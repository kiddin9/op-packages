import { useEffect, useState } from 'preact/hooks';

import { DEMO_ROUTES, ROUTE_BY_NAME } from '../app/routes';
import type { AppRoute } from '../app/routes';
import { luciAdminUrl } from '../utils/luci';
import {
  AppsIcon,
  CloseIcon,
  ClockIcon,
  DevicesIcon,
  GlobeIcon,
  HomeIcon,
  KeyIcon,
  LogOutIcon,
  MenuIcon,
  MoonIcon,
  NetworkNodesIcon,
  PanelLeftCloseIcon,
  PanelLeftOpenIcon,
  ReloadIcon,
  SettingsIcon,
  ShieldIcon,
  SunIcon,
  TvIcon,
  UpdateIcon,
  UserIcon,
  WifiIcon,
} from './Icons';

interface ProductNavigationProps {
  accountRegistered: boolean | null;
  collapsed: boolean;
  loading: boolean;
  onRefresh: () => void;
  onToggleCollapsed: () => void;
  onToggleTheme: () => void;
  refreshing: boolean;
  route: AppRoute;
  theme: 'dark' | 'light';
  title: string;
  updateCount: number;
  appsUpdateCount: number;
  demo?: boolean;
}

const NAVIGATION_GROUPS: readonly {
  label: string;
  routes: readonly AppRoute[];
}[] = [
  { label: 'Overview', routes: ['home', 'activity'] },
  { label: 'Network', routes: ['network', 'wifi', 'iptv', 'devices'] },
  { label: 'Security', routes: ['safeshield', 'netwatch', 'rules'] },
  { label: 'Smart Home', routes: ['smarthome'] },
  { label: 'Explore', routes: ['apps'] },
  { label: 'System', routes: ['account', 'system', 'settings'] },
];

function NavigationIcon({ route }: { route: AppRoute }) {
  switch (route) {
    case 'home':
      return <HomeIcon class="size-5" />;
    case 'activity':
      return <ClockIcon class="size-5" />;
    case 'network':
      return <GlobeIcon class="size-5" />;
    case 'wifi':
      return <WifiIcon class="size-5" />;
    case 'iptv':
      return <TvIcon class="size-5" />;
    case 'devices':
      return <DevicesIcon class="size-5" />;
    case 'safeshield':
      return <ShieldIcon class="size-5" />;
    case 'smarthome':
      return <SunIcon class="size-5" />;
    case 'netwatch':
      return <NetworkNodesIcon class="size-5" />;
    case 'rules':
      return <UserIcon class="size-5" />;
    case 'account':
      return <KeyIcon class="size-5" />;
    case 'apps':
      return <AppsIcon class="size-5" />;
    case 'system':
      return <UpdateIcon class="size-5" />;
    case 'settings':
      return <SettingsIcon class="size-5" />;
  }
}

function ThemeIcon({ theme }: { theme: 'dark' | 'light' }) {
  return theme === 'dark' ? <SunIcon class="size-5" /> : <MoonIcon class="size-5" />;
}

function themeActionLabel(theme: 'dark' | 'light'): string {
  return theme === 'dark' ? '라이트 모드' : '다크 모드';
}

function navigationClass(active: boolean, collapsed = false, routeName?: AppRoute): string {
  const baseSpacing = collapsed ? 'justify-center px-2' : 'gap-3 px-3';
  if (active) {
    return `relative flex min-h-11 min-w-0 items-center rounded-xl py-2.5 text-sm font-extrabold no-underline transition ${baseSpacing} bg-teal-50 text-teal-800 ring-1 ring-inset ring-teal-200`;
  }

  if (routeName === 'apps') {
    return `ssh-apps-nav-link relative flex min-h-11 min-w-0 items-center rounded-xl py-2.5 text-sm font-extrabold no-underline transition ${baseSpacing}`;
  }

  return `relative flex min-h-11 min-w-0 items-center rounded-xl py-2.5 text-sm font-extrabold text-slate-600 no-underline transition ${baseSpacing} hover:bg-slate-50 hover:text-slate-950`;
}

function navigationDescription(routeName: AppRoute): string | null {
  if (routeName === 'apps') {
    return '앱으로 확장하기';
  }

  return null;
}

function NavigationItems({
  accountRegistered,
  collapsed = false,
  route,
  updateCount,
  appsUpdateCount,
  demo = false,
}: {
  demo?: boolean;
  accountRegistered: boolean | null;
  collapsed?: boolean;
  route: AppRoute;
  updateCount: number;
  appsUpdateCount: number;
}) {
  return (
    <div class={collapsed ? 'space-y-3' : 'space-y-5'}>
      {NAVIGATION_GROUPS.filter((group) => !demo || group.routes.some((name) => DEMO_ROUTES.includes(name))).map((group, groupIndex) => (
        <section
          aria-label={group.label}
          class={
            collapsed && groupIndex > 0 ? 'border-t border-slate-100 pt-3' : undefined
          }
          key={group.label}
        >
          {collapsed ? null : (
            <p class="mb-2 px-3 text-[0.65rem] font-black uppercase tracking-[0.18em] text-slate-400">
              {group.label}
            </p>
          )}
          <div class="space-y-1">
            {group.routes.filter((name) => !demo || DEMO_ROUTES.includes(name)).map((routeName) => {
              const item = ROUTE_BY_NAME[routeName];
              const active = route === routeName;
              return (
                <a
                  aria-current={active ? 'page' : undefined}
                  aria-label={routeName === 'account' && accountRegistered === false
                    ? `${item.label} (계정 연결 필요)`
                    : routeName === 'apps' && appsUpdateCount > 0
                    ? `${item.label} (업데이트 ${appsUpdateCount}개)`
                    : collapsed ? item.label : undefined}
                  class={navigationClass(active, collapsed, routeName)}
                  href={item.hash}
                  key={routeName}
                  title={routeName === 'account' && accountRegistered === false
                    ? 'SmartSafeHub 계정 연결 필요'
                    : routeName === 'apps' && appsUpdateCount > 0
                    ? `업데이트할 수 있는 앱 ${appsUpdateCount}개`
                    : collapsed ? item.label : undefined}
                >
                  <span
                    class={`grid size-9 shrink-0 place-items-center rounded-lg ${
                      active ? 'bg-teal-700 text-white' : 'bg-slate-100 text-slate-500'
                    }`}
                  >
                    <NavigationIcon route={routeName} />
                  </span>
                  {collapsed ? null : (
                    <span class="flex min-w-0 flex-1 items-center gap-2">
                      <span class="min-w-0 flex-1">
                        <span class="block truncate">{item.label}</span>
                        {navigationDescription(routeName) ? (
                          <span class="ssh-apps-nav-description mt-0.5 block truncate text-[11px] font-semibold tracking-normal">
                            {navigationDescription(routeName)}
                          </span>
                        ) : null}
                      </span>
                      {routeName === 'iptv' ? (
                        <span class="rounded-full border border-amber-300 bg-amber-100 px-1.5 py-0.5 text-[9px] font-black uppercase tracking-[0.08em] text-amber-800">
                          Beta
                        </span>
                      ) : null}
                    </span>
                  )}
                  {collapsed && routeName === 'iptv' ? (
                    <span
                      aria-label="Beta 기능"
                      class="absolute right-0.5 top-0.5 inline-flex size-5 items-center justify-center rounded-full border border-amber-300 bg-amber-100 text-[13px] font-extrabold leading-none text-amber-900 shadow-sm ring-2 ring-white"
                    >
                      β
                    </span>
                  ) : null}
                  {routeName === 'account' && accountRegistered === false ? (
                    <span
                      aria-label="계정 연결 필요"
                      class={`ssh-account-nav-dot ${collapsed ? 'ssh-account-nav-dot-collapsed' : ''}`}
                      aria-hidden="true"
                      title="계정 연결 필요"
                    />
                  ) : null}
                  {routeName === 'apps' && appsUpdateCount > 0 ? (
                    <span aria-hidden="true" class="ssh-update-nav-badge" data-collapsed={collapsed ? 'true' : 'false'}>
                      {appsUpdateCount}
                    </span>
                  ) : null}
                  {routeName === 'system' && updateCount > 0 ? (
                    collapsed ? (
                      <span
                        aria-label={`${updateCount}개의 업데이트 유형`}
                        class="ssh-update-nav-badge"
                        data-collapsed="true"
                      >
                        {updateCount}
                      </span>
                    ) : (
                      <span class="ssh-update-nav-badge" data-collapsed="false">
                        {updateCount}
                      </span>
                    )
                  ) : null}
                </a>
              );
            })}
          </div>
        </section>
      ))}
    </div>
  );
}

export function ProductNavigation({
  accountRegistered,
  collapsed,
  loading,
  onRefresh,
  onToggleCollapsed,
  onToggleTheme,
  refreshing,
  route,
  theme,
  title,
  updateCount,
  appsUpdateCount,
  demo = false,
}: ProductNavigationProps) {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);
  const themeLabel = themeActionLabel(theme);

  useEffect(() => {
    setMobileMenuOpen(false);
  }, [route]);

  useEffect(() => {
    if (!mobileMenuOpen) {
      return undefined;
    }

    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setMobileMenuOpen(false);
      }
    };

    window.addEventListener('keydown', closeOnEscape);
    return () => window.removeEventListener('keydown', closeOnEscape);
  }, [mobileMenuOpen]);

  return (
    <>
      <nav
        aria-label="SmartSafeHub 모바일 메뉴"
        class="ssh-mobile-navigation sticky top-0 z-40 border-b border-slate-200 bg-white/95 px-4 shadow-sm shadow-slate-900/5 backdrop-blur md:hidden"
      >
        <div class="flex min-h-16 items-center justify-between gap-3">
          <a class="flex min-w-0 items-center gap-3 no-underline" href="#home">
            <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-slate-950 text-teal-300">
              <ShieldIcon class="size-5" />
            </span>
            <span class="min-w-0">
              <strong class="block truncate text-sm font-black text-slate-950">SmartSafeHub</strong>
              <span class="block truncate text-xs font-semibold text-slate-500">{title}</span>
            </span>
          </a>
          <div class="flex shrink-0 items-center gap-2">
            <button
              aria-label={`${themeLabel}로 전환`}
              class="inline-flex size-11 shrink-0 items-center justify-center rounded-xl border border-slate-200 bg-white text-slate-600 transition hover:border-slate-300 hover:bg-slate-50 hover:text-teal-700 focus:outline-none focus-visible:ring-4 focus-visible:ring-teal-100"
              onClick={onToggleTheme}
              title={themeLabel}
              type="button"
            >
              <ThemeIcon theme={theme} />
            </button>
            <button
              aria-busy={refreshing}
              aria-label={refreshing ? '새로고침 중' : '현재 화면 새로고침'}
              class={`inline-flex size-11 shrink-0 items-center justify-center rounded-xl border border-slate-200 bg-white transition hover:border-slate-300 hover:bg-slate-50 hover:text-teal-700 focus:outline-none focus-visible:ring-4 focus-visible:ring-teal-100 disabled:cursor-wait disabled:opacity-60 ${
                refreshing ? 'text-teal-700' : 'text-slate-600'
              }`}
              disabled={loading || refreshing}
              onClick={onRefresh}
              title={refreshing ? '새로고침 중' : '새로고침'}
              type="button"
            >
              {refreshing ? (
                <ReloadIcon class="size-5 animate-spin" />
              ) : (
                <ReloadIcon class="size-5" />
              )}
            </button>
            <button
              aria-controls="smartsafehub-mobile-menu"
              aria-expanded={mobileMenuOpen}
              aria-label={mobileMenuOpen ? '모바일 메뉴 닫기' : '모바일 메뉴 열기'}
              class="inline-flex size-11 shrink-0 items-center justify-center rounded-xl border border-slate-200 bg-white text-slate-700 transition hover:bg-slate-50 focus:outline-none focus-visible:ring-4 focus-visible:ring-teal-100"
              onClick={() => setMobileMenuOpen((open) => !open)}
              type="button"
            >
              {mobileMenuOpen ? <CloseIcon class="size-5" /> : <MenuIcon class="size-5" />}
            </button>
          </div>
        </div>

        {mobileMenuOpen ? (
          <div class="ssh-mobile-menu border-t border-slate-100 py-4" id="smartsafehub-mobile-menu">
            <NavigationItems accountRegistered={accountRegistered} demo={demo} route={route} updateCount={updateCount} appsUpdateCount={appsUpdateCount} />
            {!demo ? <div class="mt-5 space-y-1 border-t border-slate-100 pt-4">
              <a
                class={`${navigationClass(false)} text-rose-700 hover:bg-rose-50 hover:text-rose-800`}
                href={luciAdminUrl('/admin/logout')}
              >
                <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-rose-50 text-rose-600">
                  <LogOutIcon class="size-5" />
                </span>
                로그아웃
              </a>
            </div> : null}
          </div>
        ) : null}
      </nav>

      <aside
        class="hidden min-h-screen border-r border-slate-200 bg-white md:flex md:flex-col"
        data-collapsed={collapsed ? 'true' : 'false'}
      >
        <div class="sticky top-0 flex h-screen flex-col">
          <div
            class={`flex h-[4.5rem] min-h-[4.5rem] shrink-0 items-center border-b border-slate-100 ${
              collapsed ? 'justify-center px-2' : 'gap-3 px-4'
            }`}
          >
            <a
              aria-label="SmartSafeHub Dashboard"
              class={`flex items-center no-underline ${
                collapsed ? 'justify-center' : 'min-w-0 flex-1 gap-3'
              }`}
              href="#home"
              title={collapsed ? 'SmartSafeHub' : undefined}
            >
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-slate-950 text-teal-300 shadow-sm shadow-slate-950/10">
                <ShieldIcon class="size-5" />
              </span>
              {collapsed ? null : (
                <div class="min-w-0">
                  <strong class="block truncate text-sm font-black tracking-tight text-slate-950">
                    SmartSafeHub
                  </strong>
                  <span class="block text-[0.68rem] font-bold uppercase tracking-[0.14em] text-slate-400">
                    Home Gateway
                  </span>
                </div>
              )}
            </a>
            <button
              aria-controls="smartsafehub-desktop-navigation"
              aria-expanded={!collapsed}
              aria-label={collapsed ? '사이드바 펼치기' : '사이드바 접기'}
              class="ssh-sidebar-toggle absolute right-0 top-[4.5rem] z-20 inline-flex size-7 translate-x-1/2 -translate-y-1/2 shrink-0 items-center justify-center rounded-full transition focus:outline-none focus-visible:ring-4 focus-visible:ring-teal-100"
              onClick={onToggleCollapsed}
              title={collapsed ? '사이드바 펼치기' : '사이드바 접기'}
              type="button"
            >
              {collapsed ? (
                <PanelLeftOpenIcon class="size-4" />
              ) : (
                <PanelLeftCloseIcon class="size-4" />
              )}
            </button>
          </div>
          <nav
            aria-label="SmartSafeHub 메뉴"
            class={`flex-1 overflow-y-auto py-5 ${collapsed ? 'px-2' : 'px-3'}`}
            id="smartsafehub-desktop-navigation"
          >
            <NavigationItems accountRegistered={accountRegistered} collapsed={collapsed} demo={demo} route={route} updateCount={updateCount} appsUpdateCount={appsUpdateCount} />
          </nav>
          {!demo ? <div class={`border-t border-slate-100 ${collapsed ? 'p-2' : 'p-3'}`}>
            <a
              aria-label="SmartSafeHub에서 로그아웃"
              class={`${navigationClass(false, collapsed)} mt-1 text-rose-700 hover:bg-rose-50 hover:text-rose-800`}
              href={luciAdminUrl('/admin/logout')}
              title={collapsed ? '로그아웃' : undefined}
            >
              <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-rose-50 text-rose-600">
                <LogOutIcon class="size-5" />
              </span>
              {collapsed ? null : '로그아웃'}
            </a>
          </div> : null}
        </div>
      </aside>
    </>
  );
}
