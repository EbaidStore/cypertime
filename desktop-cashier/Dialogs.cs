using System.Drawing;
using System.Drawing.Printing;
using System.Globalization;
using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafeCashier;

internal abstract class CashierDialog : Form
{
    protected readonly FlowLayoutPanel Body = new() { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true, Padding = new Padding(12), BackColor = Color.White };
    protected readonly FlowLayoutPanel Footer = new() { Dock = DockStyle.Bottom, Height = 50, FlowDirection = FlowDirection.RightToLeft, WrapContents = false, Padding = new Padding(5), BackColor = Ui.Background };
    protected CashierDialog(string title, int width, int height)
    {
        Text = title; ClientSize = new Size(width, height); StartPosition = FormStartPosition.CenterParent; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10); MaximizeBox = false; MinimizeBox = false; FormBorderStyle = FormBorderStyle.Sizable; MinimumSize = new Size(Math.Min(width, 420), Math.Min(height, 260));
        Controls.Add(Body); Controls.Add(Footer);
        var cancel = Ui.Button("رجوع"); cancel.DialogResult = DialogResult.Cancel; Footer.Controls.Add(cancel); CancelButton = cancel;
    }
    protected Button Confirm(string text, Action action) { var b = Ui.Button(text, 150, true); b.Click += (_, _) => action(); Footer.Controls.Add(b); AcceptButton = b; return b; }
    protected void Warn(string message) => MessageBox.Show(this, message, "راجع البيانات", MessageBoxButtons.OK, MessageBoxIcon.Warning);
    protected void Finish() { DialogResult = DialogResult.OK; Close(); }
}
internal sealed class LoginForm : CashierDialog
{
    private readonly TextBox _address = new() { Width = 420, RightToLeft = RightToLeft.No }, _username = new() { Width = 420, RightToLeft = RightToLeft.No }, _password = new() { Width = 420, UseSystemPasswordChar = true, RightToLeft = RightToLeft.No };
    public string Server { get; private set; } = "";
    public string Username => _username.Text.Trim(); public string Password => _password.Text;
    public LoginForm(string server) : base("تسجيل الدخول | CyberTime", 460, 320)
    {
        _address.Text = server; Body.Controls.Add(Ui.Label("عنوان السيرفر", 420)); Body.Controls.Add(_address); Body.Controls.Add(Ui.Label("اسم المستخدم", 420)); Body.Controls.Add(_username); Body.Controls.Add(Ui.Label("كلمة المرور", 420)); Body.Controls.Add(_password);
        Body.Controls.Add(Ui.Label("استخدم حساب صاحب المحل أو الكاشير", 420));
        Confirm("دخول", () => { if (!AppSettings.TryNormalise(_address.Text, out string value, out string error)) { Warn(error); return; } if (Username.Length == 0 || Password.Length == 0) { Warn("اكتب اسم المستخدم وكلمة المرور"); return; } Server = value; Finish(); }); Shown += (_, _) => _username.Focus();
    }
}
internal sealed class AmountForm : CashierDialog
{
    private readonly NumericUpDown _amount; private readonly TextBox _description = new() { Width = 340, MaxLength = 180 };
    public decimal Amount => _amount.Value; public string Description => _description.Text.Trim();
    public AmountForm(string title, string label, decimal initial, bool description) : base(title, 400, description ? 270 : 200)
    {
        _amount = Ui.Number(description ? 0.01m : 0m, 10000000, initial, 2, 340); Body.Controls.Add(Ui.Label(label)); Body.Controls.Add(_amount);
        if (description) { Body.Controls.Add(Ui.Label("سبب المصروف")); Body.Controls.Add(_description); }
        Confirm("تأكيد", () => { if (description && Description.Length == 0) { Warn("اكتب سبب المصروف"); return; } Finish(); }); Shown += (_, _) => { _amount.Focus(); _amount.Select(0, _amount.Text.Length); };
    }
}
internal sealed class PaymentForm : CashierDialog
{
    private readonly ComboBox _method = new() { Width = 455, DropDownStyle = ComboBoxStyle.DropDownList }, _power = new() { Width = 455, DropDownStyle = ComboBoxStyle.DropDownList }, _customers = new() { Width = 455, DropDownStyle = ComboBoxStyle.DropDownList, DisplayMember = nameof(CustomerOption.Display) };
    private readonly TextBox _query = new() { Width = 280, PlaceholderText = "اسم العميل أو رقم الهاتف" };
    private readonly Label _estimate = Ui.Label("", 455, 46), _customerNote = Ui.Label("اختيار الحساب اختياري للنقدي والمحفظة", 455, 29);
    private readonly CyberTimeApi _api; private readonly SessionSnapshot _session; private readonly System.Windows.Forms.Timer _clock = new() { Interval = 1000 }; private bool _searching;
    public string Method => new[] { "cash", "wallet", "prepaid", "prepaid_hours", "deferred" }[Math.Max(0, _method.SelectedIndex)];
    public string PowerAction => new[] { "none", "rest_mode", "turn_off" }[Math.Max(0, _power.SelectedIndex)];
    public int? CustomerId => _customers.SelectedItem is CustomerOption { Id: > 0 } c ? c.Id : null;
    public PaymentForm(string name, SessionSnapshot session, CyberTimeApi api) : base($"تحصيل | {name}", 510, 490)
    {
        _api = api; _session = session;
        _estimate.Font = new Font(Font.FontFamily, 12, FontStyle.Bold); _estimate.ForeColor = Ui.Accent; Body.Controls.Add(_estimate); Body.Controls.Add(Ui.Label("الحساب النهائي يحسبه السيرفر وقت التأكيد.", 455));
        Body.Controls.Add(Ui.Label("طريقة الدفع", 455)); _method.Items.AddRange(new object[] { "نقدي", "محفظة إلكترونية (تأكيد يدوي)", "رصيد عميل مدفوع", "باقة ساعات عميل", "آجل على حساب عميل" }); _method.SelectedIndex = 0; Body.Controls.Add(_method);
        Body.Controls.Add(Ui.Label("حساب العميل", 455)); var search = Ui.Button("بحث", 145); Body.Controls.Add(Ui.Row(_query, search)); SetCustomers(System.Array.Empty<CustomerOption>()); Body.Controls.Add(_customers); Body.Controls.Add(_customerNote);
        search.Click += async (_, _) => { if (_searching) return; _searching = true; search.Enabled = false; _customerNote.Text = "جاري البحث..."; try { var data = await _api.GetCustomersAsync(_query.Text.Trim()); if (data.ValueKind != JsonValueKind.Array) throw new InvalidOperationException("رد البحث غير صحيح"); SetCustomers(data.Array().Select(CustomerOption.From)); _customerNote.Text = $"{_customers.Items.Count - 1} نتيجة"; } catch (Exception ex) { SetCustomers(System.Array.Empty<CustomerOption>()); _customerNote.Text = ex.Message; } finally { search.Enabled = true; _searching = false; } };
        Body.Controls.Add(Ui.Label("إجراء الجهاز بعد الإغلاق", 455)); _power.Items.AddRange(new object[] { "بدون تغيير الطاقة — القفل تلقائي حسب دعم البلجن", "وضع السكون (غير مدعوم في بايلود الاختبار)", "إيقاف الجهاز (غير مدعوم في بايلود الاختبار)" }); _power.SelectedIndex = 0; Body.Controls.Add(_power);
        Confirm("إغلاق الفاتورة", () => { if (_searching) return; if (_method.SelectedIndex >= 2 && CustomerId == null) { Warn("اختار حساب العميل أولًا"); return; } if (_method.SelectedIndex == 1 && MessageBox.Show(this, "هل تأكدت من استلام التحويل بنفسك؟", "تأكيد التحويل", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return; Finish(); });
        FormClosing += (_, e) => { if (_searching) { e.Cancel = true; return; } _clock.Dispose(); }; _clock.Tick += (_, _) => UpdateEstimate(); _clock.Start(); UpdateEstimate();
    }
    private void SetCustomers(IEnumerable<CustomerOption> rows) { var list = new List<CustomerOption> { new(0, "بدون حساب عميل", 0, 0, 0) }; list.AddRange(rows); _customers.DataSource = null; _customers.DisplayMember = nameof(CustomerOption.Display); _customers.DataSource = list; _customers.SelectedIndex = 0; }
    private void UpdateEstimate() => _estimate.Text = $"إجمالي تقديري: {J.Money(_session.Total(true))}\nوقت اللعب {J.Money(_session.TimeCharge(true))} + الطلبات {J.Money(_session.ItemsTotal)}";
}
internal sealed record CountInput(int id, int actual, int expected);
internal sealed class CloseShiftForm : CashierDialog
{
    private readonly TextBox _actual = new() { Width = 180, PlaceholderText = "اكتب النقد الفعلي", RightToLeft = RightToLeft.No }, _note = new() { Width = 580, MaxLength = 300, PlaceholderText = "ملاحظة (اختياري)" };
    private readonly DataGridView _grid = new() { Width = 580, Height = 220, AllowUserToAddRows = false, AllowUserToDeleteRows = false, AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill, RowHeadersVisible = false, RowTemplate = { Height = 30 } };
    private readonly decimal _expected; private readonly Label _difference = Ui.Label("", 580); private readonly bool _ready;
    public decimal ActualCash { get; private set; } public string Note => _note.Text.Trim(); public List<CountInput> Counts { get; private set; } = new();
    public CloseShiftForm(JsonElement shift, int activeSessions) : base($"إنهاء وردية #{shift.Int("id")}", 625, 565)
    {
        _expected = shift.Dec("expectedCash"); Body.Controls.Add(Ui.Label($"الكاشير: {shift.Str("cashier")} | العهدة {J.Money(shift.Dec("openingCash"))}", 580)); Body.Controls.Add(Ui.Label($"نقدي {J.Money(shift.Dec("cashSales"))} | غير نقدي {J.Money(shift.Dec("otherSales"))} | مصروفات {J.Money(shift.Dec("expenseTotal"))}", 580));
        Body.Controls.Add(Ui.Row(Ui.Label($"المتوقع: {J.Money(_expected)}", 360), _actual)); Body.Controls.Add(_difference); _actual.TextChanged += (_, _) => { _difference.Text = TryMoney(_actual.Text, out decimal n) ? $"الفرق الفعلي − المتوقع: {J.Money(n - _expected)}" : "أدخل المبلغ الفعلي بالجنيه"; };
        var counts = shift.Prop("counts").Array().ToList(); _ready = counts.Any(x => x.Str("kind") == "controller") && counts.Any(x => x.Str("kind") == "fridge");
        Body.Controls.Add(Ui.Label(_ready ? "الجرد: اكتب العدد الفعلي لكل بند (حتى لو صفر)" : "لا يمكن الإغلاق قبل ضبط جرد الدراعات والثلاجة من الإدارة", 580, 32));
        _grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = "البند", ReadOnly = true, FillWeight = 55 }); _grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = "المتوقع", ReadOnly = true, FillWeight = 22 }); _grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = "الفعلي", FillWeight = 23 });
        foreach (var count in counts) { int row = _grid.Rows.Add(count.Str("name"), count.Int("expected"), ""); _grid.Rows[row].Tag = count.Int("id"); }
        Body.Controls.Add(_grid); Body.Controls.Add(_note); if (activeSessions > 0) Body.Controls.Add(Ui.Label($"تنبيه: يوجد {activeSessions} جلسة لم تُحصّل بعد.", 580));
        var ok = Confirm("تسوية وإغلاق", () => { _grid.EndEdit(); if (!TryMoney(_actual.Text, out decimal cash)) { Warn("اكتب النقد الفعلي بالجنيه، حتى لو صفر"); return; } var rows = new List<CountInput>(); foreach (DataGridViewRow row in _grid.Rows) { if (!int.TryParse(Convert.ToString(row.Cells[2].Value, CultureInfo.InvariantCulture), out int actual) || actual < 0 || actual > 1000000) { Warn("أدخل عددًا صحيحًا لكل بند جرد، حتى لو صفر"); return; } rows.Add(new CountInput((int)row.Tag!, actual, Convert.ToInt32(row.Cells[1].Value, CultureInfo.InvariantCulture))); } if (activeSessions > 0 && MessageBox.Show(this, "توجد جلسات مفتوحة. هل تريد إنهاء الوردية رغم ذلك؟", "تأكيد", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes) return; ActualCash = cash; Counts = rows; Finish(); }); ok.Enabled = _ready;
    }
    private static bool TryMoney(string text, out decimal n) { bool valid = decimal.TryParse(text, NumberStyles.AllowDecimalPoint | NumberStyles.AllowLeadingWhite | NumberStyles.AllowTrailingWhite, CultureInfo.InvariantCulture, out n) || decimal.TryParse(text, NumberStyles.AllowDecimalPoint, CultureInfo.CurrentCulture, out n); return valid && n >= 0 && n <= 10000000 && decimal.Round(n, 2) == n; }
}
internal sealed class ReceiptForm : CashierDialog
{
    private readonly string _text; private readonly TextBox _receipt = new() { Width = 470, Height = 375, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, WordWrap = true };
    public ReceiptForm(JsonElement invoice) : base("فاتورة " + invoice.Str("number"), 510, 470)
    {
        var payment = invoice.Str("paymentMethod") switch { "cash" => "نقدي", "wallet" => "محفظة", "prepaid" => "رصيد", "prepaid_hours" => "باقة ساعات", "deferred" => "آجل", var x => x };
        var lines = new List<string> { "CyberTime | إيصال", $"رقم: {invoice.Str("number")}", $"التاريخ: {J.Time(invoice.Str("issuedAt"))}", $"الجهاز: {invoice.Str("deviceName")}", $"الموظف: {invoice.Str("cashierName")}", $"طريقة الدفع: {payment}", "-------------------------" };
        lines.AddRange(invoice.Prop("lines").Array().Select(x => $"{x.Str("description")} × {x.Int("qty")} = {J.Money(x.Dec("total"))}")); lines.Add("-------------------------"); lines.Add("الإجمالي: " + J.Money(invoice.Dec("total")));
        _text = string.Join(Environment.NewLine, lines); _receipt.Text = _text; Body.Controls.Add(_receipt);
        var copy = Ui.Button("نسخ الإيصال", 140); copy.Click += (_, _) => { try { Clipboard.SetText(_text); } catch (Exception ex) { Warn(ex.Message); } }; Footer.Controls.Add(copy);
        var print = Ui.Button("طباعة", 130, true); print.Click += (_, _) => PrintReceipt(); Footer.Controls.Add(print);
    }
    private void PrintReceipt()
    {
        try
        {
            using var document = new PrintDocument { DocumentName = "CyberTime receipt" };
            using var font = new Font("Segoe UI", 10); using var fmt = new StringFormat(StringFormatFlags.DirectionRightToLeft) { Alignment = StringAlignment.Near };
            var lines = _text.Split(new[] { Environment.NewLine }, StringSplitOptions.None); int next = 0;
            document.BeginPrint += (_, _) => next = 0;
            document.PrintPage += (_, args) => { var g = args.Graphics!; var bounds = args.MarginBounds; float y = bounds.Top; int before = next; while (next < lines.Length) { float h = g.MeasureString(lines[next], font, bounds.Width, fmt).Height + 3; if (y + h > bounds.Bottom && next > before) break; g.DrawString(lines[next], font, Brushes.Black, new RectangleF(bounds.Left, y, bounds.Width, Math.Min(h, bounds.Bottom - y)), fmt); y += h; next++; if (y >= bounds.Bottom) break; } args.HasMorePages = next < lines.Length; };
            using var dialog = new PrintDialog { Document = document, UseEXDialog = true }; if (dialog.ShowDialog(this) == DialogResult.OK) document.Print();
        }
        catch (Exception ex) { Warn("تعذرت الطباعة: " + ex.Message); }
    }
}
internal sealed class HistoryForm : Form
{
    private sealed record InvoiceRow(int Id, string Number, string Date, string Device, string Cashier, decimal Total, JsonElement Invoice);
    public HistoryForm(JsonElement data)
    {
        Text = "آخر 100 فاتورة"; StartPosition = FormStartPosition.CenterParent; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Size = new Size(880, 550); Font = new Font("Segoe UI", 10);
        var g = new DataGridView { Dock = DockStyle.Fill }; Ui.Grid(g); Ui.Column(g, "رقم الفاتورة", nameof(InvoiceRow.Number), 24); Ui.Column(g, "التاريخ", nameof(InvoiceRow.Date), 23); Ui.Column(g, "الجهاز", nameof(InvoiceRow.Device), 20); Ui.Column(g, "الكاشير", nameof(InvoiceRow.Cashier), 20); Ui.Column(g, "الإجمالي", nameof(InvoiceRow.Total), 13);
        g.DataSource = data.Array().Select(x => new InvoiceRow(x.Int("id"), x.Str("number"), J.Time(x.Str("issuedAt")), x.Str("deviceName"), x.Str("cashierName"), x.Dec("total"), x)).ToList();
        var b = Ui.Button("تفاصيل وطباعة", 180, true); b.Dock = DockStyle.Bottom; void ShowReceipt() { if (g.CurrentRow?.DataBoundItem is InvoiceRow r) { using var receipt = new ReceiptForm(r.Invoice); receipt.ShowDialog(this); } } b.Click += (_, _) => ShowReceipt(); g.CellDoubleClick += (_, e) => { if (e.RowIndex >= 0) ShowReceipt(); }; Controls.Add(g); Controls.Add(b);
    }
}
