using System.Drawing;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class LicenseRedeemDialog : Form
{
    private readonly TextBox _code = new();
    public string Code => _code.Text.Trim().ToUpperInvariant().Replace(" ", "");

    public LicenseRedeemDialog()
    {
        Text = "تفعيل الاشتراك";
        RightToLeft = RightToLeft.Yes;
        RightToLeftLayout = true;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        StartPosition = FormStartPosition.CenterParent;
        MaximizeBox = false;
        MinimizeBox = false;
        ClientSize = new Size(450, 190);
        Font = new Font("Segoe UI", 10f);

        Controls.Add(new Label { Text = "اكتب كود الاشتراك الذي استلمته من إدارة النظام", AutoSize = true, Location = new Point(24, 24) });
        _code.Location = new Point(24, 58); _code.Size = new Size(390, 30); _code.RightToLeft = RightToLeft.No; _code.CharacterCasing = CharacterCasing.Upper;
        Controls.Add(_code);
        var ok = new Button { Text = "تفعيل", DialogResult = DialogResult.OK, Location = new Point(24, 115), Size = new Size(175, 35) };
        var cancel = new Button { Text = "إلغاء", DialogResult = DialogResult.Cancel, Location = new Point(220, 115), Size = new Size(175, 35) };
        Controls.AddRange(new Control[] { ok, cancel });
        AcceptButton = ok; CancelButton = cancel;
    }
}
