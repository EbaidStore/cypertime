using System.Drawing;
using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class PlatformForm : Form
{
    private readonly ApiClient _api;
    private readonly Label _status = new();
    private readonly Label _summary = new();
    private readonly DataGridView _shops = new();
    private readonly Button _refresh = new();
    private readonly Button _renew = new();
    private readonly Button _code = new();
    private readonly Button _statusButton = new();
    private readonly Button _payments = new();
    private readonly Button _newShop = new();
    private readonly Button _editShop = new();
    private readonly Button _expiry = new();
    private readonly Button _ownerPassword = new();
    private readonly Button _codes = new();
    private readonly Button _settings = new();
    private readonly List<ShopRow> _rows = new();
    private bool _busy;

    public PlatformForm(ApiClient api)
    {
        _api = api;
        Text = "سيبر تايم · إدارة الاشتراكات Native";
        RightToLeft = RightToLeft.Yes;
        RightToLeftLayout = true;
        StartPosition = FormStartPosition.CenterParent;
        WindowState = FormWindowState.Maximized;
        MinimumSize = new Size(1050, 650);
        BackColor = Color.FromArgb(245, 246, 250);
        Font = new Font("Segoe UI", 10f);
        BuildUi();
        Shown += async (_, _) => await RefreshAsync();
    }

    private void BuildUi()
    {
        var header = new Panel { Dock = DockStyle.Top, Height = 154, BackColor = Color.White, Padding = new Padding(14, 10, 14, 8) };
        _summary.AutoSize = true; _summary.Location = new Point(14, 14); _summary.ForeColor = Color.FromArgb(30, 64, 175);
        _status.AutoSize = true; _status.Location = new Point(14, 42); _status.ForeColor = Color.FromArgb(100, 116, 139);
        Configure(_refresh, "تحديث", 90); _refresh.Location = new Point(14, 68); _refresh.Click += async (_, _) => await RefreshAsync();
        Configure(_renew, "تجديد الاشتراك", 125); _renew.Location = new Point(110, 68); _renew.Click += async (_, _) => await RenewAsync();
        Configure(_code, "إنشاء كود تفعيل", 130); _code.Location = new Point(242, 68); _code.Click += async (_, _) => await CreateCodeAsync();
        Configure(_statusButton, "تعليق/تفعيل", 115); _statusButton.Location = new Point(380, 68); _statusButton.Click += async (_, _) => await ChangeStatusAsync();
        Configure(_payments, "المدفوعات", 100); _payments.Location = new Point(502, 68); _payments.Click += async (_, _) => await ShowPaymentsAsync();
        Configure(_newShop, "محل جديد", 100); _newShop.Location = new Point(610, 68); _newShop.Click += async (_, _) => await NewShopAsync();
        Configure(_editShop, "تعديل المحل", 105); _editShop.Location = new Point(718, 68); _editShop.Click += async (_, _) => await EditShopAsync();
        Configure(_expiry, "تصحيح الانتهاء", 115); _expiry.Location = new Point(831, 68); _expiry.Click += async (_, _) => await FixExpiryAsync();
        Configure(_ownerPassword, "كلمة مرور المالك", 135); _ownerPassword.Location = new Point(14, 108); _ownerPassword.Click += async (_, _) => await OwnerPasswordAsync();
        Configure(_codes, "كل أكواد التفعيل", 125); _codes.Location = new Point(157, 108); _codes.Click += async (_, _) => await ShowCodesAsync();
        Configure(_settings, "إعدادات المنصة", 125); _settings.Location = new Point(290, 108); _settings.Click += async (_, _) => await ShowSettingsAsync();
        header.Controls.AddRange(new Control[] { _summary, _status, _refresh, _renew, _code, _statusButton, _payments, _newShop, _editShop, _expiry, _ownerPassword, _codes, _settings });

        _shops.Dock = DockStyle.Fill;
        _shops.ReadOnly = true;
        _shops.AllowUserToAddRows = false;
        _shops.AllowUserToDeleteRows = false;
        _shops.SelectionMode = DataGridViewSelectionMode.FullRowSelect;
        _shops.MultiSelect = false;
        _shops.RowHeadersVisible = false;
        _shops.BackgroundColor = Color.FromArgb(245, 246, 250);
        _shops.AutoGenerateColumns = false;
        AddColumn("name", "المحل", 190); AddColumn("owner", "المالك", 160); AddColumn("plan", "الخطة", 90);
        AddColumn("billing", "الفوترة", 90); AddColumn("status", "الحالة", 100); AddColumn("expires", "ينتهي", 150);
        AddColumn("devices", "الأجهزة", 80); AddColumn("paid", "المدفوع", 110); AddColumn("license", "مفتاح الترخيص", 160);
        _shops.SelectionChanged += (_, _) => SetButtons(_shops.SelectedRows.Count > 0 && !_busy);

        Controls.Add(_shops); Controls.Add(header); SetButtons(false);
    }

    private void AddColumn(string name, string header, int width) => _shops.Columns.Add(new DataGridViewTextBoxColumn { Name = name, HeaderText = header, Width = width });
    private static void Configure(Button b, string text, int width) { b.Text = text; b.Size = new Size(width, 32); b.FlatStyle = FlatStyle.Flat; b.FlatAppearance.BorderSize = 0; b.BackColor = Color.FromArgb(238, 240, 255); b.ForeColor = Color.FromArgb(79, 70, 229); }

    private async Task RefreshAsync()
    {
        if (_busy) return;
        _busy = true; SetButtons(false); _status.Text = "جارٍ تحميل المحلات والاشتراكات...";
        try
        {
            var shops = await _api.GetPlatformShopsAsync();
            _rows.Clear();
            if (shops.ValueKind == JsonValueKind.Array)
                foreach (var item in shops.EnumerateArray()) _rows.Add(ShopRow.From(item));
            Render();
            var summary = await _api.GetPlatformSummaryAsync();
            _summary.Text = $"المحلات: {Value(summary, "shops", "0")} · شغالة: {Value(summary, "active", "0")} · منتهية: {Value(summary, "expired", "0")} · قريبة الانتهاء: {Value(summary, "expiringSoon", "0")} · إيراد الاشتراكات: {Value(summary, "subscriptionTotal", "0.00")} جنيه";
            _status.Text = $"آخر تحديث: {DateTime.Now:HH:mm:ss} · {_rows.Count} محل";
        }
        catch (ApiException ex) { _status.Text = "تعذر تحميل الاشتراكات"; MessageBox.Show(this, ex.Message, "خطأ", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        finally { _busy = false; SetButtons(_shops.SelectedRows.Count > 0); }
    }

    private void Render()
    {
        _shops.Rows.Clear();
        foreach (var x in _rows)
            _shops.Rows.Add(x.Name, x.Owner, x.Plan, x.Billing, x.Status, x.ExpiresAt, x.Devices, x.Paid, x.LicenseKey);
    }

    private ShopRow? Selected() => _shops.CurrentRow?.Index is int i && i >= 0 && i < _rows.Count ? _rows[i] : null;

    private async Task RenewAsync()
    {
        var shop = Selected(); if (shop == null) return;
        using var dialog = new SubscriptionDialog("تجديد اشتراك · " + shop.Name);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(async () => await _api.ExtendShopSubscriptionAsync(shop.Id, dialog.Months, dialog.Tier, dialog.Billing, dialog.Price, dialog.Note), "تم تجديد الاشتراك");
    }

    private async Task CreateCodeAsync()
    {
        var shop = Selected(); if (shop == null) return;
        using var dialog = new SubscriptionDialog("إنشاء كود تفعيل · " + shop.Name, true);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(async () =>
        {
            var result = await _api.CreateActivationCodeAsync(shop.Id, dialog.Tier, dialog.Billing, dialog.Price, dialog.ValidDays, dialog.Note);
            var code = Value(result, "code", "-");
            MessageBox.Show(this, $"تم إنشاء كود التفعيل:\n\n{code}\n\nالخطة: {Value(result, "tier", dialog.Tier)}\nالمدة: {Value(result, "days", "-")} يوم\nصالح حتى: {Value(result, "validUntil", "-")}", "كود التفعيل", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return result;
        }, "تم إنشاء كود التفعيل");
    }

    private async Task ChangeStatusAsync()
    {
        var shop = Selected(); if (shop == null) return;
        var next = shop.Status == "suspended" ? "active" : "suspended";
        if (MessageBox.Show(this, $"هل تريد { (next == "active" ? "تفعيل" : "تعليق") } المحل «{shop.Name}»؟", "تأكيد", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
        await RunAsync(() => _api.SetShopStatusAsync(shop.Id, next), next == "active" ? "تم تفعيل المحل" : "تم تعليق المحل");
    }

    private async Task NewShopAsync()
    {
        using var dialog = new NewShopDialog();
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(() => _api.CreateShopAsync(dialog.ShopName, dialog.OwnerName, dialog.Username, dialog.Password, dialog.Plan, dialog.Billing, dialog.Months, dialog.Price, dialog.Phone, dialog.Notes), "تم إنشاء المحل");
    }

    private async Task EditShopAsync()
    {
        var shop = Selected(); if (shop == null) return;
        using var dialog = new EditShopDialog(shop.Name, shop.Owner);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(() => _api.EditShopAsync(shop.Id, new { name = dialog.ShopName, ownerName = dialog.OwnerName, phone = dialog.Phone, notes = dialog.Notes }), "تم تحديث بيانات المحل");
    }

    private async Task FixExpiryAsync()
    {
        var shop = Selected(); if (shop == null) return;
        using var dialog = new DateDialog(shop.ExpiresAt);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(() => _api.FixShopExpiryAsync(shop.Id, dialog.Date), "تم تصحيح تاريخ الانتهاء");
    }

    private async Task OwnerPasswordAsync()
    {
        var shop = Selected(); if (shop == null) return;
        using var dialog = new PasswordDialog();
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunAsync(async () =>
        {
            var result = await _api.ChangeOwnerPasswordAsync(shop.Id, string.IsNullOrWhiteSpace(dialog.Password) ? null : dialog.Password);
            MessageBox.Show(this, $"اسم الدخول: {Value(result, "username", shop.Owner)}\nكلمة المرور الجديدة: {Value(result, "password", "—")}", "بيانات صاحب المحل", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return result;
        }, "تم تحديث كلمة مرور المالك");
    }

    private async Task ShowCodesAsync()
    {
        if (_busy) return;
        _busy = true; SetButtons(false);
        try
        {
            var data = await _api.GetPlatformCodesAsync();
            using var window = new CodesDialog(data, _api);
            window.ShowDialog(this);
        }
        catch (ApiException ex) { MessageBox.Show(this, ex.Message, "خطأ", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        finally { _busy = false; SetButtons(_shops.SelectedRows.Count > 0); }
    }

    private async Task ShowSettingsAsync()
    {
        using var dialog = new PlatformSettingsDialog(_api);
        dialog.ShowDialog(this);
        await Task.CompletedTask;
    }

    private async Task ShowPaymentsAsync()
    {
        if (_busy) return;
        _busy = true; SetButtons(false);
        try
        {
            var data = await _api.GetPlatformPaymentsAsync();
            using var window = new JsonResultsDialog("مدفوعات الاشتراكات", JsonSerializer.Serialize(data, new JsonSerializerOptions { WriteIndented = true }));
            window.ShowDialog(this);
        }
        catch (ApiException ex) { MessageBox.Show(this, ex.Message, "خطأ", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        finally { _busy = false; SetButtons(_shops.SelectedRows.Count > 0); }
    }

    private async Task RunAsync(Func<Task<JsonElement>> action, string success)
    {
        if (_busy) return;
        _busy = true; SetButtons(false); _status.Text = "جارٍ تنفيذ العملية...";
        try { await action(); _status.Text = success; _busy = false; await RefreshAsync(); }
        catch (ApiException ex) { _status.Text = "فشلت العملية"; MessageBox.Show(this, ex.Message, "خطأ", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        finally { _busy = false; SetButtons(_shops.SelectedRows.Count > 0); }
    }

    private void SetButtons(bool enabled) { _refresh.Enabled = !_busy; _renew.Enabled = enabled; _code.Enabled = enabled; _statusButton.Enabled = enabled; _payments.Enabled = !_busy; _editShop.Enabled = enabled; _expiry.Enabled = enabled; _ownerPassword.Enabled = enabled; _newShop.Enabled = !_busy; _codes.Enabled = !_busy; _settings.Enabled = !_busy; }
    private static string Value(JsonElement x, string name, string fallback) => x.TryGetProperty(name, out var v) && v.ValueKind != JsonValueKind.Null ? v.ToString() : fallback;

    private sealed class ShopRow
    {
        public int Id { get; init; } public string Name { get; init; } = ""; public string Owner { get; init; } = ""; public string Plan { get; init; } = ""; public string Billing { get; init; } = ""; public string Status { get; init; } = ""; public string ExpiresAt { get; init; } = ""; public string Devices { get; init; } = ""; public string Paid { get; init; } = ""; public string LicenseKey { get; init; } = "";
        public static ShopRow From(JsonElement x) => new() { Id = x.TryGetProperty("id", out var id) ? id.GetInt32() : 0, Name = Value(x, "name", "-"), Owner = Value(x, "ownerName", "-"), Plan = Value(x, "plan", "-"), Billing = Value(x, "billing", "-"), Status = Value(x, "status", "-"), ExpiresAt = Value(x, "expiresAt", "-").Replace("T", " "), Devices = Value(x, "devices", "0"), Paid = Value(x, "paidTotal", "0.00"), LicenseKey = Value(x, "licenseKey", "-") };
    }
}

internal sealed class SubscriptionDialog : Form
{
    private readonly ComboBox _tier = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly ComboBox _billing = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly NumericUpDown _months = new() { Minimum = 1, Maximum = 120, Value = 1 };
    private readonly NumericUpDown _price = new() { Minimum = 0, Maximum = 100000000, DecimalPlaces = 2, Increment = 10, ThousandsSeparator = true };
    private readonly NumericUpDown _validDays = new() { Minimum = 1, Maximum = 730, Value = 90 };
    private readonly TextBox _note = new();
    private readonly bool _codeMode;
    public string Tier => _tier.SelectedItem?.ToString() ?? "basic";
    public string Billing => _billing.SelectedItem?.ToString() ?? "monthly";
    public int Months => (int)_months.Value;
    public decimal Price => _price.Value;
    public int ValidDays => (int)_validDays.Value;
    public string? Note => string.IsNullOrWhiteSpace(_note.Text) ? null : _note.Text.Trim();

    public SubscriptionDialog(string title, bool codeMode = false)
    {
        _codeMode = codeMode; Text = title; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; FormBorderStyle = FormBorderStyle.FixedDialog; StartPosition = FormStartPosition.CenterParent; MaximizeBox = false; MinimizeBox = false; ClientSize = new Size(430, codeMode ? 330 : 290); Font = new Font("Segoe UI", 10f);
        _tier.Items.AddRange(new object[] { "trial", "basic", "pro", "enterprise" }); _tier.SelectedItem = "basic";
        _billing.Items.AddRange(new object[] { "monthly", "yearly" }); _billing.SelectedItem = "monthly";
        Add("الخطة", _tier, 20); Add("الفوترة", _billing, 65); Add("عدد الشهور", _months, 110); Add("السعر بالجنيه (اختياري)", _price, 155);
        if (codeMode) Add("صلاحية الكود بالأيام", _validDays, 200);
        var noteLabel = new Label { Text = "ملاحظة", AutoSize = true, Location = new Point(24, codeMode ? 245 : 200) }; _note.Location = new Point(24, codeMode ? 270 : 225); _note.Size = new Size(360, 28); Controls.Add(noteLabel); Controls.Add(_note);
        var ok = new Button { Text = codeMode ? "إنشاء الكود" : "تجديد", DialogResult = DialogResult.OK, Location = new Point(24, ClientSize.Height - 44), Size = new Size(170, 34) }; var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(214, ClientSize.Height - 44), Size = new Size(170, 34) }; Controls.AddRange(new Control[] { ok, cancel }); AcceptButton = ok; CancelButton = cancel;
    }
    private void Add(string label, Control input, int y) { Controls.Add(new Label { Text = label, AutoSize = true, Location = new Point(24, y) }); input.Location = new Point(190, y - 4); input.Size = new Size(194, 28); input.RightToLeft = RightToLeft.No; Controls.Add(input); }
}
