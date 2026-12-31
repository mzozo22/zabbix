// What the setup window needs from Windows Installer, which does all the real work.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Text;
using Microsoft.Win32;

static class Msi
{
    // The callback gets a kind of message and its text. It returns false to cancel the installation.
    public delegate bool Listener(uint kind, string text);

    public const uint Error = 0x01000000, ActionStart = 0x08000000, ActionData = 0x09000000, Progress = 0x0A000000;

    delegate int Handler(IntPtr context, uint type, [MarshalAs(UnmanagedType.LPWStr)] string message);

    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiSetInternalUI(uint level, IntPtr window);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern IntPtr MsiSetExternalUIW(Handler handler, uint filter, IntPtr context);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiEnableLogW(uint mode, string file, uint attributes);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiInstallProductW(string package, string properties);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiConfigureProductExW(string product, int level, int state, string properties);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiEnumRelatedProductsW(string upgradeCode, uint reserved, uint index, StringBuilder product);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiGetProductInfoW(string product, string name, StringBuilder value, ref uint length);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiOpenDatabaseW(string file, IntPtr mode, out uint database);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiDatabaseOpenViewW(uint database, string sql, out uint view);
    [DllImport("msi.dll")] static extern uint MsiViewExecute(uint view, uint record);
    [DllImport("msi.dll")] static extern uint MsiViewFetch(uint view, out uint record);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiRecordGetStringW(uint record, uint field, StringBuilder value, ref uint length);
    [DllImport("msi.dll")] static extern uint MsiCloseHandle(uint handle);

    // One value from the Property table of an .msi file.
    public static string FileProperty(string msi, string name)
    {
        uint database = 0, view = 0, record = 0;
        try
        {
            Check(MsiOpenDatabaseW(msi, IntPtr.Zero, out database));   // zero: read only
            Check(MsiDatabaseOpenViewW(database, "SELECT `Value` FROM `Property` WHERE `Property` = '" + name + "'", out view));
            Check(MsiViewExecute(view, 0));
            Check(MsiViewFetch(view, out record));
            uint length = 256;
            StringBuilder value = new StringBuilder((int)length);
            Check(MsiRecordGetStringW(record, 1, value, ref length));
            return value.ToString();
        }
        finally
        {
            if (record != 0) MsiCloseHandle(record);
            if (view != 0) MsiCloseHandle(view);
            if (database != 0) MsiCloseHandle(database);
        }
    }

    static void Check(uint result)
    {
        if (result != 0) throw new InvalidOperationException("Windows Installer reports error " + result + ".");
    }

    // The product codes of everything installed under one upgrade code.
    public static List<string> Related(string upgradeCode)
    {
        List<string> found = new List<string>();
        StringBuilder product = new StringBuilder(39);
        for (uint i = 0; MsiEnumRelatedProductsW(upgradeCode, 0, i, product) == 0; i++) found.Add(product.ToString());
        return found;
    }

    public static string InstalledVersion(string product)
    {
        uint length = 64;
        StringBuilder value = new StringBuilder((int)length);
        return MsiGetProductInfoW(product, "VersionString", value, ref length) == 0 ? value.ToString() : "";
    }

    public static int Install(string msi, string properties, string log, Listener listener)
    {
        return Run(log, listener, delegate { return MsiInstallProductW(msi, properties); });
    }

    public static int Repair(string product, string log, Listener listener)
    {
        return Run(log, listener, delegate { return MsiConfigureProductExW(product, 0, 5, "REINSTALL=ALL REINSTALLMODE=omus REBOOT=ReallySuppress"); });
    }

    public static int Remove(string product, string log, Listener listener)
    {
        return Run(log, listener, delegate { return MsiConfigureProductExW(product, 0, 2, "REBOOT=ReallySuppress"); });
    }

    delegate uint Work();

    static int Run(string log, Listener listener, Work work)
    {
        Handler handler = delegate(IntPtr context, uint type, string message)
        {
            uint kind = type & 0xFF000000;
            bool goOn = listener(kind, message ?? "");
            if (kind == ActionStart || kind == ActionData || kind == Progress) return goOn ? 1 : 2;   // OK or Cancel
            return 0;                                                                                  // left to Windows Installer
        };
        // No windows of its own, except the question for administrator rights (NONE + UACONLY).
        MsiSetInternalUI(0x2 | 0x200, IntPtr.Zero);
        MsiEnableLogW(0x1F7F, log, 0);
        // Fatal errors, errors, starting an action, details of an action, progress.
        MsiSetExternalUIW(handler, 0x1 | 0x2 | 0x100 | 0x200 | 0x400, IntPtr.Zero);
        try { return (int)work(); }
        finally
        {
            MsiSetExternalUIW(null, 0, IntPtr.Zero);
            MsiEnableLogW(0, null, 0);
            GC.KeepAlive(handler);
        }
    }

    public static bool ServiceExists(string name)
    {
        using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + name)) return key != null;
    }

    public static bool ServiceRuns(string name)
    {
        try { using (ServiceController service = new ServiceController(name)) return service.Status == ServiceControllerStatus.Running; }
        catch (Exception) { return false; }
    }

    public static bool WindowsIsNewEnough()
    {
        using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
            return key != null && key.GetValue("CurrentMajorVersionNumber") != null;
    }
}
