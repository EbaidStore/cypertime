import { useCallback, useEffect, useState } from 'react'
import { api } from '../../api'
import { Icon, Empty, toast } from '../../components/ui'
import type { PaymentResponse } from './types'
import { egp, billingLabel, dateTime, kindLabel, monthLabel, tierLabel } from './types'

export default function Payments({ refreshKey }: { refreshKey: number }) {
  const [month, setMonth] = useState<string>('')
  const [data, setData] = useState<PaymentResponse | null>(null)
  const [busy, setBusy] = useState(false)

  const load = useCallback(() => {
    setBusy(true)
    const qs = month ? `?month=${month}` : ''
    api<PaymentResponse>(`/api/platform/payments${qs}`)
      .then(setData)
      .catch((e) => toast(e.message, 'error'))
      .finally(() => setBusy(false))
  }, [month])

  useEffect(() => { load() }, [load, refreshKey])

  return (
    <div className="cstack">
      <div className="ctiles">
        <div className="ctile">
          <div className="ctile-ic"><Icon name="money" size={17} /></div>
          <div>
            <div className="ctile-value">{egp(data?.monthTotal ?? 0)}</div>
            <div className="ctile-label">مقبوض {data ? monthLabel(data.month) : ''}</div>
          </div>
        </div>
        <div className="ctile">
          <div className="ctile-ic"><Icon name="receipt" size={17} /></div>
          <div>
            <div className="ctile-value">{data?.monthCount ?? 0}</div>
            <div className="ctile-label">عمليات الشهر</div>
          </div>
        </div>
        <div className="ctile">
          <div className="ctile-ic"><Icon name="chart" size={17} /></div>
          <div>
            <div className="ctile-value">{egp(data?.allTotal ?? 0)}</div>
            <div className="ctile-label">إجمالي كل الوقت</div>
          </div>
        </div>
        <div className="ctile">
          <div className="ctile-ic"><Icon name="warn" size={17} /></div>
          <div>
            <div className="ctile-value">{egp(data?.refundedMonth ?? 0)}</div>
            <div className="ctile-label">أكواد اتلغت الشهر ده</div>
          </div>
        </div>
      </div>

      <div className="card">
        <div className="card-head ctoolbar">
          <h3>سجل المدفوعات</h3>
          <div className="right">
            <select className="select" value={month || data?.month || ''} onChange={(e) => setMonth(e.target.value)}>
              {(data?.months ?? []).map((m) => <option key={m} value={m}>{monthLabel(m)}</option>)}
            </select>
            <button className="btn sm" onClick={load} disabled={busy}>
              <Icon name="refresh" size={15} /> تحديث
            </button>
          </div>
        </div>

        {(data?.items.length ?? 0) === 0
          ? <Empty text="مفيش مدفوعات متسجلة الشهر ده" />
          : (
            <div className="table-wrap">
              <table className="table ctable">
                <thead>
                  <tr>
                    <th>المحل</th>
                    <th>النوع</th>
                    <th>الخطة</th>
                    <th>المدة</th>
                    <th>المبلغ</th>
                    <th>التاريخ</th>
                    <th>ملاحظة</th>
                  </tr>
                </thead>
                <tbody>
                  {data!.items.map((p) => (
                    <tr key={p.id}>
                      <td><div className="ccell-main">{p.shop}</div><div className="ccell-sub">سجلها {p.by === 'platform' ? 'أنت' : p.by}</div></td>
                      <td><span className={`badge ${p.kind === 'new' ? 'green' : p.kind === 'code' ? 'blue' : ''}`}>{kindLabel[p.kind] ?? p.kind}</span></td>
                      <td>{tierLabel[p.tier] ?? p.tier} · {billingLabel[p.billing] ?? p.billing}</td>
                      <td className="mono">{p.days} يوم</td>
                      <td className="mono">
                        {egp(p.amount)}
                        {p.refunded && <div className="ccell-sub">اتشال (كود ملغي)</div>}
                      </td>
                      <td className="mono">{dateTime(p.at)}</td>
                      <td className="hint">{p.note ?? '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        <div className="hint" style={{ padding: '10px 18px' }}>
          المبالغ دي اللي أنت قبضته من الاشتراكات. بتتسجل وقت إنشاء المحل، وقت التجديد، ووقت إصدار كود بسعره.
          لو كود اتلغى قبل ما يتستخدم، مبلغه بيتشال من إيراد الشهر.
        </div>
      </div>
    </div>
  )
}
