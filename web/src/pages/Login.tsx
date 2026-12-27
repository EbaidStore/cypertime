import { useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { api, auth, type Shop, type User } from '../api'
import { isNative, needsServer, normalizeServer, probeServer, recentServers, saveServer, serverBase, forgetServer } from '../server'

export default function Login() {
  const nav = useNavigate()
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [mode, setMode] = useState<'login' | 'owner' | 'staff'>('login')
  const [shopName, setShopName] = useState('')
  const [fullName, setFullName] = useState('')
  const [code, setCode] = useState('')
  const [found, setFound] = useState('')
  const [server, setServer] = useState(serverBase())
  const [askServer, setAskServer] = useState(needsServer())
  const [address, setAddress] = useState('')

  async function connect(e: React.FormEvent) {
    e.preventDefault()
    const base = normalizeServer(address)
    if (!base) { setError('اكتب عنوان صحيح، مثال: 192.168.1.10'); return }
    setBusy(true); setError('')
    const res = await probeServer(base)
    setBusy(false)
    if (!res.ok) { setError(res.error ?? 'تعذر الاتصال'); return }
    saveServer(base); setServer(base); setAskServer(false)
  }

  async function register(e: React.FormEvent) {
    e.preventDefault()
    setBusy(true); setError('')
    try {
      const path = mode === 'owner' ? '/api/auth/register/owner' : '/api/auth/register/staff'
      const body = mode === 'owner'
        ? { shopName, ownerName: fullName, username, password }
        : { code, fullName, username, password }
      const res = await api<{ token: string; user: User; shop?: Shop | null; shopCode?: string }>(path, { method: 'POST', body })
      auth.save(res.token, res.user, res.shop)
      nav('/', { replace: true })
    } catch (err: any) {
      setError(err.message ?? 'حصل خطأ')
    } finally { setBusy(false) }
  }

  async function lookup(c: string) {
    setCode(c); setFound('')
    if (c.trim().length < 4) return
    try {
      const res = await api<{ name: string }>(`/api/auth/shop?code=${encodeURIComponent(c.trim())}`)
      setFound(res.name)
    } catch { setFound('') }
  }

  async function submit(e: React.FormEvent) {
    e.preventDefault()
    setBusy(true)
    setError('')
    try {
      const res = await api<{ token: string; user: User; shop?: Shop | null }>('/api/auth/login', {
        method: 'POST',
        body: { username, password }
      })
      auth.save(res.token, res.user, res.shop)
      nav('/', { replace: true })
    } catch (err: any) {
      setError(err.message ?? 'حصل خطأ')
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="login-page">
      <div className="login-brand">
        <div>
          <div className="brand" style={{ padding: 0 }}>
            <div className="brand-mark">ت</div>
            <div className="brand-text">
              <b style={{ fontSize: 18 }}>سيبر تايم</b>
              <span style={{ color: '#7d8ba6' }}>نظام إدارة الكافيه</span>
            </div>
          </div>
          <h2 style={{ marginTop: 46 }}>كل جهاز، كل جلسة،<br />كل جنيه… في مكان واحد.</h2>
          <p>تايمر بيشتغل لوحده، مشروبات بتتحسب على الجلسة، فاتورة بتطلع في ثانية، وإيراد اليوم قدام عينك.</p>
          <div className="login-feats">
            <div className="login-feat"><div className="tick">✓</div><div><b>الجلسات من السيستم بس</b><span>مفيش حد يفتح تايم من على الجهاز لوحده</span></div></div>
            <div className="login-feat"><div className="tick">✓</div><div><b>إنذار فوري لو الجهاز فصل</b><span>البايلود بيبعت نبضة كل ثانية، وأي غياب بيظهر على الشاشة</span></div></div>
            <div className="login-feat"><div className="tick">✓</div><div><b>فاتورة وإيراد يومي</b><span>وقت + مشروبات، والمخزون بيقل لوحده</span></div></div>
          </div>
        </div>
        <div style={{ color: '#5c6b83', fontSize: 12, position: 'relative', zIndex: 2 }}>
          سجل الدخول للمالك أو الكاشير
        </div>
      </div>

      <div className="login-form">
        <div className="login-card">
          <div className="login-mini-brand"><div className="brand-mark">ت</div><b>سيبر تايم</b></div>
          <h1>{askServer ? 'اتصل بالمحل' : mode === 'login' ? 'تسجيل الدخول' : mode === 'owner' ? 'محل جديد' : 'حساب استاف'}</h1>
          <p className="muted">
            {askServer ? 'مرة واحدة بس: اكتب عنوان سيرفر المحل' : mode === 'login' ? 'ادخل بيانات حسابك عشان تبدأ الوردية'
              : mode === 'owner' ? 'اعمل محل جديد وابدأ في دقيقة'
              : 'ادخل كود المحل اللي صاحبه بعتهولك'}
          </p>
          {error && <div className="err">{error}</div>}

          {askServer && (
          <form onSubmit={connect}>
            <div className="field">
              <label>عنوان سيرفر المحل</label>
              <input className="input" dir="ltr" inputMode="url" value={address} onChange={(e) => setAddress(e.target.value)}
                placeholder="192.168.1.10" autoFocus />
              <div className="hint">مكتوب على شاشة السيرفر في المحل. لو السيرفر أونلاين اكتب الدومين.</div>
            </div>
            <button className="btn primary" style={{ width: '100%', padding: '12px' }} disabled={busy}>
              {busy ? 'بيتصل…' : 'اتصال'}
            </button>
            {recentServers().length > 0 && (
              <div className="recent-servers">
                {recentServers().map((r) => (
                  <button type="button" key={r} className="chip" dir="ltr" onClick={() => setAddress(r)}>{r.replace(/^https?:\/\//, '')}</button>
                ))}
              </div>
            )}
          </form>
          )}

          {!askServer && mode === 'login' && (
          <form onSubmit={submit}>
            <div className="field">
              <label>اسم المستخدم</label>
              <input className="input" value={username} onChange={(e) => setUsername(e.target.value)} autoFocus />
            </div>
            <div className="field">
              <label>كلمة السر</label>
              <input className="input" type="password" value={password} onChange={(e) => setPassword(e.target.value)} />
            </div>
            <button className="btn primary" style={{ width: '100%', padding: '12px' }} disabled={busy}>
              {busy ? 'بيدخل…' : 'دخول'}
            </button>
          </form>
          )}

          {!askServer && mode !== 'login' && (
          <form onSubmit={register}>
            {mode === 'owner' ? (
              <>
                <div className="field">
                  <label>اسم المحل</label>
                  <input className="input" value={shopName} onChange={(e) => setShopName(e.target.value)} autoFocus />
                </div>
                <div className="field">
                  <label>اسمك</label>
                  <input className="input" value={fullName} onChange={(e) => setFullName(e.target.value)} />
                </div>
              </>
            ) : (
              <>
                <div className="field">
                  <label>كود المحل</label>
                  <input className="input" value={code} onChange={(e) => lookup(e.target.value)} autoFocus placeholder="مثال: 7KQ2MP" />
                  {found && <div className="hint" style={{ color: 'var(--green)', fontWeight: 700 }}>المحل: {found}</div>}
                </div>
                <div className="field">
                  <label>اسمك</label>
                  <input className="input" value={fullName} onChange={(e) => setFullName(e.target.value)} />
                </div>
              </>
            )}
            <div className="field">
              <label>اسم المستخدم</label>
              <input className="input" value={username} onChange={(e) => setUsername(e.target.value)} />
            </div>
            <div className="field">
              <label>كلمة السر</label>
              <input className="input" type="password" value={password} onChange={(e) => setPassword(e.target.value)} />
            </div>
            <button className="btn primary" style={{ width: '100%', padding: '12px' }} disabled={busy}>
              {busy ? 'بيحفظ…' : mode === 'owner' ? 'اعمل المحل' : 'سجل الحساب'}
            </button>
          </form>
          )}

          {!askServer && <>
          <div className="role-pick">
            <button type="button" className={`role-btn ${mode === 'owner' ? 'on' : ''}`} onClick={() => { setMode('owner'); setError('') }}>
              <b>صاحب المحل</b><span>محل جديد، كل الصلاحيات</span>
            </button>
            <button type="button" className={`role-btn ${mode === 'staff' ? 'on' : ''}`} onClick={() => { setMode('staff'); setError('') }}>
              <b>استاف</b><span>بكود المحل، من غير إيقاف مؤقت</span>
            </button>
          </div>
          <div className="hint" style={{ marginTop: 14, textAlign: 'center' }}>
            {mode === 'login'
              ? <button type="button" className="linklike" onClick={() => { setMode('owner'); setError('') }}>عندك محل جديد؟ سجله</button>
              : <button type="button" className="linklike" onClick={() => { setMode('login'); setError('') }}>رجوع لتسجيل الدخول</button>}
          </div>
          {isNative() && server && (
            <div className="hint server-line">
              <span dir="ltr">{server.replace(/^https?:\/\//, '')}</span>
              <button type="button" className="linklike" onClick={() => { forgetServer(); setAskServer(true); setAddress(server) }}>تغيير المحل</button>
            </div>
          )}
          </>}
        </div>
      </div>
    </div>
  )
}
