using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

namespace AmbaanWiFiGuard
{
    static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string scriptPath = Path.Combine(baseDir, "WiFi-Floating-Widget.ps1");

            if (!File.Exists(scriptPath))
            {
                MessageBox.Show(
                    "Could not find WiFi-Floating-Widget.ps1 in:\n" + baseDir,
                    "Ambaan Wi-Fi Guard",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }

            string extraArgs = args.Length > 0 ? " " + string.Join(" ", args) : "";
            var psi = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + scriptPath + "\"" + extraArgs,
                WorkingDirectory = baseDir,
                UseShellExecute = false,
                CreateNoWindow = true
            };

            try
            {
                Process.Start(psi);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Failed to start Ambaan Wi-Fi Guard:\n" + ex.Message,
                    "Ambaan Wi-Fi Guard",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }
        }
    }
}
