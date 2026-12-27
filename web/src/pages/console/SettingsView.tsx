import { useEffect, useState } from 'react'
import { api } from '../../api'
import { Icon, toast } from '../../components/ui'
import type { PlatformSummary } from './types'
import { egp, monthLabel } from './types'

export default function SettingsView({ summary }: { summary: PlatformSummary | null }) {
  const [current, setCurrent] = useState('')
  const [next, setNext] = useState('')
  const [repeat, setRepeat] = useState('')
  const [busy, setBusy] = useState(false)

  async function changePassword() {
    if (next.length < 10) { toast('كلمة السر الجديدة 10 حروف على الأقل', 'error'); return }
    if (next !== repeat) { toast('كلمتين السر مش زي بعض', 'error'); return }
    setBusy(true)
    try {
      await api('/api/platform/password', { method: 'POST', body: { currentPassword: current, newPassword: next } })
      setCurrent(''); setNext(''); setRepeat('')
      toast('كلمة السر اتغيرت')
    } catch (e: any) { toast(e.message, 'error') } finally { setBusy(false) }
  }

  const [store, setStore] = useState<{url: string; whatsAppUrl: string} | null>(null)
  const [storeError, setStoreError] = useState('')
  const [storeBusy, setStoreBusy] = useState(false)
  useEffect(() => {
    api<{url: string; whatsAppUrl: string}>('/api/platform/storefront').then(setStore).catch((e) => setStoreError(e.message))
  }, [])
  async function saveStore() {
    if (!store) return
    setStoreBusy(true); setStoreError('')
    try { setStore(await api('/api/platform/storefront', { method: 'PUT', body: store })); toast('إعدادات المتجر اتحفظت') }
    catch (e) { setStoreError(e instanceof Error ? e.message : 'مقدرناش نحفظ إعدادات المتجر') }
    finally { setStoreBusy(false) }
  }
  const address = typeof window !== 'undefined' ? window.location.origin : ''

  return (
    <div className="cstack">
      <div className="card">
        <div className="card-head"><h3>متجري في تطبيق المحل</h3></div>
        <div className="card-body">
          {storeError && <p role="alert" className="err">{storeError}</p>}
          {store && <>
            <div className="field"><label htmlFor="store-url">رابط المتجر</label><input id="store-url" dir="ltr" className="input" value={store.url} onChange={(e) => setStore({...store, url:e.target.value})}/></div>
            <div className="field"><label htmlFor="store-wa">رابط واتساب جاهز (اختياري)</label><input id="store-wa" dir="ltr" className="input" value={store.whatsAppUrl} onChange={(e) => setStore({...store, whatsAppUrl:e.target.value})}/></div>
            <p className="hint">بيظهر لصاحب المحل بس. سيب الرابط فاضي لو عايز تخفي الزر.</p>
            <button className="btn primary" disabled={storeBusy} onClick={saveStore}>احفظ إعدادات المتجر</button>
          </>}
        </div>
      </div>
      <div className="crow-2">
        <div className="card">
          <div className="card-head"><h3>كلمة سر مالك النظام</h3></div>
          <div className="card-body">
            <p className="hint" style={{ marginTop: 0 }}>
              كلمة السر دي هي مفتاح اللوحة كلها. غيّرها لو حد شافها. 10 حروف على الأقل.
            </p>
            <div className="field"><label>كلمة السر الحالية</label>
              <input className="input mono" type="password" value={current} onChange={(e) => setCurrent(e.target.value)} /></div>
            <div className="row">
              <div className="field"><label>كلمة السر الجديدة</label>
                <input className="input mono" type="password" value={next} onChange={(e) => setNext(e.target.value)} /></div>
              <div className="field"><label>كررها</label>
                <input className="input mono" type="password" value={repeat} onChange={(e) => setRepeat(e.target.value)} /></div>
            </div>
            <button className="btn primary" onClick={changePassword} disabled={busy || !current || !next}>
              <Icon name="lock" size={15} /> غيّر كلمة السر
            </button>
            <p className="hint" style={{ marginBottom: 0, marginTop: 10 }}>
              بعد التغيير، أي جهاز تاني داخل بالحساب ده هيتطرد، وأنت تفضل داخل على الجهاز ده.
            </p>
          </div>
        </div>

        <div className="card">
          <div className="card-head"><h3>السيرفر والحالة</h3></div>
          <div className="card-body">
            <div className="cfacts">
              <div><span>عنوان السيرفر</span><b className="mono">{address}</b></div>
              <div><span>الشهر الحالي</span><b>{summary ? monthLabel(summary.month) : '—'}</b></div>
              <div><span>محلات مسجلة</span><b>{summary?.shops ?? 0}</b></div>
              <div><span>محلات مؤرشفة</span><b>{summary?.archived ?? 0}</b></div>
              <div><span>أجهزة مربوطة</span><b>{summary?.devices ?? 0}</b></div>
              <div><span>حسابات في المحلات</span><b>{summary?.users ?? 0}</b></div>
              <div><span>أكواد لسه ما استعملتش</span><b>{summary?.codesUnused ?? 0}</b></div>
              <div><span>إيراد اشتراكات كل الوقت</span><b>{egp(summary?.subscriptionTotal)}</b></div>
            </div>
            <p className="hint" style={{ marginTop: 14, marginBottom: 0 }}>
              لو العنوان غلط أو السيرفر اتغيّر، استخدم "تغيير السيرفر" في الشريط اللي فوق النافذة.
              اللوحة دي هي نفسها اللي بتفتح من المتصفح على نفس العنوان.
            </p>
          </div>
        </div>
      </div>
    </div>
  )
}
