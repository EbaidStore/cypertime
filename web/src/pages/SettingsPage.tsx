import { useCallback, useEffect, useState } from 'react'
import { api, auth, dateOf, type Settings, type Shop, type User } from '../api'
import { Modal, toast, ResponsiveTable, Icon } from '../components/ui'

const permList = [
  { key: 'sessions', label: 'فتح وإدارة الجلسات' },
  { key: 'items', label: 'إضافة مشروبات على الجلسة' },
  { key: 'invoices', label: 'إصدار الفواتير' },
  { key: 'menu', label: 'المشروبات والأسعار والمخزون' },
  { key: 'devices', label: 'الأجهزة والربط' },
  { key: 'revenue', label: 'شاشة الإيراد' },
  { key: 'staff', label: 'إدارة الموظفين' },
  { key: 'settings', label: 'إعدادات المحل' }
]

const planLabel: Record<string, string> = { trial: 'تجربة', basic: 'أساسي', pro: 'برو' }

export default function SettingsPage() {
  const [settings, setSettings] = useState<Settings | null>(null)
  const [shop, setShop] = useState<Shop | null>(auth.shop)
  const [users, setUsers] = useState<User[]>([])
  const [form, setForm] = useState({ shopName: '', defaultMinutes: 60, powerAction: 'rest_mode', autoLock: true, closeGame: true, publicBaseUrl: '', leaseSeconds: 300 })
  const [editing, setEditing] = useState<User | 'new' | null>(null)
  const [devices, setDevices] = useState<{ id: number; user: string; label: string; since: string; hint: string; current: boolean }[]>([])

  const user = auth.user
  const canStaff = user?.role === 'owner' || (user?.permissions ?? []).includes('staff')
  const canSettings = user?.role === 'owner' || (user?.permissions ?? []).includes('settings')

  const loadDevices = useCallback(() => {
    api<{ id: number; user: string; label: string; since: string; hint: string; current: boolean }[]>('/api/auth/devices')
      .then(setDevices).catch(() => {})
  }, [])

  useEffect(() => { if (user?.role === 'owner') loadDevices() }, [loadDevices, user?.role])

  async function revokeDevice(id: number) {
    try {
      await api(`/api/auth/devices/${id}/revoke`, { method: 'POST', body: {} })
      toast('الجهاز اتشال')
      loadDevices()
    } catch (e: any) { toast(e.message, 'error') }
  }

  const load = useCallback(() => {
    api<Settings>('/api/settings').then((s) => {
      setSettings(s)
      setForm({ shopName: s.shopName, defaultMinutes: s.defaultMinutes, powerAction: s.powerAction, autoLock: s.autoLock, closeGame: s.closeGame, publicBaseUrl: s.publicBaseUrl ?? '', leaseSeconds: s.leaseSeconds ?? 300 })
    }).catch(() => {})
    api<{ shop: Shop | null }>('/api/auth/me').then((r) => setShop(r.shop)).catch(() => {})
    if (canStaff) api<User[]>('/api/users').then(setUsers).catch(() => {})
  }, [canStaff])
  useEffect(() => { load() }, [load])

  async function save() {
    try { await api('/api/settings', { method: 'PUT', body: form }); toast('الإعدادات اتحفظت'); load() }
    catch (e: any) { toast(e.message, 'error') }
  }

  const staffColumns = [
    { key: 'name', label: 'الاسم', render: (u: User) => <b>{u.fullName}</b> },
    { key: 'username', label: 'اسم الدخول', render: (u: User) => <span className="mono">{u.username}</span> },
    {
      key: 'role', label: 'الصلاحية',
      render: (u: User) => <span className={`badge ${u.role === 'owner' ? 'green' : 'blue'}`}>{u.role === 'owner' ? 'مالك' : 'موظف'}</span>
    },
    {
      key: 'perms', label: 'الأذونات',
      render: (u: User) => u.role === 'owner'
        ? <span className="hint">كل حاجة</span>
        : <span className="hint">{(u.permissions ?? []).length} صلاحية</span>
    },
    { key: 'active', label: 'الحالة', render: (u: User) => (u.active ? 'شغال' : 'موقوف') },
    {
      key: 'act', label: '',
      render: (u: User) => canStaff ? <button className="btn sm" onClick={(e) => { e.stopPropagation(); setEditing(u) }}>تعديل</button> : null
    }
  ]

  return (
    <>
      {shop && (
        <div className="card" style={{ marginBottom: 16 }}>
          <div className="card-head">
            <h3>الاشتراك</h3>
            <div className="right">
              <span className={`badge ${shop.status === 'active' ? 'green' : 'red'}`}>{shop.status === 'active' ? 'شغال' : 'موقوف'}</span>
              <span className="badge blue">{planLabel[shop.plan] ?? shop.plan}</span>
            </div>
          </div>
          <div className="card-body" style={{ display: 'flex', gap: 26, flexWrap: 'wrap', fontSize: 13 }}>
            <div><div className="hint">المحل</div><b>{shop.name}</b></div>
            <div><div className="hint">ينتهي في</div><b>{dateOf(shop.expiresAt)}</b></div>
            <div><div className="hint">باقي</div><b>{shop.daysLeft ?? '—'} يوم</b></div>
          </div>
        </div>
      )}

      <div className="card" style={{ marginBottom: 16 }}>
        <div className="card-head"><h3>إعدادات المحل</h3></div>
        <div className="card-body">
          <div className="row">
            <div className="field"><label>اسم المحل</label>
              <input className="input" value={form.shopName} onChange={(e) => setForm({ ...form, shopName: e.target.value })} /></div>
            <div className="field"><label>المدة الافتراضية (دقيقة)</label>
              <input className="input" type="number" value={form.defaultMinutes} onChange={(e) => setForm({ ...form, defaultMinutes: Number(e.target.value) })} /></div>
            <div className="field"><label>آخر الجلسة يعمل إيه</label>
              <select className="select" value={form.powerAction} onChange={(e) => setForm({ ...form, powerAction: e.target.value })}>
                <option value="rest_mode">سكون (Rest Mode)</option>
                <option value="turn_off">إطفاء</option>
                <option value="none">يسيب الجهاز زي ما هو</option>
              </select></div>
          </div>
          <div className="row">
            <div className="field"><label>عنوان السيرفر العام (لو مفيش كمبيوتر في المحل)</label>
              <input className="input mono" placeholder="https://shop.example.com" value={form.publicBaseUrl}
                onChange={(e) => setForm({ ...form, publicBaseUrl: e.target.value })} /></div>
            <div className="field" style={{ maxWidth: 200 }}><label>مهلة السماح (ثانية)</label>
              <input className="input" type="number" value={form.leaseSeconds}
                onChange={(e) => setForm({ ...form, leaseSeconds: Number(e.target.value) })} /></div>
          </div>
          <div className="hint" style={{ marginBottom: 14 }}>
            لو حطيت عنوان عام، البايلود بياخد منه النبضات بدل عنوان الشبكة المحلية. مهلة السماح = قد إيه الجهاز يفضل شغال لو النت قطع قبل ما يقفل الجلسة (300 ثانية = 5 دقايق).
          </div>
          <div style={{ display: 'flex', gap: 18, marginBottom: 14, flexWrap: 'wrap' }}>
            <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}>
              <input type="checkbox" checked={form.autoLock} onChange={(e) => setForm({ ...form, autoLock: e.target.checked })} />
              اقفل الدراع لوحده أول ما الوقت يخلص
            </label>
            <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}>
              <input type="checkbox" checked={form.closeGame} onChange={(e) => setForm({ ...form, closeGame: e.target.checked })} />
              اقفل اللعبة عند نهاية الوقت
            </label>
          </div>
          <button className="btn primary" onClick={save} disabled={!canSettings}>حفظ الإعدادات</button>
          {!canSettings && <div className="hint" style={{ marginTop: 8 }}>التعديل محتاج صلاحية الإعدادات.</div>}
        </div>
      </div>

      <div className="card" style={{ marginBottom: 16 }}>
        <div className="card-head"><h3>الربط مع الأجهزة</h3></div>
        <div className="card-body" style={{ fontSize: 13, color: 'var(--ink-soft)', lineHeight: 2 }}>
          <div>عنوان استقبال النبضات: <span className="mono">{settings?.agentUrl}</span></div>
          <div>IP السيستم على الشبكة: <span className="mono">{settings?.lanIp}</span> · البورت <span className="mono">{settings?.port}</span></div>
          <div>المنطقة الزمنية: <span className="mono">{settings?.timezone}</span></div>
          <div className="hint">افتح البورت في جدار الحماية وخلي IP الكمبيوتر ثابت من الراوتر.</div>
        </div>
      </div>

      {user?.role === 'owner' && (
        <div className="card">
          <div className="card-head">
            <h3>الأجهزة الداخلة</h3>
            <div className="right"><span className="hint">{devices.length} جهاز</span></div>
          </div>
          <ResponsiveTable
            columns={[
              { key: 'user', label: 'المستخدم' },
              { key: 'label', label: 'الجهاز', render: (d: any) => <span>{d.label}{d.current ? ' · الجهاز ده' : ''}</span> },
              { key: 'since', label: 'داخل من', render: (d: any) => dateOf(d.since) },
              { key: 'act', label: '', render: (d: any) => d.current ? null : (
                  <button className="btn sm danger" onClick={() => revokeDevice(d.id)}>اطرد الجهاز</button>
                ) }
            ]}
            rows={devices}
            empty="مفيش أجهزة داخلة"
          />
        </div>
      )}

      {canStaff && (
        <div className="card">
          <div className="card-head">
            <h3>الموظفين</h3>
            <div className="right">
              <button className="btn primary sm" onClick={() => setEditing('new')}><Icon name="plus" size={14} /> موظف جديد</button>
            </div>
          </div>
          <ResponsiveTable columns={staffColumns} rows={users} empty="مفيش موظفين" />
        </div>
      )}

      {editing && (
        <StaffModal user={editing === 'new' ? null : editing} onClose={() => setEditing(null)}
          onSaved={() => { setEditing(null); load() }} />
      )}
    </>
  )
}

function StaffModal({ user, onClose, onSaved }: { user: User | null; onClose: () => void; onSaved: () => void }) {
  const [form, setForm] = useState({
    fullName: user?.fullName ?? '',
    username: user?.username ?? '',
    password: '',
    role: user?.role === 'owner' ? 'owner' : 'cashier',
    active: user?.active ?? true,
    permissions: user?.permissions ?? ['sessions', 'items', 'invoices']
  })
  const [busy, setBusy] = useState(false)

  function togglePerm(key: string) {
    setForm((f) => ({
      ...f,
      permissions: f.permissions.includes(key) ? f.permissions.filter((p) => p !== key) : [...f.permissions, key]
    }))
  }

  async function save() {
    setBusy(true)
    try {
      const body = {
        fullName: form.fullName, username: form.username, role: form.role,
        active: form.active, permissions: form.permissions,
        password: form.password || null
      }
      if (user) await api(`/api/users/${user.id}`, { method: 'PUT', body })
      else await api('/api/users', { method: 'POST', body })
      toast('اتحفظ')
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title={user ? `تعديل ${user.fullName}` : 'موظف جديد'} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>حفظ</button>
      </>}>
      <div className="row">
        <div className="field"><label>الاسم</label>
          <input className="input" value={form.fullName} onChange={(e) => setForm({ ...form, fullName: e.target.value })} /></div>
        <div className="field"><label>اسم الدخول</label>
          <input className="input mono" value={form.username} disabled={!!user}
            onChange={(e) => setForm({ ...form, username: e.target.value })} /></div>
      </div>
      <div className="row">
        <div className="field"><label>{user ? 'كلمة سر جديدة (اختياري)' : 'كلمة السر'}</label>
          <input className="input mono" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} /></div>
        <div className="field"><label>الصلاحية</label>
          <select className="select" value={form.role} onChange={(e) => setForm({ ...form, role: e.target.value })}>
            <option value="cashier">موظف</option><option value="owner">مالك</option>
          </select></div>
      </div>

      {form.role !== 'owner' && (
        <div className="field">
          <label>الأذونات</label>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
            {permList.map((p) => (
              <label key={p.key} style={{ display: 'flex', gap: 7, alignItems: 'center', fontSize: 12.5, background: '#f8fafc', padding: '8px 10px', borderRadius: 10 }}>
                <input type="checkbox" checked={form.permissions.includes(p.key)} onChange={() => togglePerm(p.key)} />
                {p.label}
              </label>
            ))}
          </div>
        </div>
      )}

      <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}>
        <input type="checkbox" checked={form.active} onChange={(e) => setForm({ ...form, active: e.target.checked })} />
        الحساب شغال
      </label>
    </Modal>
  )
}
