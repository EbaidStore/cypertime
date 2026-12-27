import { useEffect, useState } from 'react'
import { Route, Routes, Navigate, NavLink, useLocation, useNavigate } from 'react-router-dom'
import { api, auth, type Summary } from './api'
import { Icon, Toasts } from './components/ui'
import { getTheme, toggleTheme } from './theme'
import Login from './pages/Login'
import Board from './pages/Board'
import MenuPage from './pages/Menu'
import Invoices from './pages/Invoices'
import RevenuePage from './pages/Revenue'
import Devices from './pages/Devices'
import Alerts from './pages/Alerts'
import SettingsPage from './pages/SettingsPage'
import Platform from './pages/Platform'

const titles: Record<string, { title: string; sub: string }> = {
  '/': { title: 'لوحة الأجهزة', sub: 'كل الأجهزة والجلسات في شاشة واحدة' },
  '/menu': { title: 'المشروبات والمخزون', sub: 'الأسعار والكميات المتاحة' },
  '/invoices': { title: 'الفواتير', sub: 'كل فاتورة اتعملت وبتفاصيلها' },
  '/revenue': { title: 'الإيراد', sub: 'إيراد اليوم والأيام اللي فاتت' },
  '/devices': { title: 'الأجهزة والربط', sub: 'ربط البلايستيشن بالسيستم' },
  '/alerts': { title: 'الإنذارات', sub: 'أي جهاز فصل أو جلسة اتقفلت لوحدها' },
  '/settings': { title: 'الإعدادات', sub: 'بيانات المحل والموظفين والاشتراك' },
  '/platform': { title: 'لوحة المالك', sub: 'المحلات والاشتراكات' }
}

const allNav = [
  { to: '/', label: 'الأجهزة', icon: 'grid', perm: '' },
  { to: '/menu', label: 'المشروبات', icon: 'cup', perm: 'menu' },
  { to: '/invoices', label: 'الفواتير', icon: 'receipt', perm: 'invoices' },
  { to: '/revenue', label: 'الإيراد', icon: 'chart', perm: 'revenue' },
  { to: '/devices', label: 'الربط', icon: 'monitor', perm: 'devices' },
  { to: '/alerts', label: 'الإنذارات', icon: 'bell', perm: '' },
  { to: '/settings', label: 'الإعدادات', icon: 'gear', perm: '' }
]

function Layout({ children }: { children: React.ReactNode }) {
  const loc = useLocation()
  const navTo = useNavigate()
  const [alarms, setAlarms] = useState(0)
  const [now, setNow] = useState(new Date())
  const [theme, setTheme] = useState(getTheme())
  const [serverDown, setServerDown] = useState(false)
  const user = auth.user
  const shop = auth.shop
  const meta = titles[loc.pathname] ?? titles['/']

  const can = (p: string) => !p || user?.role === 'owner' || (user?.permissions ?? []).includes(p)
  const nav = allNav.filter((n) => can(n.perm))

  useEffect(() => {
    const t = setInterval(() => setNow(new Date()), 1000)
    return () => clearInterval(t)
  }, [])

  useEffect(() => {
    let failures = 0
    const load = () => api<Summary>('/api/reports/summary')
      .then((s) => { setAlarms(s.openAlarms); failures = 0; setServerDown(false) })
      .catch(() => { failures += 1; if (failures >= 2) setServerDown(true) })
    load()
    const t = setInterval(load, 5000)
    return () => clearInterval(t)
  }, [])

  async function logout() {
    try { await api('/api/auth/logout', { method: 'POST', body: {} }) } catch { }
    auth.clear()
    navTo('/login', { replace: true })
  }

  return (
    <div className="app">
      <aside className="sidebar">
        <div className="brand">
          <div className="brand-mark">ت</div>
          <div className="brand-text">
            <b>{shop?.name ?? 'سيبر تايم'}</b>
            <span>نظام إدارة الكافيه</span>
          </div>
        </div>
        <nav className="nav">
          {nav.map((n) => (
            <NavLink key={n.to} to={n.to} end={n.to === '/'} className={({ isActive }) => `nav-item ${isActive ? 'active' : ''}`}>
              <Icon name={n.icon} />
              <span>{n.label}</span>
              {n.to === '/alerts' && alarms > 0 && <span className="count">{alarms}</span>}
            </NavLink>
          ))}
        </nav>
        <div className="side-foot">
          <div className="side-user">
            <div className="avatar">{(user?.fullName ?? '؟').slice(0, 1)}</div>
            <div>
              <b>{user?.fullName}</b>
              <span>{user?.role === 'owner' ? 'مالك' : 'موظف'}</span>
            </div>
            <button className="logout" onClick={logout} title="خروج"><Icon name="logout" size={16} /></button>
          </div>
        </div>
      </aside>

      <main className="main">
        <header className="topbar">
          <div>
            <h1>{meta.title}</h1>
            <div className="sub">{meta.sub}</div>
          </div>
          <div className="topbar-right">
            <span className="pill"><span className={`dot ${alarms > 0 ? 'red' : ''}`} />{alarms > 0 ? `${alarms} إنذار` : 'كله تمام'}</span>
            <span className="pill mono">{now.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit', second: '2-digit' })}</span>
            <button className="theme-toggle" title="الوضع الليلي / النهاري"
              onClick={() => setTheme(toggleTheme())}>
              <Icon name={theme === 'dark' ? 'sun' : 'moon'} size={17} />
            </button>
            <button className="btn ghost icon only-mobile" onClick={logout} title="خروج"><Icon name="logout" size={17} /></button>
          </div>
        </header>
        <div className="content">
          {serverDown && (
            <div className="offline-bar">
              <Icon name="warn" size={16} />
              <span>النت واقف أو السيرفر مش بيرد. الأجهزة بتكمل بالوقت اللي على الجهاز نفسه، وبعد مهلة السماح الجلسة بتقفل لوحدها. متعملش فاتورة غير لما الاتصال يرجع.</span>
            </div>
          )}
          {children}
        </div>
      </main>
      <Toasts />
    </div>
  )
}

function RequireAuth({ children }: { children: React.ReactNode }) {
  if (!auth.token) return <Navigate to="/login" replace />
  return <>{children}</>
}

export default function App() {
  const user = auth.user
  const isPlatform = user?.role === 'platform'

  return (
    <Routes>
      <Route path="/login" element={<Login />} />
      {isPlatform ? (
        <Route path="/*" element={<RequireAuth><Platform /></RequireAuth>} />
      ) : (
        <Route path="/*" element={
          <RequireAuth>
            <Layout>
              <Routes>
                <Route path="/" element={<Board />} />
                <Route path="/menu" element={<MenuPage />} />
                <Route path="/invoices" element={<Invoices />} />
                <Route path="/revenue" element={<RevenuePage />} />
                <Route path="/devices" element={<Devices />} />
                <Route path="/alerts" element={<Alerts />} />
                <Route path="/settings" element={<SettingsPage />} />
                <Route path="*" element={<Navigate to="/" replace />} />
              </Routes>
            </Layout>
          </RequireAuth>
        } />
      )}
    </Routes>
  )
}
