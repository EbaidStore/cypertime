using System.Text.Json;
using System.Windows.Forms;

namespace CyberCafePlatform;

internal static class Program
{
    [STAThread]
    private static async Task Main()
    {
        ApplicationConfiguration.Initialize();
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);

        var server = CyberCafePlatform.AppSettings.Load() ?? string.Empty;
        if (string.IsNullOrWhiteSpace(server))
        {
            using var serverDialog = new CyberCafePlatform.ServerDialog(null);
            if (serverDialog.ShowDialog() != DialogResult.OK) return;
            server = serverDialog.Server;
        }
        CyberCafePlatform.AppSettings.Save(server);

        using var api = new CyberCafePlatform.ApiClient(server);
        using var login = new CyberCafePlatform.LoginDialog();
        if (login.ShowDialog() != DialogResult.OK) return;

        try
        {
            var result = await api.LoginAsync(login.Username, login.Password);
            var role = result.TryGetProperty("user", out var user) && user.TryGetProperty("role", out var roleValue) ? roleValue.GetString() : null;
            if (!string.Equals(role, "platform", StringComparison.OrdinalIgnoreCase))
            {
                MessageBox.Show("هذا البرنامج مخصص لحساب إدارة المنصة فقط.", "صلاحية غير صحيحة", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            Application.Run(new CyberCafePlatform.PlatformForm(api));
        }
        catch (CyberCafePlatform.ApiException ex)
        {
            MessageBox.Show(ex.Message, "تعذر تسجيل الدخول", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
}
