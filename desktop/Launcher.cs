using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows.Forms;

internal static class Launcher
{
    private static bool UseEnglish()
    {
        var dataRoot = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (String.IsNullOrEmpty(dataRoot)) dataRoot = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var path = Path.Combine(dataRoot, "FrameTrace", "settings.json");
        try
        {
            if (!File.Exists(path)) return false;
            var settings = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(path));
            object value;
            return settings != null && settings.TryGetValue("language", out value) && Equals(value, "en-US");
        }
        catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
        catch (ArgumentException) { return false; }
        catch (InvalidOperationException) { return false; }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        string manifest = null;
        try
        {
            var root = AppDomain.CurrentDomain.BaseDirectory;
            var app = Directory.Exists(Path.Combine(root, "app")) ? Path.Combine(root, "app") : root;
            var entry = Path.Combine(app, "Main.ps1");
            if (!File.Exists(entry))
            {
                bool english = UseEnglish();
                MessageBox.Show(english ? "Extract the entire release archive, then start FrameTrace from the extracted folder."
                                        : "请先解压整个软件包，再从解压后的文件夹启动帧迹。", english ? "FrameTrace" : "帧迹");
                return 1;
            }
            var shell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                @"System32\WindowsPowerShell\v1.0\powershell.exe");
            string parameters = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -STA -File \"" + entry + "\"";
            if (args.Length > 0)
            {
                manifest = Path.GetTempFileName();
                File.WriteAllText(manifest, new JavaScriptSerializer().Serialize(args), Encoding.UTF8);
                parameters += " -ImportManifest \"" + manifest + "\"";
            }
            var info = new ProcessStartInfo(shell, parameters) {
                WorkingDirectory = app, UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden
            };
            using (var child = Process.Start(info))
            {
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, UseEnglish() ? "FrameTrace" : "帧迹");
            return 1;
        }
        finally
        {
            if (manifest != null && File.Exists(manifest)) File.Delete(manifest);
        }
    }
}
