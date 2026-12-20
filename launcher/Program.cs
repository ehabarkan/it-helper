// IT.Helper.exe: starts the IT Helper GUI (ITHelper.ps1, embedded in this exe)
// in Windows PowerShell 5.1. app.manifest makes Windows ask for Administrator rights.
//   IT.Helper.exe            open the tool
//   IT.Helper.exe /selftest  build every page without showing the window, then show the result
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Windows.Forms;

namespace ITHelper
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            bool selfTest = args.Any(a => string.Equals(a, "/selftest", StringComparison.OrdinalIgnoreCase)
                                       || string.Equals(a, "-selftest", StringComparison.OrdinalIgnoreCase));
            try
            {
                string script = ExtractScript();
                string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                                         @"WindowsPowerShell\v1.0\powershell.exe");
                if (!File.Exists(ps)) ps = "powershell.exe";

                var psi = new ProcessStartInfo(ps)
                {
                    Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + script + "\""
                                + (selfTest ? " -SelfTest" : ""),
                    UseShellExecute = false,
                    CreateNoWindow = true,
                };

                if (!selfTest)
                {
                    Process.Start(psi);
                    return 0;
                }

                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                using (var p = Process.Start(psi))
                {
                    string err = p.StandardError.ReadToEndAsync().Result;
                    string output = p.StandardOutput.ReadToEnd();
                    p.WaitForExit();
                    string text = (output + Environment.NewLine + err).Trim();
                    MessageBox.Show(text.Length > 0 ? text : ("Exit code " + p.ExitCode), "IT Helper self test",
                                    MessageBoxButtons.OK, p.ExitCode == 0 ? MessageBoxIcon.Information : MessageBoxIcon.Error);
                    return p.ExitCode;
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("IT Helper could not start:" + Environment.NewLine + ex.Message, "IT Helper by Techvers",
                                MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        // Writes the embedded ITHelper.ps1 to %LOCALAPPDATA%\ITHelper\app\ (once per version) and returns its path.
        private static string ExtractScript()
        {
            byte[] bytes;
            using (var s = typeof(Program).Assembly.GetManifestResourceStream("ITHelper.ps1"))
            using (var ms = new MemoryStream())
            {
                if (s == null) throw new InvalidOperationException("ITHelper.ps1 is missing from the exe.");
                s.CopyTo(ms);
                bytes = ms.ToArray();
            }

            string hash;
            using (var sha = SHA256.Create())
                hash = BitConverter.ToString(sha.ComputeHash(bytes), 0, 6).Replace("-", "");

            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ITHelper", "app");
            Directory.CreateDirectory(dir);
            string path = Path.Combine(dir, "ITHelper-" + hash + ".ps1");

            bool same = File.Exists(path) && File.ReadAllBytes(path).SequenceEqual(bytes);
            if (!same)
            {
                // Remove copies left by older versions, then write this one
                foreach (var old in Directory.GetFiles(dir, "ITHelper-*.ps1"))
                    try { File.Delete(old); } catch { }
                File.WriteAllBytes(path, bytes);
            }
            return path;
        }
    }
}
