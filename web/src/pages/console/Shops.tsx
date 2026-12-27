import { useMemo, useState } from 'react'
import { api } from '../../api'
import { Icon, Modal, toast, Empty } from '../../components/ui'
import type { PlanRow, ShopRow, ShopState } from './types'
import { egp, billingLabel, copyText, daysText, dateTime, isoDay, shortDate, shopState, stateBadge, stateLabel, tierLabel } from './types'

type ModalState =
  | { kind: 'new' }
  | { kind: 'edit'; shop: ShopRow }
  | { kind: 'extend'; shop: ShopRow }
  | { kind: 'expiry'; shop: ShopRow }
  | { kind: 'password'; shop: ShopRow }
  | { kind: 'confirm'; shop: ShopRow; action: 'suspend' | 'activate' | 'archive' | 'restore' }
  | null

const filters: { id: ShopState | 'all'; label: string }[] = [
  { id: 'all', label: 'الكل' },
  { id: 'active', label: 'شغال' },
  { id: 'expiring', label: 'قرب ينتهي' },
  { id: 'expired', label: 'منتهي' },
  { id: 'suspended', label: 'موقوف' },
  { id: 'archived', label: 'مؤرشف' }
]

const sorts = [
  { id: 'recent', label: 'الأحدث' },
  { id: 'expiry', label: 'الأقرب انتهاء' },
  { id: 'name', label: 'الاسم' },
  { id: 'revenue', label: 'أعلى إيراد' },
  { id: 'devices', label: 'أكتر أجهزة' }
]

export default function Shops({ shops, plans, filter, setFilter, reload }: {
  shops: ShopRow[]
  plans: PlanRow[]
  filter: ShopState | 'all'
  setFilter: (f: ShopState | 'all') => void
  reload: () => void
}) {
  const [q, setQ] = useState('')
  const [sort, setSort] = useState('recent')
  const [modal, setModal] = useState<ModalState>(null)
  const [openId, setOpenId] = useState<number | null>(null)

  const counts = useMemo(() => {
    const base: Record<string, number> = { all: 0 }
    for (const s of shops) {
      const state = shopState(s)
      if (state === 'archived') continue
      base.all += 1
      base[state] = (base[state] ?? 0) + 1
    }
    base.archived = shops.filter((s) => shopState(s) === 'archived').length
    return base
  }, [shops])

  const rows = useMemo(() => {
    const term = q.trim().toLowerCase()
    let list = shops.filter((s) => (filter === 'all' ? shopState(s) !== 'archived' : shopState(s) === filter))
    if (term)
      list = list.filter((s) =>
        [s.name, s.ownerName, s.phone ?? '', s.ownerUsername ?? ''].some((v) => v.toLowerCase().includes(term)))
    const sorted = [...list]
    if (sort === 'recent') sorted.sort((a, b) => b.id - a.id)
    if (sort === 'expiry') sorted.sort((a, b) => (a.daysLeft ?? 99999) - (b.daysLeft ?? 99999))
    if (sort === 'name') sorted.sort((a, b) => a.name.localeCompare(b.name, 'ar'))
    if (sort === 'revenue') sorted.sort((a, b) => b.revenue - a.revenue)
    if (sort === 'devices') sorted.sort((a, b) => b.devices - a.devices)
    return sorted
  }, [shops, filter, q, sort])

  const open = shops.find((s) => s.id === openId) ?? null

  function done(message: string) {
    setModal(null)
    toast(message)
    reload()
  }

  async function setStatus(shop: ShopRow, status: string, message: string) {
    try {
      await api(`/api/platform/shops/${shop.id}/status`, { method: 'POST', body: { status } })
      done(message)
    } catch (e: any) { toast(e.message, 'error') }
  }

  return (
    <div className="cstack">
      <div className="card">
        <div className="card-head ctoolbar">
          <h3>المحلات <span className="hint">{rows.length}</span></h3>
          <div className="right">
            <div className="csearch">
              <Icon name="search" size={14} />
              <input className="input" placeholder="دور باسم المحل أو صاحبه أو التليفون" value={q}
                onChange={(e) => setQ(e.target.value)} />
            </div>
            <select className="select" value={sort} onChange={(e) => setSort(e.target.value)}>
              {sorts.map((s) => <option key={s.id} value={s.id}>{s.label}</option>)}
            </select>
            <button className="btn primary sm" onClick={() => setModal({ kind: 'new' })}>
              <Icon name="plus" size={14} /> محل جديد
            </button>
          </div>
        </div>

        <div className="cchips">
          {filters.map((f) => (
            <button key={f.id} className={`chip-btn ${filter === f.id ? 'active' : ''}`} onClick={() => setFilter(f.id)}>
              {f.label}
              {counts[f.id] ? <b> {counts[f.id]}</b> : null}
            </button>
          ))}
        </div>

        {rows.length === 0
          ? <Empty text={q ? 'مفيش محل بالبحث ده' : 'مفيش محلات في الفلتر ده'} />
          : (
            <div className="table-wrap">
              <table className="table ctable">
                <thead>
                  <tr>
                    <th>المحل</th>
                    <th>الخطة</th>
                    <th>الحالة</th>
                    <th>ينتهي</th>
                    <th>أجهزة</th>
                    <th>موظفين</th>
                    <th>إيراد المحل</th>
                    <th>مدفوعات الاشتراك</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {rows.map((s) => {
                    const state = shopState(s)
                    return (
                      <tr key={s.id} onClick={() => setOpenId(s.id)} style={{ cursor: 'pointer' }}>
                        <td>
                          <div className="ccell-main">{s.name}</div>
                          <div className="ccell-sub">{s.ownerName}{s.phone ? ` · ${s.phone}` : ''}</div>
                        </td>
                        <td>
                          <span className="badge blue">{tierLabel[s.plan] ?? s.plan}</span>
                          <div className="ccell-sub">{billingLabel[s.billing] ?? s.billing}</div>
                        </td>
                        <td>
                          <span className={`badge ${stateBadge[state]}`}>{stateLabel[state]}</span>
                          <div className="ccell-sub">{daysText(s)}</div>
                        </td>
                        <td className="mono">{shortDate(s.expiresAt)}</td>
                        <td className="mono">{s.devices}/{s.deviceLimit}</td>
                        <td className="mono">{s.staff}</td>
                        <td className="mono">{egp(s.revenue)}</td>
                        <td className="mono">{egp(s.paidTotal)}</td>
                        <td className="cactions" onClick={(e) => e.stopPropagation()}>
                          <button className="btn sm" onClick={() => setModal({ kind: 'extend', shop: s })}>تجديد</button>
                          <button className="btn sm ghost" onClick={() => setModal({ kind: 'edit', shop: s })}>تعديل</button>
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
      </div>

      {open && (
        <>
          <div className="drawer-backdrop" onClick={() => setOpenId(null)} />
          <aside className="drawer cdrawer">
            <div className="drawer-head">
              <div>
                <h3 style={{ margin: 0 }}>{open.name}</h3>
                <div className="hint">{open.ownerName}{open.phone ? ` · ${open.phone}` : ''}</div>
              </div>
              <button className="btn ghost icon" style={{ marginInlineStart: 'auto' }} onClick={() => setOpenId(null)}>
                <Icon name="x" size={18} />
              </button>
            </div>
            <div className="drawer-body">
              <div className="cfacts">
                <div><span>الحالة</span><b><span className={`badge ${stateBadge[shopState(open)]}`}>{stateLabel[shopState(open)]}</span></b></div>
                <div><span>الخطة</span><b>{tierLabel[open.plan] ?? open.plan} · {billingLabel[open.billing] ?? open.billing}</b></div>
                <div><span>ينتهي في</span><b>{shortDate(open.expiresAt)}</b></div>
                <div><span>الباقي</span><b>{daysText(open)}</b></div>
                <div><span>الأجهزة</span><b>{open.devices} من {open.deviceLimit}</b></div>
                <div><span>الموظفين</span><b>{open.staff}</b></div>
                <div><span>إيراد المحل</span><b>{egp(open.revenue)}</b></div>
                <div><span>دفع للاشتراك</span><b>{egp(open.paidTotal)}</b></div>
                <div><span>اتعمل</span><b>{shortDate(open.createdAt)}</b></div>
                <div><span>آخر دفعة</span><b>{open.lastPaymentAt ? shortDate(open.lastPaymentAt) : '—'}</b></div>
              </div>

              <div className="cblock">
                <div className="cblock-head">دخول صاحب المحل</div>
                <div className="crow-line">
                  <span className="mono">{open.ownerUsername ?? 'مفيش حساب'}</span>
                  <span className={`badge ${open.ownerActive ? 'green' : 'red'}`}>{open.ownerActive ? 'شغال' : 'موقوف'}</span>
                </div>
                <button className="btn sm" style={{ marginTop: 8 }}
                  onClick={() => setModal({ kind: 'password', shop: open })}>
                  <Icon name="lock" size={14} /> كلمة سر جديدة
                </button>
              </div>

              <div className="cblock">
                <div className="cblock-head">مفتاح الترخيص</div>
                <div className="crow-line">
                  <span className="mono">{open.licenseKey}</span>
                  <button className="btn sm ghost" onClick={async () => {
                    const ok = await copyText(open.licenseKey)
                    toast(ok ? 'اتنسخ' : 'النسخ مش متاح، علّم على المفتاح وانسخه بإيدك', ok ? 'ok' : 'error')
                  }}>نسخ</button>
                </div>
              </div>

              {open.notes && (
                <div className="cblock">
                  <div className="cblock-head">ملاحظات</div>
                  <p className="hint" style={{ margin: 0 }}>{open.notes}</p>
                </div>
              )}
            </div>
            <div className="drawer-foot cdrawer-foot">
              <button className="btn primary sm" onClick={() => setModal({ kind: 'extend', shop: open })}>تجديد</button>
              <button className="btn sm" onClick={() => setModal({ kind: 'edit', shop: open })}>تعديل البيانات</button>
              <button className="btn sm" onClick={() => setModal({ kind: 'expiry', shop: open })}>تصحيح تاريخ الانتهاء</button>
              {open.status === 'active'
                ? <button className="btn danger sm" onClick={() => setModal({ kind: 'confirm', shop: open, action: 'suspend' })}>إيقاف</button>
                : <button className="btn sm" onClick={() => setModal({ kind: 'confirm', shop: open, action: open.archived ? 'restore' : 'activate' })}>
                    {open.archived ? 'استرجاع' : 'تفعيل'}
                  </button>}
              {!open.archived && (
                <button className="btn ghost sm" onClick={() => setModal({ kind: 'confirm', shop: open, action: 'archive' })}>أرشفة</button>
              )}
            </div>
          </aside>
        </>
      )}

      {modal?.kind === 'new' && (
        <NewShop plans={plans} onClose={() => setModal(null)} onSaved={() => done('المحل اتضاف')} />
      )}
      {modal?.kind === 'edit' && (
        <EditShop shop={modal.shop} plans={plans} onClose={() => setModal(null)} onSaved={() => done('اتحفظ')} />
      )}
      {modal?.kind === 'extend' && (
        <ExtendShop shop={modal.shop} plans={plans} onClose={() => setModal(null)}
          onSaved={(msg) => done(msg)} onFix={() => setModal({ kind: 'expiry', shop: modal.shop })} />
      )}
      {modal?.kind === 'expiry' && (
        <FixExpiry shop={modal.shop} onClose={() => setModal(null)} onSaved={() => done('تاريخ الانتهاء اتظبط')} />
      )}
      {modal?.kind === 'password' && (
        <ResetPassword shop={modal.shop} onClose={() => setModal(null)} />
      )}
      {modal?.kind === 'confirm' && (
        <ConfirmAction shop={modal.shop} action={modal.action} onClose={() => setModal(null)}
          onConfirm={async () => {
            if (modal.action === 'suspend') await setStatus(modal.shop, 'suspended', `اتوقف ${modal.shop.name}`)
            if (modal.action === 'activate') await setStatus(modal.shop, 'active', `اتفعل ${modal.shop.name}`)
            if (modal.action === 'archive') await setStatus(modal.shop, 'archived', `اتأرشف ${modal.shop.name}`)
            if (modal.action === 'restore') await setStatus(modal.shop, 'active', `رجع ${modal.shop.name}`)
          }} />
      )}
    </div>
  )
}

function ConfirmAction({ shop, action, onClose, onConfirm }: {
  shop: ShopRow
  action: 'suspend' | 'activate' | 'archive' | 'restore'
  onClose: () => void
  onConfirm: () => Promise<void>
}) {
  const [busy, setBusy] = useState(false)
  const copy = {
    suspend: {
      title: 'إيقاف المحل',
      body: `هيقفل دخول ${shop.name} حالاً على كل الأجهزة، وأي حد داخل هيتطرد. تقدر ترجّعه في أي وقت.`,
      cta: 'أيوه، وقّفه'
    },
    activate: {
      title: 'تفعيل المحل',
      body: `${shop.name} هيرجع يقدر يدخل تاني. لو الاشتراك منتهي، جدده الأول أو المحل هيقفل على طول.`,
      cta: 'فعّله'
    },
    archive: {
      title: 'أرشفة المحل',
      body: `${shop.name} هيتشال من القايمة وكل حساباته هتتقفل، والبيانات بتفضل محفوظة. تقدر تسترجعه من فلتر "مؤرشف".`,
      cta: 'أرشف'
    },
    restore: {
      title: 'استرجاع المحل',
      body: `${shop.name} هيرجع للقايمة. لو الاشتراك خلص، جدده بعد كده.`,
      cta: 'استرجع'
    }
  }[action]

  return (
    <Modal title={copy.title} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className={`btn ${action === 'suspend' || action === 'archive' ? 'danger' : 'primary'}`}
          disabled={busy} onClick={async () => { setBusy(true); await onConfirm(); setBusy(false) }}>
          {copy.cta}
        </button>
      </>}>
      <p style={{ margin: 0, lineHeight: 1.9 }}>{copy.body}</p>
    </Modal>
  )
}

function NewShop({ plans, onClose, onSaved }: { plans: PlanRow[]; onClose: () => void; onSaved: () => void }) {
  const defaultPlan = plans.find((p) => p.id === 'basic') ?? plans[0]
  const [form, setForm] = useState({
    name: '', ownerName: '', phone: '', plan: defaultPlan?.id ?? 'basic', billing: 'monthly', months: 1,
    deviceLimit: defaultPlan?.deviceLimit ?? 10, username: '', password: '',
    price: defaultPlan ? String(defaultPlan.monthly) : '', notes: ''
  })
  const [busy, setBusy] = useState(false)
  const plan = plans.find((p) => p.id === form.plan)

  function setPlan(id: string) {
    const p = plans.find((x) => x.id === id)
    const months = id === 'trial' ? 1 : form.months
    const suggested = p ? (form.billing === 'yearly' ? p.yearly : p.monthly) * months : 0
    setForm({ ...form, plan: id, deviceLimit: p?.deviceLimit ?? form.deviceLimit, months, price: suggested ? String(suggested) : '' })
  }

  function setBilling(billing: string) {
    const months = billing === 'yearly' ? 1 : form.months
    const suggested = plan ? (billing === 'yearly' ? plan.yearly : plan.monthly) * months : 0
    setForm({ ...form, billing, months, price: suggested ? String(suggested) : '' })
  }

  function setMonths(months: number) {
    const suggested = plan ? (form.billing === 'yearly' ? plan.yearly : plan.monthly) * months : 0
    setForm({ ...form, months, price: suggested ? String(suggested) : '' })
  }

  function suggestPassword() {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789'
    const bytes = new Uint8Array(10)
    crypto.getRandomValues(bytes)
    const pwd = Array.from(bytes).map((b) => alphabet[b % alphabet.length]).join('')
    setForm({ ...form, password: pwd })
  }

  async function save() {
    if (!form.name.trim()) { toast('اكتب اسم المحل', 'error'); return }
    if (!form.username.trim() || !form.password.trim()) { toast('اكتب اسم دخول وكلمة سر لصاحب المحل', 'error'); return }
    setBusy(true)
    try {
      await api('/api/platform/shops', {
        method: 'POST',
        body: {
          name: form.name, ownerName: form.ownerName, phone: form.phone, plan: form.plan,
          billing: form.billing, months: form.months, deviceLimit: form.deviceLimit,
          username: form.username, password: form.password, notes: form.notes,
          price: form.price ? Number(form.price) : 0
        }
      })
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  const days = form.plan === 'trial' ? 14 : (form.billing === 'yearly' ? 365 : 30) * form.months

  return (
    <Modal wide title="محل جديد" onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>إنشاء المحل</button>
      </>}>
      <div className="row">
        <div className="field"><label>اسم المحل</label>
          <input className="input" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></div>
        <div className="field"><label>اسم صاحب المحل</label>
          <input className="input" value={form.ownerName} onChange={(e) => setForm({ ...form, ownerName: e.target.value })} /></div>
        <div className="field"><label>تليفون</label>
          <input className="input mono" value={form.phone} onChange={(e) => setForm({ ...form, phone: e.target.value })} /></div>
      </div>

      <div className="row">
        <div className="field"><label>الخطة</label>
          <select className="select" value={form.plan} onChange={(e) => setPlan(e.target.value)}>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name} · {p.deviceLimit} جهاز</option>)}
          </select></div>
        <div className="field"><label>طريقة الدفع</label>
          <select className="select" value={form.billing} onChange={(e) => setBilling(e.target.value)} disabled={form.plan === 'trial'}>
            <option value="monthly">شهري</option>
            <option value="yearly">سنوي</option>
          </select></div>
        <div className="field"><label>{form.billing === 'yearly' ? 'المدة (سنين)' : 'المدة (شهور)'}</label>
          <input className="input mono" type="number" min={1} max={form.billing === 'yearly' ? 10 : 120} value={form.months}
            onChange={(e) => setMonths(Math.max(1, Number(e.target.value)))} disabled={form.plan === 'trial'} /></div>
        <div className="field"><label>حد الأجهزة</label>
          <input className="input mono" type="number" min={1} max={500} value={form.deviceLimit}
            onChange={(e) => setForm({ ...form, deviceLimit: Number(e.target.value) })} /></div>
      </div>

      <div className="row">
        <div className="field"><label>اسم دخول صاحب المحل</label>
          <input className="input mono" value={form.username} onChange={(e) => setForm({ ...form, username: e.target.value })} /></div>
        <div className="field"><label>كلمة السر</label>
          <div className="cwith-button">
            <input className="input mono" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} />
            <button className="btn sm" onClick={suggestPassword}>اقترح</button>
          </div></div>
        <div className="field"><label>المبلغ المدفوع (ج.م)</label>
          <input className="input mono" type="number" min={0} value={form.price}
            onChange={(e) => setForm({ ...form, price: e.target.value })} placeholder="0" /></div>
      </div>

      <div className="field"><label>ملاحظات (اختياري)</label>
        <input className="input" value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} /></div>

      <div className="cpreview">
        <Icon name="check" size={15} />
        <span>
          هيبقى: خطة {plan?.name ?? form.plan} · {form.plan === 'trial' ? '14 يوم' : `${days} يوم`} · حد {form.deviceLimit} جهاز
          {Number(form.price) > 0 ? ` · مدفوع ${Number(form.price).toFixed(2)} ج.م هيتسجل في المدفوعات` : ' · من غير مبلغ متسجل'}
        </span>
      </div>
    </Modal>
  )
}

function EditShop({ shop, plans, onClose, onSaved }: {
  shop: ShopRow; plans: PlanRow[]; onClose: () => void; onSaved: () => void
}) {
  const [form, setForm] = useState({
    name: shop.name, ownerName: shop.ownerName, phone: shop.phone ?? '', plan: shop.plan,
    billing: shop.billing, deviceLimit: shop.deviceLimit, notes: shop.notes ?? ''
  })
  const [busy, setBusy] = useState(false)

  async function save() {
    setBusy(true)
    try {
      await api(`/api/platform/shops/${shop.id}`, { method: 'PUT', body: form })
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title={`تعديل ${shop.name}`} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>حفظ</button>
      </>}>
      <div className="row">
        <div className="field"><label>اسم المحل</label>
          <input className="input" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></div>
        <div className="field"><label>اسم صاحب المحل</label>
          <input className="input" value={form.ownerName} onChange={(e) => setForm({ ...form, ownerName: e.target.value })} /></div>
      </div>
      <div className="row">
        <div className="field"><label>تليفون</label>
          <input className="input mono" value={form.phone} onChange={(e) => setForm({ ...form, phone: e.target.value })} /></div>
        <div className="field"><label>الخطة</label>
          <select className="select" value={form.plan} onChange={(e) => {
            const p = plans.find((x) => x.id === e.target.value)
            setForm({ ...form, plan: e.target.value, deviceLimit: p?.deviceLimit ?? form.deviceLimit })
          }}>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name} · {p.deviceLimit} جهاز</option>)}
          </select></div>
        <div className="field"><label>طريقة الدفع</label>
          <select className="select" value={form.billing} onChange={(e) => setForm({ ...form, billing: e.target.value })}>
            <option value="monthly">شهري</option>
            <option value="yearly">سنوي</option>
          </select></div>
        <div className="field"><label>حد الأجهزة</label>
          <input className="input mono" type="number" min={1} max={500} value={form.deviceLimit}
            onChange={(e) => setForm({ ...form, deviceLimit: Number(e.target.value) })} /></div>
      </div>
      <div className="field"><label>ملاحظات</label>
        <input className="input" value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} /></div>
      <div className="hint">
        المحل فيه {shop.devices} جهاز دلوقتي. الحد مش هيقبل يقل عن كده، والخطة بتحدد الحد الافتراضي.
        تغيير الخطة أو الحد هنا مش بيغيّر تاريخ الانتهاء.
      </div>
    </Modal>
  )
}

function ExtendShop({ shop, plans, onClose, onSaved, onFix }: {
  shop: ShopRow
  plans: PlanRow[]
  onClose: () => void
  onSaved: (message: string) => void
  onFix: () => void
}) {
  const [months, setMonths] = useState(1)
  const [plan, setPlan] = useState(shop.plan)
  const [billing, setBilling] = useState(shop.billing === 'yearly' ? 'yearly' : 'monthly')
  const [price, setPrice] = useState(() => {
    const p = plans.find((x) => x.id === shop.plan)
    const base = p ? (shop.billing === 'yearly' ? p.yearly : p.monthly) : 0
    return base ? String(base) : ''
  })
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [step, setStep] = useState<'form' | 'done'>('form')
  const [result, setResult] = useState<{ expiresAt: string; previousExpiresAt?: string; days: number } | null>(null)

  const planDef = plans.find((p) => p.id === plan)
  const days = (billing === 'yearly' ? 365 : 30) * months
  const newExpiry = new Date(Math.max(Date.now(), new Date(shop.expiresAt).getTime()) + days * 86400_000)

  function pick(nextPlan: string, nextBilling: string, nextMonths: number) {
    setPlan(nextPlan); setBilling(nextBilling); setMonths(nextMonths)
    const p = plans.find((x) => x.id === nextPlan)
    const base = p ? (nextBilling === 'yearly' ? p.yearly : p.monthly) : 0
    setPrice(base ? String(base * nextMonths) : '')
  }

  async function save() {
    setBusy(true)
    try {
      const res = await api<{ expiresAt: string; previousExpiresAt?: string; days: number }>(
        `/api/platform/shops/${shop.id}/extend`,
        { method: 'POST', body: { months, plan, billing, price: price ? Number(price) : 0, note } })
      setResult(res)
      setStep('done')
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  if (step === 'done' && result) {
    return (
      <Modal title="التجديد اتم" onClose={() => onSaved('اتجدد الاشتراك')}
        footer={<>
          <button className="btn" onClick={onFix}>تصحيح التاريخ</button>
          <button className="btn primary" onClick={() => onSaved('اتجدد الاشتراك')}>تمام</button>
        </>}>
        <div className="cpreview ok">
          <Icon name="check" size={16} />
          <span>{shop.name} بقى شغال لحد <b>{shortDate(result.expiresAt)}</b> (+{result.days} يوم).</span>
        </div>
        <p className="hint" style={{ marginTop: 10 }}>
          لو الرقم مش مظبوط، "تصحيح التاريخ" بيخليك تحدد يوم الانتهاء بإيدك ويرجع زي ما كان.
        </p>
      </Modal>
    )
  }

  return (
    <Modal wide title={`تجديد ${shop.name}`} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>أكد التجديد</button>
      </>}>
      <div className="cquick">
        <button className="chip-btn" onClick={() => pick(plan, 'monthly', 1)}>+ شهر</button>
        <button className="chip-btn" onClick={() => pick(plan, 'monthly', 3)}>+ 3 شهور</button>
        <button className="chip-btn" onClick={() => pick(plan, 'monthly', 6)}>+ 6 شهور</button>
        <button className="chip-btn" onClick={() => pick(plan, 'yearly', 1)}>+ سنة</button>
      </div>

      <div className="row" style={{ marginTop: 12 }}>
        <div className="field"><label>الخطة</label>
          <select className="select" value={plan} onChange={(e) => pick(e.target.value, billing, months)}>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name} · {p.deviceLimit} جهاز</option>)}
          </select></div>
        <div className="field"><label>طريقة الدفع</label>
          <select className="select" value={billing} onChange={(e) => pick(plan, e.target.value, 1)}>
            <option value="monthly">شهري</option>
            <option value="yearly">سنوي</option>
          </select></div>
        <div className="field"><label>{billing === 'yearly' ? 'المدة (سنين)' : 'المدة (شهور)'}</label>
          <input className="input mono" type="number" min={1} max={billing === 'yearly' ? 10 : 120} value={months}
            onChange={(e) => pick(plan, billing, Math.max(1, Number(e.target.value)))} /></div>
        <div className="field"><label>المبلغ المقبوض (ج.م)</label>
          <input className="input mono" type="number" min={0} value={price}
            onChange={(e) => setPrice(e.target.value)} placeholder="0" /></div>
      </div>
      <div className="field"><label>ملاحظة (اختياري)</label>
        <input className="input" value={note} onChange={(e) => setNote(e.target.value)} placeholder="مثال: دفع كاش في المحل" /></div>

      <div className="cpreview">
        <Icon name="clock" size={15} />
        <span>
          ينتهي من <b>{shortDate(shop.expiresAt)}</b> لـ <b>{shortDate(newExpiry.toISOString())}</b> · {days} يوم
          · حد {planDef?.deviceLimit ?? shop.deviceLimit} جهاز
          {Number(price) > 0 ? ` · هيتسجل ${Number(price).toFixed(2)} ج.م في المدفوعات` : ' · من غير مبلغ متسجل'}
        </span>
      </div>
    </Modal>
  )
}

function FixExpiry({ shop, onClose, onSaved }: { shop: ShopRow; onClose: () => void; onSaved: () => void }) {
  const [date, setDate] = useState(isoDay(shop.expiresAt))
  const [busy, setBusy] = useState(false)

  async function save() {
    setBusy(true)
    try {
      await api(`/api/platform/shops/${shop.id}/expiry`, { method: 'POST', body: { date } })
      onSaved()
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title={`تصحيح انتهاء ${shop.name}`} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy}>احفظ التاريخ</button>
      </>}>
      <div className="field"><label>الاشتراك ينتهي في</label>
        <input className="input mono" type="date" value={date} onChange={(e) => setDate(e.target.value)} /></div>
      <div className="hint">
        الحالي: {shortDate(shop.expiresAt)}. لو حطيت تاريخ عدّى، المحل هيتقفل حالاً لحد ما تجدده.
        ده الطريق لتصحيح تجديد بالغلط.
      </div>
    </Modal>
  )
}

function ResetPassword({ shop, onClose }: { shop: ShopRow; onClose: () => void }) {
  const [manual, setManual] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{ username: string; password: string; generated: boolean } | null>(null)

  async function run() {
    setBusy(true)
    try {
      const res = await api<{ username: string; password: string; generated: boolean }>(
        `/api/platform/shops/${shop.id}/owner-password`, { method: 'POST', body: { password: manual || null } })
      setResult(res)
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  if (result) {
    return (
      <Modal title="كلمة السر اتغيرت" onClose={onClose}
        footer={<button className="btn primary" onClick={onClose}>تمام</button>}>
        <div className="cpreview ok">
          <Icon name="check" size={16} />
          <span>ابعت البيانات دي لصاحب المحل. الكلمة مش هتظهر تاني بعد ما تقفل الشاشة.</span>
        </div>
        <div className="cfacts" style={{ marginTop: 12 }}>
          <div><span>اسم الدخول</span><b className="mono">{result.username}</b></div>
          <div><span>كلمة السر</span><b className="mono">{result.password}</b></div>
        </div>
        <button className="btn sm" style={{ marginTop: 10 }} onClick={async () => {
          const ok = await copyText(`اسم الدخول: ${result.username}\nكلمة السر: ${result.password}`)
          toast(ok ? 'اتنسخ' : 'النسخ مش متاح، علّم على البيانات وانسخها بإيدك', ok ? 'ok' : 'error')
        }}>نسخ البيانات</button>
        <p className="hint" style={{ marginTop: 10 }}>
          أي جهاز داخل بحساب صاحب المحل هيتطرد، وهيدخل بكلمة السر الجديدة.
        </p>
      </Modal>
    )
  }

  return (
    <Modal title={`كلمة سر ${shop.ownerName}`} onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={run} disabled={busy}>
          {manual ? 'غيّر لكلمة السر دي' : 'اعمل كلمة سر جديدة'}
        </button>
      </>}>
      <p className="hint" style={{ margin: 0, marginBottom: 12 }}>
        لو صاحب المحل نسي كلمة السر، اعمل واحدة جديدة وسلّمها له. اختياري: اكتب كلمة السر بنفسك.
      </p>
      <div className="field"><label>كلمة سر من عندك (اختياري)</label>
        <input className="input mono" value={manual} onChange={(e) => setManual(e.target.value)}
          placeholder="سيبها فاضية وأنا هعمل واحدة" /></div>
      <div className="cfacts">
        <div><span>اسم الدخول</span><b className="mono">{shop.ownerUsername ?? '—'}</b></div>
        <div><span>الحالة</span><b>{shop.ownerActive ? 'شغال' : 'موقوف'}</b></div>
      </div>
    </Modal>
  )
}
