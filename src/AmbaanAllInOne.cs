using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace AmbaanAllInOne
{
    static class Program
    {
        // Bump this string to force re-extraction after a rebuild
        private const string AppVersion = "2026.11.27.10";

        [STAThread]
        static int Main(string[] args)
        {
            string runtimeDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "AmbaanWiFiGuard"
            );
            string assetsDir = Path.Combine(runtimeDir, "assets");
            Directory.CreateDirectory(runtimeDir);
            Directory.CreateDirectory(assetsDir);

            try
            {
                ExtractResources(runtimeDir, assetsDir);
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Ambaan could not unpack its files:\n" + ex.Message +
                    "\n\nPath: " + runtimeDir,
                    "Ambaan Wi-Fi Guard",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }

            // Parse args: --analyzer / -Analyzer runs the full report script
            bool runAnalyzer = false;
            bool atLogin     = false;
            foreach (string a in args)
            {
                if (a.Equals("--analyzer", StringComparison.OrdinalIgnoreCase) ||
                    a.Equals("-Analyzer",  StringComparison.OrdinalIgnoreCase))
                    runAnalyzer = true;
                if (a.Equals("--atlogin", StringComparison.OrdinalIgnoreCase) ||
                    a.Equals("-AtLogin",  StringComparison.OrdinalIgnoreCase))
                    atLogin = true;
            }

            string script = Path.Combine(
                runtimeDir,
                runAnalyzer ? "WiFiNetworkAnalyzerPro.ps1" : "WiFi-Floating-Widget.ps1"
            );

            if (!File.Exists(script))
            {
                MessageBox.Show(
                    "Cannot find: " + script,
                    "Ambaan Wi-Fi Guard",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }

            string psArgs = "-NoProfile -ExecutionPolicy Bypass";
            if (!runAnalyzer) psArgs += " -WindowStyle Hidden";
            psArgs += " -STA";   // STA thread for WinForms
            psArgs += " -File \"" + script + "\"";
            if (atLogin) psArgs += " -AtLogin";
            if (runAnalyzer) psArgs += " -NoOpen:$false";

            var psi = new ProcessStartInfo
            {
                FileName         = "powershell.exe",
                Arguments        = psArgs,
                WorkingDirectory = runtimeDir,
                UseShellExecute  = runAnalyzer,   // show console for analyzer
                CreateNoWindow   = !runAnalyzer
            };

            try
            {
                Process proc = Process.Start(psi);
                if (runAnalyzer && proc != null)
                {
                    proc.WaitForExit();
                    return proc.ExitCode;
                }
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Failed to launch Ambaan:\n" + ex.Message,
                    "Ambaan Wi-Fi Guard",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }
        }

        static void ExtractResources(string dir, string assetsDir)
        {
            string vf = Path.Combine(dir, ".version");
            bool upToDate = File.Exists(vf) && File.ReadAllText(vf).Trim() == AppVersion;

            Assembly asm = Assembly.GetExecutingAssembly();
            foreach (string name in asm.GetManifestResourceNames())
            {
                string dest;
                if (name.StartsWith("assets.", StringComparison.OrdinalIgnoreCase))
                    dest = Path.Combine(assetsDir, name.Substring("assets.".Length));
                else
                    dest = Path.Combine(dir, name);

                if (upToDate && File.Exists(dest)) continue;

                using (Stream src = asm.GetManifestResourceStream(name))
                {
                    if (src == null) continue;
                    using (FileStream dst = File.Create(dest))
                        src.CopyTo(dst);
                }
            }
            File.WriteAllText(vf, AppVersion);
        }
    }
}
