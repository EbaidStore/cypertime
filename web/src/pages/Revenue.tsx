import { useEffect, useState } from 'react'
import { api, money, duration, type Revenue } from '../api'
import { toast, Empty, Icon, ResponsiveTable } from '../components/ui'

export default function RevenuePage() {
  const [days, setDays] = useState(7)
  const [data, setData] = useState<Revenue | null>(null)

  useEffect(() => {
    api<Revenue>(`/api/reports/revenue?days=${days}`).then(setData).catch((e) => toast(e.message, 'error'))
  }, [days])

  const max = Math.max(1, ...(data?.series.map((s) => s.total) ?? [0]))

  return (
    <>
      <div className="stats">
        <div className="stat"><div className="ic"><Icon name="money" /></div><div className="stat-value">{money(data?.total)}</div><div className="stat-label">إجمالي الفترة</div></div>
        <div className="stat blue"><div className="ic"><Icon name="clock" /></div><div className="stat-value">{money(data?.time)}</div><div className="stat-label">من الوقت</div></div>
        <div className="stat amber"><div className="ic"><Icon name="cup" /></div><div className="stat-value">{money(data?.items)}</div><div className="stat-label">من المشروبات</div></div>
        <div className="stat"><div className="ic"><Icon name="receipt" /></div><div className="stat-value">{data?.invoices ?? 0}</div><div className="stat-label">فاتورة · {duration(data?.seconds ?? 0)} لعب</div></div>
      </div>

      <div className="card" style={{ marginBottom: 16 }}>
        <div className="card-head">
          <h3>الإيراد اليومي</h3>
          <div className="right">
            {[7, 14, 30].map((d) => (
              <button key={d} className={`chip-btn ${days === d ? 'active' : ''}`} onClick={() => setDays(d)}>{d} يوم</button>
            ))}
          </div>
        </div>
        <div className="card-body">
          {!data ? <Empty text="بيحمل…" /> : (
            <div className="chart">
              {data.series.map((s) => (
                <div className="bar" key={s.day} title={`${s.day}: ${money(s.total)}`}>
                  <div className="val">{s.total > 0 ? Math.round(s.total) : ''}</div>
                  <div className="bar-fill" style={{ height: `${Math.max(3, (s.total / max) * 100)}%` }} />
                  <div className="lbl">{s.label}</div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>

      <div className="card">
        <div className="card-head"><h3>تفصيل الأيام</h3></div>
        <ResponsiveTable
          columns={[
            { key: 'day', label: 'اليوم', render: (s: any) => <span>{s.label} <span className="hint">({s.day})</span></span> },
            { key: 'invoices', label: 'فواتير' },
            { key: 'seconds', label: 'وقت لعب', render: (s: any) => duration(s.seconds) },
            { key: 'time', label: 'الوقت', render: (s: any) => money(s.time) },
            { key: 'items', label: 'المشروبات', render: (s: any) => money(s.items) },
            { key: 'total', label: 'الإجمالي', render: (s: any) => <b>{money(s.total)}</b> }
          ]}
          rows={(data?.series ?? []).slice().reverse()}
          empty="مفيش بيانات"
        />
      </div>
    </>
  )
}
