using System.Drawing;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class JsonResultsDialog : Form
{
    public JsonResultsDialog(string title, string content)
    {
        Text = title; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true;
        StartPosition = FormStartPosition.CenterParent; ClientSize = new Size(900, 600);
        MinimumSize = new Size(600, 400); Font = new Font("Segoe UI", 10f); BackColor = Color.FromArgb(245, 246, 250);
        var box = new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Both, Dock = DockStyle.Fill, Text = content, Font = new Font("Consolas", 10f), RightToLeft = RightToLeft.No, BackColor = Color.White };
        var close = new Button { Text = "إغلاق", Dock = DockStyle.Bottom, Height = 38, DialogResult = DialogResult.OK, FlatStyle = FlatStyle.Flat };
        close.FlatAppearance.BorderSize = 0; Controls.Add(box); Controls.Add(close); AcceptButton = close;
    }
}
