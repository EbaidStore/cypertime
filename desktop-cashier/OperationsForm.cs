using System.Drawing;
using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafeCashier;

internal sealed record OperationChoice(int Id, string Name) { public override string ToString() => Name; }
internal sealed class FieldsDialog : CashierDialog
{
    private readonly List<ComboBox> _choices = new();
    public FieldsDialog(string title) : base(title, 500, 520)
    {
        Confirm("تأكيد", () => { if (_choices.Any(c => c.SelectedItem == null)) { Warn("اختار قيمة من القائمة"); return; } Finish(); });
    }
    public TextBox TextField(string title, string value = "", int max = 120, bool secret = false)
    {
        Body.Controls.Add(Ui.Label(title, 440)); var f = new TextBox { Width = 440, Text = value, MaxLength = max, UseSystemPasswordChar = secret }; Body.Controls.Add(f); return f;
    }
    public NumericUpDown Number(string title, decimal min, decimal max, decimal value, int decimals = 0)
    { Body.Controls.Add(Ui.Label(title, 440)); var n = Ui.Number(min, max, Math.Clamp(value, min, max), decimals, 440); Body.Controls.Add(n); return n; }
    public ComboBox Choose(string title, IEnumerable<OperationChoice> choices)
    { Body.Controls.Add(Ui.Label(title, 440)); var c = new ComboBox { Width = 440, DropDownStyle = ComboBoxStyle.DropDownList }; c.Items.AddRange(choices.Cast<object>().ToArray()); if (c.Items.Count > 0) c.SelectedIndex = 0; _choices.Add(c); Body.Controls.Add(c); return c; }
    public DateTimePicker Date(string title)
    { Body.Controls.Add(Ui.Label(title, 440)); var d = new DateTimePicker { Width = 440, Format = DateTimePickerFormat.Custom, CustomFormat = "dd/MM/yyyy HH:mm", Value = DateTime.Now.AddMinutes(10) }; Body.Controls.Add(d); return d; }
}

internal sealed class OperationsForm : Form
{
    private readonly CyberTimeApi _api;
    private readonly ListBox _sections = new() { Dock = DockStyle.Fill };
    private readonly DataGridView _table = new() { Dock = DockStyle.Fill };
    private readonly FlowLayoutPanel _actions = new() { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, WrapContents = true };
    private readonly Label _status = Ui.Label("", 800, 40);
    private readonly TextBox _search = new() { Width = 180, PlaceholderText = "بحث في البيانات المعروضة" };
    private readonly List<Section> _entries = new();
    private readonly NumericUpDown _days = Ui.Number(1, 60, 7);
    private readonly string _role;
    private readonly HashSet<string> _perms;
    private List<JsonElement> _rows = new();
    private bool _busy;
    private sealed record Section(string Name, string Path, string Columns, string Kind, string Permission = "", string ArrayKey = "") { public override string ToString() => Name; }
    private Section? Current => _sections.SelectedItem as Section;
    private JsonElement Selected => _table.CurrentRow?.Tag is JsonElement row ? row : default;
    private bool Can(string permission) => _role == "owner" || permission == "" || _perms.Contains(permission);
    public OperationsForm(CyberTimeApi api, string role, IEnumerable<string> permissions)
    {
        _api = api; _role = role; _perms = new(permissions);
        Text = "CyberTime | إدارة المحل"; StartPosition = FormStartPosition.CenterParent; WindowState = FormWindowState.Maximized; MinimumSize = new Size(850, 550); RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; Font = new Font("Segoe UI", 10);
        Ui.Grid(_table); _status.Dock = DockStyle.Fill;
        var shell = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 3, Padding = new Padding(10) };
        shell.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 205)); shell.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 85)); shell.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); shell.RowStyles.Add(new RowStyle(SizeType.Absolute, 48));
        shell.Controls.Add(_sections, 0, 0); shell.SetRowSpan(_sections, 3); shell.Controls.Add(_actions, 1, 0); shell.Controls.Add(_table, 1, 1); shell.Controls.Add(_status, 1, 2); Controls.Add(shell);
        Add("المنتجات والمخزون", "/api/menu", "name:الصنف|category:القسم|price:سعر البيع|stock:المخزون|lowStockAt:حد النقص|active:مفعل", "menu");
        Add("طلبات الكافيه", "/api/cafe/orders", "device:الجهاز|name:الصنف|qty:الكمية|price:السعر|sessionId:الجلسة", "cafe", "items");
        Add("الموردون", "/api/stock/suppliers", "name:المورد|phone:الهاتف|notes:ملاحظات|active:مفعل", "suppliers", "stock");
        Add("المشتريات", "/api/stock/purchases", "supplier:المورد|invoiceNo:الفاتورة|total:الإجمالي|paid:المدفوع|due:المتبقي|at:التاريخ", "purchase", "stock");
        Add("الجرد", "/api/stock/takes", "id:رقم|note:ملاحظات|by:المسؤول|at:التاريخ", "take", "stock");
        Add("حركة المخزون", "/api/stock/moves", "itemName:الصنف|kind:الحركة|qty:الكمية|unitCost:التكلفة|note:ملاحظات|at:التاريخ", "moves", "stock");
        Add("تقارير التشغيل", "/api/reports/operations", "name:الجهاز|seconds:ثواني اللعب|total:الإيراد|time:إيراد اللعب", "report", "revenue", "devices");
        Add("الورديات", "/api/shifts", "id:رقم|cashier:الكاشير|openedAt:بداية|closedAt:نهاية|expectedCash:النقد المتوقع|actualCash:الفعلي", "shifts", "invoices");
        Add("العملاء والباقات", "/api/customers", "name:العميل|phone:الهاتف|balance:الرصيد|debt:الآجل|prepaidMinutes:الدقائق|points:النقاط", "customers", "invoices");
        Add("الحجوزات والانتظار", "/api/bookings", "customer:العميل|deviceId:الجهاز|state:الحالة|startAt:البداية|endAt:النهاية|by:المسؤول", "booking", "sessions", "items");
        Add("الأجهزة والاتصال", "/api/devices", "name:الجهاز|type:النوع|ip:العنوان|online:متصل|isVirtual:يدوي|hourlyRate:سعر الساعة|lastError:آخر خطأ", "devices");
        if (role == "owner") { Add("بنود جرد الوردية", "/api/shifts/count-items", "name:البند|kind:النوع|expected:العدد الثابت|active:مفعل", "count-config"); Add("الموظفون", "/api/users", "fullName:الاسم|username:الحساب|role:الدور|active:مفعل", "users"); Add("المرتبات والسلف", "/api/payroll", "fullName:الموظف|balance:المستحق|active:مفعل", "payroll"); }
        _sections.Items.AddRange(_entries.Cast<object>().ToArray());
        _sections.SelectedIndexChanged += async (_, _) => await RunAsync(LoadAsync);
        _search.TextChanged += (_, _) => Render();
        FormClosing += (_, e) => { if (_busy) { e.Cancel = true; return; } };
        Shown += (_, _) => { if (_sections.Items.Count > 0) _sections.SelectedIndex = 0; };
    }
    private void Add(string name,string path,string columns,string kind,string permission="",string key="") { if (Can(permission)) _entries.Add(new(name,path,columns,kind,permission,key)); }
    private async Task RunAsync(Func<Task> action)
    {
        if (_busy) return; _busy = true; _sections.Enabled = _actions.Enabled = false;
        try { await action(); }
        catch (Exception ex) { _status.Text = ex.Message; MessageBox.Show(this, ex.Message, "لم يتم تأكيد العملية", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        finally { _busy = false; _sections.Enabled = _actions.Enabled = true; }
    }
    private void Action(string name, Func<Task> action)
    { var b = Ui.Button(name, 135); b.Click += async (_, _) => await RunAsync(action); _actions.Controls.Add(b); }
    private async Task LoadAsync()
    {
        var s = Current; if (s == null) return;
        _rows.Clear(); _table.Rows.Clear(); _table.Columns.Clear(); _status.Text = "جاري التحديث...";
        _actions.Controls.Clear(); _actions.Controls.Add(_search); Action("تحديث", LoadAsync);
        if (s.Kind == "report") { _actions.Controls.Add(Ui.Label("عدد الأيام", 80)); _actions.Controls.Add(_days); }
        var data = await _api.ReadAsync(s.Path + (s.Kind == "report" ? "?days=" + (int)_days.Value : ""));
        var arr = s.ArrayKey == "" ? data : data.Prop(s.ArrayKey);
        if (arr.ValueKind != JsonValueKind.Array) throw new InvalidOperationException("رد الخادم غير متوقع؛ راجع الإصدار والسيرفر");
        _rows = arr.Array().ToList(); Render();
        _status.Text = s.Kind == "report" ? $"المبيعات {J.Money(data.Dec("sales"))} | المصروفات {J.Money(data.Dec("postedExpenses"))} | رواتب {J.Money(data.Dec("accruedPay"))} | مشتريات {J.Money(data.Dec("stockPurchases"))} | تقدير التشغيل {J.Money(data.Dec("operatingEstimate"))} (ليس صافي الربح) | الآجل {J.Money(data.Dec("openDebt"))}" : $"{_rows.Count} سجل محمّل";
        switch (s.Kind)
        {
            case "menu": if (Can("menu")) { Action("إضافة صنف", () => MenuAsync(false)); Action("تعديل صنف", () => MenuAsync(true)); } break;
            case "cafe": Action("قبول الطلب", () => Decide(true)); Action("رفض الطلب", () => Decide(false)); break;
            case "suppliers": Action("إضافة مورد", () => SupplierAsync(false)); Action("تعديل مورد", () => SupplierAsync(true)); break;
            case "purchase": Action("توريد صنف", () => StockAsync("purchase")); Action("مرتجع مورد", () => StockAsync("returns")); Action("تفاصيل", () => Details("lines")); break;
            case "take": Action("جرد صنف", () => StockAsync("takes")); Action("تفاصيل", () => Details("lines")); break;
            case "customers": Action("إضافة عميل", () => CustomerAsync(false)); if (_role == "owner") Action("تعديل عميل", () => CustomerAsync(true)); Action("شحن رصيد", () => CustomerMove("topup")); Action("شراء دقائق", () => CustomerMove("hours")); Action("تسديد آجل", () => CustomerMove("settle")); break;
            case "booking": Action("حجز أو انتظار", BookingAsync); Action("بدء حجز محدد", SeatBooking); Action("إلغاء المحدد", CancelBooking); break;
            case "devices": if (_role == "owner" || Can("devices")) { Action("إضافة جهاز يدوي", DeviceAsync); Action("مركز ربط الأجهزة", async () => { using var link = new DeviceLinkForm(_api, Id()); link.ShowDialog(this); await LoadAsync(); }); } break;
            case "payroll": Action("تسجيل مرتب", () => PayrollAsync("salary")); Action("تسجيل سلفة", () => PayrollAsync("advance")); Action("صرف مستحق", () => PayrollAsync("payout")); break;
            case "users": Action("إضافة كاشير", UserAsync); break;
            case "count-config": Action("إضافة بند", CountAsync); break;
        }
    }
    private void Render()
    {
        var s = Current; if (s == null) return;
        _table.Rows.Clear(); _table.Columns.Clear(); var columns = s.Columns.Split('|').Select(c => c.Split(':')).ToArray();
        foreach (var c in columns) _table.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = c[1] });
        foreach (var row in _rows)
        {
            var cells = columns.Select(c => row.Str(c[0], "—")).ToArray();
            if (_search.Text.Trim().Length > 0 && !cells.Any(x => x.Contains(_search.Text.Trim(), StringComparison.OrdinalIgnoreCase))) continue;
            int i = _table.Rows.Add(cells.Cast<object>().ToArray()); _table.Rows[i].Tag = row;
        }
    }
    private int Id() => Selected.Int("id") is int n && n > 0 ? n : throw new InvalidOperationException("اختار صفًا من الجدول أولًا");
    private static int Choice(ComboBox c) => ((OperationChoice)c.SelectedItem!).Id;
    private static string Required(TextBox t) => !string.IsNullOrWhiteSpace(t.Text) ? t.Text.Trim() : throw new InvalidOperationException("اكتب البيانات المطلوبة");
    private bool Yes(string message) => MessageBox.Show(this, message, "تأكيد العملية", MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
    private async Task Saved() { await LoadAsync(); _status.Text = "تم حفظ العملية على السيرفر وتحديث البيانات"; }
    private async Task MenuAsync(bool edit)
    {
        var row = edit ? Selected : default; int id = edit ? Id() : 0;
        using var f = new FieldsDialog(edit ? "تعديل صنف" : "صنف جديد");
        var name=f.TextField("اسم الصنف",row.Str("name")); var category=f.TextField("القسم",row.Str("category","مشروبات")); var price=f.Number("سعر البيع",.01m,10000,row.Dec("price",10),2); var low=f.Number("حد النقص",0,100000,row.Int("lowStockAt",5));
        if(f.ShowDialog(this)!=DialogResult.OK)return;
        var body = new { name=Required(name), category=Required(category), price=price.Value, lowStockAt=(int)low.Value };
        if(edit) await _api.EditAsync("/api/menu/"+id,body); else await _api.WriteAsync("/api/menu",body);
        await Saved();
    }
    private async Task SupplierAsync(bool edit)
    {
        var row=edit?Selected:default; int id=edit?Id():0; using var f=new FieldsDialog("بيانات المورد");
        var name=f.TextField("المورد",row.Str("name")); var phone=f.TextField("رقم الهاتف",row.Str("phone")); var note=f.TextField("ملاحظات",row.Str("notes"),300);
        if(f.ShowDialog(this)!=DialogResult.OK)return; var body=new{name=Required(name),phone=phone.Text.Trim(),notes=note.Text.Trim()};
        if(edit) await _api.EditAsync("/api/stock/suppliers/"+id,body); else await _api.WriteAsync("/api/stock/suppliers",body); await Saved();
    }
    private async Task StockAsync(string kind)
    {
        var stockSnapshot=(await _api.GetMenuAsync()).Array().Where(x=>x.Bool("active")).ToList();
        var menu= stockSnapshot.Select(x=>new OperationChoice(x.Int("id"),x.Str("name")+" | مخزون "+x.Int("stock"))).ToList();
        using var f=new FieldsDialog(kind=="purchase"?"توريد صنف واحد":kind=="returns"?"مرتجع للمورد":"تسوية جرد صنف واحد");
        var item=f.Choose("الصنف",menu); var qty=f.Number(kind=="takes"?"العدد الفعلي":"الكمية",kind=="takes"?0:1,10000,1);
        ComboBox? supplier=null; TextBox? invoice=null; NumericUpDown? cost=null,paid=null;
        if(kind=="purchase"){ supplier=f.Choose("المورد",(await _api.ReadAsync("/api/stock/suppliers")).Array().Where(x=>x.Bool("active")).Select(x=>new OperationChoice(x.Int("id"),x.Str("name")))); invoice=f.TextField("رقم الفاتورة"); cost=f.Number("تكلفة الوحدة",.01m,10000,1,2); paid=f.Number("المبلغ المدفوع (صفر = آجل)",0,1000000,0,2); }
        if(kind=="returns") cost=f.Number("إجمالي مبلغ المرتجع",0,1000000,0,2);
        var note=f.TextField("ملاحظة",max:300); if(f.ShowDialog(this)!=DialogResult.OK)return;
        int id=Choice(item),q=(int)qty.Value;
        if(kind=="purchase"){ if(cost!.Value*q>1000000||paid!.Value>cost.Value*q)throw new InvalidOperationException("راجع إجمالي الشراء والمدفوع"); await _api.WriteAsync("/api/stock/purchases",new{supplierId=Choice(supplier!),invoiceNo=invoice!.Text,note=note.Text,paid=paid.Value,lines=new[]{new{menuItemId=id,qty=q,unitCost=cost.Value}}}); }
        else if(kind=="returns")await _api.WriteAsync("/api/stock/returns",new{menuItemId=id,qty=q,amount=cost!.Value,reason=note.Text});
        else if(Yes("تسجيل العدد الفعلي وتعديل المخزون؟"))await _api.WriteAsync("/api/stock/takes",new{note=note.Text,lines=new[]{new{menuItemId=id,countedQty=q,expectedQty=stockSnapshot.First(x=>x.Int("id")==id).Int("stock")}}});else return;
        await Saved();
    }
    private async Task CustomerAsync(bool edit)
    {
        var row=edit?Selected:default; int id=edit?Id():0; using var f=new FieldsDialog("بيانات العميل");
        var name=f.TextField("الاسم",row.Str("name"));var phone=f.TextField("الهاتف",row.Str("phone")); var credit=f.Number("حد الآجل (جنيه)",0,100000,row.Dec("creditLimit"),2); if(_role!="owner")credit.Enabled=false;
        if(f.ShowDialog(this)!=DialogResult.OK)return;var body=new{name=Required(name),phone=phone.Text,creditLimit=credit.Value};
        if(edit)await _api.EditAsync("/api/customers/"+id,body);else await _api.WriteAsync("/api/customers",body);await Saved();
    }
    private async Task CustomerMove(string kind)
    {
        int id=Id();using var f=new FieldsDialog("حركة حساب العميل");
        ComboBox? invoices=null; if(kind=="settle"){var data=await _api.ReadAsync("/api/customers/"+id);invoices=f.Choose("الفاتورة الآجلة",data.Prop("deferred").Array().Select(x=>new OperationChoice(x.Int("id"),x.Str("number")+" | متبقي "+x.Dec("remaining"))));}
        var amount=f.Number("المبلغ بالجنيه",.01m,100000,1,2); NumericUpDown? minutes=kind=="hours"?f.Number("عدد الدقائق",1,100000,60):null;var payment=f.Choose("طريقة التحصيل",new[]{new OperationChoice(1,"نقدي"),new OperationChoice(2,"محفظة (تأكيد يدوي)")});
        if(f.ShowDialog(this)!=DialogResult.OK||!Yes("هل استلمت المبلغ بالفعل؟"))return;
        await _api.WriteAsync($"/api/customers/{id}/moves",new{kind,requestId=Guid.NewGuid().ToString(),amount=amount.Value,minutes=minutes==null?(int?)null:(int)minutes.Value,invoiceId=invoices==null?(int?)null:Choice(invoices),method=Choice(payment)==1?"cash":"wallet"});await Saved();
    }
    private async Task BookingAsync()
    {
        var data=await _api.ReadAsync("/api/bookings");using var f=new FieldsDialog("حجز جديد أو قائمة انتظار");var name=f.TextField("اسم العميل");
        var options=new List<OperationChoice>{new(0,"انتظار بدون جهاز")}; options.AddRange(data.Prop("devices").Array().Select(x=>new OperationChoice(x.Int("id"),x.Str("name"))));var device=f.Choose("الجهاز",options);var date=f.Date("الموعد (للحجز)");var minutes=f.Number("المدة (للحجز)",5,600,60);
        if(f.ShowDialog(this)!=DialogResult.OK)return;int d=Choice(device);await _api.WriteAsync("/api/bookings",new{customer=Required(name),deviceId=d==0?(int?)null:d,startAt=d==0?(DateTimeOffset?)null:new DateTimeOffset(date.Value),minutes=d==0?(int?)null:(int)minutes.Value});await Saved();
    }
    private async Task DeviceAsync()
    {
        using var f = new FieldsDialog("إضافة جهاز لحساب الوقت فقط");
        var name=f.TextField("اسم الجهاز");var type=f.Choose("النوع",new[]{new OperationChoice(4,"PS4"),new OperationChoice(5,"PS5"),new OperationChoice(1,"PC")});var rate=f.Number("سعر الساعة",.01m,10000,30,2);var minutes=f.Number("المدة الافتراضية بالدقائق",1,600,60);
        if(f.ShowDialog(this)!=DialogResult.OK)return;await _api.WriteAsync("/api/devices",new{name=Required(name),type=Choice(type)==1?"pc":Choice(type)==5?"ps5":"ps4",hourlyRate=rate.Value,defaultMinutes=(int)minutes.Value,isVirtual=true});await Saved();
    }
    private async Task SeatBooking()
    {
        int id=Id(); var row=Selected; var assigned=row.Int("deviceId");
        var available=(await _api.GetDevicesAsync()).Array().Select(DeviceSnapshot.From).Where(d=>d.CanReach&&d.Session==null&&(assigned==0||d.Id==assigned)).ToList();
        using var f=new FieldsDialog("بدء جلسة من حجز أو انتظار"); var device=f.Choose("الجهاز",available.Select(d=>new OperationChoice(d.Id,d.Name)));
        var planned=(DateTimeOffset.TryParse(row.Str("startAt"),out var start)&&DateTimeOffset.TryParse(row.Str("endAt"),out var end)) ? (int)Math.Clamp((end-start).TotalMinutes,1,600):60;
        var minutes=f.Number("مدة الجلسة",1,600,planned); if(f.ShowDialog(this)!=DialogResult.OK)return;
        // The start endpoint validates the booking and overlaps again inside the transaction.
        await _api.WriteAsync($"/api/devices/{Choice(device)}/session",new{bookingId=id,minutes=(int)minutes.Value,mode="session",scope="session",clearBill=true});await Saved();
    }
    private async Task CancelBooking(){int id=Id();if(!Yes("إلغاء الحجز المحدد؟"))return;await _api.WriteAsync($"/api/bookings/{id}/cancel",new{});await Saved();}
    private async Task Decide(bool accept){int id=Id();if(!Yes(accept?"قبول الطلب وإضافته للحساب؟":"رفض الطلب؟"))return;await _api.DecideCafeOrderAsync(id,accept);await Saved();}
    private async Task PayrollAsync(string kind)
    {
        int id=Id();using var f=new FieldsDialog("حركة مرتب أو سلفة");var amount=f.Number("المبلغ",.01m,100000,1,2);var month=kind=="salary"?f.TextField("الشهر (yyyy-MM)",DateTime.Now.ToString("yyyy-MM")):null;var method=kind=="salary"?null:f.Choose("الطريقة",new[]{new OperationChoice(1,"نقدي"),new OperationChoice(2,"محفظة")});var note=f.TextField("ملاحظة");
        if(f.ShowDialog(this)!=DialogResult.OK||!Yes("تسجيل الحركة المالية؟"))return;await _api.WriteAsync($"/api/payroll/{id}",new{kind,amount=amount.Value,month=month?.Text,method=method==null?null:Choice(method)==1?"cash":"wallet",note=note.Text,requestId=Guid.NewGuid().ToString()});await Saved();
    }
    private async Task CountAsync()
    {
        using var f=new FieldsDialog("إضافة بند لجرد الوردية");
        var name=f.TextField("اسم البند");var kind=f.Choose("النوع",new[]{new OperationChoice(1,"دراعات"),new OperationChoice(2,"ثلاجة"),new OperationChoice(3,"أخرى")});var expected=f.Number("العدد المتوقع الثابت (للدراعات/أخرى)",0,100000,1);
        var products=(await _api.GetMenuAsync()).Array().Where(x=>x.Bool("active")).Select(x=>new OperationChoice(x.Int("id"),x.Str("name"))).ToList();products.Insert(0,new OperationChoice(0,"ليس صنفًا من الثلاجة"));var menu=f.Choose("صنف الثلاجة، فقط إذا اخترت النوع ثلاجة",products);
        if(f.ShowDialog(this)!=DialogResult.OK)return;int k=Choice(kind),m=Choice(menu);if(k==2&&m==0)throw new InvalidOperationException("اختار صنف الثلاجة");
        await _api.WriteAsync("/api/shifts/count-items",new{name=Required(name),kind=k==1?"controller":k==2?"fridge":"other",expected=(int)expected.Value,menuItemId=k==2?(int?)m:null,active=true});await Saved();
    }
    private async Task UserAsync()
    {
        using var f=new FieldsDialog("إضافة حساب كاشير بصلاحيات محدودة");var name=f.TextField("الاسم الكامل");var user=f.TextField("اسم الدخول");var password=f.TextField("كلمة المرور",max:120,secret:true);
        if(f.ShowDialog(this)!=DialogResult.OK)return;await _api.WriteAsync("/api/users",new{fullName=Required(name),username=Required(user),password=Required(password),role="cashier",permissions=new[]{"sessions","items","invoices"},active=true});await Saved();
    }
    private Task Details(string key)
    {
        Id();var lines=Selected.Prop(key).Array().Select(x=>string.Join(" | ",x.Str("name"),"العدد "+x.Str("qty",x.Str("countedQty")),"التكلفة "+x.Str("unitCost","—"),"الفرق "+x.Str("diff","—")));
        MessageBox.Show(this,string.Join(Environment.NewLine,lines),"تفاصيل",MessageBoxButtons.OK);return Task.CompletedTask;
    }
}
