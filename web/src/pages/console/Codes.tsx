import { useCallback, useEffect, useState } from 'react'
import { api } from '../../api'
import { Icon, Modal, toast, Empty } from '../../components/ui'
import type { CodeResponse, CodeRow, PlanRow, ShopRow } from './types'
import { egp, billingLabel, copyText, dateTime, shortDate, tierLabel } from './types'

const states = [
  { id: 'all', label: 'الكل' },
  { id: 'unused', label: 'لسه جديد' },
  { id: 'used', label: 'مستخدم' },
  { id: 'revoked', label: 'ملغي' },
  { id: 'expired', label: 'منتهي' }
]

const stateBadge: Record<string, string> = { unused: 'amber', used: 'green', revoked: 'red', expired: '' }
const stateLabel: Record<string, string> = { unused: 'جديد', used: 'مستخدم', revoked: 'ملغي', expired: 'منتهي' }

export default function Codes({ shops, plans, refreshKey, reload }: {
  shops: ShopRow[]
  plans: PlanRow[]
  refreshKey: number
  reload: () => void
}) {
  const [data, setData] = useState<CodeResponse | null>(null)
  const [state, setState] = useState('all')
  const [shopId, setShopId] = useState<number | ''>('')
  const [q, setQ] = useState('')
  const [issuing, setIssuing] = useState(false)
  const [issued, setIssued] = useState<{ code: string; shop: string; price: number; validUntil?: string } | null>(null)
  const [revoking, setRevoking] = useState<CodeRow | null>(null)

  const load = useCallback(() => {
    const params = new URLSearchParams()
    if (state !== 'all') params.set('state', state)
    if (shopId) params.set('shopId', String(shopId))
    if (q.trim()) params.set('q', q.trim())
    api<CodeResponse>(`/api/platform/codes?${params.toString()}`)
      .then(setData)
      .catch((e) => toast(e.message, 'error'))
  }, [state, shopId, q])

  useEffect(() => { load() }, [load, refreshKey])

  async function revoke() {
    if (!revoking) return
    try {
      await api(`/api/platform/codes/${revoking.id}/revoke`, { method: 'POST', body: {} })
      toast('الكود اتلغي')
      setRevoking(null)
      load()
      reload()
    } catch (e: any) { toast(e.message, 'error') }
  }

  const liveShops = shops.filter((s) => !s.archived)

  return (
    <div className="cstack">
      <div className="card">
        <div className="card-head ctoolbar">
          <h3>أكواد التفعيل <span className="hint">{data?.total ?? 0}</span></h3>
          <div className="right">
            <div className="csearch">
              <Icon name="search" size={14} />
              <input className="input" placeholder="دور بالكود أو الملاحظة" value={q} onChange={(e) => setQ(e.target.value)} />
            </div>
            <select className="select" value={shopId} onChange={(e) => setShopId(e.target.value ? Number(e.target.value) : '')}>
              <option value="">كل المحلات</option>
              {liveShops.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
            </select>
            <button className="btn primary sm" onClick={() => setIssuing(true)} disabled={liveShops.length === 0}>
              <Icon name="plus" size={14} /> كود جديد
            </button>
          </div>
        </div>

        <div className="cchips">
          {states.map((s) => (
            <button key={s.id} className={`chip-btn ${state === s.id ? 'active' : ''}`} onClick={() => setState(s.id)}>
              {s.label}
              {data && s.id !== 'all' ? <b> {data.counts[s.id as keyof CodeResponse['counts']] ?? 0}</b> : null}
              {data && s.id === 'all' ? <b> {data.counts.all}</b> : null}
            </button>
          ))}
        </div>

        {(data?.items.length ?? 0) === 0
          ? <Empty text={liveShops.length === 0 ? 'اعمل محل الأول وبعدها أصدر كود' : 'مفيش أكواد في الفلتر ده'} />
          : (
            <div className="table-wrap">
              <table className="table ctable">
                <thead>
                  <tr>
                    <th>الكود</th>
                    <th>المحل</th>
                    <th>الخطة</th>
                    <th>المدة</th>
                    <th>السعر</th>
                    <th>الحالة</th>
                    <th>اتعمل</th>
                    <th>صالح لحد</th>
                    <th>اتستخدم</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {data!.items.map((c) => (
                    <tr key={c.id}>
                      <td>
                        <span className="mono ccode">{c.code}</span>
                        <button className="btn ghost sm" title="نسخ الكود" onClick={async () => {
                          const ok = await copyText(c.code)
                          toast(ok ? 'الكود اتنسخ' : 'النسخ مش متاح هنا، علّم على الكود وانسخه بإيدك', ok ? 'ok' : 'error')
                        }}><Icon name="copy" size={14} /></button>
                      </td>
                      <td>{c.shop}</td>
                      <td><span className="badge blue">{tierLabel[c.tier] ?? c.tier}</span></td>
                      <td>{billingLabel[c.plan] ?? c.plan} · {c.days} يوم</td>
                      <td className="mono">{egp(c.price)}</td>
                      <td><span className={`badge ${stateBadge[c.state]}`}>{stateLabel[c.state]}</span></td>
                      <td className="mono">{shortDate(c.createdAt)}</td>
                      <td className="mono">{shortDate(c.validUntil)}</td>
                      <td className="mono">{c.usedAt ? shortDate(c.usedAt) : '—'}</td>
                      <td className="cactions">
                        {c.state === 'unused' && (
                          <button className="btn danger sm" onClick={() => setRevoking(c)}>إلغاء</button>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        {data && data.total > data.items.length && (
          <div className="hint" style={{ padding: '10px 18px' }}>
            بيظهر أول {data.items.length} كود من {data.total}. استخدم البحث أو فلتر المحل تشوف الباقي.
          </div>
        )}
      </div>

      {issuing && (
        <IssueCode shops={liveShops} plans={plans} onClose={() => setIssuing(false)}
          onIssued={(res) => {
            setIssuing(false)
            setIssued(res)
            load()
            reload()
          }} />
      )}

      {issued && (
        <Modal title="الكود جاهز" onClose={() => setIssued(null)}
          footer={<button className="btn primary" onClick={() => setIssued(null)}>تمام</button>}>
          <div className="cbig-code mono">{issued.code}</div>
          <div className="cquick" style={{ marginTop: 10 }}>
            <button className="btn sm" onClick={async () => {
              const ok = await copyText(issued.code)
              toast(ok ? 'الكود اتنسخ' : 'النسخ مش متاح هنا، علّم على الكود وانسخه بإيدك', ok ? 'ok' : 'error')
            }}><Icon name="copy" size={14} /> نسخ الكود</button>
          </div>
          <div className="cfacts" style={{ marginTop: 12 }}>
            <div><span>المحل</span><b>{issued.shop}</b></div>
            <div><span>المبلغ</span><b>{egp(issued.price)}</b></div>
            <div><span>صالح لحد</span><b>{shortDate(issued.validUntil)}</b></div>
          </div>
          <p className="hint" style={{ marginTop: 10 }}>
            ابعت الكود لصاحب المحل يدخله في شاشة الاشتراك. لو النسخ مش شغال، الكود مكتوب قدامك تقدر تحددّه وتنسخه.
          </p>
        </Modal>
      )}

      {revoking && (
        <Modal title="إلغاء الكود" onClose={() => setRevoking(null)}
          footer={<>
            <button className="btn" onClick={() => setRevoking(null)}>سيبه</button>
            <button className="btn danger" onClick={revoke}>أيوه، الغيه</button>
          </>}>
          <p style={{ margin: 0, lineHeight: 1.9 }}>
            الكود <b className="mono">{revoking.code}</b> هيبقى مش صالح، ومش هينفع يتفعل.
            لو كان متسجل عليه مبلغ، المبلغ هيتشال من إيراد الشهر.
          </p>
        </Modal>
      )}
    </div>
  )
}

function IssueCode({ shops, plans, onClose, onIssued }: {
  shops: ShopRow[]
  plans: PlanRow[]
  onClose: () => void
  onIssued: (res: { code: string; shop: string; price: number; validUntil?: string }) => void
}) {
  const [shopId, setShopId] = useState<number>(shops[0]?.id ?? 0)
  const shop = shops.find((s) => s.id === shopId)
  const [tier, setTier] = useState(shop?.plan ?? 'basic')
  const [billing, setBilling] = useState(shop?.billing === 'yearly' ? 'yearly' : 'monthly')
  const plan = plans.find((p) => p.id === tier)
  const [price, setPrice] = useState(String(plan ? (billing === 'yearly' ? plan.yearly : plan.monthly) : 0))
  const [validDays, setValidDays] = useState(90)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)

  function pickTier(next: string) {
    const p = plans.find((x) => x.id === next)
    setTier(next)
    setPrice(String(p ? (billing === 'yearly' ? p.yearly : p.monthly) : 0))
  }

  function pickBilling(next: string) {
    setBilling(next)
    setPrice(String(plan ? (next === 'yearly' ? plan.yearly : plan.monthly) : 0))
  }

  async function save() {
    setBusy(true)
    try {
      const res = await api<{ code: string; shop: string; price: number; validUntil?: string }>('/api/platform/codes', {
        method: 'POST',
        body: { shopId, tier, plan: billing, price: price ? Number(price) : 0, note, validDays }
      })
      onIssued(res)
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  return (
    <Modal title="كود تفعيل جديد" onClose={onClose}
      footer={<>
        <button className="btn" onClick={onClose}>إلغاء</button>
        <button className="btn primary" onClick={save} disabled={busy || !shopId}>أصدر الكود</button>
      </>}>
      <div className="field"><label>المحل</label>
        <select className="select" value={shopId} onChange={(e) => setShopId(Number(e.target.value))}>
          {shops.map((s) => <option key={s.id} value={s.id}>{s.name} · {tierLabel[s.plan] ?? s.plan}</option>)}
        </select></div>
      <div className="row">
        <div className="field"><label>الخطة</label>
          <select className="select" value={tier} onChange={(e) => pickTier(e.target.value)}>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name} · {p.deviceLimit} جهاز</option>)}
          </select></div>
        <div className="field"><label>المدة</label>
          <select className="select" value={billing} onChange={(e) => pickBilling(e.target.value)}>
            <option value="monthly">شهري · 30 يوم</option>
            <option value="yearly">سنوي · 365 يوم</option>
          </select></div>
        <div className="field"><label>السعر (ج.م)</label>
          <input className="input mono" type="number" min={0} value={price} onChange={(e) => setPrice(e.target.value)} /></div>
      </div>
      <div className="row">
        <div className="field"><label>الكود صالح كام يوم</label>
          <input className="input mono" type="number" min={1} max={730} value={validDays}
            onChange={(e) => setValidDays(Number(e.target.value))} /></div>
        <div className="field"><label>ملاحظة (اختياري)</label>
          <input className="input" value={note} onChange={(e) => setNote(e.target.value)} placeholder="مثال: دفعه في المحل" /></div>
      </div>
      <div className="cpreview">
        <Icon name="receipt" size={15} />
        <span>
          كود لمحل <b>{shop?.name ?? '—'}</b> · خطة {plan?.name ?? tier} · {billing === 'yearly' ? '365' : '30'} يوم
          · {Number(price) > 0 ? `هيتسجل ${Number(price).toFixed(2)} ج.م في المدفوعات` : 'من غير مبلغ متسجل'}
          · يلزم يتفعل قبل {validDays} يوم
        </span>
      </div>
    </Modal>
  )
}
