// The setup .exe: carries the MSI inside. Started by itself it shows the setup window (window.cs).
// With anything on its command line it starts Windows Installer and passes that on, for example:
//   setup.exe /qn SERVER=<address>
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("Netwatch Agent Setup")]
[assembly: AssemblyProduct("Netwatch Agent")]
[assembly: AssemblyCompany("NETWATCH.AI")]
[assembly: AssemblyVersion(Setup.Version)]
[assembly: AssemblyFileVersion(Setup.Version)]

static partial class Setup
{
    [STAThread]
    static int Main()
    {
        // Started by the MSI, which this program is a part of then: only show the window. The answer is
        // always 0, because the window has already told the user how it went.
        string[] words = Environment.GetCommandLineArgs();
        if (words.Length == 3 && words[1] == "/window")
        {
            try { ShowWindow(words[2]); }
            catch (Exception e) { Complain(e); }
            return 0;
        }

        string dir = Path.Combine(Path.GetTempPath(), "NetwatchAgent-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(dir);
            string msi = Path.Combine(dir, MsiName);
            using (Stream from = Assembly.GetExecutingAssembly().GetManifestResourceStream("msi"))
            using (FileStream to = new FileStream(msi, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                from.CopyTo(to);

            // Kept open while Windows Installer reads it, so that nothing can change the file.
            using (new FileStream(msi, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                string arguments = Arguments(Environment.CommandLine);
                if (arguments.Length == 0 && Environment.UserInteractive)
                    return ShowWindow(msi);
                ProcessStartInfo start = new ProcessStartInfo(
                    Path.Combine(Environment.SystemDirectory, "msiexec.exe"),
                    "/i \"" + msi + "\" " + arguments);
                start.UseShellExecute = false;
                using (Process p = Process.Start(start))
                {
                    p.WaitForExit();
                    return p.ExitCode;
                }
            }
        }
        catch (Exception e)
        {
            if (Environment.UserInteractive && words.Length < 2) Complain(e);
            return 1603;
        }
        finally
        {
            try { Directory.Delete(dir, true); } catch (Exception) { }
        }
    }

    static int ShowWindow(string msi)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using (SetupWindow window = new SetupWindow(msi))
        {
            Application.Run(window);
            return window.Result;
        }
    }

    static void Complain(Exception e)
    {
        MessageBox.Show("The setup could not start.\n\n" + e.Message, "Netwatch Agent Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
    }

    // Everything after the program's own name, with the quotes as they were typed.
    static string Arguments(string line)
    {
        line = line.TrimStart();
        int end = line.StartsWith("\"") ? line.IndexOf('"', 1) + 1 : line.IndexOfAny(new[] { ' ', '\t' });
        return end <= 0 ? "" : line.Substring(end).Trim();
    }
}
