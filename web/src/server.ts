// Where the shop server lives.
// - Web/PC browser: the page is served BY the shop server, so the base is '' (same origin).
// - Android/iPhone app (Capacitor): the app is installed from the store and must be told the
//   shop address once (LAN like http://192.168.1.10:5080, or a hosted https address).
const KEY = 'cc_server'
const RECENT = 'cc_servers'

type Cap = { isNativePlatform?: () => boolean; getPlatform?: () => string }
const cap = (): Cap | undefined => (globalThis as unknown as { Capacitor?: Cap }).Capacitor

export const isNative = () => !!cap()?.isNativePlatform?.()
export const platform = () => cap()?.getPlatform?.() ?? 'web'

export function serverBase(): string {
  const saved = localStorage.getItem(KEY)
  if (saved) return saved
  return isNative() ? '' : ''
}

export const needsServer = () => isNative() && !localStorage.getItem(KEY)

/** Accepts "192.168.1.10", "192.168.1.10:5080", "shop.example.com" or a full URL. */
export function normalizeServer(raw: string): string | null {
  let v = raw.trim().replace(/\/+$/, '')
  if (!v) return null
  if (!/^https?:\/\//i.test(v)) {
    const isIp = /^\d{1,3}(\.\d{1,3}){3}(:\d+)?$/.test(v)
    v = (isIp ? 'http://' : 'https://') + v
    if (isIp && !/:\d+$/.test(v)) v += ':5080'
  }
  try {
    const u = new URL(v)
    if (u.pathname !== '/' && u.pathname !== '') return null
    return `${u.protocol}//${u.host}`
  } catch {
    return null
  }
}

export async function probeServer(base: string, timeoutMs = 4000): Promise<{ ok: boolean; error?: string }> {
  const ctl = new AbortController()
  const t = setTimeout(() => ctl.abort(), timeoutMs)
  try {
    const res = await fetch(`${base}/api/health`, { signal: ctl.signal })
    const data = await res.json().catch(() => null)
    if (res.ok && data?.service === 'cybercafe') return { ok: true }
    return { ok: false, error: 'العنوان ده مش سيرفر سيبر تايم' }
  } catch {
    return { ok: false, error: 'مش قادر أوصل للسيرفر. اتأكد إن الموبايل على واي فاي المحل وإن السيرفر شغال.' }
  } finally {
    clearTimeout(t)
  }
}

export function saveServer(base: string) {
  localStorage.setItem(KEY, base)
  const list = recentServers().filter((x) => x !== base)
  localStorage.setItem(RECENT, JSON.stringify([base, ...list].slice(0, 5)))
}

export function forgetServer() {
  localStorage.removeItem(KEY)
}

export function recentServers(): string[] {
  try { return JSON.parse(localStorage.getItem(RECENT) ?? '[]') as string[] } catch { return [] }
}
