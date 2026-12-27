import type { Invoice, Settings } from '../api'
import { money, timeOf, duration } from '../api'
import { Icon, Modal } from './ui'

export default function InvoiceModal({ invoice, settings, onClose }: {
  invoice: Invoice; settings: Settings | null; onClose: () => void
}) {
  return (
    <Modal title={`فاتورة ${invoice.number}`} onClose={onClose} wide
      footer={
        <>
          <button className="btn" onClick={onClose}>إغلاق</button>
          <button className="btn dark" onClick={() => window.print()}>طباعة</button>
        </>
      }>
      <div className="invoice-paper">
        <div className="head">
          <div>
            <div className="shop">{settings?.shopName ?? 'سيبر تايم'}</div>
            <div className="hint">إدارة أجهزة وتايمات</div>
          </div>
          <div className="meta">
            <div><b>{invoice.number}</b></div>
            <div>{timeOf(invoice.issuedAt)} - {invoice.day}</div>
            <div>الكاشير: {invoice.cashierName}</div>
          </div>
        </div>

        <div style={{ display: 'flex', gap: 18, marginTop: 14, fontSize: 12.5, color: 'var(--ink-soft)' }}>
          <div>الجهاز: <b style={{ color: 'var(--ink)' }}>{invoice.deviceName}</b></div>
          {invoice.playerName && <div>اللاعب: <b style={{ color: 'var(--ink)' }}>{invoice.playerName}</b></div>}
          <div>المدة: <b style={{ color: 'var(--ink)' }}>{duration(invoice.seconds)}</b></div>
        </div>

        <table>
          <thead>
            <tr><th>البند</th><th>الكمية</th><th>السعر</th><th style={{ textAlign: 'end' }}>الإجمالي</th></tr>
          </thead>
          <tbody>
            {invoice.lines.map((l, i) => (
              <tr key={i}>
                <td>{l.description}</td>
                <td>{l.qty}</td>
                <td>{money(l.unitPrice)}</td>
                <td style={{ textAlign: 'end', fontWeight: 700 }}>{money(l.total)}</td>
              </tr>
            ))}
          </tbody>
        </table>

        <div className="tot">
          <span>الإجمالي</span>
          <span>{money(invoice.total)}</span>
        </div>
        <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 12.5, color: 'var(--ink-soft)', marginTop: 6 }}>
          <span>طريقة الدفع: {invoice.paymentMethod === 'wallet' ? 'محفظة' : 'كاش'}</span>
          <span>وقت {money(invoice.timeAmount)} + مشروبات {money(invoice.itemsAmount)}</span>
        </div>
        <div className="thanks">شكراً لزيارتكم - نتمنى لكم وقت ممتع 🎮</div>
      </div>
      <div className="hint" style={{ marginTop: 12, display: 'flex', gap: 6, alignItems: 'center' }}>
        <Icon name="receipt" size={14} /> الفاتورة محفوظة في السيستم وممكن تطبعها أو ترجع لها في أي وقت.
      </div>
    </Modal>
  )
}
