import { useCallback, useEffect, useRef, useState } from 'react'
import {
  api, money, clock, auth, type Device, type Summary, type MenuItem, type Invoice, type Settings, type Session
} from '../api'
import { Icon, Modal, toast, Empty } from '../components/ui'
import InvoiceModal from '../components/InvoiceModal'

export default function Board() {
  const [devices, setDevices] = useState<Device[]>([])
  const [summary, setSummary] = useState<Summary | null>(null)
  const [settings, setSettings] = useState<Settings | null>(null)
  const [tick, setTick] = useState(Date.now())
  const fetchedAt = useRef(Date.now())
  const [filter, setFilter] = useState<'all' | 'busy' | 'free' | 'offline'>('all')
  const [startFor, setStartFor] = useState<Device | null>(null)
  const [openId, setOpenId] = useState<number | null>(null)
  const [invoice, setInvoice] = useState<Invoice | null>(null)

  const load = useCallback(async () => {
    const [d, s] = await Promise.all([
      api<Device[]>('/api/devices'),
      api<Summary>('/api/reports/summary')
    ])
    setDevices(d)
    setSummary(s)
    fetchedAt.current = Date.now()
  }, [])

  useEffect(() => {
    load().catch((e) => toast(e.message, 'error'))
    const id = setInterval(() => load().catch(() => {}), 2000)
    return () => clearInterval(id)
  }, [load])

  useEffect(() => {
    const id = setInterval(() => setTick(Date.now()), 1000)
    return () => clearInterval(id)
  }, [])

  useEffect(() => { api<Settings>('/api/settings').then(setSettings).catch(() => {}) }, [])

  const live = (d: Device) => {
    if (!d.session) return 0
    const drift = (tick - fetchedAt.current) / 1000
    return Math.max(0, d.session.remainingSeconds - (d.session.state === 'running' ? drift : 0))
  }

  const list = devices.filter((d) =>
    filter === 'all' ? true :
    filter === 'busy' ? d.session != null :
    filter === 'free' ? !d.session && d.online :
    !d.online)

  const openDevice = devices.find((d) => d.id === openId) ?? null

  return (
    <>
      <div className="stats">
        <div className="stat">
          <div className="ic"><Icon name="money" /></div>
          <div className="stat-value">{money(summary?.todayTotal)}</div>
          <div className="stat-label">إيراد اليوم · {summary?.todayInvoices ?? 0} فاتورة</div>
        </div>
        <div className="stat blue">
          <div className="ic"><Icon name="clock" /></div>
          <div className="stat-value">{summary?.activeSessions ?? 0}</div>
          <div className="stat-label">جلسات شغالة دلوقتي</div>
        </div>
        <div className="stat">
          <div className="ic"><Icon name="wifi" /></div>
          <div className="stat-value">{summary?.devicesOnline ?? 0}<small>من {summary?.devicesTotal ?? 0}</small></div>
          <div className="stat-label">جهاز متصل بالشبكة</div>
        </div>
        <div className={`stat ${(summary?.openAlarms ?? 0) > 0 ? 'red' : 'amber'}`}>
          <div className="ic"><Icon name="bell" /></div>
          <div className="stat-value">{summary?.openAlarms ?? 0}</div>
          <div className="stat-label">إنذارات مفتوحة</div>
        </div>
        <div className="stat amber">
          <div className="ic"><Icon name="cup" /></div>
          <div className="stat-value">{summary?.lowStock ?? 0}</div>
          <div className="stat-label">أصناف مخزونها قرب يخلص</div>
        </div>
      </div>

      <div className="section-head">
        <h2>الأجهزة</h2>
        <div className="chips">
          <button className={`chip-btn ${filter === 'all' ? 'active' : ''}`} onClick={() => setFilter('all')}>الكل</button>
          <button className={`chip-btn ${filter === 'busy' ? 'active' : ''}`} onClick={() => setFilter('busy')}>شغال</button>
          <button className={`chip-btn ${filter === 'free' ? 'active' : ''}`} onClick={() => setFilter('free')}>متاح</button>
          <button className={`chip-btn ${filter === 'offline' ? 'active' : ''}`} onClick={() => setFilter('offline')}>غير متصل</button>
        </div>
      </div>

      {list.length === 0 ? (
        <div className="card"><Empty text="مفيش أجهزة في الفلتر ده" /></div>
      ) : (
        <div className="grid-devices">
          {list.map((d) => (
            <DeviceCard key={d.id} device={d} remaining={live(d)} onStart={() => setStartFor(d)} onOpen={() => setOpenId(d.id)} />
          ))}
        </div>
      )}

      {startFor && (
        <StartModal device={startFor} onClose={() => setStartFor(null)}
          onDone={() => { setStartFor(null); load().catch(() => {}) }} />
      )}

      {openDevice && openDevice.session && (
        <SessionDrawer device={openDevice} remaining={live(openDevice)} settings={settings}
          onClose={() => setOpenId(null)}
          onChanged={() => load().catch(() => {})}
          onInvoice={(inv) => { setInvoice(inv); setOpenId(null); load().catch(() => {}) }} />
      )}

      {invoice && settings && <InvoiceModal invoice={invoice} settings={settings} onClose={() => setInvoice(null)} />}
    </>
  )
}

function DeviceCard({ device, remaining, onStart, onOpen }: {
  device: Device; remaining: number; onStart: () => void; onOpen: () => void
}) {
  const s = device.session
  const state = !device.online ? 'offline' : s ? (s.state === 'ended' || (s.state === 'running' && remaining < 1) ? 'ended' : s.state) : 'free'
  const total = s ? s.total : 0
  const progress = s ? Math.min(100, (s.elapsedSeconds / (s.plannedMinutes * 60)) * 100) : 0
  const chipText = state === 'running' ? 'شغال' : state === 'paused' ? 'موقوف مؤقت' :
    state === 'ended' ? 'خلص وقته' : state === 'offline' ? 'غير متصل' : 'متاح'

  return (
    <div className={`device ${state === 'free' ? '' : state}`}>
      <div className="device-top">
        <div className="device-icon"><Icon name={device.type === 'pc' ? 'monitor' : 'play'} size={19} /></div>
        <div>
          <div className="device-name">{device.name}</div>
          <div className="device-sub">
            {device.type === 'pc' ? 'كمبيوتر' : device.type === 'ps5' ? 'بلايستيشن 5' : 'بلايستيشن 4'}
            {s?.playerName ? ` · ${s.playerName}` : ''}
          </div>
        </div>
        <div className={`chip ${state === 'free' ? '' : state}`}>{chipText}</div>
      </div>

      <div className="timer-row">
        <div className={`timer ${state === 'free' || state === 'offline' ? 'muted' : ''} ${s && remaining < 1 ? 'over' : ''}`}>
          {s ? clock(remaining) : '--:--'}
        </div>
        <div className="timer-label">
          {s ? (remaining < 1 ? 'انتهى الوقت — حصّل الحساب' : 'باقي من الوقت') : 'جاهز لبداية جلسة'}
        </div>
      </div>

      <div className={`progress ${state === 'paused' ? 'paused' : ''} ${s && remaining < 1 ? 'over' : ''}`}>
        <span style={{ width: `${s ? progress : 0}%` }} />
      </div>

      <div className="device-meta">
        <span>{s ? `${s.plannedMinutes} دقيقة · ${money(s.rate)}/س` : `${money(device.hourlyRate)}/ساعة`}</span>
        {s && <span className="money">{money(total)}</span>}
      </div>

      <div className="device-actions">
        {s ? (
          <>
            <button className="btn sm" onClick={onOpen}>تفاصيل الجلسة</button>
            <button className="btn sm primary" onClick={onOpen}>{s.state === 'ended' ? 'الفاتورة' : 'إضافة / قفل'}</button>
          </>
        ) : (
          <button className="btn sm primary" disabled={!device.online} onClick={onStart}
            title={device.online ? '' : 'الجهاز مش متصل بالشبكة'}>
            <Icon name="play" size={14} /> ابدأ جلسة
          </button>
        )}
      </div>
    </div>
  )
}

function StartModal({ device, onClose, onDone }: { device: Device; onClose: () => void; onDone: () => void }) {
  const [minutes, setMinutes] = useState(device.defaultMinutes || 60)
  const [player, setPlayer] = useState('')
  const [busy, setBusy] = useState(false)
  const presets = [30, 60, 90, 120, 180]

  async function start() {
    setBusy(true)
    try {
      await api(`/api/devices/${device.id}/session`, { method: 'POST', body: { minutes, playerName: player } })
      toast(`بدأت جلسة ${minutes} دقيقة على ${device.name}`)
      onDone()
    } catch (e: any) {
      toast(e.message, 'error')
    } finally {
      setBusy(false)
    }
  }

  return (
    <Modal title={`بدء جلسة على ${device.name}`} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={start} disabled={busy}>{busy ? 'بيفتح…' : 'ابدأ الجلسة'}</button>
      </>}>
      <div className="field">
        <label>المدة</label>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          {presets.map((p) => (
            <button key={p} className={`btn sm ${minutes === p ? 'dark' : ''}`} onClick={() => setMinutes(p)}>{p} دقيقة</button>
          ))}
          <input className="input" type="number" min={1} max={600} value={minutes}
            onChange={(e) => setMinutes(Number(e.target.value))} style={{ width: 100 }} />
        </div>
      </div>
      <div className="field">
        <label>اسم اللاعب (اختياري)</label>
        <input className="input" value={player} onChange={(e) => setPlayer(e.target.value)} placeholder="مثال: محمد" />
      </div>
      <div className="demo-box" style={{ margin: 0 }}>
        <div>سعر الساعة: <b>{money(device.hourlyRate)}</b></div>
        <div>الحساب المتوقع: <b>{money((device.hourlyRate * minutes) / 60)}</b> للوقت بس، المشروبات تتحسب لما تضيفها.</div>
        <div style={{ color: 'var(--ink-mute)', fontSize: 11.5 }}>الجلسة بتتفتح من السيستم، والجهاز بيقفل لوحده أول ما الوقت يخلص.</div>
      </div>
    </Modal>
  )
}

function SessionDrawer({ device, remaining, settings, onClose, onChanged, onInvoice }: {
  device: Device; remaining: number; settings: Settings | null
  onClose: () => void; onChanged: () => void; onInvoice: (inv: Invoice) => void
}) {
  const s = device.session as Session
  const [menu, setMenu] = useState<MenuItem[]>([])
  const [busy, setBusy] = useState(false)
  const [payMethod, setPayMethod] = useState<'cash' | 'wallet'>('cash')

  useEffect(() => { api<MenuItem[]>('/api/menu').then((m) => setMenu(m.filter((x) => x.active))).catch(() => {}) }, [])

  async function run(fn: () => Promise<unknown>, ok?: string) {
    setBusy(true)
    try {
      await fn()
      if (ok) toast(ok)
      onChanged()
    } catch (e: any) {
      toast(e.message, 'error')
    } finally {
      setBusy(false)
    }
  }

  const add = (m: MenuItem) => run(() => api(`/api/sessions/${s.id}/items`, { method: 'POST', body: { menuItemId: m.id, qty: 1 } }))
  const remove = (id: number) => run(() => api(`/api/sessions/${s.id}/items/${id}`, { method: 'DELETE' }))
  const extend = (m: number) => run(() => api(`/api/sessions/${s.id}/extend`, { method: 'POST', body: { minutes: m } }), `اتضاف ${m} دقيقة`)
  const pause = () => run(() => api(`/api/sessions/${s.id}/pause`, { method: 'POST', body: {} }), 'الجلسة اتوقفت')
  const resume = () => run(() => api(`/api/sessions/${s.id}/resume`, { method: 'POST', body: {} }), 'الجلسة رجعت')
  const lock = () => run(() => api(`/api/devices/${device.id}/lock`, { method: 'POST', body: { locked: !device.padLocked } }),
    device.padLocked ? 'الدراع اتفك' : 'الدراع اتقفل')

  async function close() {
    setBusy(true)
    try {
      const inv = await api<Invoice>(`/api/sessions/${s.id}/close`, { method: 'POST', body: { paymentMethod: payMethod, powerAction: 'rest_mode' } })
      toast('الفاتورة طلعت والجهاز دخل سكون')
      onInvoice(inv)
    } catch (e: any) {
      toast(e.message, 'error')
    } finally {
      setBusy(false)
    }
  }

  const progress = Math.min(100, (s.elapsedSeconds / (s.plannedMinutes * 60)) * 100)
  const categories = Array.from(new Set(menu.map((m) => m.category)))
  const canPause = auth.user?.permissions?.includes('pause') ?? false

  return (
    <>
      <div className="drawer-backdrop" onClick={onClose} />
      <div className="drawer">
        <div className="drawer-head">
          <div className="device-icon"><Icon name={device.type === 'pc' ? 'monitor' : 'play'} size={19} /></div>
          <div>
            <div className="device-name">{device.name}{s.playerName ? ` · ${s.playerName}` : ''}</div>
            <div className="device-sub">بدأت {new Date(s.startedAt).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })} · {s.plannedMinutes} دقيقة</div>
          </div>
          <button className="btn ghost icon" style={{ marginInlineStart: 'auto' }} onClick={onClose}><Icon name="x" /></button>
        </div>

        <div className="drawer-body">
          <div style={{ display: 'flex', alignItems: 'flex-end', gap: 10 }}>
            <div className={`timer ${remaining < 1 ? 'over' : ''}`}>{clock(remaining)}</div>
            <div className="timer-label" style={{ marginBottom: 6 }}>{remaining < 1 ? 'انتهى الوقت' : 'باقي من الوقت'}</div>
            <div className={`chip ${s.state === 'paused' ? 'paused' : 'running'}`} style={{ marginInlineStart: 'auto' }}>
              {s.state === 'paused' ? 'موقوف مؤقت' : s.state === 'ended' ? 'خلص' : 'شغال'}
            </div>
          </div>
          <div className={`progress ${s.state === 'paused' ? 'paused' : ''}`} style={{ margin: '10px 0 16px' }}>
            <span style={{ width: `${progress}%` }} />
          </div>

          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginBottom: 16 }}>
            {[15, 30, 60].map((m) => (
              <button key={m} className="btn sm" disabled={busy} onClick={() => extend(m)}><Icon name="plus" size={13} />{m} د</button>
            ))}
            {s.state === 'paused'
              ? <button className="btn sm primary" disabled={busy} onClick={resume}><Icon name="play" size={13} />استكمال</button>
              : canPause ? <button className="btn sm" disabled={busy} onClick={pause}><Icon name="pause" size={13} />إيقاف مؤقت</button> : null}
            <button className="btn sm" disabled={busy} onClick={lock}>
              <Icon name={device.padLocked ? 'unlock' : 'lock'} size={13} />
              {device.padLocked ? 'فك قفل الدراع' : 'اقفل الدراع'}
            </button>
          </div>

          <div style={{ fontWeight: 800, fontSize: 13, marginBottom: 8 }}>المشروبات والسناكس</div>
          {categories.map((cat) => (
            <div key={cat} style={{ marginBottom: 10 }}>
              <div className="hint" style={{ marginBottom: 6 }}>{cat}</div>
              <div className="menu-grid">
                {menu.filter((m) => m.category === cat).map((m) => (
                  <button key={m.id} className="menu-card" disabled={busy || m.stock <= 0} onClick={() => add(m)}>
                    <span className="emoji" style={{ color: "var(--brand)" }}><Icon name="cup" size={18} /></span>
                    <b>{m.name}</b>
                    <span className="p">{money(m.price)}</span>
                    <span className="s">مخزون {m.stock}</span>
                  </button>
                ))}
              </div>
            </div>
          ))}

          <div style={{ fontWeight: 800, fontSize: 13, margin: '18px 0 4px' }}>على الجلسة</div>
          {s.items.length === 0 && <div className="hint">مفيش مشروبات على الجلسة لحد الآن.</div>}
          {s.items.map((i) => (
            <div className="line-item" key={i.id}>
              <b>{i.name}</b>
              <span className="qty">×{i.qty}</span>
              <span className="total">{money(i.total)}</span>
              <button className="del" onClick={() => remove(i.id)} disabled={busy}><Icon name="x" size={14} /></button>
            </div>
          ))}

          <div className="totals">
            <div><span>الوقت</span><span>{money(s.timeCharge)}</span></div>
            <div><span>المشروبات</span><span>{money(s.itemsTotal)}</span></div>
            <div className="grand"><span>الإجمالي</span><span>{money(s.total)}</span></div>
          </div>
        </div>

        <div className="drawer-foot">
          <div style={{ display: 'flex', gap: 8, marginBottom: 10 }}>
            <button className={`btn sm ${payMethod === 'cash' ? 'dark' : ''}`} onClick={() => setPayMethod('cash')}>كاش</button>
            <button className={`btn sm ${payMethod === 'wallet' ? 'dark' : ''}`} onClick={() => setPayMethod('wallet')}>محفظة</button>
          </div>
          <button className="btn primary" style={{ width: '100%', padding: 12 }} disabled={busy} onClick={close}>
            <Icon name="receipt" size={15} /> إصدار الفاتورة ({money(s.total)})
          </button>
          <div className="hint" style={{ textAlign: 'center', marginTop: 6 }}>
            الفاتورة بتقفل الجلسة والجهاز بيدخل سكون · {settings?.shopName ?? ''}
          </div>
        </div>
      </div>
    </>
  )
}
