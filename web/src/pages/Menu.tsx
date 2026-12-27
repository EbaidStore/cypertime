import { useCallback, useEffect, useState } from 'react'
import { api, money, auth, type MenuItem } from '../api'
import { Icon, Modal, toast, ResponsiveTable } from '../components/ui'

const empty = { name: '', category: 'مشروبات باردة', price: 15, stock: 0, lowStockAt: 5, emoji: '🥤' }

export default function Menu() {
  const [items, setItems] = useState<MenuItem[]>([])
  const [q, setQ] = useState('')
  const [editing, setEditing] = useState<MenuItem | 'new' | null>(null)
  const canEdit = auth.user?.role === 'owner' || (auth.user?.permissions ?? []).includes('menu')

  const load = useCallback(() => api<MenuItem[]>('/api/menu').then(setItems).catch((e) => toast(e.message, 'error')), [])
  useEffect(() => { load() }, [load])

  async function stock(m: MenuItem, delta: number) {
    try {
      await api(`/api/menu/${m.id}/stock`, { method: 'POST', body: { delta } })
      load()
    } catch (e: any) { toast(e.message, 'error') }
  }

  const list = items.filter((m) => !q || m.name.includes(q) || m.category.includes(q))

  const columns = [
    {
      key: 'name', label: 'الصنف',
      render: (m: MenuItem) => (
        <span style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
          <span style={{ color: 'var(--brand)' }}><Icon name="cup" size={16} /></span>
          <b>{m.name}</b>
        </span>
      )
    },
    { key: 'category', label: 'القسم' },
    { key: 'price', label: 'السعر', render: (m: MenuItem) => <span className="num">{money(m.price)}</span> },
    {
      key: 'stock', label: 'المخزون',
      render: (m: MenuItem) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
          <button className="btn icon sm" onClick={(e) => { e.stopPropagation(); stock(m, -1) }}>−</button>
          <b style={{ minWidth: 26, textAlign: 'center' }}>{m.stock}</b>
          <button className="btn icon sm" onClick={(e) => { e.stopPropagation(); stock(m, 1) }}>+</button>
        </div>
      )
    },
    {
      key: 'status', label: 'الحالة',
      render: (m: MenuItem) => !m.active ? <span className="badge">موقوف</span> :
        m.stock <= 0 ? <span className="badge red">خلص</span> :
        m.low ? <span className="badge amber">قرب يخلص</span> : <span className="badge green">متاح</span>
    },
    {
      key: 'act', label: '',
      render: (m: MenuItem) => canEdit ? <button className="btn sm" onClick={(e) => { e.stopPropagation(); setEditing(m) }}>تعديل</button> : null
    }
  ]

  return (
    <div className="card">
      <div className="card-head">
        <h3>المشروبات والسناكس</h3>
        <div className="right">
          <input className="input" style={{ width: 200 }} placeholder="ابحث عن صنف…" value={q} onChange={(e) => setQ(e.target.value)} />
          {canEdit && <button className="btn primary sm" onClick={() => setEditing('new')}><Icon name="plus" size={14} /> صنف جديد</button>}
        </div>
      </div>
      <div style={{ padding: '0 0 8px' }}>
        <ResponsiveTable columns={columns} rows={list} empty="مفيش أصناف" />
      </div>
      {editing && <ItemModal item={editing === 'new' ? null : editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); load() }} />}
    </div>
  )
}

function ItemModal({ item, onClose, onSaved }: { item: MenuItem | null; onClose: () => void; onSaved: () => void }) {
  const [form, setForm] = useState(item ? { ...item } : { ...empty, id: 0, active: true, sortOrder: 0, low: false })
  const [busy, setBusy] = useState(false)

  async function save() {
    setBusy(true)
    try {
      if (item) await api(`/api/menu/${item.id}`, { method: 'PUT', body: form })
      else await api('/api/menu', { method: 'POST', body: form })
      toast('اتحفظ')
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title={item ? `تعديل ${item.name}` : 'صنف جديد'} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>حفظ</button>
      </>}>
      <div className="row">
        <div className="field"><label>الاسم</label>
          <input className="input" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></div>
        <div className="field" style={{ maxWidth: 90 }}><label>إيموجي</label>
          <input className="input" value={form.emoji} onChange={(e) => setForm({ ...form, emoji: e.target.value })} /></div>
      </div>
      <div className="field"><label>القسم</label>
        <select className="select" value={form.category} onChange={(e) => setForm({ ...form, category: e.target.value })}>
          <option>مشروبات باردة</option><option>مشروبات ساخنة</option><option>سناكس</option><option>وجبات</option>
        </select>
      </div>
      <div className="row">
        <div className="field"><label>السعر (ج.م)</label>
          <input className="input" type="number" step="0.5" value={form.price} onChange={(e) => setForm({ ...form, price: Number(e.target.value) })} /></div>
        <div className="field"><label>المخزون</label>
          <input className="input" type="number" value={form.stock} onChange={(e) => setForm({ ...form, stock: Number(e.target.value) })} /></div>
        <div className="field"><label>تنبيه عند</label>
          <input className="input" type="number" value={form.lowStockAt} onChange={(e) => setForm({ ...form, lowStockAt: Number(e.target.value) })} /></div>
      </div>
      {item && (
        <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}>
          <input type="checkbox" checked={form.active} onChange={(e) => setForm({ ...form, active: e.target.checked })} />
          الصنف متاح للبيع
        </label>
      )}
    </Modal>
  )
}
