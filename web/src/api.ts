import { serverBase } from './server'
export type Role = 'owner' | 'cashier'

export interface User {
  id: number
  shopId: number
  username: string
  fullName: string
  role: Role | 'platform'
  active: boolean
  permissions: string[]
}

export interface Shop {
  id: number
  name: string
  ownerName: string
  phone?: string | null
  plan: string
  status: string
  expiresAt: string
  createdAt?: string
  notes?: string | null
  expired?: boolean
  daysLeft?: number | null
  devices?: number
  staff?: number
  invoices?: number
  revenue?: number
}

export interface SessionItem {
  id: number
  menuItemId: number
  name: string
  qty: number
  unitPrice: number
  total: number
}

export interface Session {
  id: number
  deviceId: number
  playerName?: string | null
  state: 'running' | 'paused' | 'ended' | 'closed'
  startedAt: string
  endedAt?: string | null
  plannedMinutes: number
  rate: number
  mode: string
  scope: string
  elapsedSeconds: number
  remainingSeconds: number
  timeCharge: number
  itemsTotal: number
  total: number
  expired: boolean
  openedBy?: string
  invoiceId?: number | null
  items: SessionItem[]
}

export interface Device {
  id: number
  name: string
  type: string
  ip?: string | null
  port?: number | null
  tokenHint?: string | null
  paired: boolean
  isVirtual: boolean
  online: boolean
  heartbeatsEnabled: boolean
  consoleState: string
  lastSeenAt?: string | null
  lastError?: string | null
  hourlyRate: number
  defaultMinutes: number
  active: boolean
  padLocked: boolean
  autoLock: boolean
  notes?: string | null
  session: Session | null
}

export interface MenuItem {
  id: number
  name: string
  category: string
  price: number
  stock: number
  lowStockAt: number
  active: boolean
  emoji: string
  sortOrder: number
  low: boolean
}

export interface InvoiceLine {
  description: string
  qty: number
  unitPrice: number
  total: number
}

export interface Invoice {
  id: number
  number: string
  deviceId: number
  deviceName: string
  sessionId?: number | null
  issuedAt: string
  day: string
  seconds: number
  timeAmount: number
  itemsAmount: number
  total: number
  paymentMethod: string
  cashierName: string
  playerName?: string | null
  lines: InvoiceLine[]
}

export interface Alarm {
  id: number
  deviceId?: number | null
  deviceName: string
  type: string
  message: string
  createdAt: string
  resolvedAt?: string | null
  acked: boolean
}

export interface Summary {
  day: string
  todayTotal: number
  todayTime: number
  todayItems: number
  todayInvoices: number
  todaySeconds: number
  activeSessions: number
  devicesTotal: number
  devicesOnline: number
  openAlarms: number
  lowStock: number
}

export interface RevenueDay {
  day: string
  label: string
  total: number
  time: number
  items: number
  invoices: number
  seconds: number
}

export interface Revenue {
  days: number
  series: RevenueDay[]
  total: number
  time: number
  items: number
  invoices: number
  seconds: number
}

export interface Settings {
  shopName: string
  defaultMinutes: number
  powerAction: string
  autoLock: boolean
  closeGame: boolean
  lanIp: string
  port: number
  agentUrl: string
  publicBaseUrl?: string
  leaseSeconds?: number
  timezone: string
  version: string
}

export interface Discovered {
  name: string
  ip: string
  port: number
  tokenHint?: string | null
  version?: string | null
  lastSeen: string
}

const TOKEN_KEY = 'cc_token'
const USER_KEY = 'cc_user'

export const auth = {
  get token() {
    return localStorage.getItem(TOKEN_KEY)
  },
  get user(): User | null {
    const raw = localStorage.getItem(USER_KEY)
    if (!raw) return null
    try {
      return JSON.parse(raw) as User
    } catch {
      return null
    }
  },
  get shop(): Shop | null {
    const raw = localStorage.getItem('cc_shop')
    if (!raw) return null
    try {
      return JSON.parse(raw) as Shop
    } catch {
      return null
    }
  },
  save(token: string, user: User, shop?: Shop | null) {
    localStorage.setItem(TOKEN_KEY, token)
    localStorage.setItem(USER_KEY, JSON.stringify(user))
    if (shop) localStorage.setItem('cc_shop', JSON.stringify(shop))
    else localStorage.removeItem('cc_shop')
  },
  clear() {
    localStorage.removeItem(TOKEN_KEY)
    localStorage.removeItem(USER_KEY)
    localStorage.removeItem('cc_shop')
  }
}

export class ApiError extends Error {
  status: number
  constructor(message: string, status: number) {
    super(message)
    this.status = status
  }
}

export async function api<T>(path: string, opts: { method?: string; body?: unknown } = {}): Promise<T> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json' }
  const token = auth.token
  if (token) headers.Authorization = `Bearer ${token}`

  let res: Response
  try {
    res = await fetch(serverBase() + path, {
      method: opts.method ?? 'GET',
      headers,
      body: opts.body === undefined ? undefined : JSON.stringify(opts.body)
    })
  } catch {
    throw new ApiError('مش قادر أوصل للسيرفر. اتأكد من الشبكة وإن السيرفر شغال.', 0)
  }

  if (res.status === 401 && !path.includes('/auth/login')) {
    auth.clear()
    if (!location.pathname.endsWith('/login')) location.href = '/platform/login'
    throw new ApiError('انتهت الجلسة، سجل دخول تاني', 401)
  }

  const text = await res.text()
  let data: any = null
  try { data = text ? JSON.parse(text) : null } catch { data = null }
  if (!res.ok) {
    const message = (data && (data.error as string)) || `حصل خطأ (${res.status})`
    throw new ApiError(message, res.status)
  }
  return data as T
}

export const money = (v: number | undefined | null) =>
  `${(Number(v ?? 0)).toFixed(2)} ج.م`

export const clock = (totalSeconds: number) => {
  const s = Math.max(0, Math.floor(totalSeconds))
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = s % 60
  const pad = (n: number) => String(n).padStart(2, '0')
  return h > 0 ? `${h}:${pad(m)}:${pad(sec)}` : `${pad(m)}:${pad(sec)}`
}

export const duration = (totalSeconds: number) => {
  const s = Math.max(0, Math.floor(totalSeconds))
  const h = Math.floor(s / 3600)
  const m = Math.round((s % 3600) / 60)
  if (h > 0) return `${h} س ${m} د`
  return `${m} د`
}

export const timeOf = (iso?: string | null) =>
  iso ? new Date(iso).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }) : '—'

export const dateOf = (iso?: string | null) =>
  iso ? new Date(iso).toLocaleDateString('en-GB', { day: '2-digit', month: '2-digit', year: 'numeric' }) : '—'
