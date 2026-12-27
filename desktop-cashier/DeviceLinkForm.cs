using System.Drawing;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows.Forms;
namespace CyberCafeCashier;

internal sealed class DeviceLinkForm:Form
{
    readonly CyberTimeApi _api;
    readonly DataGridView _devices=new(){Dock=DockStyle.Fill};
    readonly TextBox _ip=new(){Width=205,PlaceholderText="192.168.1.20",RightToLeft=RightToLeft.No},_token=new(){Width=260,UseSystemPasswordChar=true,PlaceholderText="اختياري — من lan.json",MaxLength=256};
    readonly NumericUpDown _port=Ui.Number(1024,65535,34288,width:100);
    readonly Label _title=Ui.Label("اختر جهازًا من القائمة",650,35),_endpoint=Ui.Label("السيرفر: —",650,30),_file=Ui.Label("لم يتم اختيار ملف",650,29),_result=Ui.Label("حدد الجهاز واحفظ عنوان الشبكة أولًا.",650,49);
    readonly Label[] _checks={Ui.Label("FTP  ·  لم يتم الاختبار",650,37),Ui.Label("البايلود HTTP  ·  لم يتم الاختبار",650,37),Ui.Label("التوكن  ·  لم يتم الاختبار",650,37),Ui.Label("نبضات الاتصال  ·  لم يتم الاختبار",650,37),Ui.Label("قفل تحكم اللعبة  ·  لم يتم الاختبار",650,42)};
    readonly TextBox _log=new(){Dock=DockStyle.Fill,Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,BackColor=Color.FromArgb(243,246,251),BorderStyle=BorderStyle.None,RightToLeft=RightToLeft.Yes};
    readonly Button _new=Ui.Button("إضافة جهاز",130,true),_scan=Ui.Button("بحث وربط تلقائي",160),_quick=Ui.Button("استكمال الربط",145,true),_refresh=Ui.Button("تحديث",90),_save=Ui.Button("حفظ بيانات الربط",160,true),_choose=Ui.Button("اختيار ELF",120),_upload=Ui.Button("رفع وفحص الملف",160,true),_pair=Ui.Button("تهيئة الربط",145,true),_test=Ui.Button("فحص شامل",145),_reset=Ui.Button("فك الربط",110);
    int _selectedId;bool _busy,_loading;JsonElement _selected;string? _payloadPath;
    public DeviceLinkForm(CyberTimeApi api,int selected)
    {
        _api=api;_selectedId=selected;Text="CyberTime | مركز ربط الأجهزة";WindowState=FormWindowState.Maximized;MinimumSize=new Size(900,650);StartPosition=FormStartPosition.CenterParent;RightToLeft=RightToLeft.Yes;RightToLeftLayout=false;Font=new Font("Segoe UI",10.5f);BackColor=Ui.Background;AutoScaleMode=AutoScaleMode.Dpi;
        var root=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=2,Padding=new Padding(12),RightToLeft=RightToLeft.No};
        root.RowStyles.Add(new RowStyle(SizeType.Absolute,68));root.RowStyles.Add(new RowStyle(SizeType.Percent,100));root.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        var top=new FlowLayoutPanel{Dock=DockStyle.Fill,FlowDirection=FlowDirection.RightToLeft,RightToLeft=RightToLeft.No,BackColor=Ui.Navy,Padding=new Padding(9),WrapContents=false};
        var heading=Ui.Label("مركز ربط الأجهزة",270,44);heading.Font=new Font(Font.FontFamily,17,FontStyle.Bold);heading.ForeColor=Color.White;var close=Ui.Button("رجوع للكاشير",134);close.Click+=(_,_)=>Close();top.Controls.AddRange(new Control[]{heading,_new,_scan,_refresh,close});
        var content=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,RowCount=1,RightToLeft=RightToLeft.No,Margin=new Padding(0,10,0,0)};
        content.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,64));content.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,36));content.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        Ui.Grid(_devices);_devices.AutoGenerateColumns=false;_devices.EnableHeadersVisualStyles=false;_devices.ColumnHeadersDefaultCellStyle.BackColor=Ui.Navy;_devices.ColumnHeadersDefaultCellStyle.ForeColor=Color.White;_devices.ColumnHeadersHeight=38;_devices.RowTemplate.Height=52;_devices.DefaultCellStyle.SelectionBackColor=Color.FromArgb(220,235,255);_devices.DefaultCellStyle.SelectionForeColor=Ui.Navy;
        _devices.Columns.Add("name","الجهاز");_devices.Columns.Add("state","حالة الربط");_devices.Columns.Add("ip","عنوان الشبكة");
        var list=new Panel{Dock=DockStyle.Fill,BackColor=Color.White,Padding=new Padding(8),Margin=new Padding(7,0,0,0)};list.Controls.Add(_devices);
        var detail=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=2,BackColor=Color.White,Padding=new Padding(12),Margin=new Padding(0,0,7,0),RightToLeft=RightToLeft.No};
        detail.RowStyles.Add(new RowStyle(SizeType.Percent,76));detail.RowStyles.Add(new RowStyle(SizeType.Percent,24));detail.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        var body=new FlowLayoutPanel{Dock=DockStyle.Fill,FlowDirection=FlowDirection.TopDown,WrapContents=false,AutoScroll=true,RightToLeft=RightToLeft.Yes,BackColor=Color.White};
        _title.Font=new Font(Font.FontFamily,17,FontStyle.Bold);_title.ForeColor=Ui.Navy;_endpoint.ForeColor=Ui.Muted;
        body.Controls.AddRange(new Control[]{_title,_endpoint,Section("بيانات الاتصال"),Ui.Row(Ui.Label("عنوان IP",90),_ip,Ui.Label("البورت",65),_port),Ui.Row(Ui.Label("Token",90),_token,_save),Section("ملف البايلود الخاص بك"),_file,Ui.Row(_choose,_upload),Section("إعداد الاتصال وفحص الحالة"),Ui.Row(_quick,_test),Ui.Row(_pair,_reset),_result});
        foreach(var c in _checks){c.BackColor=Color.FromArgb(240,244,250);c.Padding=new Padding(8,0,8,0);body.Controls.Add(c);}
        var logPanel=new Panel{Dock=DockStyle.Fill,Padding=new Padding(8),BackColor=Color.FromArgb(243,246,251)};var logLabel=Ui.Label("سجل الاختبار",200,26);logLabel.Dock=DockStyle.Top;logPanel.Controls.Add(_log);logPanel.Controls.Add(logLabel);
        detail.Controls.Add(body,0,0);detail.Controls.Add(logPanel,0,1);content.Controls.Add(detail,0,0);content.Controls.Add(list,1,0);root.Controls.Add(top,0,0);root.Controls.Add(content,0,1);Controls.Add(root);
        body.SizeChanged+=(_,_)=>{int w=Math.Max(400,body.ClientSize.Width-22);foreach(Control c in body.Controls)if(c is Label)c.Width=w;};
        _devices.SelectionChanged+=(_,_)=>{if(!_loading&&!_busy)SelectRow();};
        _new.Click+=async(_,_)=>await RunAsync(AddAsync);_scan.Click+=async(_,_)=>await RunAsync(DiscoverAsync);_quick.Click+=async(_,_)=>await RunAsync(AutoSetupAsync);_refresh.Click+=async(_,_)=>await RunAsync(LoadAsync);_save.Click+=async(_,_)=>await RunAsync(SaveAsync);_choose.Click+=(_,_)=>Choose();_upload.Click+=async(_,_)=>await RunAsync(UploadAsync);_pair.Click+=async(_,_)=>await RunAsync(PairAsync);_test.Click+=async(_,_)=>await RunAsync(DiagnoseAsync);_reset.Click+=async(_,_)=>await RunAsync(ResetAsync);
        _ip.TextChanged+=(_,_)=>Buttons();_port.ValueChanged+=(_,_)=>Buttons();_token.TextChanged+=(_,_)=>Buttons();
        Shown+=async(_,_)=>await RunAsync(LoadAsync);FormClosing+=(_,e)=>{if(_busy){e.Cancel=true;_result.Text="انتظر انتهاء العملية الحالية قبل الإغلاق";}};Buttons();
    }
    Label Section(string text){var l=Ui.Label(text,650,33);l.Font=new Font(Font.FontFamily,11.5f,FontStyle.Bold);l.ForeColor=Ui.Accent;return l;}
    void Note(string text){_log.AppendText(DateTime.Now.ToString("HH:mm:ss")+"  "+text+Environment.NewLine);}
    void Result(string text,bool? ok=null){_result.Text=text;_result.ForeColor=ok==true?Color.FromArgb(12,133,92):ok==false?Color.FromArgb(190,48,57):Ui.Navy;Note(text);}
    void Check(int i,string name,bool? ok,string? detail=null){var c=_checks[i];c.Text=name+"  ·  "+(ok==true?"ناجح":ok==false?"غير مؤكد":"لم يتم الاختبار")+(string.IsNullOrWhiteSpace(detail)?"":"  |  "+detail);c.ForeColor=ok==true?Color.FromArgb(12,133,92):ok==false?Color.FromArgb(190,48,57):Ui.Muted;c.BackColor=ok==true?Color.FromArgb(230,247,238):ok==false?Color.FromArgb(255,237,238):Color.FromArgb(240,244,250);if(ok!=null)Note(c.Text);}
    bool Saved => _selectedId>0&&!_selected.Bool("isVirtual")&&_ip.Text.Trim()==_selected.Str("ip")&&(int)_port.Value==_selected.Int("port")&&_token.Text.Length==0;
    bool Active => _selected.Prop("session").ValueKind==JsonValueKind.Object;
    void Buttons(){bool choice=_selectedId>0&&_selected.ValueKind==JsonValueKind.Object;_devices.Enabled=_new.Enabled=_scan.Enabled=_refresh.Enabled=!_busy;_save.Enabled=!_busy&&choice&&!Active;_choose.Enabled=!_busy&&choice;_upload.Enabled=!_busy&&Saved&&!Active&&!_selected.Bool("paired")&&_payloadPath!=null;_pair.Enabled=!_busy&&Saved&&!Active;_quick.Enabled=!_busy&&Saved&&!Active&&_selected.Str("type")=="ps4";_test.Enabled=!_busy&&Saved;_reset.Enabled=!_busy&&choice&&!Active&&!_selected.Bool("isVirtual");}
    async Task RunAsync(Func<Task> action){if(_busy)return;_busy=true;Buttons();UseWaitCursor=true;try{await action();}catch(Exception ex){Result(ex.Message,false);MessageBox.Show(this,ex.Message,"تعذر إتمام العملية",MessageBoxButtons.OK,MessageBoxIcon.Warning);}finally{UseWaitCursor=false;_busy=false;Buttons();}}
    async Task LoadAsync()
    {
        var data=await _api.GetDevicesAsync();if(data.ValueKind!=JsonValueKind.Array)throw new InvalidOperationException("رد الأجهزة غير صحيح");
        _loading=true;try{_devices.Rows.Clear();foreach(var d in data.Array().Where(x=>x.Str("type") is "ps4" or "ps5")){string state=d.Bool("isVirtual")?"يدوي":d.Bool("heartbeatFresh")&&d.Bool("paired")?"نبضة متاحة":d.Bool("paired")?"انتظار نبضة":"غير مربوط";int n=_devices.Rows.Add(d.Str("name"),state,d.Str("ip","—"));_devices.Rows[n].Tag=d;_devices.Rows[n].Cells[1].Style.ForeColor=state=="نبضة متاحة"?Color.SeaGreen:state=="غير مربوط"?Color.Firebrick:Ui.Muted;}var found=_devices.Rows.Cast<DataGridViewRow>().FirstOrDefault(x=>x.Tag is JsonElement j&&j.Int("id")==_selectedId);if(found!=null)_devices.CurrentCell=found.Cells[0];else if(_devices.Rows.Count>0)_devices.CurrentCell=_devices.Rows[0].Cells[0];}
        finally{_loading=false;}SelectRow();_endpoint.Text="السيرفر: "+_api.BaseAddress;
    }
    void SelectRow()
    {
        var old=_selectedId;_selected=_devices.CurrentRow?.Tag is JsonElement j?j:default;_selectedId=_selected.Int("id");
        _title.Text=_selectedId>0?_selected.Str("name")+"  |  "+_selected.Str("type").ToUpperInvariant():"اختر جهازًا من القائمة";
        _ip.Text=_selected.Str("ip");_port.Value=Math.Clamp(_selected.Int("port",34288),1024,65535);_token.Clear();
        if(old!=_selectedId){_payloadPath=null;_file.Text="لم يتم اختيار ملف";ResetChecks();}
        Buttons();
    }
    void ResetChecks(){Check(0,"FTP",null);Check(1,"البايلود HTTP",null);Check(2,"التوكن",null);Check(3,"نبضات الاتصال",null);Check(4,"قفل تحكم اللعبة",null);}
    async Task AddAsync(){using var f=new FieldsDialog("إضافة بلايستيشن إلى المحل");var name=f.TextField("اسم الجهاز");var type=f.Choose("النوع",new[]{new OperationChoice(4,"PS4"),new OperationChoice(5,"PS5")});var rate=f.Number("سعر الساعة",.01m,10000,25,2);if(f.ShowDialog(this)!=DialogResult.OK)return;if(string.IsNullOrWhiteSpace(name.Text))throw new InvalidOperationException("اكتب اسم الجهاز");var d=await _api.CreateDeviceAsync(new{name=name.Text.Trim(),type=((OperationChoice)type.SelectedItem!).Id==4?"ps4":"ps5",hourlyRate=rate.Value,defaultMinutes=60,isVirtual=false});_selectedId=d.Int("id");await LoadAsync();Result("تم إضافة الجهاز. اكتب عنوان الشبكة أو اختره من البحث.",true);}
    async Task DiscoverAsync()
    {
        if(_selectedId==0||_selected.Str("type")!="ps4"){Result("حدد PS4 من القائمة أو أضف جهازًا أولًا.");return;}
        if(Active||_selected.Bool("paired")){Result("اختر جهازًا غير مربوط ولا توجد عليه جلسة. استعمل الفحص للجهاز المربوط.");return;}
        Result("جاري البحث داخل شبكة السيرفر عن FTP 2121 أو خدمة CyberTime؛ قد يستغرق 15 ثانية...");
        var data=await _api.FirstLinkScanAsync();
        Note("نطاق البحث المحلي: "+data.Str("scanIp")+"/"+data.Int("prefix"));
        var found=data.Prop("found").Array().Where(d=>d.Str("platform")!="linux-test").ToList();
        if(found.Count==0){Result("لم يظهر جهاز محتمل. شغّل FTP على PS4، وصله بنفس الواي فاي (ليس شبكة ضيوف)، ثم ابحث مجددًا.");return;}
        using var f=new FieldsDialog("اختيار جهاز من الشبكة");
        var c=f.Choose("تأكد من IP الجِهاز الذي تملكه",found.Select((d,i)=>new OperationChoice(i+1,d.Str("ip")+"  |  "+(d.Bool("health")?"CyberTime يستجيب":"FTP — جهاز محتمل، غير مؤكد"))));
        if(f.ShowDialog(this)!=DialogResult.OK)return;
        var row=found[((OperationChoice)c.SelectedItem!).Id-1];
        if(MessageBox.Show(this,"هل "+row.Str("ip")+" هو جهاز PS4 الخاص بمحلك؟ سيتم حفظ العنوان واستكمال الربط، ورفع ملف CyberTime المحدد إن لم يكن شغّالًا. FTP وحده ليس إثباتًا أن الجهاز PS4.","تأكيد الجهاز",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes)return;
        _ip.Text=row.Str("ip");_port.Value=row.Int("port",34288);_token.Clear();
        await _api.SaveLinkAsync(_selectedId,_ip.Text,(int)_port.Value,null);
        await LoadAsync();ResetChecks();
        await AutoSetupCoreAsync(true);
    }
    bool LocatePayload()
    {
        if(_payloadPath!=null&&File.Exists(_payloadPath)) return true;
        // The project and Windows release are normally in the same directory tree.
        // Never select the host Linux test executable, freeze probe, or the PRX.
        for(DirectoryInfo? dir=new DirectoryInfo(AppContext.BaseDirectory);dir!=null;dir=dir.Parent)
        {
            foreach(var relative in new[]{"payload-source/build/ps4/playtime_guard.elf","release/payloads/playtime_guard.elf"})
            {
                var path=Path.Combine(dir.FullName,relative);
                if(!File.Exists(path))continue;
                var fi=new FileInfo(path);
                if(fi.Length<64||fi.Length>8*1024*1024)continue;
                _payloadPath=fi.FullName;_file.Text=fi.Name+"  |  "+fi.Length.ToString("N0")+" بايت";Note("تم العثور على ملف PS4 المحلي: "+fi.FullName);return true;
            }
        }
        Choose();
        return _payloadPath!=null&&File.Exists(_payloadPath);
    }
    Task AutoSetupAsync()=>AutoSetupCoreAsync(false);
    async Task AutoSetupCoreAsync(bool confirmedTarget)
    {
        if(!Saved||Active||_selected.Str("type")!="ps4")return;
        if(_selected.Bool("paired")){await DiagnoseAsync();return;}
        var r=await _api.DiagnoseLinkAsync(_selectedId);
        if(r.Bool("health")){await PairAsync();return;}
        if(!r.Bool("ftp")){Result("FTP غير متاح؛ فعّله على PS4 وأعد الفحص. لم يتم إرسال أي ملف.",false);return;}
        if(!LocatePayload()){Result("ملف PS4 ELF غير موجود. قم ببنائه باستخدام BUILD-PS4-WINDOWS.bat داخل payload-source ثم اضغط استكمال الربط.",false);return;}
        if(!confirmedTarget&&MessageBox.Show(this,"رفع ملف "+Path.GetFileName(_payloadPath)+" إلى جهازك "+_ip.Text+"؟","تأكيد الجهاز والملف",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes)return;
        if(!await TransferAsync())return;
        Result("تم رفع الملف والتحقق منه. شغّل ELF بالـ loader المتوافق؛ السيرفر ينتظر ظهور خدمة CyberTime.",true);
        MessageBox.Show(this,"تم الرفع والتحقق من SHA-256. على PS4 شغّل ملف CyberTime بالـ ELF loader المتوافق مع جهازك. النقل عبر FTP لا ينفّذ الملف. بعد ذلك اضغط موافق هنا لانتظار الربط الآلي.","تم النقل — التشغيل الأول",MessageBoxButtons.OK,MessageBoxIcon.Information);
        for(int n=0;n<6;n++)
        {
            var health=await _api.CheckLinkHealthAsync(_selectedId);
            if(health.Bool("health")){await PairAsync();return;}
            await Task.Delay(2000);
        }
        Result("الملف مرفوع ومتحقق منه، لكن البايلود لم يستجب بعد. بعد تشغيله اضغط استكمال الربط؛ لا حاجة لإعادة الرفع إن كان مستجيبًا.",false);
    }
    async Task SaveAsync()
    {
        if(_selected.Bool("isVirtual")&&MessageBox.Show(this,"تحويل الجهاز اليدوي إلى جهاز حقيقي؟ لن يبدأ جلسات حتى يستقبل نبضات اتصال.", "تأكيد",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes)return;
        if(!IPAddress.TryParse(_ip.Text.Trim(),out _))throw new InvalidOperationException("اكتب عنوان IPv4 صحيحًا");
        await _api.SaveLinkAsync(_selectedId,_ip.Text.Trim(),(int)_port.Value,string.IsNullOrWhiteSpace(_token.Text)?null:_token.Text.Trim());await LoadAsync();ResetChecks();Result("تم حفظ البيانات. يمكنك اختبار FTP أو رفع الملف.",true);
    }
    void Choose(){using var picker=new OpenFileDialog{Filter="ELF payload (*.elf)|*.elf",CheckFileExists=true,Multiselect=false};if(picker.ShowDialog(this)!=DialogResult.OK)return;var fi=new FileInfo(picker.FileName);if(fi.Length<64||fi.Length>8*1024*1024){Result("حجم الملف غير مناسب (الحد 8 ميجا).",false);return;}_payloadPath=fi.FullName;_file.Text=fi.Name+"  |  "+fi.Length.ToString("N0")+" بايت";Buttons();}
    async Task UploadAsync()
    {
        if(!Saved||_payloadPath==null)return;
        if(MessageBox.Show(this,"رفع ملفك إلى "+_ip.Text+" واستبدال ملف CyberTime في المسار المحدد؟ الرفع لا يعني التشغيل.", "تأكيد رفع ملف تملكه",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes)return;
        if(await TransferAsync())await DiagnoseAsync();
    }
    async Task<bool> TransferAsync()
    {
        if(!Saved||_payloadPath==null)return false;
        var fi=new FileInfo(_payloadPath);if(fi.Length<64||fi.Length>8*1024*1024)throw new InvalidOperationException("حجم الملف غير صالح");
        var bytes=await File.ReadAllBytesAsync(_payloadPath);
        if(bytes.Length<64||bytes.Length>8*1024*1024||bytes[0]!=127||bytes[1]!=69||bytes[2]!=76||bytes[3]!=70)throw new InvalidOperationException("الملف ليس ELF صالحًا");
        Result("جاري الرفع ثم قراءة الملف للتحقق من التطابق...");
        var r=await _api.UploadLinkPayloadAsync(_selectedId,bytes);bool uploaded=r.Bool("uploaded");
        bool verified=r.Bool("verified")&&r.Str("sha256").Equals(Convert.ToHexString(SHA256.HashData(bytes)),StringComparison.OrdinalIgnoreCase);
        if(verified)Result(uploaded?"تم رفع الملف وتأكيد SHA-256. الرفع لا يعني تشغيل البايلود.":"الملف موجود بالفعل ومطابق لـ SHA-256؛ لم تتم إعادة الكتابة.",true);
        else Result((uploaded?"تم النقل بدون تأكيد التطابق. ":"لم يتأكد الرفع. ")+r.Str("error"),false);
        Note("المسار: "+r.Str("remote")+" | "+r.Str("sha256"));
        return verified;
    }
    async Task DiagnoseAsync()
    {
        if(!Saved)return;var r=await _api.DiagnoseLinkAsync(_selectedId);
        Check(0,"FTP 2121",r.Bool("ftp"),r.Bool("ftp")?"خدمة النقل متاحة":r.Str("ftpError"));
        Check(1,"البايلود HTTP",r.Bool("health"),r.Bool("health")?r.Str("version"):r.Str("healthError"));
        Check(2,"التوكن",r.Bool("authorized"),r.Bool("authorized")?"تم تأكيد الرد المحمي":r.Str("statusError"));
        Check(3,"نبضة اتصال",r.Bool("heartbeat"),r.Bool("heartbeat")?J.Time(r.Str("lastHeartbeatAt")):"لم تصل نبضة حديثة للسيرفر");
        var input=r.Prop("input");string control=input.Str("state","unknown");
        string controlDetail=control switch { "locked"=>"الجهاز أبلغ بقفل إدخال اللعبة", "unlocked"=>"الجهاز أبلغ بالسماح بالتحكم", "lab-locked"=>"محاكاة: إدخال محجوب، ليس PS4", "lab-unlocked"=>"محاكاة: إدخال متاح، ليس PS4", "unarmed"=>"بلجن الاختبار غير مفعّل", _=>"لا يوجد تأكيد حديث من بلجن اللعبة" };
        Check(4,"قفل تحكم اللعبة",control is "locked" or "unlocked",controlDetail);
        Result(r.Bool("connected")?"اتصال التايمر متحقق؛ راجع فحص القفل بشكل مستقل.": "الاتصال غير مكتمل — راجع نتيجة الاختبارات.",r.Bool("connected"));
    }
    async Task PairAsync()
    {
        var r=await _api.PairLinkAsync(_selectedId);Result("تم قبول إعداد الربط — ننتظر وصول نبضة حقيقية.");Note("عنوان استقبال النبضات: "+r.Str("agentUrl"));await LoadAsync();
        for(int n=0;n<8;n++){await Task.Delay(2500);var data=await _api.GetDeviceAsync(_selectedId);if(data.Prop("device").Bool("heartbeatFresh"))break;}
        await LoadAsync();await DiagnoseAsync();
    }
    async Task ResetAsync(){if(MessageBox.Show(this,"فك بيانات الربط والتوكن من السيرفر؟ لا يحذف الملف من الجهاز ولا يوقف البايلود.", "فك الربط",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes)return;await _api.ResetLinkAsync(_selectedId);await LoadAsync();ResetChecks();Result("تم فك الربط من السيرفر.",true);}
}
