import { useCallback, useEffect, useRef, useState } from 'react'
import { api, money, timeOf, auth, type Device, type Discovered } from '../api'
import { Icon, Modal, toast, ResponsiveTable } from '../components/ui'

export default function Devices() {
  const [devices, setDevices] = useState<Device[]>([])
  const [scanning, setScanning] = useState(false)
  const [manual, setManual] = useState(false)
  const [edit, setEdit] = useState<Device | 'new' | null>(null)
  const canEdit = auth.user?.role === 'owner' || (auth.user?.permissions ?? []).includes('devices')

  const load = useCallback(() => {
    api<Device[]>('/api/devices').then(setDevices).catch((e) => toast(e.message, 'error'))
  }, [])
  useEffect(() => { load() }, [load])

  async function probe(d: Device) {
    try {
      const r = await api<{ ok: boolean; error?: string }>(`/api/devices/${d.id}/probe`, { method: 'POST', body: {} })
      r.ok ? toast(`${d.name} بيرد`) : toast(r.error ?? 'مفيش رد', 'error')
      load()
    } catch (e: any) { toast(e.message, 'error') }
  }

  async function toggleHeartbeats(d: Device) {
    if (d.heartbeatsEnabled && !confirm(`هيفضل ${d.name} مربوط، بس البايلود هيقف عن بعت النبضات لحد ما تضغط «إعادة الاتصال». متأكد؟`)) return
    const path = d.heartbeatsEnabled ? 'disconnect' : 'reconnect'
    try {
      await api(`/api/devices/${d.id}/${path}`, { method: 'POST', body: {} })
      toast(d.heartbeatsEnabled ? `${d.name} اتقطع — البايلود في حالة خمول` : `${d.name} اتوصل تاني`)
      load()
    } catch (e: any) { toast(e.message, 'error') }
  }

  const columns = [
    {
      key: 'name', label: 'الجهاز',
      render: (d: Device) => (
        <span style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
          <span className={`dot ${d.online ? '' : 'gray'}`} />
          <b>{d.name}</b>
        </span>
      )
    },
    {
      key: 'online', label: 'الحالة', render: (d: Device) => !d.heartbeatsEnabled
        ? <span className="badge">مفصول (خمول)</span>
        : <span className={`badge ${d.online ? 'green' : 'red'}`}>{d.online ? 'متصل' : 'غير متصل'}</span>
    },
    { key: 'addr', label: 'العنوان', render: (d: Device) => <span className="num">{d.ip ? `${d.ip}:${d.port}` : '—'}</span> },
    { key: 'rate', label: 'سعر الساعة', render: (d: Device) => money(d.hourlyRate) },
    { key: 'seen', label: 'آخر نبضة', render: (d: Device) => (d.lastSeenAt ? timeOf(d.lastSeenAt) : '—') },
    {
      key: 'act', label: '',
      render: (d: Device) => canEdit ? (
        <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end', flexWrap: 'wrap' }}>
          <button className="btn sm" onClick={(e) => { e.stopPropagation(); probe(d) }}>اختبار</button>
          {d.paired && (
            <button className={`btn sm ${d.heartbeatsEnabled ? 'danger' : 'primary'}`}
              onClick={(e) => { e.stopPropagation(); toggleHeartbeats(d) }}>
              {d.heartbeatsEnabled ? 'قطع الاتصال' : 'إعادة الاتصال'}
            </button>
          )}
          <button className="btn sm" onClick={(e) => { e.stopPropagation(); setEdit(d) }}>تعديل</button>
        </div>
      ) : null
    }
  ]

  return (
    <>
      <div className="card">
        <div className="card-head">
          <h3>الأجهزة المربوطة</h3>
          <div className="right">
            {canEdit && (
              <button className="btn primary sm" onClick={() => setScanning(true)}>
                <Icon name="wifi" size={15} /> ابحث عن أجهزة
              </button>
            )}
          </div>
        </div>

        {devices.length === 0 ? (
          <div className="empty" style={{ padding: '38px 20px' }}>
            <div style={{ display: 'flex', justifyContent: 'center', color: '#cbd5e1', marginBottom: 10 }}>
              <Icon name="monitor" size={38} />
            </div>
            <div style={{ fontWeight: 800, marginBottom: 6 }}>لسه مفيش أجهزة مربوطة</div>
            <div className="hint" style={{ maxWidth: 340, margin: '0 auto 16px', lineHeight: 1.9 }}>
              حمّل البايلود على البلايستيشن وخليه على نفس شبكة الواي فاي، وبعدين اضغط «ابحث عن أجهزة» — هتلاقيه لوحده.
            </div>
            {canEdit && <button className="btn primary" onClick={() => setScanning(true)}><Icon name="wifi" size={15} /> ابحث عن أجهزة</button>}
          </div>
        ) : (
          <ResponsiveTable columns={columns} rows={devices} empty="مفيش أجهزة" />
        )}
      </div>

      <div className="card" style={{ marginTop: 16 }}>
        <div className="card-head"><h3>قبل ما تربط</h3></div>
        <div className="card-body" style={{ color: 'var(--ink-soft)', lineHeight: 2, fontSize: 13 }}>
          <div>1. البايلود على الجهاز (`playtime_guard.elf`) وبيرجع لوحده مع كل تشغيل من GoldHEN.</div>
          <div>2. الجهاز والموبايل على نفس شبكة الواي فاي.</div>
          <div>3. ثبّت IP الموبايل من الراوتر — الجهاز بيبعت نبضاته على العنوان ده.</div>
          <div>4. لو الجهاز مش ظاهر في البحث، ضيفه بإيدك من «إضافة يدوي» بالتوكن اللي في <span className="mono">lan.json</span>.</div>
        </div>
      </div>

      {scanning && <ScanSheet existing={devices} onClose={() => setScanning(false)}
        onManual={() => { setScanning(false); setManual(true) }}
        onPaired={() => { setScanning(false); load() }} />}

      {manual && <ManualAdd onClose={() => setManual(false)} onSaved={() => { setManual(false); load() }} />}
      {edit && <DeviceModal device={edit === 'new' ? null : edit} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); load() }} />}
    </>
  )
}

function ScanSheet({ existing, onClose, onManual, onPaired }: {
  existing: Device[]; onClose: () => void; onManual: () => void; onPaired: () => void
}) {
  const [found, setFound] = useState<Discovered[]>([])
  const [scanning, setScanning] = useState(true)
  const [pairing, setPairing] = useState<string | null>(null)
  const [error, setError] = useState('')
  const timer = useRef<any>(null)

  const scan = useCallback(async () => {
    setScanning(true)
    try {
      await api('/api/discovery/scan', { method: 'POST', body: {} })
      const r = await api<{ found: Discovered[] }>('/api/discovery')
      setFound(r.found)
    } catch (e: any) {
      setError(e.message)
    } finally {
      setScanning(false)
    }
  }, [])

  useEffect(() => {
    scan()
    timer.current = setInterval(scan, 3000)
    return () => clearInterval(timer.current)
  }, [scan])

  async function pair(f: Discovered) {
    setPairing(f.ip + f.name)
    setError('')
    try {
      await api('/api/devices/pair-found', { method: 'POST', body: { name: f.name, ip: f.ip, port: f.port } })
      toast(`اتضاف ${f.name}`)
      onPaired()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setPairing(null)
    }
  }

  const isPaired = (f: Discovered) => existing.some((d) => d.name === f.name && d.ip === f.ip)

  return (
    <Modal title="الأجهزة على الشبكة" onClose={onClose} wide
      footer={<>
        <button className="btn ghost" onClick={onManual}>إضافة يدوي</button>
        <button className="btn" onClick={scan} disabled={scanning}>
          <Icon name="refresh" size={14} /> {scanning ? 'بيدور…' : 'دور تاني'}
        </button>
      </>}>
      <div className="scan-head">
        <div className={`scan-radar ${scanning ? 'on' : ''}`}><Icon name="wifi" size={22} /></div>
        <div>
          <b>{found.length > 0 ? `لقينا ${found.length} جهاز` : 'بندور على البلايستيشن…'}</b>
          <div className="hint">البايلود بيبعت إشارة كل 5 ثواني على شبكة المحل.</div>
        </div>
      </div>

      {error && <div className="err" style={{ marginTop: 12 }}>{error}</div>}

      <div style={{ marginTop: 14 }}>
        {found.length === 0 && !scanning && (
          <div className="empty" style={{ padding: '24px 10px' }}>
            <div style={{ fontWeight: 700, marginBottom: 6 }}>مفيش جهاز ظهر لحد الآن</div>
            <div className="hint" style={{ lineHeight: 1.9 }}>
              اتأكد إن البايلود شغال على الجهاز وإنه على نفس الشبكة، أو ضيفه بالـ IP والتوكن.
            </div>
          </div>
        )}
        {found.map((f) => (
          <div className="found-card" key={f.ip + f.name}>
            <div className="found-ic"><Icon name="play" size={18} /></div>
            <div style={{ minWidth: 0 }}>
              <b>{f.name}</b>
              <div className="hint mono">{f.ip}:{f.port}{f.tokenHint ? ` · ${f.tokenHint}…` : ''}</div>
            </div>
            <div style={{ marginInlineStart: 'auto' }}>
              {isPaired(f)
                ? <span className="badge green">مربوط</span>
                : (
                  <button className="btn primary sm" disabled={pairing === f.ip + f.name} onClick={() => pair(f)}>
                    {pairing === f.ip + f.name ? 'بنسجّل…' : 'إضافة وربط'}
                  </button>
                )}
            </div>
          </div>
        ))}
      </div>

      <div className="hint" style={{ marginTop: 14, lineHeight: 1.9 }}>
        لما تضغط «إضافة وربط»، التطبيق بيقرا التوكن من الجهاز، ويرفع ملف البايلود (لو موجود في <span className="mono">server\payload</span>)، ويكتب للبايلود اسمه وعنوان النبضات، ويتأكد إنه شغال. زرار «قطع الاتصال» بيخلي البايلود في حالة خمول من غير ما يمسح الربط أو الجلسة — ويرجع شغال بـ «إعادة الاتصال».
      </div>
    </Modal>
  )
}

function ManualAdd({ onClose, onSaved }: { onClose: () => void; onSaved: () => void }) {
  const [form, setForm] = useState({ name: 'PS4-01', ip: '', port: 34288, token: '' })
  const [busy, setBusy] = useState(false)

  async function save() {
    setBusy(true)
    try {
      await api('/api/devices/pair-found', { method: 'POST', body: form })
      toast('الجهاز اتضاف')
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title="إضافة جهاز يدوي" onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>{busy ? 'بيربط…' : 'اربط'}</button>
      </>}>
      <div className="row">
        <div className="field"><label>اسم الجهاز</label>
          <input className="input" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></div>
        <div className="field" style={{ maxWidth: 120 }}><label>البورت</label>
          <input className="input mono" value={form.port} onChange={(e) => setForm({ ...form, port: Number(e.target.value) })} /></div>
      </div>
      <div className="field"><label>IP الجهاز</label>
        <input className="input mono" value={form.ip} onChange={(e) => setForm({ ...form, ip: e.target.value })} placeholder="192.168.1.20" /></div>
      <div className="field"><label>التوكن (لو فاضي بنحاول نقراه من الجهاز)</label>
        <input className="input mono" value={form.token} onChange={(e) => setForm({ ...form, token: e.target.value })} placeholder="من /data/playtime-guard/lan.json" /></div>
      <div className="hint">لو التطبيق قدر يقرا التوكن من الجهاز، سيب الخانة فاضية.</div>
    </Modal>
  )
}

function DeviceModal({ device, onClose, onSaved }: { device: Device | null; onClose: () => void; onSaved: () => void }) {
  const [form, setForm] = useState({
    name: device?.name ?? '', type: device?.type ?? 'ps4',
    hourlyRate: device?.hourlyRate ?? 25, defaultMinutes: device?.defaultMinutes ?? 60
  })
  const [busy, setBusy] = useState(false)

  async function save() {
    setBusy(true)
    try {
      if (device) await api(`/api/devices/${device.id}`, { method: 'PUT', body: form })
      else await api('/api/devices', { method: 'POST', body: form })
      toast('اتحفظ')
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title={device ? `تعديل ${device.name}` : 'جهاز جديد'} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>حفظ</button>
      </>}>
      <div className="row">
        <div className="field"><label>الاسم</label>
          <input className="input" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></div>
        <div className="field"><label>النوع</label>
          <select className="select" value={form.type} onChange={(e) => setForm({ ...form, type: e.target.value })}>
            <option value="ps4">بلايستيشن 4</option><option value="ps5">بلايستيشن 5</option><option value="pc">كمبيوتر</option>
          </select></div>
      </div>
      <div className="row">
        <div className="field"><label>سعر الساعة (ج.م)</label>
          <input className="input" type="number" step="0.5" value={form.hourlyRate} onChange={(e) => setForm({ ...form, hourlyRate: Number(e.target.value) })} /></div>
        <div className="field"><label>المدة الافتراضية (دقيقة)</label>
          <input className="input" type="number" value={form.defaultMinutes} onChange={(e) => setForm({ ...form, defaultMinutes: Number(e.target.value) })} /></div>
      </div>
    </Modal>
  )
}
