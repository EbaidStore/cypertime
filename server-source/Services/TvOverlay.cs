using System.Buffers.Binary;
using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using SkiaSharp;
using SkiaSharp.HarfBuzz;

namespace CyberCafe.Api.Services;

/// <summary>
/// The panel the PlayStation shows over the game while there is no paid time:
/// the bill when time runs out ("انتهى الوقت"), "paused", or "no time - go to the cashier".
/// Rendered here (Arabic shaping needs a real text engine) and fetched by the payload as a
/// small run-length encoded BGRA image (CTO1) that the game-side plugin draws on screen.
/// </summary>
public static class TvOverlay
{
    public sealed record Row(string Label, string Value);

    public sealed record Panel(string Key, string Title, string? Subtitle, IReadOnlyList<Row> Time,
        IReadOnlyList<Row> Items, string? TotalLabel, string? TotalValue, string Footer);

    /// <summary>How long the paid bill stays on the TV after the cashier closes the session.</summary>
    public const long PaidBillSeconds = 120;

    // ---------------- what to show ----------------

    /// <summary>Returns null when the device has paid time running (nothing to show).</summary>
    public static async Task<Panel?> ForDevice(AppDb db, Device d, long now)
    {
        var open = await db.Sessions.IgnoreQueryFilters().Include(s => s.Items)
            .Where(s => s.DeviceId == d.Id && (s.State == "running" || s.State == "paused" || s.State == "ended"))
            .OrderByDescending(s => s.Id).FirstOrDefaultAsync();
        if (open != null)
        {
            if (open.State == "running" && SessionCalc.Remaining(open, now) > 0) return null;
            if (open.State == "paused")
                return new Panel($"paused:{open.Id}", "الوقت متوقف مؤقتًا", d.Name, [], [], null, null,
                    "لاستكمال اللعب، توجّه إلى الكاشير");
            return Bill($"due:{open.Id}:{open.Items.Count}:{SessionCalc.ItemsTotal(open)}", "انتهى الوقت", d.Name,
                SessionCalc.BillableSeconds(open, now), SessionCalc.TimeCharge(open, now),
                open.Items.Select(i => (i.Name, i.Qty, i.UnitPrice * i.Qty)), "المطلوب دفعه",
                "لزيادة الوقت أو دفع الحساب، توجّه إلى الكاشير");
        }

        var paid = await db.Invoices.IgnoreQueryFilters().Include(i => i.Lines)
            .Where(i => i.DeviceId == d.Id && i.IssuedAt >= now - PaidBillSeconds)
            .OrderByDescending(i => i.Id).FirstOrDefaultAsync();
        if (paid != null)
            return Bill($"paid:{paid.Id}", "الفاتورة", d.Name, paid.Seconds, paid.TimeAmount,
                paid.Lines.Skip(1).Select(l => (l.Description, l.Qty, l.Total)), "الإجمالي",
                "شكرًا لزيارتك! لفتح وقت جديد توجّه إلى الكاشير");

        return new Panel("idle", "لا يوجد وقت", d.Name, [], [], null, null, "لفتح الوقت توجّه إلى الكاشير");
    }

    static Panel Bill(string key, string title, string device, long seconds, int timeAmount,
        IEnumerable<(string Name, int Qty, int Total)> items, string totalLabel, string footer)
    {
        var list = items.ToList();
        var rows = list.Take(8).Select(i => new Row(i.Qty > 1 ? $"{i.Name} ×{i.Qty}" : i.Name, Egp(i.Total))).ToList();
        if (list.Count > 8) rows.Add(new Row($"+ {list.Count - 8} أصناف أخرى", Egp(list.Skip(8).Sum(i => i.Total))));
        var total = timeAmount + list.Sum(i => i.Total);
        return new Panel(key, title, device,
            [new Row("وقت اللعب", Duration(seconds)), new Row("حساب الوقت", Egp(timeAmount))],
            rows, totalLabel, Egp(total), footer);
    }

    /// <summary>A small number that changes whenever the picture would change; sent with every heartbeat.</summary>
    public static int Revision(Panel? p) => p == null ? 0 : (int)(Fnv(p.Key + "|" + p.Title + "|" + p.Subtitle + "|" + p.TotalValue + "|" + string.Join("|",p.Time.Concat(p.Items).Select(r=>r.Label+":"+r.Value))) & 0x7fffffff) | 1;

    static uint Fnv(string s)
    {
        uint h = 2166136261;
        foreach (var ch in s) { h ^= ch; h *= 16777619; }
        return h;
    }

    public static string Egp(int piastres) =>
        (piastres % 100 == 0 ? (piastres / 100).ToString() : (piastres / 100m).ToString("0.00")) + " ج.م";

    public static string Duration(long seconds)
    {
        var m = Math.Max(0, seconds) / 60;
        return $"{m / 60}:{m % 60:00}";
    }

    // ---------------- drawing ----------------

    const int W = 600;
    static readonly SKColor Bg = new(12, 20, 44), Line = new(56, 84, 140), Red = new(228, 46, 58),
        Text = new(240, 244, 252), Dim = new(176, 192, 220), Blue = new(96, 162, 255);

    static readonly Lazy<(SKTypeface Bold, SKTypeface Regular)> Fonts = new(() =>
    {
        var dir = Path.Combine(AppContext.BaseDirectory, "fonts");
        var bold = SKTypeface.FromFile(Path.Combine(dir, "Almarai-Bold.ttf")) ?? SKTypeface.Default;
        var regular = SKTypeface.FromFile(Path.Combine(dir, "Almarai-Regular.ttf")) ?? bold;
        return (bold, regular);
    });

    public static SKBitmap Draw(Panel p)
    {
        var (bold, regular) = Fonts.Value;
        int height = 96 + (p.Subtitle != null ? 30 : 0);
        if (p.Time.Count > 0) height += 34 + p.Time.Count * 42;
        if (p.Items.Count > 0) height += 34 + p.Items.Count * 42;
        if (p.TotalValue != null) height += 86;
        height += 70;
        if (p.Time.Count == 0 && p.Items.Count == 0 && p.TotalValue == null) height -= 14;

        // Drawn at 1.4x so it reads like a full-size panel on a 1080p TV (design width 1920).
        const float S = 1.4f;
        var bmp = new SKBitmap(new SKImageInfo((int)(W * S), (int)(height * S), SKColorType.Bgra8888, SKAlphaType.Premul));
        using var c = new SKCanvas(bmp);
        c.Clear(SKColors.Transparent);
        c.Scale(S);
        var outer = new SKRoundRect(new SKRect(0, 0, W, height), 16);
        using (var fill = new SKPaint { Color = Bg, IsAntialias = true })
            c.DrawRoundRect(outer, fill);
        using (var top = new SKPaint { Color = Blue, IsAntialias = true })
        {
            c.Save();
            c.ClipRoundRect(outer, antialias: true);
            c.DrawRect(0, 0, W, 6, top);
            c.Restore();
        }
        using (var border = new SKPaint { Color = Blue, IsAntialias = true, IsStroke = true, StrokeWidth = 2.5f })
            c.DrawRoundRect(new SKRoundRect(new SKRect(1.5f, 1.5f, W - 1.5f, height - 1.5f), 15), border);

        float y = 66;
        TextAt(c, p.Title, W / 2f, y, bold, 38, Text, Align.Center);
        if (p.Subtitle != null) { y += 32; TextAt(c, p.Subtitle, W / 2f, y, regular, 20, Dim, Align.Center); }
        y += 24;
        bool body = p.Time.Count > 0 || p.Items.Count > 0 || p.TotalValue != null;
        if (body) Divider(c, y);

        void Section(string name, IReadOnlyList<Row> rows)
        {
            if (rows.Count == 0) return;
            y += 30;
            TextAt(c, name, W - 30, y, bold, 18, Blue, Align.Right);
            for (int i = 0; i < rows.Count; i++)
            {
                var r = rows[i];
                y += 42;
                TextAt(c, r.Label, W - 30, y, regular, 22, Text, Align.Right);
                TextAt(c, r.Value, 30, y, bold, 22, Text, Align.Left);
                if (i == rows.Count - 1) continue;
                using var thin = new SKPaint { Color = new SKColor(40, 40, 46), StrokeWidth = 1 };
                c.DrawLine(30, y + 14, W - 30, y + 14, thin);
            }
            y += 4;
        }
        Section("الوقت", p.Time);
        if (p.Time.Count > 0 && p.Items.Count > 0) { Divider(c, y + 6); }
        Section("الطلبات", p.Items);

        if (p.TotalValue != null)
        {
            y += 22;
            var box = new SKRect(24, y, W - 24, y + 58);
            using (var b = new SKPaint { Color = new SKColor(34, 16, 18), IsAntialias = true }) c.DrawRoundRect(box, 12, 12, b);
            using (var s = new SKPaint { Color = Red, IsAntialias = true, IsStroke = true, StrokeWidth = 3 }) c.DrawRoundRect(box, 12, 12, s);
            TextAt(c, p.TotalLabel ?? "", W - 44, y + 38, bold, 24, Text, Align.Right);
            TextAt(c, p.TotalValue, 44, y + 39, bold, 28, Red, Align.Left);
            y += 64;
        }

        y += 14;
        Divider(c, y);
        TextAt(c, p.Footer, W / 2f, y + 36, regular, 19, Text, Align.Center);
        TextAt(c, "CyberTime", 22, height - 12, regular, 12, new SKColor(90, 90, 100), Align.Left);
        return bmp;
    }

    static void Divider(SKCanvas c, float y)
    {
        using var p = new SKPaint { Color = Line, StrokeWidth = 1.5f };
        c.DrawLine(24, y, W - 24, y, p);
    }

    enum Align { Left, Right, Center }

    static readonly Regex LtrRun = new(@"[0-9A-Za-z][0-9A-Za-z .,:%+\-/]*[0-9A-Za-z]|[0-9A-Za-z]", RegexOptions.Compiled);

    /// <summary>Right-to-left line with embedded numbers/latin kept left-to-right (minimal bidi).</summary>
    static void TextAt(SKCanvas c, string text, float x, float y, SKTypeface tf, float size, SKColor color, Align align)
    {
        using var paint = new SKPaint { Typeface = tf, TextSize = size, IsAntialias = true, Color = color, SubpixelText = true };
        using var shaper = new SKShaper(tf);
        var runs = new List<string>();
        int at = 0;
        foreach (Match m in LtrRun.Matches(text))
        {
            if (m.Index > at) runs.Add(text[at..m.Index]);
            runs.Add(m.Value);
            at = m.Index + m.Length;
        }
        if (at < text.Length) runs.Add(text[at..]);
        bool rtl = Regex.IsMatch(text, @"[\u0600-\u06FF]");
        if (rtl) runs.Reverse();
        var widths = runs.Select(r => shaper.Shape(r, paint).Width).ToList();
        var total = widths.Sum();
        float left = align switch { Align.Left => x, Align.Right => x - total, _ => x - total / 2 };
        for (int i = 0; i < runs.Count; i++)
        {
            c.DrawShapedText(shaper, runs[i], left, y, paint);
            left += widths[i];
        }
    }

    // ---------------- wire format ----------------

    /// <summary>
    /// CTO1: "CTO1", u16 width, u16 height, u16 design width (1920), u16 reserved, then runs of
    /// (u16 count, u32 BGRA). Alpha is 0 (skip) or 255 (draw): the panel is opaque so the plugin
    /// never has to read the game's frame buffer back.
    /// </summary>
    public static byte[] Encode(SKBitmap bmp)
    {
        using var ms = new MemoryStream();
        Span<byte> head = stackalloc byte[12];
        "CTO1"u8.CopyTo(head);
        BinaryPrimitives.WriteUInt16LittleEndian(head[4..], (ushort)bmp.Width);
        BinaryPrimitives.WriteUInt16LittleEndian(head[6..], (ushort)bmp.Height);
        BinaryPrimitives.WriteUInt16LittleEndian(head[8..], 1920);
        ms.Write(head);
        uint run = 0; ushort count = 0;
        Span<byte> rec = stackalloc byte[6];
        void Flush(MemoryStream s, Span<byte> r)
        {
            if (count == 0) return;
            BinaryPrimitives.WriteUInt16LittleEndian(r, count);
            BinaryPrimitives.WriteUInt32LittleEndian(r[2..], run);
            s.Write(r);
            count = 0;
        }
        for (int y = 0; y < bmp.Height; y++)
        for (int x = 0; x < bmp.Width; x++)
        {
            var px = bmp.GetPixel(x, y);
            uint v = px.Alpha < 128 ? 0u : (uint)(px.Blue | px.Green << 8 | px.Red << 16 | 0xFF << 24);
            if (count > 0 && (v != run || count == ushort.MaxValue)) Flush(ms, rec);
            run = v; count++;
        }
        Flush(ms, rec);
        return ms.ToArray();
    }

    public static byte[] Png(SKBitmap bmp)
    {
        using var img = SKImage.FromBitmap(bmp);
        using var data = img.Encode(SKEncodedImageFormat.Png, 90);
        return data.ToArray();
    }
}
