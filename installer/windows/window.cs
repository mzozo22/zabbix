// The setup window: one window for all pages, so that nothing flickers between them.
// The setup .exe and the MSI both use it. It asks the questions; Windows Installer does the work.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

sealed partial class SetupWindow : Form
{
    enum Page { Welcome, Licence, Folder, Settings, Ready, Installed, Working, Done, Failed }
    enum Job { Install, Repair, Remove }

    const string Service = "Netwatch Agent", Title = "Netwatch Agent Setup";
    // The same codes as in Netwatch_Agent.wxs: this product, and the older agents it replaces.
    const string UpgradeCode = "{0B0A7C39-41BE-4E4D-9E0C-6A5A2F3B8D17}";
    static readonly string[] OlderAgents = { "{A8397F8F-CBD3-4017-B293-96895EC74629}", "{C46C3A03-4B29-43AD-97D4-EBD4A1E00FDD}" };

    static readonly Color Navy = Color.FromArgb(4, 18, 74), Edge = Color.FromArgb(58, 104, 190), Glow = Color.FromArgb(0, 170, 255),
                          Soft = Color.FromArgb(200, 215, 245), Warn = Color.FromArgb(255, 208, 96);

    readonly string msi, log;
    readonly float scale;
    readonly Image welcomePicture, pagePicture;
    readonly Font title, heading;
    readonly Button next, back, cancel, browse, repair, remove, openLog;
    readonly CheckBox accept;
    readonly TextBox licence, folder, server, active, host, port;
    readonly Dictionary<Page, Control[]> controls;

    Page page;
    Job job;
    bool update;              // an agent is there already, so its settings are kept
    bool newer;               // that agent is newer than this setup, which can only uninstall it then
    string product;           // the product code, when exactly this build is installed
    string version = "";      // the version that is installed
    bool keepsSettings = true;                                 // agents from before 8.0 may delete theirs
    readonly List<string> installed = new List<string>();      // the product codes of all Netwatch agents here
    string problem = "";      // why the setup can't go on, or what went wrong
    string hint = "";         // what to correct on this page
    string step = "";
    double shown, stage, total, position, perItem;
    volatile bool cancelled;
    string lastError = "";
    bool undone, logged;
    public int Result = 1602; // as Windows Installer: 1602 means the user stopped it

    public SetupWindow(string msiFile)
    {
        msi = msiFile;
        log = Path.Combine(Path.GetTempPath(), "Netwatch_agent-setup.log");
        using (Graphics g = CreateGraphics()) scale = g.DpiX / 96f;

        Text = Title;
        AutoScaleMode = AutoScaleMode.None;
        Font = new Font("Segoe UI", 9f);
        title = new Font("Segoe UI", 16f);
        heading = new Font("Segoe UI", 12f, FontStyle.Bold);
        ForeColor = Color.White;
        BackColor = Navy;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(U(640), U(467));
        DoubleBuffered = true;
        try { using (Stream s = Resource("icon")) Icon = new Icon(s); } catch (Exception) { }   // only looks
        Shown += delegate { Activate(); };
        welcomePicture = Fit("welcome");
        pagePicture = Fit("page");

        licence = Box(24, 84, 592, 258, "Licence");
        licence.Multiline = true; licence.ReadOnly = true; licence.WordWrap = true; licence.ScrollBars = ScrollBars.Vertical;
        using (StreamReader r = new StreamReader(Resource("licence"))) licence.Text = Flow(r.ReadToEnd());
        licence.HandleCreated += delegate { try { SetWindowTheme(licence.Handle, "DarkMode_Explorer", null); } catch (Exception) { } };
        accept = new Tick();
        accept.Text = "I &accept the terms in the License Agreement";
        accept.FlatStyle = FlatStyle.Flat;
        accept.BackColor = Color.Transparent;
        accept.FlatAppearance.CheckedBackColor = accept.FlatAppearance.MouseOverBackColor = accept.FlatAppearance.MouseDownBackColor = Color.Transparent;
        accept.SetBounds(U(24), U(350), U(330), U(24));
        accept.CheckedChanged += delegate { SetHint(""); };
        Controls.Add(accept);

        folder = Box(24, 134, 480, 26, "Folder");
        folder.Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Netwatch Agent");
        browse = Push("C&hange...", 516, 134, 100, 26, false, delegate { Browse(); });

        server = Box(24, 106, 592, 26, "Netwatch server addresses allowed to poll this agent");
        active = Box(24, 164, 592, 26, "Netwatch server address for active checks");
        host = Box(24, 222, 592, 26, "Host name this agent reports");
        port = Box(24, 280, 90, 26, "Listen port");
        port.MaxLength = 5;
        server.Text = active.Text = "127.0.0.1";
        host.Text = Environment.MachineName;
        port.Text = "10050";

        repair = Push("&Repair", 24, 134, 120, 32, true, delegate { if (product == null) Show(Page.Licence); else { job = Job.Repair; Begin(); } });
        remove = Push("U&ninstall", 24, 204, 120, 32, false, delegate
        {
            if (Ask("Do you want to uninstall Netwatch Agent and its service from this computer?")) { job = Job.Remove; Begin(); }
        });
        openLog = Push("Open &log", 24, 300, 120, 32, false, delegate
        {
            try { Process.Start("notepad.exe", "\"" + log + "\""); } catch (Exception e) { SetHint(e.Message); }
        });
        back = Push("&Back", 308, 418, 96, 30, false, delegate { Back(); });
        next = Push("&Next", 414, 418, 96, 30, true, delegate { Next(); });
        cancel = Push("Cancel", 520, 418, 96, 30, false, delegate { Close(); });
        AcceptButton = next;
        CancelButton = cancel;

        controls = new Dictionary<Page, Control[]>
        {
            { Page.Welcome, new Control[] { next, cancel } },
            { Page.Licence, new Control[] { licence, accept, back, next, cancel } },
            { Page.Folder, new Control[] { folder, browse, back, next, cancel } },
            { Page.Settings, new Control[] { server, active, host, port, back, next, cancel } },
            { Page.Ready, new Control[] { back, next, cancel } },
            { Page.Installed, new Control[] { repair, remove, cancel } },
            { Page.Working, new Control[] { cancel } },
            { Page.Done, new Control[] { next } },
            { Page.Failed, new Control[] { next } },
        };
        Show(Look());
    }

    // What is on this computer already decides which pages there are.
    Page Look()
    {
        string code = Msi.FileProperty(msi, "ProductCode");
        Version mine = new Version(Msi.FileProperty(msi, "ProductVersion"));
        foreach (string found in Msi.Related(UpgradeCode))
        {
            Version theirs;
            installed.Add(found);
            version = Msi.InstalledVersion(found);
            if (string.Equals(found, code, StringComparison.OrdinalIgnoreCase)) product = found;
            else if (Version.TryParse(version, out theirs) && theirs > mine) newer = true;
        }
        foreach (string older in OlderAgents) foreach (string found in Msi.Related(older))
        {
            installed.Add(found);
            version = Msi.InstalledVersion(found);
            keepsSettings = false;
        }
        update = installed.Count > 0;
        if (update) return Page.Installed;
        if (!Msi.WindowsIsNewEnough()) return Stop("Netwatch Agent needs Windows 10, Windows Server 2016 or later.");
        if (Msi.ServiceExists(Service))
            return Stop("A Netwatch Agent that was installed another way is on this computer. Remove it first, then run this setup again.");
        return Page.Welcome;
    }

    Page Stop(string why) { problem = why; Result = 1603; return Page.Failed; }

    void Show(Page to)
    {
        page = to;
        hint = "";
        List<Control> wanted = new List<Control>(controls[to]);
        if (to == Page.Failed && Result != 1618 && logged && File.Exists(log)) wanted.Add(openLog);
        next.Text = to == Page.Ready ? (update ? "&Update" : "&Install") : to == Page.Done || to == Page.Failed ? "&Finish" : "&Next";
        cancel.Enabled = true;
        repair.Text = product == null ? "&Update" : "&Repair";
        if (newer) wanted.Remove(repair);
        SuspendLayout();
        foreach (Control c in Controls) c.Visible = wanted.Contains(c);
        ResumeLayout();
        AccessibleDescription = Heading() + " " + Body();
        Invalidate();
        Control first = to == Page.Folder ? folder : to == Page.Settings ? server : to == Page.Licence ? accept : to == Page.Installed ? (newer ? remove : repair) : wanted.Contains(next) ? (Control)next : cancel;
        ActiveControl = first;
    }

    void Next()
    {
        switch (page)
        {
            case Page.Welcome: Show(Page.Licence); break;
            case Page.Licence:
                if (!accept.Checked) SetHint("Please accept the terms to go on.");
                else Show(update ? Page.Ready : Page.Folder);
                break;
            case Page.Folder: if (CheckFolder()) Show(Page.Settings); break;
            case Page.Settings: if (CheckSettings()) Show(Page.Ready); break;
            case Page.Ready: job = Job.Install; Begin(); break;
            default: Close(); break;
        }
    }

    void Back()
    {
        if (page == Page.Licence) Show(update ? Page.Installed : Page.Welcome);
        else if (page == Page.Folder) Show(Page.Licence);
        else if (page == Page.Settings) Show(Page.Folder);
        else if (page == Page.Ready) Show(update ? Page.Licence : Page.Settings);
    }

    void Browse()
    {
        using (FolderBrowserDialog d = new FolderBrowserDialog())
        {
            d.Description = "Choose where to put the folder \"Netwatch Agent\".";
            if (d.ShowDialog(this) == DialogResult.OK) folder.Text = Path.Combine(d.SelectedPath, "Netwatch Agent");
        }
    }

    bool CheckFolder()
    {
        string f = folder.Text.Trim().TrimEnd('\\');
        if (Regex.IsMatch(f, @"^[A-Za-z]:(\\[^\\/:*?""<>|\x00-\x1f]+)+$") && f.Length < 180) { folder.Text = f; return true; }
        SetHint("Please enter a full folder name, such as C:\\Program Files\\Netwatch Agent.");
        folder.Focus();
        return false;
    }

    bool CheckSettings()
    {
        int number;
        if (server.Text.Trim().Length == 0)
        {
            SetHint("Please enter at least one server address that may poll this agent.");
            server.Focus();
            return false;
        }
        if (!int.TryParse(port.Text.Trim(), out number) || number < 1024 || number > 32767)
        {
            SetHint("The listen port must be a number from 1024 to 32767. The usual port is 10050.");
            port.Focus();
            return false;
        }
        port.Text = number.ToString();
        return true;
    }

    // What the MSI needs to know. An update gets nothing: it keeps the folder and settings it has.
    string Properties()
    {
        string p = "REBOOT=ReallySuppress";
        if (update) return p;
        return p + Property("INSTALLFOLDER", folder.Text + "\\") + Property("SERVER", server.Text) + Property("SERVERACTIVE", active.Text)
                 + Property("HOSTNAME", host.Text) + Property("LISTENPORT", port.Text) + Property("NWPAGE", "1");
    }

    static string Property(string name, string value) { return " " + name + "=\"" + value.Trim().Replace("\"", "\"\"") + "\""; }

    void Begin()
    {
        cancelled = false;
        logged = true;
        lastError = "";
        step = "Preparing";
        shown = stage = total = position = perItem = 0;
        string properties = Properties();
        Show(Page.Working);
        Thread worker = new Thread(delegate()
        {
            int result;
            try
            {
                result = job == Job.Repair ? Msi.Repair(product, log, Listen) : job == Job.Remove ? RemoveAll()
                                                                              : Msi.Install(msi, properties, log, Listen);
            }
            catch (Exception e) { lastError = e.Message; result = 1603; }
            BeginInvoke((MethodInvoker)delegate { Finished(result); });
        });
        worker.IsBackground = true;
        worker.SetApartmentState(ApartmentState.STA);
        worker.Start();
    }

    int RemoveAll()
    {
        int worst = 0;
        foreach (string one in installed)
        {
            int result = Msi.Remove(one, log, Listen);
            if (result == 3010 || result == 1641) worst = result;                 // done, after a restart
            else if (result != 0 && result != 1605) return result;                // 1605: it is gone already
        }
        return worst;
    }

    void Finished(int result)
    {
        Result = result;
        if (result == 0 || result == 3010 || result == 1641) { Show(Page.Done); return; }
        if (result == 1602)
        {
            Show(job == Job.Install ? Page.Ready : Page.Installed);
            SetHint("The setup was stopped, and nothing was changed.");
            return;
        }
        problem = result == 1618 ? "Another installation is running on this computer. Wait until it is finished, then try again."
                : lastError.Length > 0 ? lastError : "Windows Installer reports error " + result + ".";
        undone = result == 1603;   // Windows Installer puts everything back after this one
        Show(Page.Failed);
    }

    // Called by Windows Installer while it works, on the worker's thread.
    bool Listen(uint kind, string text)
    {
        if (kind == Msi.Progress) Count(text);
        else if (kind == Msi.ActionData) { if (perItem > 0) Advance(perItem); }
        else if (kind == Msi.ActionStart)
        {
            perItem = 0;
            string now = StepName(Regex.Match(text, @": (\w+)\.").Groups[1].Value);
            if (now != null && now != step) { step = now; Repaint(); }
        }
        else if (text.Trim().Length > 0) lastError = text.Trim();
        return !cancelled;
    }

    static string StepName(string action)
    {
        switch (action)
        {
            case "SaveOldSettings": return "Saving the settings of the previous agent";
            case "StopServices": return "Stopping the agent";
            case "RemoveExistingProducts": return "Removing the previous version";
            case "InstallFiles": return "Copying files";
            case "RemoveFiles": return "Removing files";
            case "WriteSettings": return "Writing the settings";
            case "StartServices": return "Starting the agent";
            case "Rollback": return "Undoing the changes";
        }
        return null;
    }

    // Progress comes as "1: kind 2: number 3: number". Windows Installer starts counting again
    // several times, so every count fills a part of what is left of the bar.
    void Count(string text)
    {
        double[] f = new double[5];
        foreach (Match m in Regex.Matches(text, @"(\d): ?(-?\d+)")) { int i = m.Groups[1].Value[0] - '0'; if (i < 5) f[i] = double.Parse(m.Groups[2].Value); }
        if (f[1] == 0) { stage = shown; total = f[2]; position = 0; perItem = 0; }
        else if (f[1] == 1) perItem = f[3] == 1 ? f[2] : 0;
        else if (f[1] == 2) Advance(f[2]);
        else if (f[1] == 3) total += f[2];
    }

    void Advance(double by)
    {
        if (total <= 0) return;
        position = Math.Min(total, position + by);
        double now = Math.Max(shown, stage + (0.97 - stage) * 0.6 * position / total);
        bool visible = (int)(now * 592) != (int)(shown * 592);
        shown = now;
        if (visible) Repaint();
    }

    void Repaint()
    {
        try { BeginInvoke((MethodInvoker)delegate { if (page == Page.Working) Invalidate(new Rectangle(0, U(120), ClientSize.Width, U(90))); }); }
        catch (InvalidOperationException) { }
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (e.CloseReason == CloseReason.UserClosing && page != Page.Done && page != Page.Failed)
        {
            if (page == Page.Working)
            {
                e.Cancel = true;      // closes later, once Windows Installer has undone everything
                if (!cancelled && Ask("Are you sure you want to cancel?") && page == Page.Working)
                {
                    cancelled = true;
                    cancel.Enabled = false;
                    step = "Undoing the changes";
                    Invalidate();
                }
            }
            else if (page != Page.Installed && !Ask("Are you sure you want to cancel Netwatch Agent installation?")) e.Cancel = true;
        }
        base.OnFormClosing(e);
    }

    bool Ask(string question)
    {
        return MessageBox.Show(this, question, Title, MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes;
    }

    void SetHint(string text)
    {
        if (hint == text) return;
        hint = text;
        AccessibleDescription = text;
        Invalidate();
    }

    // ---------- Texts ----------

    string Heading()
    {
        switch (page)
        {
            case Page.Welcome: return "Welcome to the Netwatch Agent Setup Wizard";
            case Page.Licence: return "End-User License Agreement";
            case Page.Folder: return "Destination Folder";
            case Page.Settings: return "Netwatch settings";
            case Page.Ready: return update ? "Ready to update Netwatch Agent" : "Ready to install Netwatch Agent";
            case Page.Installed: return "Netwatch Agent is already installed";
            case Page.Working: return job == Job.Remove ? "Uninstalling Netwatch Agent" : job == Job.Repair ? "Repairing Netwatch Agent" : update ? "Updating Netwatch Agent" : "Installing Netwatch Agent";
            case Page.Done: return job == Job.Remove ? "Netwatch Agent was uninstalled" : "Completed the Netwatch Agent Setup Wizard";
            default: return "Netwatch Agent Setup could not finish";
        }
    }

    string Body()
    {
        switch (page)
        {
            case Page.Welcome:
                return "The Setup Wizard will install Netwatch Agent on your computer.\n\nClick Next to continue or Cancel to exit the Setup Wizard.";
            case Page.Licence: return "Please read the following license agreement carefully.";
            case Page.Folder: return "Click Next to install to the default folder or click Change to choose another.";
            case Page.Settings: return "Tell the agent which Netwatch server it reports to.";
            case Page.Ready:
                return update ? "Click Update to begin. The agent keeps the settings it has now.\n\nWindows may ask for permission to make changes."
                              : "Click Install to begin the installation. Click Back to review or change any of your settings.\n\nWindows may ask for permission to make changes.";
            case Page.Installed: return (version.Length > 0 ? "Version " + version + " is on this computer. " : "") + "What do you want to do?";
            case Page.Working: return "Please wait. This takes a minute or two.";
            case Page.Done:
                if (job == Job.Remove) return (Msi.ServiceExists(Service) ? "Restart the computer to finish removing the service.\n\n" : "The agent and its Windows service are gone from this computer.\n\n")
                                                + (keepsSettings ? "The settings file was kept.\n\n" : "") + "Click the Finish button to exit the Setup Wizard.";
                return (Msi.ServiceRuns(Service) ? "The Netwatch Agent service is running.\n\n" : "")
                     + (Result != 0 ? "Restart the computer to complete the setup.\n\n" : "") + "Click the Finish button to exit the Setup Wizard.";
            default: return problem + (undone ? "\n\nThe changes were undone." : "");
        }
    }

    // ---------- Drawing ----------

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        e.Graphics.DrawImageUnscaled(page == Page.Welcome || page == Page.Done ? welcomePicture : pagePicture, 0, 0);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        if (page == Page.Welcome || page == Page.Done)
        {
            Write(g, Heading(), title, Color.White, 236, 46, 380, 70);
            Write(g, Body(), Font, Color.White, 236, 128, 380, 170);
            return;
        }
        Write(g, Heading(), heading, Color.White, 24, 16, 440, 26);
        if (page == Page.Failed || page == Page.Ready) Write(g, Body(), Font, Color.White, 24, 86, 580, page == Page.Failed ? 200 : 90);
        else Write(g, Body(), Font, Soft, 24, 46, 440, 20);
        switch (page)
        {
            case Page.Licence: Frame(g, licence, 24, 84, 592, 258); break;
            case Page.Folder:
                Write(g, "Install Netwatch Agent to:", Font, Color.White, 24, 112, 560, 20);
                Frame(g, folder, 24, 134, 480, 26);
                break;
            case Page.Settings:
                Write(g, "Netwatch server addresses allowed to poll this agent (passive checks):", Font, Color.White, 24, 85, 592, 20);
                Frame(g, server, 24, 106, 592, 26);
                Write(g, "Netwatch server address for active checks (host or host:port, blank to disable):", Font, Color.White, 24, 143, 592, 20);
                Frame(g, active, 24, 164, 592, 26);
                Write(g, "Host name this agent reports (must match the Netwatch server):", Font, Color.White, 24, 201, 592, 20);
                Frame(g, host, 24, 222, 592, 26);
                Write(g, "Listen port:", Font, Color.White, 24, 259, 200, 20);
                Frame(g, port, 24, 280, 90, 26);
                Write(g, "Default port: 10050", Font, Soft, 126, 284, 300, 20);
                Write(g, "Encryption (PSK / certificates) can be configured after install in netwatch_agent2.conf, or via msiexec properties for unattended installs.", Font, Soft, 24, 316, 560, 36);
                break;
            case Page.Installed:
                Write(g, newer ? "This setup has an older version, so it can't update this agent."
                       : product == null ? "Replaces the agent with version " + new Version(Setup.Version).ToString(3) + ". The settings are kept."
                                         : "Puts back missing or damaged files. The settings are kept.", Font, Color.White, newer ? 24 : 160, 142, 450, 20);
                Write(g, "Removes the agent and its Windows service." + (keepsSettings ? " The settings file is kept." : ""), Font, Color.White, 160, 212, 450, 20);
                break;
            case Page.Working:
                Write(g, step + "...", Font, Color.White, 24, 130, 592, 20);
                Fill(g, Navy, Edge, 24, 158, 592, 14);
                if (shown > 0.015) Fill(g, Glow, Glow, 24, 158, (float)(592 * shown), 14);
                break;
        }
        if (hint.Length > 0) Write(g, hint, Font, Warn, page == Page.Licence ? 330 : 24, page == Page.Folder ? 168 : page == Page.Settings ? 356 : page == Page.Licence ? 354 : page == Page.Ready ? 190 : 270, page == Page.Licence ? 210 : 560, 20);
    }

    void Write(Graphics g, string text, Font font, Color color, int x, int y, int w, int h)
    {
        TextRenderer.DrawText(g, text, font, new Rectangle(U(x), U(y), U(w), U(h)), color,
                              TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.PreserveGraphicsClipping);
    }

    // The boxes have no border of their own; this draws a blue one, brighter around the box in use.
    void Frame(Graphics g, Control box, int x, int y, int w, int h) { Fill(g, Navy, box.Focused ? Glow : Edge, x, y, w, h); }

    void Fill(Graphics g, Color inside, Color line, float x, float y, float w, float h)
    {
        float r = 4 * scale, l = x * scale, t = y * scale, d = l + w * scale - 1, b = t + h * scale - 1;
        using (GraphicsPath path = new GraphicsPath())
        using (SolidBrush brush = new SolidBrush(inside))
        using (Pen pen = new Pen(line, Math.Max(1, scale)))
        {
            path.AddArc(l, t, r, r, 180, 90); path.AddArc(d - r, t, r, r, 270, 90);
            path.AddArc(d - r, b - r, r, r, 0, 90); path.AddArc(l, b - r, r, r, 90, 90);
            path.CloseFigure();
            g.FillPath(brush, path);
            g.DrawPath(pen, path);
        }
    }

    // ---------- Parts ----------

    int U(float units) { return (int)Math.Round(units * scale); }

    static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }

    // The picture at the size of this window, ready to be drawn quickly.
    Image Fit(string name)
    {
        Bitmap ready = new Bitmap(ClientSize.Width, ClientSize.Height, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        using (Stream s = Resource(name))
        using (Image picture = Image.FromStream(s))
        using (Graphics g = Graphics.FromImage(ready))
        using (System.Drawing.Imaging.ImageAttributes edges = new System.Drawing.Imaging.ImageAttributes())
        {
            edges.SetWrapMode(WrapMode.TileFlipXY);
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.DrawImage(picture, new Rectangle(Point.Empty, ready.Size), 0, 0, picture.Width, picture.Height, GraphicsUnit.Pixel, edges);
        }
        return ready;
    }

    // The licence is written for a fixed width, with centred titles. This starts every line at the
    // left and lets the paragraphs fill the box. The words stay exactly as they are.
    static string Flow(string text)
    {
        System.Text.StringBuilder flow = new System.Text.StringBuilder();
        string before = "";
        foreach (string raw in text.Replace("\r", "").Split('\n'))
        {
            string line = raw.Trim();
            bool goesOn = line.Length > 0 && before.Length > 50 && !before.EndsWith(">");
            if (flow.Length > 0) flow.Append(goesOn ? " " : "\r\n");
            flow.Append(line);
            before = line;
        }
        return flow.ToString().Trim();
    }

    // A check box with a clear white tick on blue. The standard one draws white on white here.
    sealed class Tick : CheckBox
    {
        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics g = e.Graphics;
            float u = g.DpiX / 96f, size = 13 * u, top = (float)Math.Floor((Height - size) / 2);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (SolidBrush fill = new SolidBrush(Checked ? Color.FromArgb(0, 104, 196) : Navy)) g.FillRectangle(fill, 0, top, size, size);
            using (Pen edge = new Pen(Checked || Focused ? Glow : Edge, u)) g.DrawRectangle(edge, u / 2, top + u / 2, size - u, size - u);
            if (!Checked) return;
            using (Pen tick = new Pen(Color.White, 2 * u))
                g.DrawLines(tick, new[] { new PointF(3 * u, top + 6.6f * u), new PointF(5.5f * u, top + 9.2f * u), new PointF(10 * u, top + 3.8f * u) });
        }
    }

    TextBox Box(int x, int y, int w, int h, string name)
    {
        TextBox t = new TextBox();
        t.BorderStyle = BorderStyle.None;
        t.BackColor = Navy;
        t.ForeColor = Color.White;
        t.AccessibleName = name;
        t.MaxLength = 255;
        bool one = h < 40;
        t.SetBounds(U(x + 8), one ? U(y) + (U(h) - t.PreferredHeight) / 2 : U(y + 6), U(w - (one ? 16 : 10)), one ? t.PreferredHeight : U(h - 12));
        if (!one) { t.MaxLength = 0; t.AutoSize = false; t.Multiline = true; t.Height = U(h - 12); }
        t.GotFocus += delegate { Invalidate(); };
        t.LostFocus += delegate { Invalidate(); };
        t.TextChanged += delegate { SetHint(""); };
        Controls.Add(t);
        return t;
    }

    Button Push(string text, int x, int y, int w, int h, bool main, EventHandler click)
    {
        Button b = new Button();
        b.Text = text;
        b.FlatStyle = FlatStyle.Flat;
        b.UseVisualStyleBackColor = false;
        b.BackColor = main ? Color.FromArgb(0, 104, 196) : Color.FromArgb(10, 32, 104);
        b.ForeColor = Color.White;
        b.FlatAppearance.BorderColor = main ? Glow : Edge;
        b.FlatAppearance.MouseOverBackColor = main ? Color.FromArgb(0, 120, 215) : Color.FromArgb(20, 52, 146);
        b.FlatAppearance.MouseDownBackColor = Color.FromArgb(0, 80, 160);
        b.SetBounds(U(x), U(y), U(w), U(h));
        b.Click += click;
        Controls.Add(b);
        return b;
    }

    // A dark title bar, on Windows versions that have one.
    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        try { int on = 1; if (DwmSetWindowAttribute(Handle, 20, ref on, 4) != 0) DwmSetWindowAttribute(Handle, 19, ref on, 4); } catch (Exception) { }
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr window, string name, string list);
}
