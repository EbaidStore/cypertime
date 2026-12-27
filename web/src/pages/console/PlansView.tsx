import { Icon } from '../../components/ui'
import type { PlanRow, PlatformSummary } from './types'
import { egp } from './types'

export default function PlansView({ plans, summary }: { plans: PlanRow[]; summary: PlatformSummary | null }) {
  return (
    <div className="cstack">
      <div className="cplans">
        {plans.map((p) => (
          <div key={p.id} className={`cplan ${p.id === 'pro' ? 'featured' : ''}`}>
            {p.id === 'pro' && <span className="cplan-tag">الأكثر بيعاً</span>}
            <div className="cplan-name">{p.name}</div>
            <div className="cplan-tagline">{p.tagline}</div>
            <div className="cplan-price">
              {p.monthly === 0 ? <b>مجاناً</b> : <><b>{p.monthly.toFixed(0)}</b><span>ج.م / شهر</span></>}
            </div>
            {p.yearly > 0 && (
              <div className="cplan-year">
                أو {p.yearly.toFixed(0)} ج.م في السنة
                <span className="badge green">توفير {Math.round((1 - p.yearly / (p.monthly * 12)) * 100)}%</span>
              </div>
            )}
            <ul className="cplan-features">
              {p.features.map((f) => <li key={f}><Icon name="check" size={14} />{f}</li>)}
            </ul>
            <div className="cplan-foot">
              <span className="hint">حد {p.deviceLimit} جهاز · السيرفر بيرفض أي جهاز زيادة</span>
            </div>
          </div>
        ))}
      </div>

      <div className="card">
        <div className="card-head"><h3>إزاي الخطط بتشتغل</h3></div>
        <div className="card-body cprose">
          <p>
            الخطة بتحدد عدد الأجهزة اللي المحل يقدر يربطها بالسيرفر. لما يوصل للحد، شاشة الأجهزة عنده بترفض
            إضافة جهاز جديد وبتقول له يرقّي الخطة، فالفرق بين أساسي وبرو فرق حقيقي مش اسم.
          </p>
          <p>
            السعر اللي فوق هو المقترح بس. وقت إنشاء محل أو تجديد أو إصدار كود، تقدر تكتب المبلغ اللي اتفقت عليه،
            والمبلغ ده هو اللي بيتسجل في المدفوعات وإيراد الشهر.
          </p>
          <p>
            التجربة 14 يوم بحد 4 أجهزة، ومش بتتجدد لوحدها: لما تخلص، المحل بيتقفل بحسابه ورسالة واضحة لحد ما تجدده.
          </p>
          {summary && (
            <div className="cfacts" style={{ marginTop: 14 }}>
              <div><span>محلات على التجربة</span><b>{summary.trial}</b></div>
              <div><span>محلات مدفوعة</span><b>{Math.max(0, summary.shops - summary.trial - summary.archived)}</b></div>
              <div><span>إيراد الشهر</span><b>{egp(summary.subscriptionMonth)}</b></div>
              <div><span>إجمالي الإيراد</span><b>{egp(summary.subscriptionTotal)}</b></div>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
