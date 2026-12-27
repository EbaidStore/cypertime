using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
namespace CyberCafeCashier;

internal static class Surface
{
    public static GraphicsPath Rounded(RectangleF r,float radius)
    {
        float d=Math.Min(Math.Min(r.Width,r.Height),radius*2);var p=new GraphicsPath();
        if(d<=0){p.AddRectangle(r);return p;}
        p.AddArc(r.Left,r.Top,d,d,180,90);p.AddArc(r.Right-d,r.Top,d,d,270,90);p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);p.AddArc(r.Left,r.Bottom-d,d,d,90,90);p.CloseFigure();return p;
    }
    public static void Fill(Graphics g,RectangleF r,float radius,Color col){using var p=Rounded(r,radius);using var b=new SolidBrush(col);g.FillPath(b,p);}
    public static void Stroke(Graphics g,RectangleF r,float radius,Color col,float width=1){using var p=Rounded(r,radius);using var pen=new Pen(col,width);g.DrawPath(pen,p);}
    public static Color Blend(Color a,Color b,float amount)=>Color.FromArgb((int)(a.R+(b.R-a.R)*amount),(int)(a.G+(b.G-a.G)*amount),(int)(a.B+(b.B-a.B)*amount));
}
internal sealed class ModernButton : Button
{
    private bool _hover;
    public ModernButton(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);FlatStyle=FlatStyle.Flat;FlatAppearance.BorderSize=0;UseVisualStyleBackColor=false;MouseEnter+=(_,_)=>{_hover=true;Invalidate();};MouseLeave+=(_,_)=>{_hover=false;Invalidate();};EnabledChanged+=(_,_)=>Invalidate();GotFocus+=(_,_)=>Invalidate();LostFocus+=(_,_)=>Invalidate();}
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;g.Clear(Parent?.BackColor??Ui.Background);
        var bounds=new RectangleF(1,1,Width-3,Height-3);
        var fill=Enabled?(_hover?Surface.Blend(BackColor,Ui.Ink,.09f):BackColor):Color.FromArgb(235,239,244);
        var ink=Enabled?ForeColor:Color.FromArgb(135,148,165);
        Surface.Fill(g,bounds,8,fill);Surface.Stroke(g,bounds,8,Focused?Ui.Accent:Enabled&&BackColor==Color.White?Ui.Border:fill,Focused?2:1);
        TextRenderer.DrawText(g,Text,Font,Rectangle.Inflate(ClientRectangle,-6,-3),ink,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.RightToLeft|TextFormatFlags.NoPadding);
    }
}
internal sealed class StationCard : Button
{
    private DeviceSnapshot? _d;private string _paintKey="";private bool _selected,_fresh,_hover;
    private static readonly Font NameFont=new("Segoe UI",12,FontStyle.Bold), MetaFont=new("Segoe UI",9.25f), StatusFont=new("Segoe UI",9.25f,FontStyle.Bold), TimerFont=new("Consolas",22,FontStyle.Bold);
    public StationCard(){Width=196;Height=154;Margin=new Padding(6);BackColor=Ui.Background;Cursor=Cursors.Hand;FlatStyle=FlatStyle.Flat;FlatAppearance.BorderSize=0;SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);MouseEnter+=(_,_)=>{_hover=true;Invalidate();};MouseLeave+=(_,_)=>{_hover=false;Invalidate();};GotFocus+=(_,_)=>Invalidate();LostFocus+=(_,_)=>Invalidate();}
    public void SetDevice(DeviceSnapshot d,bool selected,bool fresh)
    {
        _d=d;_selected=selected;_fresh=fresh;
        string key=$"{d.Name}|{d.Type}|{d.State(fresh)}|{d.Rate}|{d.CanReach}|{d.IsVirtual}|{d.Ip}|{d.Session?.DisplayClock(fresh)}|{d.Session?.Total(fresh)}|{selected}|{fresh}";
        if(_paintKey==key)return;_paintKey=key;AccessibleName=d.Name+" "+d.State(fresh);Invalidate();
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;g.Clear(Parent?.BackColor??Ui.Background);if(_d is not { } d)return;
        string state=d.State(_fresh);var s=d.Session;
        Color accent=!_fresh?Ui.Muted:!d.CanReach?Color.FromArgb(220,75,79):state switch{"متاح"=>Color.FromArgb(15,159,115),"شغال"=>Ui.Accent,"متوقف مؤقتًا"=>Color.FromArgb(222,150,29),"انتهى الوقت"=>Color.FromArgb(220,75,79),_=>Ui.Muted};
        Surface.Fill(g,new RectangleF(2,4,Width-4,Height-5),12,Color.FromArgb(221,228,237));
        var card=new RectangleF(1,1,Width-3,Height-5);
        Surface.Fill(g,card,12,_selected?Color.FromArgb(240,246,255):_hover?Color.FromArgb(249,251,255):Color.White);
        Surface.Stroke(g,card,12,_selected||Focused?Ui.Accent:Ui.Border,_selected?2:1);
        // Colored connection chip, never dependent on color alone.
        var chip= new RectangleF(10,12,Math.Min(105,Width-80),25);
        Surface.Fill(g,chip,12,Surface.Blend(Color.White,accent,.12f));
        Draw(g,state,StatusFont,new Rectangle((int)chip.X+13,(int)chip.Y,(int)chip.Width-15,25),accent,TextFormatFlags.HorizontalCenter);
        using(var dot=new SolidBrush(accent))g.FillEllipse(dot,16,20,8,8);
        string connection=d.IsVirtual?"يدوي":!_fresh?"غير مؤكد":d.CanReach?"مربوط":"غير مربوط";
        Draw(g,connection,MetaFont,new Rectangle(Width-70,9,56,25),Ui.Muted,TextFormatFlags.Right);
        Draw(g,d.Name,NameFont,new Rectangle(12,42,Width-24,27),Ui.Ink,TextFormatFlags.Right);
        Draw(g,d.Type,MetaFont,new Rectangle(12,69,Width-24,21),Ui.Muted,TextFormatFlags.Right);
        string center=s==null?(d.CanReach?"جاهز للبدء":"ربط الجهاز"):s.DisplayClock(_fresh);
        Draw(g,center,s==null?StatusFont:TimerFont,new Rectangle(10,91,Width-20,34),s==null?accent:Ui.Ink,TextFormatFlags.HorizontalCenter);
        Draw(g,s==null?J.Money(d.Rate)+"/ ساعة":J.Money(s.Total(_fresh)),StatusFont,new Rectangle(12,126,Width-24,22),accent,TextFormatFlags.Right);
    }
    static void Draw(Graphics g,string text,Font font,Rectangle rect,Color color,TextFormatFlags align)
    =>TextRenderer.DrawText(g,text,font,rect,color,align|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding);
}
