using System;
using System.Diagnostics;
using System.IO;

namespace AmbaanWiFiAnalyzer
{
    static class Program
    {
        static int Main(string[] args)
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string scriptPath = Path.Combine(baseDir, "WiFiNetworkAnalyzerPro.ps1");

            if (!File.Exists(scriptPath))
            {
                Console.Error.WriteLine("Could not find WiFiNetworkAnalyzerPro.ps1 in: " + baseDir);
                return 1;
            }

            string extraArgs = args.Length > 0 ? " " + string.Join(" ", args) : "";
            var psi = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + scriptPath + "\"" + extraArgs,
                WorkingDirectory = baseDir,
                UseShellExecute = false
            };

            try
            {
                using (var proc = Process.Start(psi))
                {
                    proc.WaitForExit();
                    return proc.ExitCode;
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("Failed to start Wi-Fi Analyzer: " + ex.Message);
                return 1;
            }
        }
    }
}
