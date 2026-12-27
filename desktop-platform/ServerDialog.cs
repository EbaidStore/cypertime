using System;
using System.Drawing;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class ServerDialog : Form
{
    private readonly TextBox _box = new();
    private readonly Label _error = new();

    public string Server { get; private set; } = string.Empty;

    public ServerDialog(string? current)
    {
        Text = "عنوان السيرفر";
        RightToLeft = RightToLeft.Yes;
        RightToLeftLayout = true;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        StartPosition = FormStartPosition.CenterScreen;
        MaximizeBox = false;
        MinimizeBox = false;
        ClientSize = new Size(460, 210);
        Font = new Font("Segoe UI", 10f);
        BackColor = Color.FromArgb(245, 246, 250);

        var title = new Label
        {
            Text = "اكتب عنوان السيرفر",
            Font = new Font("Segoe UI", 13f, FontStyle.Bold),
            AutoSize = true,
            Location = new Point(20, 18)
        };

        var hint = new Label
        {
            Text = "مثال: 192.168.1.9:5080 أو https://your-server.onrender.com",
            AutoSize = false,
            Size = new Size(420, 22),
            Location = new Point(20, 50),
            ForeColor = Color.FromArgb(100, 116, 139)
        };

        _box.Text = current ?? string.Empty;
        _box.Location = new Point(20, 78);
        _box.Size = new Size(420, 28);
        _box.TextAlign = HorizontalAlignment.Left;
        _box.RightToLeft = RightToLeft.No;

        _error.AutoSize = false;
        _error.Size = new Size(420, 22);
        _error.Location = new Point(20, 112);
        _error.ForeColor = Color.FromArgb(185, 28, 28);

        var ok = new Button
        {
            Text = "تمام",
            Size = new Size(120, 34),
            Location = new Point(20, 150),
            BackColor = Color.FromArgb(79, 70, 229),
            ForeColor = Color.White,
            FlatStyle = FlatStyle.Flat
        };
        ok.FlatAppearance.BorderSize = 0;
        ok.Click += (_, _) => Accept();

        var cancel = new Button
        {
            Text = "إلغاء",
            Size = new Size(120, 34),
            Location = new Point(150, 150),
            FlatStyle = FlatStyle.Flat
        };
        cancel.Click += (_, _) =>
        {
            DialogResult = DialogResult.Cancel;
            Close();
        };

        Controls.AddRange(new Control[] { title, hint, _box, _error, ok, cancel });
        AcceptButton = ok;
        CancelButton = cancel;
    }

    private void Accept()
    {
        if (!AppSettings.TryNormalise(_box.Text, out var normalised, out var error))
        {
            _error.Text = error;
            return;
        }
        Server = normalised;
        DialogResult = DialogResult.OK;
        Close();
    }
}
