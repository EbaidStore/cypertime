using System.Drawing;
using System.Net;
using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafeCashier;

internal static class Ui
{
    public static readonly Color Ink = Color.FromArgb(22, 35, 56);
    public static readonly Color Accent = Color.FromArgb(40, 100, 230);
    public static readonly Color Muted = Color.FromArgb(103, 120, 141);
    public static readonly Color Background = Color.FromArgb(236, 241, 248);
    public static readonly Color Border = Color.FromArgb(216,225,237), Navy = Color.FromArgb(22,34,56);
    public static Button Button(string text, int width = 100, bool primary = false) => new ModernButton() { Text = text, Width = width, Height = 38, Margin = new Padding(3), FlatStyle = FlatStyle.Flat, BackColor = primary ? Accent : Color.White, ForeColor = primary ? Color.White : Ink, Cursor = Cursors.Hand, UseVisualStyleBackColor = false };
    public static Label Label(string text, int width = 345, int height = 27) => new() { Text = text, Width = width, Height = height, Margin = new Padding(3, 1, 3, 1), TextAlign = ContentAlignment.MiddleRight, ForeColor = Ink, AutoEllipsis = true };
    public static FlowLayoutPanel Row(params Control[] children) { var f = new FlowLayoutPanel { FlowDirection = FlowDirection.RightToLeft, WrapContents = false, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Margin = new Padding(0), Padding = new Padding(0), RightToLeft = RightToLeft.No }; f.Controls.AddRange(children); return f; }
    public static NumericUpDown Number(decimal min, decimal max, decimal value, int decimals = 0, int width = 94) => new() { Minimum = min, Maximum = max, Value = value, DecimalPlaces = decimals, Increment = decimals == 0 ? 1 : 5, Width = width, ThousandsSeparator = true, RightToLeft = RightToLeft.No };
    public static void Grid(DataGridView g) { g.ReadOnly = true; g.AllowUserToAddRows = false; g.AllowUserToDeleteRows = false; g.AutoGenerateColumns = false; g.RowHeadersVisible = false; g.MultiSelect = false; g.SelectionMode = DataGridViewSelectionMode.FullRowSelect; g.BackgroundColor = Color.White; g.BorderStyle = BorderStyle.FixedSingle; g.AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill; g.RowTemplate.Height = 29; }
    public static void Column(DataGridView g, string header, string property, float fill) => g.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = header, DataPropertyName = property, FillWeight = fill });
}
internal sealed class MainForm : Form
{
    private CyberTimeApi? _api;
    private string _server = AppSettings.Load() ?? "http://localhost:5080";
    private string _role = "", _user = "", _shop = "";
    private int _checkedShiftId;
    private bool _shiftPermitted;
    private readonly HashSet<string> _permissions = new();
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly System.Windows.Forms.Timer _clock = new() { Interval = 1000 };
    private readonly System.Windows.Forms.Timer _poll = new() { Interval = 5000 };
    private bool _busy, _polling, _fresh, _menuFresh, _shiftsFresh, _closing;
    private DateTime _lastSync;
    private List<DeviceSnapshot> _devices = new();
    private List<MenuOption> _menuItems = new();
    private JsonElement _shift;
    private int _selectedId;
    private string _itemSignature = "";
    private int _detailSessionId = -1;
    private string _linkNote = "";
    private readonly Dictionary<int, StationCard> _cards = new();
    private readonly Label _identity = Ui.Label("CyberTime | الكاشير", 265, 39), _connection = Ui.Label("غير مسجل الدخول", 170, 39), _shiftLabel = Ui.Label("الوردية: —", 190, 39), _status = Ui.Label("", 600, 29), _counts = Ui.Label("الأجهزة: —", 210, 32);
    private readonly Button _login = Ui.Button("دخول", 82, true), _serverButton = Ui.Button("السيرفر", 83), _refresh = Ui.Button("تحديث F5", 98), _shiftButton = Ui.Button("الوردية", 110), _expenses = Ui.Button("مصروف", 85), _invoices = Ui.Button("الفواتير", 90);
    private readonly Button _linkCenter = Ui.Button("ربط الأجهزة", 128, true), _selectedLink = Ui.Button("إعداد اتصال الجهاز", 330);
    private readonly Label[] _kpis = { Ui.Label("",200,48), Ui.Label("",200,48), Ui.Label("",200,48), Ui.Label("",200,48) };
    private readonly TextBox _search = new() { Width = 160, PlaceholderText = "بحث بالاسم أو النوع" };
    private readonly ComboBox _type = new() { Width = 132, DropDownStyle = ComboBoxStyle.DropDownList }, _filter = new() { Width = 136, DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly FlowLayoutPanel _board = new() { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, WrapContents = true, AutoScroll = true, Padding = new Padding(5), RightToLeft = RightToLeft.No, BackColor = Ui.Background };
    private readonly TableLayoutPanel _rightPanel = new(){Dock=DockStyle.Fill,ColumnCount=1,RowCount=2,Margin=new Padding(0),RightToLeft=RightToLeft.No};
    private readonly Panel _cafeTray = new(){Dock=DockStyle.Fill,BackColor=Color.White,Padding=new Padding(8),Margin=new Padding(4,4,4,0)};
    private readonly FlowLayoutPanel _side = new() { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true, Padding = new Padding(8), BackColor = Color.White };
    private readonly Label _selected = Ui.Label("اختر جهازًا", 340, 35), _selectedState = Ui.Label("", 340), _sessionTime = Ui.Label("--:--:--", 340, 48), _amount = Ui.Label("", 340, 54), _priceHint = Ui.Label("", 340, 34), _budgetHint = Ui.Label("", 340, 29);
    private readonly FlowLayoutPanel _startPanel = new() { Width = 345, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, FlowDirection = FlowDirection.TopDown, WrapContents = false, Margin = new Padding(0) }, _activePanel = new() { Width = 345, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, FlowDirection = FlowDirection.TopDown, WrapContents = false, Margin = new Padding(0) };
    private readonly NumericUpDown _minutes = Ui.Number(1, 600, 60), _budget = Ui.Number(0, 100000, 0, 2), _extend = Ui.Number(1, 600, 15), _qty = Ui.Number(1, 50, 1, width: 62);
    private readonly TextBox _player = new() { Width = 332, PlaceholderText = "اسم العميل (اختياري)", MaxLength = 100 };
    private readonly Button _start = Ui.Button("ابدأ F2", 140, true), _budgetApply = Ui.Button("احسب الدقائق", 140), _extendButton = Ui.Button("مدّد F3", 140), _pause = Ui.Button("إيقاف مؤقت", 159), _resume = Ui.Button("استكمال", 159), _close = Ui.Button("إنهاء وتحصيل F8", 330, true), _addItem = Ui.Button("إضافة", 80, true), _removeItem = Ui.Button("حذف الصنف المحدد", 330);
    private readonly Button _openTime = Ui.Button("وقت مفتوح (حد 24 ساعة)", 330, true), _transfer = Ui.Button("نقل", 100), _merge = Ui.Button("دمج", 100), _rate = Ui.Button("نمط اللعب", 110), _operations = Ui.Button("الإدارة", 100, true);
    private readonly List<Button> _startPresets = new(), _extendPresets = new();
    private readonly ComboBox _menu = new() { Width = 180, DropDownStyle = ComboBoxStyle.DropDownList, DisplayMember = nameof(MenuOption.Display), DropDownWidth = 340 };
    private readonly DataGridView _items = new() { Width = 332, Height = 140 };

    public MainForm()
    {
        Text = "CyberTime 1.5 FirstLink Lab | إدارة الصالة"; RightToLeft = RightToLeft.Yes; RightToLeftLayout = false;
        WindowState = FormWindowState.Maximized; MinimumSize = new Size(1000, 650); StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 10.5f); BackColor = Ui.Background; KeyPreview = true; AutoScaleMode = AutoScaleMode.Dpi;
        BuildUi();
        _clock.Tick += (_, _) => UpdateLive(); _clock.Start();
        _poll.Tick += async (_, _) => await PollAsync(); _poll.Start();
        Shown += async (_, _) => await LoginAsync();
        FormClosing += (_, e) => { if (_busy || _polling) { e.Cancel = true; _status.Text = "انتظر انتهاء الطلب قبل إغلاق البرنامج"; } else { _closing = true; _clock.Dispose(); _poll.Dispose(); _api?.Dispose(); } };
        KeyDown += (_, e) => { Button? b = e.KeyCode switch { Keys.F2 => _start, Keys.F3 => _extendButton, Keys.F5 => _refresh, Keys.F8 => _close, _ => null }; if (b?.Enabled == true && b.Visible) { b.PerformClick(); e.Handled = true; e.SuppressKeyPress = true; } else if (e.KeyCode == Keys.F4 && _menu.Enabled) { _menu.Focus(); _menu.DroppedDown = true; e.Handled = true; } };
        ResetDetail(); UpdateLive();
    }

    private void BuildUi()
    {
        var shell = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 5, Padding = new Padding(12), BackColor = Ui.Background, RightToLeft=RightToLeft.No };
        shell.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 68)); shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 76)); shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 52)); shell.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        _identity.Font = new Font(Font.FontFamily, 12, FontStyle.Bold); _identity.ForeColor=Color.White; _connection.ForeColor=Color.White; _shiftLabel.ForeColor=Color.FromArgb(205,220,243); _status.Dock = DockStyle.Fill;
        _identity.Width=215;_connection.Width=150;_shiftLabel.Width=160;
        var header = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, RightToLeft = RightToLeft.No, WrapContents = false, AutoScroll = true, BackColor = Ui.Navy, Padding = new Padding(8), Margin=new Padding(0,0,0,8) };
        header.Controls.AddRange(new Control[] { _identity, _connection, _shiftLabel, _shiftButton, _expenses, _invoices, _login, _serverButton });
        var stats=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=4,RowCount=1,RightToLeft=RightToLeft.No,Margin=new Padding(0,0,0,6)};
        for(int i=0;i<4;i++){stats.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,25));var box=new Panel{Dock=DockStyle.Fill,BackColor=Color.White,Margin=new Padding(4),Padding=new Padding(12)};_kpis[i].Dock=DockStyle.Fill;_kpis[i].Font=new Font(Font.FontFamily,12,FontStyle.Bold);_kpis[i].TextAlign=ContentAlignment.MiddleCenter;box.Controls.Add(_kpis[i]);stats.Controls.Add(box,i,0);}
        var toolbar = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, RightToLeft = RightToLeft.No, WrapContents = false, AutoScroll=true, BackColor = Ui.Background, Padding = new Padding(2),Margin=new Padding(0) };
        _search.RightToLeft = RightToLeft.Yes; _type.RightToLeft = RightToLeft.Yes; _filter.RightToLeft = RightToLeft.Yes;
        _search.Width=180;_type.Items.Add("كل الأنواع"); _type.SelectedIndex = 0;
        _filter.Items.AddRange(new object[] { "كل الحالات", "متاح", "شغال", "متوقف مؤقتًا", "انتهى الوقت", "غير متصل" }); _filter.SelectedIndex = 0;
        _counts.Width=155;_counts.Font = new Font(Font.FontFamily,11,FontStyle.Bold);
        toolbar.Controls.AddRange(new Control[] { _counts, _search, _type, _filter, _linkCenter, _operations, _refresh });
        var content = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Ui.Background, Margin = new Padding(0), RightToLeft=RightToLeft.No };
        content.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 382)); content.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); content.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        _side.Padding=new Padding(14,12,10,12);_side.Margin=new Padding(0,4,8,0);_board.Padding=new Padding(4);_board.Margin=new Padding(0);_side.RightToLeft=RightToLeft.Yes;
        _rightPanel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));_rightPanel.RowStyles.Add(new RowStyle(SizeType.Percent,100));_rightPanel.RowStyles.Add(new RowStyle(SizeType.Absolute,0));_rightPanel.Controls.Add(_board,0,0);_rightPanel.Controls.Add(_cafeTray,0,1);
        content.Controls.Add(_side, 0, 0);content.Controls.Add(_rightPanel, 1, 0);
        shell.Controls.Add(header, 0, 0);shell.Controls.Add(stats,0,1);shell.Controls.Add(toolbar, 0, 2);shell.Controls.Add(content, 0, 3);shell.Controls.Add(_status, 0, 4);Controls.Add(shell);
        _board.SizeChanged+=(_,_)=>ResizeCards();_linkCenter.Click+=async(_,_)=>await LinkCenterAsync(false);_selectedLink.Click+=async(_,_)=>await LinkCenterAsync(true);
        _search.TextChanged += (_, _) => ApplyFilters(); _type.SelectedIndexChanged += (_, _) => ApplyFilters(); _filter.SelectedIndexChanged += (_, _) => ApplyFilters();
        _login.Click += async (_, _) => { if (LoggedIn) await LogoutAsync(); else await LoginAsync(); };
        _serverButton.Click += async (_, _) => await ChangeServerAsync(); _refresh.Click += async (_, _) => await PollAsync(true);
        _shiftButton.Click += async (_, _) => await ShiftAsync(); _expenses.Click += async (_, _) => await ExpenseAsync(); _invoices.Click += async (_, _) => await HistoryAsync();
        _selected.Font = new Font(Font.FontFamily, 17, FontStyle.Bold); _selected.ForeColor=Ui.Navy; _selectedState.ForeColor=Ui.Muted; _sessionTime.BackColor=Color.FromArgb(236,244,255); _sessionTime.ForeColor=Ui.Accent; _sessionTime.Height=64; _amount.BackColor=Color.FromArgb(245,248,253); _sessionTime.Font = new Font("Consolas", 24, FontStyle.Bold); _sessionTime.TextAlign = ContentAlignment.MiddleCenter;
        _amount.Font = new Font(Font.FontFamily, 11, FontStyle.Bold); _amount.ForeColor = Ui.Accent;
        _side.Controls.AddRange(new Control[] { _selected, _selectedState, _sessionTime, _amount, _selectedLink, _startPanel, _activePanel });
        _startPanel.Controls.Add(Ui.Label("بدء سريع (بالدقائق)"));
        var startRow = Ui.Row(); foreach (var n in new[] { 15, 30, 60, 120 }) { var b = Ui.Button($"{n} د", 76); _startPresets.Add(b); b.Click += async (_, _) => await StartAsync(n); startRow.Controls.Add(b); } _startPanel.Controls.Add(startRow);
        _startPanel.Controls.Add(_player); _startPanel.Controls.Add(Ui.Row(Ui.Label("مدة مخصصة", 82), _minutes, _start)); _startPanel.Controls.Add(_priceHint); _startPanel.Controls.Add(_openTime); _openTime.Click += async (_, _) => await OpenTimeAsync();
        _startPanel.Controls.Add(Ui.Row(Ui.Label("الميزانية", 77), _budget, _budgetApply)); _startPanel.Controls.Add(_budgetHint);
        _minutes.ValueChanged += (_, _) => UpdateLive(); _budget.ValueChanged += (_, _) => _budgetHint.Text = "";
        _budgetApply.Click += (_, _) => { if (Selected is not { } d) return; int n = Pricing.MinutesForBudget(_budget.Value, d.Rate); if (n < 1) { _budgetHint.Text = "المبلغ لا يكفي دقيقة أو السعر غير صحيح"; return; } _minutes.Value = n; _budgetHint.Text = $"{n} دقيقة بتكلفة {J.Money(Pricing.PlannedCost(n, d.Rate))}"; };
        _start.Click += async (_, _) => await StartAsync((int)_minutes.Value);
        _activePanel.Controls.Add(_close); _activePanel.Controls.Add(Ui.Label("إدارة الجلسة")); var extendRow = Ui.Row(); foreach (var n in new[] { 15, 30, 60 }) { var b = Ui.Button($"+{n} د", 105); _extendPresets.Add(b); b.Click += async (_, _) => await ExtendAsync(n); extendRow.Controls.Add(b); } _activePanel.Controls.Add(extendRow);
        _activePanel.Controls.Add(Ui.Row(Ui.Label("تمديد مخصص", 82), _extend, _extendButton)); _activePanel.Controls.Add(Ui.Row(_pause, _resume)); _activePanel.Controls.Add(Ui.Row(_transfer, _merge, _rate)); _transfer.Click += async (_, _) => await MoveSessionAsync(false); _merge.Click += async (_, _) => await MoveSessionAsync(true); _rate.Click += async (_, _) => await ChangeRateAsync(); _operations.Click += async (_, _) => await OperationsAsync();
        _extendButton.Click += async (_, _) => await ExtendAsync((int)_extend.Value); _pause.Click += async (_, _) => await PauseResumeAsync(true); _resume.Click += async (_, _) => await PauseResumeAsync(false);
        var cafeActions=new FlowLayoutPanel{Dock=DockStyle.Top,Height=46,FlowDirection=FlowDirection.RightToLeft,RightToLeft=RightToLeft.No,WrapContents=false,AutoScroll=true,BackColor=Color.White};
        var label=Ui.Label("طلبات الجلسة (F4)",145,36);label.Font=new Font(Font.FontFamily,10.5f,FontStyle.Bold);
        _removeItem.Width=145;_menu.Width=160;cafeActions.Controls.AddRange(new Control[]{label,_menu,_qty,_addItem,_removeItem});
        Ui.Grid(_items); Ui.Column(_items, "الصنف", nameof(ItemRow.Name), 48); Ui.Column(_items, "الكمية", nameof(ItemRow.Qty), 18); Ui.Column(_items, "الإجمالي", nameof(ItemRow.Total), 34);_items.Dock=DockStyle.Fill;_items.EnableHeadersVisualStyles=false;_items.ColumnHeadersDefaultCellStyle.BackColor=Color.FromArgb(240,245,251);_items.ColumnHeadersDefaultCellStyle.ForeColor=Ui.Muted;_cafeTray.Controls.Add(_items);_cafeTray.Controls.Add(cafeActions);
        _close.BackColor = Color.FromArgb(166, 44, 49); _addItem.Click += async (_, _) => await AddItemAsync(); _removeItem.Click += async (_, _) => await RemoveItemAsync(); _close.Click += async (_, _) => await CloseSessionAsync();
        _qty.ValueChanged += (_, _) => UpdateButtons(); _menu.SelectedIndexChanged += (_, _) => UpdateButtons(); _items.SelectionChanged += (_, _) => UpdateButtons();
    }
    private bool LoggedIn => _api?.Token != null;
    private static string InputLabel(string state) => state switch
    {
        "locked" => "قفل مُبلّغ", "unlocked" => "تحكم مُبلّغ", "lab-locked" => "قفل مختبري", "lab-unlocked" => "تحكم مختبري", "manual" => "يدوي", "unarmed" => "قفل غير مفعل", _ => "القفل غير مؤكد"
    };
    private DeviceSnapshot? Selected => _devices.FirstOrDefault(d => d.Id == _selectedId);
    private int ShiftId => _shift.Int("id");
    private bool CanUseShift => _shiftsFresh && ShiftId > 0 && (_role == "owner" || (_checkedShiftId == ShiftId && _shiftPermitted));
    private bool Can(string p) => _role == "owner" || _permissions.Contains(p);
    private bool CanOperate => _role == "owner" || Can("invoices");
    private bool CanWrite => LoggedIn && _fresh && !_busy && !_closing;
    private void Status(string text) { _status.Text = text; }
    private void ShowError(Exception ex) { Status(ex.Message); MessageBox.Show(this, ex.Message, "CyberTime", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    private void ClearAccount() { _api?.SetToken(null); _fresh = _menuFresh = _shiftsFresh = false; _role = _user = _shop = ""; _permissions.Clear(); _devices.Clear(); _menuItems.Clear(); _shift = default; _checkedShiftId = 0; _shiftPermitted = false; _menu.DataSource = null; _selectedId = 0; RebuildCards(); ResetDetail(); UpdateLive(); }
    private async Task LoginAsync()
    {
        if (_busy || LoggedIn) return;
        using var dialog = new LoginForm(_server); if (dialog.ShowDialog(this) != DialogResult.OK) return;
        await RunActionAsync(async () => {
            _server = dialog.Server; AppSettings.Save(_server); _api?.Dispose(); _api = new CyberTimeApi(_server);
            var result = await _api.LoginAsync(dialog.Username, dialog.Password);
            var account = result.Prop("user"); var role = account.Str("role"); var token = result.Str("token");
            if (string.IsNullOrWhiteSpace(token) || role == "platform" || account.Int("shopId") <= 0) throw new InvalidOperationException("استخدم حساب صاحب محل أو كاشير، وليس حساب مدير المنصة.");
            _api.SetToken(token); _role = role; _user = account.Str("fullName", dialog.Username); _shop = result.Prop("shop").Str("name", "CyberTime");
            _permissions.Clear(); foreach (var x in account.Prop("permissions").Array()) if (x.ValueKind == JsonValueKind.String) _permissions.Add(x.GetString()!);
            await RefreshCoreAsync(); Status("تم تسجيل الدخول");
        }, requireConnection: false, refresh: false);
    }
    private async Task LogoutAsync() => await RunActionAsync(async () => { if (_api?.Token != null) { try { await _api.LogoutAsync(); } catch { } } ClearAccount(); Status("تم تسجيل الخروج"); }, requireConnection: false, refresh: false);
    private async Task ChangeServerAsync()
    {
        if (_busy) return; using var dialog = new ServerDialog(_server); if (dialog.ShowDialog(this) != DialogResult.OK) return;
        if (LoggedIn) await LogoutAsync(); _server = dialog.Server; AppSettings.Save(_server); await LoginAsync();
    }
    private async Task RunActionAsync(Func<Task> action, bool requireConnection = true, bool refresh = true)
    {
        if (_busy || _closing || (requireConnection && !CanWrite)) return;
        _busy = true; UpdateButtons(); await _gate.WaitAsync();
        try
        {
            if (requireConnection && (!LoggedIn || !_fresh)) throw new InvalidOperationException("السيرفر غير متاح الآن. حدّث الأجهزة أولًا.");
            await action();
            if (refresh && LoggedIn) { try { await RefreshCoreAsync(); } catch (Exception ex) { HandleFailure(ex, false); Status("تم إرسال الطلب؛ لم يمكن تحديث الشاشة. راجع الحالة قبل تكراره. " + ex.Message); } }
        }
        catch (Exception ex) { HandleFailure(ex, true); if (LoggedIn && _fresh) { try { await RefreshCoreAsync(); } catch (Exception updateError) { HandleFailure(updateError, false); } } }
        finally { _busy = false; _gate.Release(); UpdateLive(); }
    }
    private void HandleFailure(Exception ex, bool showDialog)
    {
        if (ex is ApiRequestException { IsAuthenticationFailure: true } && LoggedIn) ClearAccount();
        else if (_api != null && _api.Token == null && !string.IsNullOrEmpty(_role)) ClearAccount();
        if (ex is not ApiRequestException) { _fresh = false; _menuFresh = false; _shiftsFresh = false; }
        if (ex is ApiRequestException api && (api.StatusCode == HttpStatusCode.Forbidden && ex.Message.Contains("الاشتراك", StringComparison.Ordinal))) { _fresh = false; _menuFresh = false; _shiftsFresh = false; }
        if (showDialog) ShowError(ex); else Status(ex.Message);
    }
    private async Task PollAsync(bool manual = false)
    {
        if (!LoggedIn || _busy || _polling || _closing) return;
        if (!await _gate.WaitAsync(0)) return;
        _polling = true;
        try { await RefreshCoreAsync(); if (manual) Status("تم التحديث"); }
        catch (Exception ex) { _fresh = false; _menuFresh = false; _shiftsFresh = false; HandleFailure(ex, manual); }
        finally { _polling = false; _gate.Release(); UpdateLive(); }
    }
    private async Task RefreshCoreAsync()
    {
        var api = _api!; var response = await api.GetDevicesAsync();
        if (response.ValueKind != JsonValueKind.Array) throw new InvalidOperationException("استجابة الأجهزة غير صحيحة");
        _devices = response.Array().Select(DeviceSnapshot.From).ToList(); _fresh = true; _lastSync = DateTime.Now;
        if (!_devices.Any(d => d.Id == _selectedId)) { _selectedId = 0; ResetDetail(); }
        var previousTypes = _type.Items.Cast<string>().ToArray(); var types = new[] { "كل الأنواع" }.Concat(_devices.Select(x => x.Type).Distinct()).ToArray();
        if (!previousTypes.SequenceEqual(types)) { var old = _type.SelectedItem as string; _type.Items.Clear(); _type.Items.AddRange(types.Cast<object>().ToArray()); _type.SelectedIndex = Math.Max(0, System.Array.IndexOf(types, old)); }
        if (!_cards.Keys.SequenceEqual(_devices.Select(x => x.Id))) RebuildCards();
        _linkNote = "";
        try { var m = await api.GetMenuAsync(); if (m.ValueKind != JsonValueKind.Array) throw new InvalidOperationException("استجابة قائمة الأصناف غير صحيحة"); var next = m.Array().Where(x => x.Bool("active")).Select(MenuOption.From).ToList(); if (!_menuItems.SequenceEqual(next)) { var oldId = (_menu.SelectedItem as MenuOption)?.Id; _menuItems = next; _menu.DataSource = null; _menu.DisplayMember = nameof(MenuOption.Display); _menu.DataSource = _menuItems.Where(x => x.Stock > 0).ToList(); var i = _menu.Items.Cast<MenuOption>().ToList().FindIndex(x => x.Id == oldId); _menu.SelectedIndex = i >= 0 ? i : _menu.Items.Count > 0 ? 0 : -1; } _menuFresh = true; }
        catch (ApiRequestException ex) when (!ex.IsAuthenticationFailure) { _menuFresh = false; _linkNote = "تعذر تحميل الأصناف: " + ex.Message; }
        if (CanOperate) { try { var shifts = await api.GetShiftsAsync(); if (shifts.ValueKind != JsonValueKind.Array) throw new InvalidOperationException("استجابة الورديات غير صحيحة"); _shift = shifts.Array().FirstOrDefault(x => x.Prop("closedAt").ValueKind == JsonValueKind.Null); _shiftsFresh = true;
            if (ShiftId == 0) { _checkedShiftId = 0; _shiftPermitted = false; }
            else if (_role != "owner" && _checkedShiftId != ShiftId)
            {
                try { await api.GetShiftAsync(ShiftId); _checkedShiftId = ShiftId; _shiftPermitted = true; }
                catch (ApiRequestException ex) when (ex.StatusCode == HttpStatusCode.Forbidden) { _checkedShiftId = ShiftId; _shiftPermitted = false; }
            }
        } catch (ApiRequestException ex) when (!ex.IsAuthenticationFailure) { _shiftsFresh = false; _linkNote = "تعذر تحميل الورديات: " + ex.Message; } }
        else { _shift = default; _shiftsFresh = false; }
        RenderDetail(); ApplyFilters(); UpdateLive();
    }
    private void RebuildCards()
    {
        _board.SuspendLayout(); foreach (var b in _cards.Values) b.Dispose(); _cards.Clear(); _board.Controls.Clear();
        foreach (var d in _devices) { var b = new StationCard(); b.Click += (_, _) => SelectDevice(d.Id); _cards[d.Id] = b; _board.Controls.Add(b); b.SetDevice(d,d.Id==_selectedId,_fresh); }
        ResizeCards();
        _board.ResumeLayout(); ApplyFilters();
    }
    private void ResizeCards() { int available=Math.Max(180,_board.ClientSize.Width-_board.Padding.Horizontal-22); int columns=Math.Clamp(available/188,1,6); int width=Math.Clamp(available/columns-12,160,260); foreach(var card in _cards.Values)card.Width=width; }
    private void ApplyFilters()
    {
        _board.SuspendLayout(); var type = _type.SelectedItem as string; var filter = _filter.SelectedItem as string; var term = _search.Text.Trim(); int visible = 0;
        foreach (var d in _devices) if (_cards.TryGetValue(d.Id, out var b)) { bool show = (string.IsNullOrEmpty(term) || d.Name.Contains(term, StringComparison.OrdinalIgnoreCase) || d.Type.Contains(term, StringComparison.OrdinalIgnoreCase)) && (type is null or "كل الأنواع" || d.Type == type) && (filter is null or "كل الحالات" || (filter == "غير متصل" ? !d.CanReach : d.State(_fresh) == filter)); b.Visible = show; if (show) visible++; }
        _board.ResumeLayout(); _counts.Text = $"أجهزة المحل ({visible})";
    }
    private void SelectDevice(int id) { if (_busy) return; if (_selectedId != id) { _selectedId = id; ResetDetail(); if (Selected is { } d) _minutes.Value = d.DefaultMinutes; } RenderDetail(); UpdateLive(); }
    private void ResetDetail() { _player.Clear(); _budget.Value = 0; _budgetHint.Text = ""; _qty.Value = 1; _detailSessionId = -1; _itemSignature = ""; _items.DataSource = null; RenderDetail(); }
    private void RenderDetail()
    {
        var s = Selected?.Session; int id = s?.Id ?? 0; if (_detailSessionId != id) { _detailSessionId = id; _itemSignature = ""; _items.DataSource = null; }
        var lines = s?.Items ?? System.Array.Empty<ItemRow>(); var signature = string.Join("|", lines.Select(x => $"{x.Id}:{x.Qty}:{x.Total}"));
        if (_itemSignature != signature) { int selected = (_items.CurrentRow?.DataBoundItem as ItemRow)?.Id ?? 0; _itemSignature = signature; _items.DataSource = lines.ToList(); foreach (DataGridViewRow row in _items.Rows) if (row.DataBoundItem is ItemRow item && item.Id == selected) { row.Selected = true; _items.CurrentCell = row.Cells[0]; break; } }
        _startPanel.Visible = Selected != null && s == null; _activePanel.Visible = s != null; _cafeTray.Visible=s!=null; if(_rightPanel.RowStyles.Count==2)_rightPanel.RowStyles[1].Height=s!=null?150:0;
    }
    private void UpdateLive()
    {
        bool fresh = _fresh && (DateTime.Now - _lastSync).TotalSeconds <= 20;
        if (!fresh && _fresh) { _fresh = false; _menuFresh = false; _shiftsFresh = false; }
        _identity.Text = LoggedIn ? $"{_shop} | {_user} ({(_role == "owner" ? "مدير" : "كاشير")})" : "CyberTime | الكاشير";
        _connection.Text = !LoggedIn ? "غير مسجل الدخول" : fresh ? $"متصل · {_lastSync:HH:mm:ss}" : "الاتصال غير مؤكد"; _connection.ForeColor = fresh ? Color.FromArgb(112,230,183) : Color.FromArgb(255,167,160);
        _shiftLabel.Text = !LoggedIn ? "الوردية: —" : !_shiftsFresh ? "الوردية: غير مؤكدة" : ShiftId > 0 ? $"وردية #{ShiftId} · {_shift.Str("cashier")}{(CanUseShift ? "" : " (غير مسموحة)")}" : "لا توجد وردية مفتوحة";
        if (LoggedIn && !fresh && !_busy) Status("البيانات آخر تحديث فقط — العمليات المالية متوقفة حتى استعادة الاتصال"); else if (fresh && _linkNote != "" && !_busy) Status(_linkNote);
        _kpis[3].Text=$"كل الأجهزة  |  {_devices.Count}"; _kpis[3].ForeColor=Ui.Navy;
        _kpis[2].Text=$"متاح  |  {_devices.Count(d=>d.Session==null&&d.CanReach)}";_kpis[2].ForeColor=Color.FromArgb(15,139,103);
        _kpis[1].Text=$"جلسات مفتوحة  |  {_devices.Count(d=>d.Session!=null)}";_kpis[1].ForeColor=Ui.Accent;
        _kpis[0].Text=$"غير متصل  |  {_devices.Count(d=>!d.CanReach)}";_kpis[0].ForeColor=Color.FromArgb(196,67,73);
        foreach (var d in _devices) if (_cards.TryGetValue(d.Id, out var b)) b.SetDevice(d,d.Id==_selectedId,fresh);
        if (_filter.SelectedIndex > 0) ApplyFilters();
        if (Selected is DeviceSnapshot selected) { var s = selected.Session; _selected.Text = selected.Name; _selectedState.Text = $"{selected.Type} | {selected.State(fresh)} | {InputLabel(fresh ? selected.InputLockStatus : "unknown")} | {J.Money(s?.Rate ?? selected.Rate)}/س {s?.PlayLabel}"; _sessionTime.Text = s == null ? "—" : s.DisplayClock(fresh); _amount.Text = s == null ? "لا توجد جلسة مفتوحة" : $"اللعب {J.Money(s.TimeCharge(fresh))}   الطلبات {J.Money(s.ItemsTotal)}\nالإجمالي {J.Money(s.Total(fresh))} | {(!fresh ? "آخر حساب" : "تقديري")}"; _priceHint.Text = ShiftId == 0 && s == null ? "افتح وردية قبل بدء الجلسة" : $"{(int)_minutes.Value} دقيقة · تكلفة مخططة {J.Money(Pricing.PlannedCost((int)_minutes.Value, selected.Rate))}"; }
        else { _selected.Text = "اختر جهازًا"; _selectedState.Text = ""; _sessionTime.Text = "—"; _amount.Text = ""; }
        UpdateButtons();
    }
    private void UpdateButtons()
    {
        bool write = CanWrite; var d = Selected; var s = d?.Session; bool reachable = d?.CanReach == true; bool start = write && d != null && s == null && reachable && Can("sessions") && CanUseShift; bool extend = write && s != null && reachable && s.State != "ended" && s.Remaining(_fresh) > 0 && Can("sessions");
        _login.Text = LoggedIn ? "خروج" : "دخول"; _login.Enabled = !_busy; _serverButton.Enabled = !_busy; _refresh.Enabled = LoggedIn && !_busy; _invoices.Enabled = write && Can("invoices"); _shiftButton.Enabled = write && _shiftsFresh && CanOperate && (ShiftId == 0 || CanUseShift); _shiftButton.Text = ShiftId > 0 ? "إنهاء الوردية" : "فتح وردية"; _expenses.Enabled = write && CanUseShift && CanOperate;
        _openTime.Enabled = start && d?.IsVirtual == true; _transfer.Enabled = write && CanUseShift && Can("sessions") && d?.IsVirtual == true && s != null && s.State != "ended" && s.Remaining(_fresh) > 0; _merge.Enabled = write && CanUseShift && Can("sessions") && Can("invoices") && d?.IsVirtual == true && s != null; _rate.Enabled = _transfer.Enabled && _role == "owner"; _operations.Enabled = write; _linkCenter.Enabled = write&&Can("devices"); _selectedLink.Enabled = write&&Can("devices")&&d!=null&&d.Type!="كمبيوتر"; _selectedLink.Visible = d!=null&&Can("devices")&&d.Type!="كمبيوتر"; _start.Enabled = start; foreach (var b in _startPresets) b.Enabled = start; _budgetApply.Enabled = start; _minutes.Enabled = _budget.Enabled = _player.Enabled = start;
        extend = extend && s?.OpenTime != true; _extendButton.Enabled = extend; foreach (var b in _extendPresets) b.Enabled = extend; _extend.Enabled = extend;
        _pause.Enabled = write && reachable && _role == "owner" && s?.State == "running" && s.Remaining(_fresh) > 0; _resume.Enabled = write && reachable && s?.State == "paused" && Can("sessions");
        _menu.Enabled = _qty.Enabled = write && s != null && _menuFresh && Can("items"); _addItem.Enabled = _menu.Enabled && _menu.SelectedItem is MenuOption m && m.Stock >= _qty.Value; _removeItem.Enabled = write && s != null && Can("items") && _items.CurrentRow?.DataBoundItem is ItemRow;
        _close.Enabled = write && s != null && Can("invoices") && (reachable || s.State == "ended") && CanUseShift;
    }
    private DeviceSnapshot RequireDevice(int id, int? sessionId = null) { var d = _devices.FirstOrDefault(x => x.Id == id) ?? throw new InvalidOperationException("الجهاز لم يعد موجودًا"); if (sessionId.HasValue && d.Session?.Id != sessionId.Value) throw new InvalidOperationException("حالة الجلسة اتغيرت. اختار الجهاز مرة أخرى"); return d; }
    private async Task StartAsync(int minutes)
    {
        if (!CanWrite || Selected is not { Session: null } d || !d.CanReach || !Can("sessions") || !CanUseShift) return; var name = _player.Text.Trim();
        await RunActionAsync(async () => { if (RequireDevice(d.Id).Session != null) throw new InvalidOperationException("الجهاز عليه جلسة بالفعل"); if (!CanUseShift) throw new InvalidOperationException("افتح وردية قبل بدء الجلسة"); var result = await _api!.StartSessionAsync(d.Id, minutes, name.Length == 0 ? null : name); if (result.Int("id") <= 0) throw new InvalidOperationException("تعذر تأكيد بدء الجلسة. حدّث قبل إعادة المحاولة."); Status($"بدأت جلسة {d.Name} لمدة {minutes} دقيقة"); _player.Clear(); });
    }
    private async Task OpenTimeAsync()
    {
        if (!_openTime.Enabled || Selected is not { IsVirtual: true, Session: null } d) return;
        var name = _player.Text.Trim();
        await RunActionAsync(async () => { if (RequireDevice(d.Id).Session != null) throw new InvalidOperationException("الجهاز مش متاح"); await _api!.OpenTimeAsync(d.Id, name); _player.Clear(); Status("بدأ الوقت المفتوح (أقصى مدة 24 ساعة)"); });
    }
    private async Task MoveSessionAsync(bool merge)
    {
        if (Selected is not { Session: { } s, IsVirtual: true } d) return;
        var choices = _devices.Where(x => x.Id != d.Id && x.IsVirtual && (merge ? x.Session is { } t && t.State != "ended" && t.Remaining(_fresh) > 0 : x.Session == null)).Select(x => new OperationChoice(x.Id, x.Name + (merge ? " | " + J.Money(x.Session!.Total(_fresh)) : ""))).ToList();
        using var f = new FieldsDialog(merge ? "نقل الحساب لجلسة أخرى وإنهاء المصدر" : "نقل الجلسة مع الاحتفاظ بالسعر");
        var choice = f.Choose("الجهاز الهدف", choices);
        if (f.ShowDialog(this) != DialogResult.OK || choice.SelectedItem is not OperationChoice selected) return;
        if (merge && MessageBox.Show(this, "الدمج ينهي جلسة المصدر ويضيف حسابها وطلباتها للهدف. هل أنت متأكد؟", "تأكيد الدمج", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes) return;
        await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); var target = RequireDevice(selected.Id); if (merge) { if (target.Session == null) throw new InvalidOperationException("الهدف لم يعد شغالًا"); await _api!.MergeAsync(s.Id, target.Session.Id); } else await _api!.TransferAsync(s.Id, target.Id); _selectedId = target.Id; Status(merge ? "تم دمج الحسابات" : "تم نقل الجلسة"); });
    }
    private async Task ChangeRateAsync()
    {
        if (Selected is not { Session: { } s } d) return;
        using var f = new FieldsDialog("تغيير نمط اللعب من اللحظة الحالية");
        var label = f.TextField("اسم النمط", s.PlayLabel, 40); var rate = f.Number("سعر الساعة بالجنيه", .01m, 10000, Math.Clamp(s.Rate, .01m, 10000), 2);
        if (f.ShowDialog(this) != DialogResult.OK) return;
        await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); await _api!.ChangeRateAsync(s.Id, rate.Value, label.Text.Trim()); Status("تم تغيير النمط؛ الحساب السابق محفوظ"); });
    }
    private async Task LinkCenterAsync(bool selected) => await RunActionAsync(async()=>{using var form=new DeviceLinkForm(_api!,selected?_selectedId:0);form.ShowDialog(this);if(_api!.Token==null)throw new InvalidOperationException("انتهت جلسة الدخول");await Task.CompletedTask;});
    private async Task OperationsAsync() => await RunActionAsync(async () => { using var f = new OperationsForm(_api!, _role, _permissions); f.ShowDialog(this); if (_api!.Token == null) throw new InvalidOperationException("انتهت جلسة الدخول"); await Task.CompletedTask; });
    private async Task ExtendAsync(int minutes) { if (Selected is not { Session: { } s } d) return; await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); await _api!.ExtendAsync(s.Id, minutes); Status($"تم تمديد {d.Name} {minutes} دقيقة"); }); }
    private async Task PauseResumeAsync(bool pause) { if (Selected is not { Session: { } s } d) return; await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); if (pause) await _api!.PauseAsync(s.Id); else await _api!.ResumeAsync(s.Id); Status(pause ? "تم الإيقاف المؤقت" : "تم الاستكمال"); }); }
    private async Task AddItemAsync() { if (Selected is not { Session: { } s } d || _menu.SelectedItem is not MenuOption m) return; int quantity = (int)_qty.Value; await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); await _api!.AddItemAsync(s.Id, m.Id, quantity); _qty.Value = 1; Status($"تمت إضافة {quantity} × {m.Name} إلى {d.Name}"); }); }
    private async Task RemoveItemAsync() { if (Selected is not { Session: { } s } d || _items.CurrentRow?.DataBoundItem is not ItemRow item) return; if (MessageBox.Show(this, $"حذف {item.Name} من الجلسة وإرجاع الكمية للمخزون؟", "تأكيد", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return; await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); await _api!.RemoveItemAsync(s.Id, item.Id); Status("تم حذف الصنف"); }); }
    private async Task CloseSessionAsync()
    {
        if (Selected is not { Session: { } s } d) return;
        await RunActionAsync(async () => { RequireDevice(d.Id, s.Id); var session = SessionSnapshot.From(await _api!.GetSessionAsync(s.Id)); if (session.State == "closed") throw new InvalidOperationException("الجلسة تم تحصيلها بالفعل. راجع سجل الفواتير."); using var dialog = new PaymentForm(d.Name, session, _api); if (dialog.ShowDialog(this) != DialogResult.OK) return; var invoice = await _api.CloseAsync(s.Id, dialog.Method, dialog.PowerAction, dialog.CustomerId); if (invoice.Int("id") <= 0 || string.IsNullOrWhiteSpace(invoice.Str("number"))) throw new InvalidOperationException("لم يصل تأكيد الفاتورة. راجع سجل الفواتير قبل إعادة التحصيل."); Status($"تم إصدار الفاتورة {invoice.Str("number")}"); using var receipt = new ReceiptForm(invoice); receipt.ShowDialog(this); });
    }
    private async Task HistoryAsync() => await RunActionAsync(async () => { var list = await _api!.GetInvoicesAsync(100); using var form = new HistoryForm(list); form.ShowDialog(this); }, refresh: false);
    private async Task ShiftAsync()
    {
        await RunActionAsync(async () => { if (!_shiftsFresh) throw new InvalidOperationException("حدّث الوردية أولًا"); if (ShiftId == 0) { using var f = new AmountForm("فتح وردية", "مبلغ عهدة البداية بالجنيه", 0, false); if (f.ShowDialog(this) != DialogResult.OK) return; await _api!.OpenShiftAsync(f.Amount); Status("تم فتح الوردية"); } else { var detail = await _api!.GetShiftAsync(ShiftId); using var f = new CloseShiftForm(detail, _devices.Count(d => d.Session != null)); if (f.ShowDialog(this) != DialogResult.OK) return; await _api.CloseShiftAsync(detail.Int("id"), f.ActualCash, f.Note, detail.Long("expectedCashPiastres"), f.Counts); Status("تم إنهاء الوردية وتسجيل التسوية"); } });
    }
    private async Task ExpenseAsync() => await RunActionAsync(async () => { if (!CanUseShift) throw new InvalidOperationException("افتح وردية باسم الحساب أولًا"); using var f = new AmountForm("تسجيل مصروف", "قيمة المصروف بالجنيه", 1, true); if (f.ShowDialog(this) != DialogResult.OK) return; await _api!.AddExpenseAsync(ShiftId, f.Amount, f.Description); Status("تم تسجيل المصروف"); });
}
