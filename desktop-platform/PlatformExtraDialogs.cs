using System.Drawing;
using System.Globalization;
using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class NewShopDialog : Form
{
    private readonly TextBox _name = Field();
    private readonly TextBox _owner = Field();
    private readonly TextBox _username = Field();
    private readonly TextBox _password = Field();
    private readonly TextBox _phone = Field();
    private readonly TextBox _notes = Field();
    private readonly ComboBox _plan = Select("trial", "basic", "pro", "enterprise");
    private readonly ComboBox _billing = Select("monthly", "yearly");
    private readonly NumericUpDown _months = new() { Minimum = 1, Maximum = 120, Value = 1 };
    private readonly NumericUpDown _price = new() { Minimum = 0, Maximum = 100000000, DecimalPlaces = 2, ThousandsSeparator = true };
    public string ShopName => _name.Text.Trim(); public string OwnerName => _owner.Text.Trim(); public string Username => _username.Text.Trim(); public string Password => _password.Text; public string Phone => _phone.Text.Trim(); public string Notes => _notes.Text.Trim(); public string Plan => _plan.Text; public string Billing => _billing.Text; public int Months => (int)_months.Value; public decimal Price => _price.Value;
    public NewShopDialog()
    {
        Text = "إنشاء محل جديد"; Setup(470, 490);
        Add("اسم المحل", _name, 18); Add("اسم المالك", _owner, 58); Add("اسم الدخول", _username, 98); Add("كلمة المرور", _password, 138); _password.UseSystemPasswordChar = true; Add("التليفون", _phone, 178); Add("الخطة", _plan, 218); Add("الفوترة", _billing, 258); Add("عدد الشهور", _months, 298); Add("السعر", _price, 338); Add("ملاحظات", _notes, 378);
        AddButtons(438, "إنشاء المحل");
    }
    private static TextBox Field() => new();
    private static ComboBox Select(params string[] values) { var x = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList }; x.Items.AddRange(values); x.SelectedIndex = 0; return x; }
    private void Setup(int w, int h) { ClientSize = new Size(w, h); StartPosition = FormStartPosition.CenterParent; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f); }
    private void Add(string label, Control input, int y) { Controls.Add(new Label { Text = label, AutoSize = true, Location = new Point(22, y + 3) }); input.Location = new Point(190, y); input.Size = new Size(245, 28); input.RightToLeft = RightToLeft.No; Controls.Add(input); }
    private void AddButtons(int y, string okText) { var ok = new Button { Text = okText, DialogResult = DialogResult.OK, Location = new Point(22, y), Size = new Size(190, 34) }; var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(235, y), Size = new Size(190, 34) }; Controls.AddRange(new Control[] { ok, cancel }); AcceptButton = ok; CancelButton = cancel; }
}

internal sealed class EditShopDialog : Form
{
    private readonly TextBox _name = new(); private readonly TextBox _owner = new(); private readonly TextBox _phone = new(); private readonly TextBox _notes = new();
    public string ShopName => _name.Text.Trim(); public string OwnerName => _owner.Text.Trim(); public string Phone => _phone.Text.Trim(); public string Notes => _notes.Text.Trim();
    public EditShopDialog(string name, string owner)
    {
        Text = "تعديل بيانات المحل"; ClientSize = new Size(430, 280); StartPosition = FormStartPosition.CenterParent; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f);
        _name.Text = name; _owner.Text = owner; Add("اسم المحل", _name, 20); Add("اسم المالك", _owner, 60); Add("التليفون", _phone, 100); Add("ملاحظات", _notes, 140);
        var ok = new Button { Text = "حفظ", DialogResult = DialogResult.OK, Location = new Point(22, 205), Size = new Size(170, 34) }; var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(210, 205), Size = new Size(170, 34) }; Controls.AddRange(new Control[] { ok, cancel }); AcceptButton = ok; CancelButton = cancel;
    }
    private void Add(string label, Control input, int y) { Controls.Add(new Label { Text = label, AutoSize = true, Location = new Point(22, y + 3) }); input.Location = new Point(170, y); input.Size = new Size(210, 28); input.RightToLeft = RightToLeft.No; Controls.Add(input); }
}

internal sealed class DateDialog : Form
{
    private readonly DateTimePicker _date = new() { Format = DateTimePickerFormat.Short };
    public DateTime Date => _date.Value.Date;
    public DateDialog(string current) { Text = "تصحيح تاريخ الانتهاء"; ClientSize = new Size(360, 150); StartPosition = FormStartPosition.CenterParent; FormBorderStyle = FormBorderStyle.FixedDialog; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f); if (DateTime.TryParse(current, out var d)) _date.Value = d; Controls.Add(new Label { Text = "تاريخ الانتهاء الجديد", AutoSize = true, Location = new Point(22, 20) }); _date.Location = new Point(22, 48); _date.Size = new Size(300, 28); Controls.Add(_date); var ok = new Button { Text = "حفظ", DialogResult = DialogResult.OK, Location = new Point(22, 92), Size = new Size(135, 32) }; var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(172, 92), Size = new Size(135, 32) }; Controls.AddRange(new Control[] { ok, cancel }); AcceptButton = ok; CancelButton = cancel; }
}

internal sealed class PasswordDialog : Form
{
    private readonly TextBox _password = new() { UseSystemPasswordChar = true }; public string Password => _password.Text;
    public PasswordDialog() { Text = "تغيير كلمة مرور المالك"; ClientSize = new Size(390, 150); StartPosition = FormStartPosition.CenterParent; FormBorderStyle = FormBorderStyle.FixedDialog; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f); Controls.Add(new Label { Text = "اتركها فارغة لإنشاء كلمة عشوائية", AutoSize = true, Location = new Point(22, 18) }); _password.Location = new Point(22, 48); _password.Size = new Size(330, 28); _password.RightToLeft = RightToLeft.No; Controls.Add(_password); var ok = new Button { Text = "تغيير", DialogResult = DialogResult.OK, Location = new Point(22, 92), Size = new Size(135, 32) }; var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(172, 92), Size = new Size(135, 32) }; Controls.AddRange(new Control[] { ok, cancel }); AcceptButton = ok; CancelButton = cancel; }
}

internal sealed class CodesDialog : Form
{
    private readonly ApiClient _api; private readonly DataGridView _grid = new(); private readonly List<int> _ids = new();
    public CodesDialog(JsonElement data, ApiClient api) { _api = api; Text = "أكواد التفعيل"; ClientSize = new Size(900, 520); StartPosition = FormStartPosition.CenterParent; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f); var revoke = new Button { Text = "إلغاء الكود المحدد", Dock = DockStyle.Bottom, Height = 38 }; revoke.Click += async (_, _) => await RevokeAsync(); _grid.Dock = DockStyle.Fill; _grid.ReadOnly = true; _grid.AllowUserToAddRows = false; _grid.SelectionMode = DataGridViewSelectionMode.FullRowSelect; _grid.AutoGenerateColumns = false; _grid.RowHeadersVisible = false; foreach (var (n, h, w) in new[] { ("code", "الكود", 180), ("shop", "المحل", 180), ("tier", "الخطة", 90), ("state", "الحالة", 90), ("price", "السعر", 90), ("validUntil", "صالح حتى", 150) }) _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = n, HeaderText = h, Width = w }); Controls.Add(_grid); Controls.Add(revoke); LoadRows(data); }
    private void LoadRows(JsonElement data) { var rows = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("items", out var items) ? items : data; if (rows.ValueKind != JsonValueKind.Array) return; foreach (var x in rows.EnumerateArray()) { _ids.Add(x.TryGetProperty("id", out var id) ? id.GetInt32() : 0); _grid.Rows.Add(Value(x, "code"), Value(x, "shop"), Value(x, "tier"), Value(x, "state"), Value(x, "price"), Value(x, "validUntil").Replace("T", " ")); } }
    private async Task RevokeAsync() { if (_grid.CurrentRow?.Index is not int i || i < 0 || i >= _ids.Count || _ids[i] == 0) return; if (MessageBox.Show(this, "إلغاء الكود المحدد؟", "تأكيد", MessageBoxButtons.YesNo) != DialogResult.Yes) return; try { await _api.RevokeActivationCodeAsync(_ids[i]); _grid.Rows.RemoveAt(i); _ids.RemoveAt(i); } catch (ApiException ex) { MessageBox.Show(this, ex.Message); } }
    private static string Value(JsonElement x, string name) => x.TryGetProperty(name, out var v) && v.ValueKind != JsonValueKind.Null ? v.ToString() : "—";
}

internal sealed class PlatformSettingsDialog : Form
{
    private readonly ApiClient _api; private readonly TextBox _url = new(); private readonly TextBox _whatsapp = new(); private readonly TextBox _current = new() { UseSystemPasswordChar = true }; private readonly TextBox _next = new() { UseSystemPasswordChar = true }; private readonly Label _status = new();
    public PlatformSettingsDialog(ApiClient api) { _api = api; Text = "إعدادات المنصة"; ClientSize = new Size(520, 350); StartPosition = FormStartPosition.CenterParent; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10f); Add("رابط المتجر", _url, 22); Add("واتساب", _whatsapp, 62); Add("كلمة السر الحالية", _current, 122); Add("كلمة السر الجديدة", _next, 162); var save = new Button { Text = "حفظ المتجر", Location = new Point(22, 210), Size = new Size(200, 34) }; save.Click += async (_, _) => await SaveStoreAsync(); var pass = new Button { Text = "تغيير كلمة السر", Location = new Point(240, 210), Size = new Size(200, 34) }; pass.Click += async (_, _) => await ChangePasswordAsync(); _status.AutoSize = true; _status.Location = new Point(22, 265); Controls.AddRange(new Control[] { save, pass, _status }); Shown += async (_, _) => await LoadStoreAsync(); }
    private void Add(string label, Control input, int y) { Controls.Add(new Label { Text = label, AutoSize = true, Location = new Point(22, y + 3) }); input.Location = new Point(180, y); input.Size = new Size(300, 28); input.RightToLeft = RightToLeft.No; Controls.Add(input); }
    private async Task LoadStoreAsync() { try { var x = await _api.GetPlatformStorefrontAsync(); _url.Text = Value(x, "url"); _whatsapp.Text = Value(x, "whatsAppUrl"); } catch (ApiException ex) { _status.Text = ex.Message; } }
    private async Task SaveStoreAsync() { try { await _api.SavePlatformStorefrontAsync(_url.Text.Trim(), _whatsapp.Text.Trim()); _status.Text = "تم حفظ إعدادات المتجر"; } catch (ApiException ex) { _status.Text = ex.Message; } }
    private async Task ChangePasswordAsync() { try { await _api.ChangePlatformPasswordAsync(_current.Text, _next.Text); _current.Clear(); _next.Clear(); _status.Text = "تم تغيير كلمة السر"; } catch (ApiException ex) { _status.Text = ex.Message; } }
    private static string Value(JsonElement x, string name) => x.TryGetProperty(name, out var v) && v.ValueKind != JsonValueKind.Null ? v.ToString() : "";
}
