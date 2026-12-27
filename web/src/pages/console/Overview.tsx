import { useEffect, useState } from 'react'
import { api } from '../../api'
import { Icon, Empty } from '../../components/ui'
import type { PlanRow, PlatformSummary, ShopRow, PaymentResponse } from './types'
import { egp, billingLabel, daysText, monthLabel, shortDate, shopState, stateBadge, stateLabel, tierLabel } from './types'
import type { View } from './index'

export default function Overview({ summary, shops, plans, loading, go, reload }: {
  summary: PlatformSummary | null
  shops: ShopRow[]
  plans: PlanRow[]
  loading: boolean
  go: (view: View, filter?: 'all' | 'active' | 'expiring' | 'expired' | 'suspended' | 'archived') => void
  reload: () => void
}) {
  const [payments, setPayments] = useState<PaymentResponse | null>(null)

  useEffect(() => {
    api<PaymentResponse>('/api/platform/payments').then(setPayments).catch(() => {})
  }, [])

  const live = shops.filter((s) => !s.archived)
  const attention = live
    .filter((s) => shopState(s) === 'expired' || shopState(s) === 'expiring' || shopState(s) === 'suspended')
    .sort((a, b) => (a.daysLeft ?? -999) - (b.daysLeft ?? -999))
    .slice(0, 6)

  const trialShops = live.filter((s) => s.plan === 'trial').length
  const capacity = live.reduce((sum, s) => sum + s.deviceLimit, 0)
  const usedDevices = live.reduce((sum, s) => sum + s.devices, 0)

  const tiles = [
    { key: 'all' as const, label: 'محل مسجل', value: summary?.shops ?? live.length, icon: 'users', tone: '' },
    { key: 'active' as const, label: 'اشتراك شغال', value: summary?.active ?? 0, icon: 'check', tone: 'green' },
    { key: 'expiring' as const, label: 'قرب ينتهي (14 يوم)', value: summary?.expiringSoon ?? 0, icon: 'clock', tone: 'amber' },
    { key: 'expired' as const, label: 'منتهي ومحتاج تجديد', value: summary?.expired ?? 0, icon: 'warn', tone: 'red' },
    { key: 'suspended' as const, label: 'موقوف', value: summary?.suspended ?? 0, icon: 'lock', tone: 'red' }
  ]

  return (
    <div className="cstack">
      <div className="ctiles">
        {tiles.map((t) => (
          <button key={t.key} className={`ctile ${t.tone}`} onClick={() => go('shops', t.key)}>
            <div className="ctile-ic"><Icon name={t.icon} size={17} /></div>
            <div>
              <div className="ctile-value">{loading ? '—' : t.value}</div>
              <div className="ctile-label">{t.label}</div>
            </div>
          </button>
        ))}
      </div>

      <div className="crow-2">
        <div className="card cmoney">
          <div className="cmoney-head">
            <div>
              <div className="hint">إيراد الاشتراكات · {summary ? monthLabel(summary.month) : 'الشهر ده'}</div>
              <div className="cmoney-value">{egp(summary?.subscriptionMonth ?? 0)}</div>
            </div>
            <span className="badge green">{summary?.salesMonth ?? 0} عملية بيع</span>
          </div>
          <div className="cmoney-grid">
            <div><span>النهارده</span><b>{egp(summary?.subscriptionToday ?? 0)}</b></div>
            <div><span>إجمالي كل الوقت</span><b>{egp(summary?.subscriptionTotal ?? 0)}</b></div>
            <div><span>أكواد لسه ما استعملتش</span><b>{summary?.codesUnused ?? 0}</b></div>
            <div><span>محلات على التجربة</span><b>{trialShops}</b></div>
          </div>
          <div className="hint cmoney-note">
            ده اللي أنت قبضته من الاشتراكات. إيراد المحلات نفسها (مبيعات اللعب والمشروبات) بيتحسب لوحده:
            <b> {egp(summary?.tenantRevenue ?? 0)}</b> على {summary?.invoices ?? 0} فاتورة.
          </div>
        </div>

        <div className="card">
          <div className="card-head">
            <h3>محتاج وقفة</h3>
            <div className="right">
              <button className="linklike" onClick={() => go('shops', 'expired')}>كل المحلات</button>
            </div>
          </div>
          {attention.length === 0
            ? <Empty text="كل المحلات شغالة ومش قريبة تنتهي" />
            : (
              <div className="clist">
                {attention.map((s) => (
                  <button key={s.id} className="clist-row" onClick={() => go('shops', shopState(s))}>
                    <div className="clist-main">
                      <b>{s.name}</b>
                      <span>{s.ownerName} · {tierLabel[s.plan] ?? s.plan} {billingLabel[s.billing] ?? ''}</span>
                    </div>
                    <span className={`badge ${stateBadge[shopState(s)]}`}>{stateLabel[shopState(s)]}</span>
                    <span className="clist-side">{daysText(s)}</span>
                  </button>
                ))}
              </div>
            )}
        </div>
      </div>

      <div className="crow-2">
        <div className="card">
          <div className="card-head">
            <h3>آخر المدفوعات</h3>
            <div className="right">
              <button className="linklike" onClick={() => go('payments')}>كل المدفوعات</button>
            </div>
          </div>
          {(payments?.items.length ?? 0) === 0
            ? <Empty text="لسه مفيش مدفوعات الشهر ده" />
            : (
              <div className="clist">
                {payments!.items.slice(0, 6).map((p) => (
                  <div key={p.id} className="clist-row static">
                    <div className="clist-main">
                      <b>{p.shop}</b>
                      <span>{p.note ?? `${tierLabel[p.tier] ?? p.tier} · ${billingLabel[p.billing] ?? p.billing}`}</span>
                    </div>
                    <span className="clist-side mono">{p.amount.toFixed(2)} ج.م</span>
                    <span className="clist-side">{shortDate(p.at)}</span>
                  </div>
                ))}
              </div>
            )}
        </div>

        <div className="card">
          <div className="card-head">
            <h3>السعة المبيعة</h3>
            <div className="right"><span className="hint">{capacity} جهاز متاح في الخطط</span></div>
          </div>
          <div className="card-body">
            <div className="ccapacity">
              <div className="ccapacity-bar">
                <span style={{ width: `${capacity === 0 ? 0 : Math.min(100, Math.round((usedDevices / capacity) * 100))}%` }} />
              </div>
              <div className="ccapacity-legend">
                <span><b>{usedDevices}</b> جهاز مربوط</span>
                <span><b>{Math.max(0, capacity - usedDevices)}</b> فاضي</span>
                <span><b>{summary?.users ?? 0}</b> حساب في المحلات</span>
              </div>
            </div>
            <div className="cplans-mini">
              {plans.map((p) => (
                <div key={p.id} className="cplan-mini">
                  <b>{p.name}</b>
                  <span>{p.deviceLimit} جهاز</span>
                  <span>{p.monthly === 0 ? 'مجاناً' : `${p.monthly.toFixed(0)} ج.م/شهر`}</span>
                </div>
              ))}
            </div>
            <button className="btn sm" style={{ marginTop: 12 }} onClick={reload}>
              <Icon name="refresh" size={15} /> تحديث الأرقام
            </button>
          </div>
        </div>
      </div>
    </div>
  )
}
