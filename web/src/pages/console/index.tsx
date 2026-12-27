import { useCallback, useEffect, useState } from 'react'
import { api, auth } from '../../api'
import { Icon, Toasts, toast } from '../../components/ui'
import { getTheme, toggleTheme } from '../../theme'
import type { PlanRow, PlatformSummary, ShopRow, ShopState } from './types'
import { egp } from './types'
import Overview from './Overview'
import Shops from './Shops'
import Codes from './Codes'
import Payments from './Payments'
import PlansView from './PlansView'
import SettingsView from './SettingsView'

export type View = 'overview' | 'shops' | 'codes' | 'payments' | 'plans' | 'settings'

const meta: Record<View, { title: string; sub: string; icon: string }> = {
  overview: { title: 'نظرة عامة', sub: 'المحلات والاشتراكات والإيراد في شاشة واحدة', icon: 'grid' },
  shops: { title: 'المحلات', sub: 'كل محل وخطته وحالته واشتراكه', icon: 'users' },
  codes: { title: 'أكواد التفعيل', sub: 'أصدر كود لمحل وتابع اللي استخدم واللي لسه', icon: 'receipt' },
  payments: { title: 'المدفوعات', sub: 'اللي اتباع فعلاً: اشتراكات جديدة وتجديدات وأكواد', icon: 'chart' },
  plans: { title: 'الخطط والأسعار', sub: 'اللي بتقدر تبيعه وحد الأجهزة في كل خطة', icon: 'money' },
  settings: { title: 'الإعدادات', sub: 'حساب مالك النظام والسيرفر', icon: 'gear' }
}

export default function Platform() {
  const [view, setView] = useState<View>('overview')
  const [shops, setShops] = useState<ShopRow[]>([])
  const [summary, setSummary] = useState<PlatformSummary | null>(null)
  const [plans, setPlans] = useState<PlanRow[]>([])
  const [shopFilter, setShopFilter] = useState<ShopState | 'all'>('all')
  const [refreshKey, setRefreshKey] = useState(0)
  const [loading, setLoading] = useState(true)
  const [theme, setTheme] = useState(getTheme())
  const user = auth.user

  const load = useCallback(() => {
    api<ShopRow[]>('/api/platform/shops').then(setShops).catch((e) => toast(e.message, 'error'))
    api<PlatformSummary>('/api/platform/summary').then(setSummary).catch(() => {})
    api<PlanRow[]>('/api/platform/plans').then(setPlans).catch(() => {})
    setRefreshKey((n) => n + 1)
    setLoading(false)
  }, [])

  useEffect(() => { load() }, [load])

  function logout() {
    api('/api/auth/logout', { method: 'POST', body: {} }).catch(() => {})
    auth.clear()
    location.href = '/platform/login'
  }

  function go(next: View, filter?: ShopState | 'all') {
    if (filter) setShopFilter(filter)
    setView(next)
  }

  const counts = {
    shops: summary?.shops ?? shops.filter((s) => !s.archived).length,
    expiring: summary?.expiringSoon ?? 0,
    expired: summary?.expired ?? 0,
    suspended: summary?.suspended ?? 0,
    codes: summary?.codesUnused ?? 0
  }

  const nav: { id: View; label: string; icon: string; badge?: number }[] = [
    { id: 'overview', label: 'نظرة عامة', icon: 'grid' },
    { id: 'shops', label: 'المحلات', icon: 'users', badge: counts.shops },
    { id: 'codes', label: 'أكواد التفعيل', icon: 'receipt', badge: counts.codes },
    { id: 'payments', label: 'المدفوعات', icon: 'chart' },
    { id: 'plans', label: 'الخطط', icon: 'money' },
    { id: 'settings', label: 'الإعدادات', icon: 'gear' }
  ]

  return (
    <div className="console">
      <aside className="cside">
        <div className="cbrand">
          <div className="cbrand-mark">ت</div>
          <div className="cbrand-text">
            <b>سيبر تايم</b>
            <span>لوحة مالك النظام</span>
          </div>
        </div>

        <nav className="cnav">
          {nav.map((n) => (
            <button key={n.id} className={`cnav-item ${view === n.id ? 'active' : ''}`} onClick={() => go(n.id)}>
              <Icon name={n.icon} size={18} />
              <span>{n.label}</span>
              {n.badge !== undefined && n.badge > 0 && <b className="cnav-count">{n.badge}</b>}
            </button>
          ))}
        </nav>

        <div className="cside-foot">
          {(counts.expiring > 0 || counts.expired > 0) && (
            <button className="cside-alert" onClick={() => go('shops', counts.expired > 0 ? 'expired' : 'expiring')}>
              <Icon name="warn" size={16} />
              <span>
                {counts.expired > 0 ? `${counts.expired} محل منتهي` : `${counts.expiring} محل قرب ينتهي`}
              </span>
            </button>
          )}
          <div className="cuser">
            <div className="cavatar">{(user?.fullName ?? '؟').slice(0, 1)}</div>
            <div>
              <b>{user?.fullName}</b>
              <span>مالك النظام</span>
            </div>
            <button className="clogout" onClick={logout} title="خروج"><Icon name="logout" size={16} /></button>
          </div>
        </div>
      </aside>

      <main className="cmain">
        <header className="ctop">
          <div>
            <h1>{meta[view].title}</h1>
            <div className="sub">{meta[view].sub}</div>
          </div>
          <div className="ctop-right">
            <span className="cpill">
              <Icon name="money" size={14} />
              اشتراكات الشهر: <b>{summary ? egp(summary.subscriptionMonth) : '—'}</b>
            </span>
            <button className="btn sm" onClick={load} title="تحديث">
              <Icon name="refresh" size={15} /> تحديث
            </button>
            <button className="theme-toggle" title="الوضع الليلي / النهاري" onClick={() => setTheme(toggleTheme())}>
              <Icon name={theme === 'dark' ? 'sun' : 'moon'} size={17} />
            </button>
          </div>
        </header>

        <div className="cbody">
          {view === 'overview' && (
            <Overview summary={summary} shops={shops} plans={plans} loading={loading} go={go} reload={load} />
          )}
          {view === 'shops' && (
            <Shops shops={shops} plans={plans} filter={shopFilter} setFilter={setShopFilter} reload={load} />
          )}
          {view === 'codes' && <Codes shops={shops} plans={plans} refreshKey={refreshKey} reload={load} />}
          {view === 'payments' && <Payments refreshKey={refreshKey} />}
          {view === 'plans' && <PlansView plans={plans} summary={summary} />}
          {view === 'settings' && <SettingsView summary={summary} />}
        </div>
      </main>

      <Toasts />
    </div>
  )
}
