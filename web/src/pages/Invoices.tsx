import { useCallback, useEffect, useState } from 'react'
import { api, money, duration, timeOf, type Invoice, type Settings } from '../api'
import { toast, ResponsiveTable } from '../components/ui'
import InvoiceModal from '../components/InvoiceModal'

const today = () => new Date().toLocaleDateString('en-CA')

export default function Invoices() {
  const [day, setDay] = useState(today())
  const [rows, setRows] = useState<Invoice[]>([])
  const [settings, setSettings] = useState<Settings | null>(null)
  const [open, setOpen] = useState<Invoice | null>(null)

  const load = useCallback(() => {
    api<Invoice[]>(`/api/invoices?day=${day}`).then(setRows).catch((e) => toast(e.message, 'error'))
  }, [day])

  useEffect(() => { load() }, [load])
  useEffect(() => { api<Settings>('/api/settings').then(setSettings).catch(() => {}) }, [])

  const total = rows.reduce((a, b) => a + b.total, 0)

  const columns = [
    { key: 'number', label: 'الفاتورة', render: (i: Invoice) => <span className="num">{i.number}</span> },
    { key: 'time', label: 'الوقت', render: (i: Invoice) => timeOf(i.issuedAt) },
    { key: 'device', label: 'الجهاز', render: (i: Invoice) => <b>{i.deviceName}</b> },
    { key: 'player', label: 'اللاعب', render: (i: Invoice) => i.playerName ?? '—' },
    { key: 'duration', label: 'المدة', render: (i: Invoice) => duration(i.seconds) },
    { key: 'items', label: 'المشروبات', render: (i: Invoice) => money(i.itemsAmount) },
    { key: 'total', label: 'الإجمالي', render: (i: Invoice) => <b>{money(i.total)}</b> },
    {
      key: 'pay', label: 'الدفع',
      render: (i: Invoice) => <span className={`badge ${i.paymentMethod === 'cash' ? 'green' : 'blue'}`}>{i.paymentMethod === 'cash' ? 'كاش' : 'محفظة'}</span>
    }
  ]

  return (
    <div className="card">
      <div className="card-head">
        <h3>الفواتير</h3>
        <div className="right">
          <span className="badge green">{rows.length} فاتورة · {money(total)}</span>
          <input className="input" type="date" style={{ width: 170 }} value={day} onChange={(e) => setDay(e.target.value)} />
        </div>
      </div>
      <ResponsiveTable columns={columns} rows={rows} onRowClick={setOpen} empty="مفيش فواتير في اليوم ده" />
      {open && settings && <InvoiceModal invoice={open} settings={settings} onClose={() => setOpen(null)} />}
    </div>
  )
}
