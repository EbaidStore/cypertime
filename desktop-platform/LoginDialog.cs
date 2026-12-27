using System.Drawing;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal sealed class LoginDialog : Form
{
    private readonly TextBox _username = new();
    private readonly TextBox _password = new();
    private readonly Label _error = new();
    public string Username => _username.Text.Trim();
    public string Password => _password.Text;

    public LoginDialog()
    {
        Text = "تسجيل الدخول";
        RightToLeft = RightToLeft.Yes;
        RightToLeftLayout = true;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        StartPosition = FormStartPosition.CenterParent;
        MaximizeBox = false;
        MinimizeBox = false;
        ClientSize = new Size(420, 285);
        Font = new Font("Segoe UI", 10f);
        BackColor = Color.FromArgb(245, 246, 250);

        var title = new Label { Text = "تسجيل الدخول إلى CyberTime", AutoSize = true, Font = new Font("Segoe UI", 14f, FontStyle.Bold), Location = new Point(22, 18) };
        var userLabel = new Label { Text = "اسم المستخدم", AutoSize = true, Location = new Point(22, 68) };
        _username.Location = new Point(22, 91); _username.Size = new Size(376, 28); _username.RightToLeft = RightToLeft.No;
        var passLabel = new Label { Text = "كلمة السر", AutoSize = true, Location = new Point(22, 130) };
        _password.Location = new Point(22, 153); _password.Size = new Size(376, 28); _password.UseSystemPasswordChar = true; _password.RightToLeft = RightToLeft.No;
        _error.Location = new Point(22, 190); _error.Size = new Size(376, 36); _error.ForeColor = Color.FromArgb(185, 28, 28);
        var ok = new Button { Text = "دخول", Size = new Size(120, 34), Location = new Point(22, 236), BackColor = Color.FromArgb(79, 70, 229), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
        ok.FlatAppearance.BorderSize = 0; ok.Click += (_, _) => Accept();
        var cancel = new Button { Text = "إلغاء", Size = new Size(120, 34), Location = new Point(152, 236), FlatStyle = FlatStyle.Flat };
        cancel.Click += (_, _) => { DialogResult = DialogResult.Cancel; Close(); };
        Controls.AddRange(new Control[] { title, userLabel, _username, passLabel, _password, _error, ok, cancel });
        AcceptButton = ok; CancelButton = cancel;
    }

    private void Accept()
    {
        if (Username.Length == 0 || Password.Length == 0) { _error.Text = "اكتب اسم المستخدم وكلمة السر."; return; }
        DialogResult = DialogResult.OK;
        Close();
    }
}
