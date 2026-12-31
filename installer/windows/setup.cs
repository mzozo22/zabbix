// The setup .exe: carries the MSI inside, and starts Windows Installer with it.
// It exists because Windows can't show a logo on an .msi file. It adds nothing to the computer
// itself, and passes its command line on, for example:  setup.exe /qn SERVER=<address>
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
                ProcessStartInfo start = new ProcessStartInfo(
                    Path.Combine(Environment.SystemDirectory, "msiexec.exe"),
                    "/i \"" + msi + "\" " + Arguments(Environment.CommandLine));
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
            if (Environment.UserInteractive && Environment.GetCommandLineArgs().Length < 2)
                MessageBox.Show("The setup could not start.\n\n" + e.Message, "Netwatch Agent Setup",
                                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1603;
        }
        finally
        {
            try { Directory.Delete(dir, true); } catch (Exception) { }
        }
    }

    // Everything after the program's own name, with the quotes as they were typed.
    static string Arguments(string line)
    {
        line = line.TrimStart();
        int end = line.StartsWith("\"") ? line.IndexOf('"', 1) + 1 : line.IndexOfAny(new[] { ' ', '\t' });
        return end <= 0 ? "" : line.Substring(end).Trim();
    }
}
