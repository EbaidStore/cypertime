import { useCallback, useEffect, useState } from 'react'
import { api, dateOf, timeOf, type Alarm } from '../api'
import { toast, Empty, Icon } from '../components/ui'

const labels: Record<string, string> = {
  offline_mid_session: 'جهاز فصل وهو شغال',
  lease_lost: 'الجلسة اتقفلت لوحدها (شبكة)',
  tamper: 'عبث بالجهاز'
}

export default function Alerts() {
  const [rows, setRows] = useState<Alarm[]>([])
  const [openOnly, setOpenOnly] = useState(true)

  const load = useCallback(() => {
    api<Alarm[]>(`/api/alarms?open=${openOnly}&limit=100`).then(setRows).catch((e) => toast(e.message, 'error'))
  }, [openOnly])
  useEffect(() => { load(); const id = setInterval(load, 5000); return () => clearInterval(id) }, [load])

  async function resolve(id: number) {
    try { await api(`/api/alarms/${id}/resolve`, { method: 'POST', body: {} }); load() }
    catch (e: any) { toast(e.message, 'error') }
  }

  return (
    <div className="card">
      <div className="card-head">
        <h3>الإنذارات</h3>
        <div className="right">
          <button className={`chip-btn ${openOnly ? 'active' : ''}`} onClick={() => setOpenOnly(true)}>مفتوحة</button>
          <button className={`chip-btn ${!openOnly ? 'active' : ''}`} onClick={() => setOpenOnly(false)}>الكل</button>
        </div>
      </div>
      {rows.length === 0 ? <Empty text="مفيش إنذارات. كل الأجهزة تمام." /> : rows.map((a) => (
        <div className="alert-row" key={a.id}>
          <div className={`alert-ic ${a.resolvedAt ? '' : 'amber'}`}><Icon name="warn" size={17} /></div>
          <div style={{ flex: 1 }}>
            <b>{a.deviceName} · {labels[a.type] ?? a.type}</b>
            <p>{a.message}</p>
            <div className="hint" style={{ marginTop: 4 }}>{dateOf(a.createdAt)} · {timeOf(a.createdAt)}{a.resolvedAt ? ' · اتقفل' : ''}</div>
          </div>
          {!a.resolvedAt && <button className="btn sm" onClick={() => resolve(a.id)}>تم</button>}
        </div>
      ))}
    </div>
  )
}
