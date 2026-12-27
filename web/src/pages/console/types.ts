export interface PlanRow {
  id: string
  name: string
  tagline: string
  deviceLimit: number
  features: string[]
  monthly: number
  yearly: number
}

export interface ShopRow {
  id: number
  name: string
  ownerName: string
  phone?: string | null
  plan: string
  billing: string
  status: string
  licenseKey: string
  deviceLimit: number
  notes?: string | null
  archived: boolean
  expiresAt: string
  createdAt: string
  expired: boolean
  daysLeft?: number | null
  devices: number
  staff: number
  invoices: number
  revenue: number
  ownerUsername?: string | null
  ownerActive: boolean
  paidTotal: number
  lastPaymentAt?: string | null
}

export interface CodeRow {
  id: number
  code: string
  shopId: number
  shop: string
  plan: string
  tier: string
  days: number
  price: number
  state: 'unused' | 'used' | 'revoked' | 'expired'
  createdAt: string
  validUntil?: string | null
  usedAt?: string | null
  note?: string | null
}

export interface CodeResponse {
  items: CodeRow[]
  total: number
  counts: { all: number; unused: number; used: number; revoked: number; expired: number }
}

export interface PaymentRow {
  id: number
  shop: string
  shopId: number
  kind: string
  amount: number
  tier: string
  billing: string
  days: number
  note?: string | null
  at: string
  by: string
  refunded: boolean
}

export interface PaymentResponse {
  month: string
  months: string[]
  items: PaymentRow[]
  monthTotal: number
  monthCount: number
  allTotal: number
  refundedMonth: number
}

export interface PlatformSummary {
  shops: number
  active: number
  suspended: number
  expired: number
  expiringSoon: number
  archived: number
  trial: number
  devices: number
  users: number
  invoices: number
  tenantRevenue: number
  subscriptionMonth: number
  subscriptionToday: number
  subscriptionTotal: number
  salesMonth: number
  codesUnused: number
  codesUsed: number
  month: string
}

export const tierLabel: Record<string, string> = {
  trial: 'تجربة',
  basic: 'أساسي',
  pro: 'برو',
  // older rows stored the billing period in the plan column
  monthly: 'شهري',
  yearly: 'سنوي'
}

export const billingLabel: Record<string, string> = { monthly: 'شهري', yearly: 'سنوي' }

export const kindLabel: Record<string, string> = {
  new: 'محل جديد',
  renewal: 'تجديد',
  code: 'كود تفعيل',
  correction: 'تصحيح'
}

export type ShopState = 'active' | 'expiring' | 'expired' | 'suspended' | 'archived'

export function shopState(s: ShopRow): ShopState {
  if (s.archived || s.status === 'archived') return 'archived'
  if (s.status !== 'active') return 'suspended'
  if (s.expired) return 'expired'
  if ((s.daysLeft ?? 999) <= 14) return 'expiring'
  return 'active'
}

export const stateLabel: Record<ShopState, string> = {
  active: 'شغال',
  expiring: 'قرب ينتهي',
  expired: 'منتهي',
  suspended: 'موقوف',
  archived: 'مؤرشف'
}

export const stateBadge: Record<ShopState, string> = {
  active: 'green',
  expiring: 'amber',
  expired: 'red',
  suspended: 'red',
  archived: ''
}

/** Copy that works in the exe too: the clipboard API is missing on plain http. */
export async function copyText(text: string): Promise<boolean> {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text)
      return true
    }
  } catch { /* fall through to the old way */ }
  try {
    const area = document.createElement('textarea')
    area.value = text
    area.setAttribute('readonly', '')
    area.style.position = 'fixed'
    area.style.top = '-1000px'
    area.style.opacity = '0'
    document.body.appendChild(area)
    area.select()
    area.setSelectionRange(0, text.length)
    const ok = document.execCommand('copy')
    document.body.removeChild(area)
    return ok
  } catch {
    return false
  }
}

export function egp(v?: number | null): string {
  const n = Number(v ?? 0)
  return `${n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ج.م`
}

export function shortDate(iso?: string | null): string {
  if (!iso) return '—'
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return '—'
  return d.toLocaleDateString('en-GB', { day: '2-digit', month: '2-digit', year: 'numeric' })
}

export function dateTime(iso?: string | null): string {
  if (!iso) return '—'
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return '—'
  return `${d.toLocaleDateString('en-GB', { day: '2-digit', month: '2-digit', year: 'numeric' })} · ${d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}`
}

export function monthLabel(month: string): string {
  const names = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر']
  const [year, m] = month.split('-')
  const idx = Number(m) - 1
  return `${names[idx] ?? m} ${year}`
}

export function daysText(s: ShopRow): string {
  if (s.archived) return 'مؤرشف'
  if (s.status !== 'active') return 'موقوف'
  if (s.expired) return 'خلص'
  const left = s.daysLeft ?? 0
  if (left <= 0) return 'اليوم'
  return `باقي ${left} يوم`
}

export function isoDay(iso?: string | null): string {
  if (!iso) return ''
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return ''
  return d.toISOString().slice(0, 10)
}
