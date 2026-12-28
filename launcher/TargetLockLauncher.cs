using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.IO.Ports;
using System.Management;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace TargetLockLauncher
{
    internal static class Program
    {
        private static bool _isSelfTest;
        private static string _selfTestLogPath;
        private static readonly object _crashLock = new object();

        [STAThread]
        private static int Main(string[] args)
        {
            LauncherOptions options = LauncherOptions.Parse(args);
            _isSelfTest = options.SelfTest;
            _selfTestLogPath = options.SelfTestLogPath;

            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += OnThreadException;
            AppDomain.CurrentDomain.UnhandledException += OnUnhandledException;
            AppDomain.CurrentDomain.ProcessExit += OnProcessExit;

            try
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                using (LauncherForm form = new LauncherForm(options))
                {
                    Application.Run(form);
                    return form.ExitCode;
                }
            }
            catch (Exception ex)
            {
                HandleFatalException("Program.Main", ex);
                return 1;
            }
            finally
            {
                ProcessTreeManager.TerminateAllTracked(null);
            }
        }

        private static void OnThreadException(object sender, ThreadExceptionEventArgs e)
        {
            HandleFatalException("Application.ThreadException", e.Exception);
            try
            {
                Application.Exit();
            }
            catch
            {
            }
        }

        private static void OnUnhandledException(object sender, UnhandledExceptionEventArgs e)
        {
            Exception ex = e.ExceptionObject as Exception;
            if (ex == null)
            {
                ex = new Exception(e.ExceptionObject != null ? e.ExceptionObject.ToString() : "Unknown unhandled exception");
            }
            HandleFatalException("AppDomain.UnhandledException", ex);
        }

        private static void OnProcessExit(object sender, EventArgs e)
        {
            try
            {
                ProcessTreeManager.TerminateAllTracked(null);
            }
            catch
            {
            }
        }

        internal static void HandleFatalException(string source, Exception ex)
        {
            lock (_crashLock)
            {
                try
                {
                    ProcessTreeManager.TerminateAllTracked(null);
                }
                catch
                {
                }

                string crashPath = WriteCrashLog(source, ex);

                if (_isSelfTest)
                {
                    try
                    {
                        string stLog = !string.IsNullOrEmpty(_selfTestLogPath)
                            ? _selfTestLogPath
                            : Path.Combine(ResolveLogDirectory(), "launcher_selftest.log");
                        File.AppendAllText(
                            stLog,
                            Environment.NewLine + "[FATAL] [" + source + "] " + (ex != null ? ex.Message : "Unknown") +
                            Environment.NewLine + "[SELF-TEST] RESULT: FAIL (Unhandled exception; see " + crashPath + ")" + Environment.NewLine,
                            Encoding.UTF8);
                    }
                    catch
                    {
                    }
                    return;
                }

                try
                {
                    string msg = string.Format(
                        "An unexpected error occurred in TargetLockDemo ({0}):\r\n\r\n{1}\r\n\r\nDetails saved to:\r\n{2}",
                        source,
                        ex != null ? ex.Message : "Unknown error",
                        crashPath);
                    MessageBox.Show(
                        msg,
                        "Target-Lock Demo Launcher — Crash Guard",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error);
                }
                catch
                {
                }
            }
        }

        internal static string ResolveLogDirectory()
        {
            string root = EnvironmentDiscovery.FindProjectRoot();
            if (!string.IsNullOrEmpty(root) && Directory.Exists(root))
            {
                return root;
            }
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            if (!string.IsNullOrEmpty(baseDir) && Directory.Exists(baseDir))
            {
                return baseDir;
            }
            return Environment.CurrentDirectory;
        }

        private static string WriteCrashLog(string source, Exception ex)
        {
            string logPath = Path.Combine(ResolveLogDirectory(), "launcher_crash.log");
            try
            {
                StringBuilder sb = new StringBuilder();
                sb.AppendLine("============================================================");
                sb.AppendLine("Timestamp : " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture));
                sb.AppendLine("Source    : " + source);
                sb.AppendLine("64-bit OS : " + Environment.Is64BitOperatingSystem + " | 64-bit Proc: " + Environment.Is64BitProcess);
                sb.AppendLine("CLR       : " + Environment.Version);
                sb.AppendLine("Exception : " + (ex != null ? ex.ToString() : "<null>"));
                sb.AppendLine();
                File.AppendAllText(logPath, sb.ToString(), Encoding.UTF8);
            }
            catch
            {
            }
            return logPath;
        }
    }

    internal sealed class LauncherOptions
    {
        public bool NoSerial { get; set; }
        public string ForcedPort { get; set; }
        public double Conf { get; set; }
        public double Fps { get; set; }
        public int Baud { get; set; }
        public string WeightsOverride { get; set; }
        public string GodotOverride { get; set; }
        public string PythonOverride { get; set; }
        public bool SelfTest { get; set; }
        public int SelfTestSeconds { get; set; }
        public string SelfTestLogPath { get; set; }

        public LauncherOptions()
        {
            NoSerial = false;
            ForcedPort = null;
            Conf = 0.35;
            Fps = 30.0;
            Baud = 115200;
            WeightsOverride = null;
            GodotOverride = null;
            PythonOverride = null;
            SelfTest = false;
            SelfTestSeconds = 4;
            SelfTestLogPath = null;
        }

        public static LauncherOptions Parse(string[] args)
        {
            LauncherOptions opts = new LauncherOptions();
            if (args == null)
            {
                return opts;
            }

            for (int i = 0; i < args.Length; i++)
            {
                string flag = args[i];
                string next = (i + 1 < args.Length) ? args[i + 1] : null;

                if (string.Equals(flag, "--no-serial", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(flag, "--mock-serial", StringComparison.OrdinalIgnoreCase))
                {
                    opts.NoSerial = true;
                }
                else if (string.Equals(flag, "--port", StringComparison.OrdinalIgnoreCase) ||
                         string.Equals(flag, "--serial-port", StringComparison.OrdinalIgnoreCase))
                {
                    if (!string.IsNullOrEmpty(next))
                    {
                        opts.ForcedPort = next.Trim().ToUpperInvariant();
                        i++;
                    }
                }
                else if (string.Equals(flag, "--conf", StringComparison.OrdinalIgnoreCase))
                {
                    double val;
                    if (!string.IsNullOrEmpty(next) &&
                        double.TryParse(next, NumberStyles.Float, CultureInfo.InvariantCulture, out val) &&
                        val > 0.0 && val <= 1.0)
                    {
                        opts.Conf = val;
                        i++;
                    }
                }
                else if (string.Equals(flag, "--fps", StringComparison.OrdinalIgnoreCase))
                {
                    double val;
                    if (!string.IsNullOrEmpty(next) &&
                        double.TryParse(next, NumberStyles.Float, CultureInfo.InvariantCulture, out val) &&
                        val > 0.0)
                    {
                        opts.Fps = val;
                        i++;
                    }
                }
                else if (string.Equals(flag, "--baud", StringComparison.OrdinalIgnoreCase))
                {
                    int val;
                    if (!string.IsNullOrEmpty(next) &&
                        int.TryParse(next, NumberStyles.Integer, CultureInfo.InvariantCulture, out val) &&
                        val > 0)
                    {
                        opts.Baud = val;
                        i++;
                    }
                }
                else if (string.Equals(flag, "--weights", StringComparison.OrdinalIgnoreCase))
                {
                    if (!string.IsNullOrEmpty(next))
                    {
                        opts.WeightsOverride = next.Trim();
                        i++;
                    }
                }
                else if (string.Equals(flag, "--godot", StringComparison.OrdinalIgnoreCase))
                {
                    if (!string.IsNullOrEmpty(next))
                    {
                        opts.GodotOverride = next.Trim();
                        i++;
                    }
                }
                else if (string.Equals(flag, "--python", StringComparison.OrdinalIgnoreCase))
                {
                    if (!string.IsNullOrEmpty(next))
                    {
                        opts.PythonOverride = next.Trim();
                        i++;
                    }
                }
                else if (string.Equals(flag, "--self-test", StringComparison.OrdinalIgnoreCase))
                {
                    opts.SelfTest = true;
                }
                else if (string.Equals(flag, "--self-test-seconds", StringComparison.OrdinalIgnoreCase))
                {
                    int sec;
                    if (!string.IsNullOrEmpty(next) &&
                        int.TryParse(next, NumberStyles.Integer, CultureInfo.InvariantCulture, out sec) &&
                        sec >= 1 && sec <= 25)
                    {
                        opts.SelfTestSeconds = sec;
                        i++;
                    }
                }
                else if (string.Equals(flag, "--self-test-log", StringComparison.OrdinalIgnoreCase))
                {
                    if (!string.IsNullOrEmpty(next))
                    {
                        opts.SelfTestLogPath = next.Trim();
                        i++;
                    }
                }
            }

            return opts;
        }
    }

    internal enum IndicatorState
    {
        Pending,
        Ok,
        Warn,
        Error
    }

    internal enum SerialProbeStatus
    {
        Available,
        Locked,
        Unavailable
    }

    internal sealed class SerialCandidate
    {
        public string PortName { get; set; }
        public string Description { get; set; }
        public int Score { get; set; }
    }

    internal static class ProcessTreeManager
    {
        private static readonly object _lock = new object();
        private static readonly Dictionary<int, Process> _tracked = new Dictionary<int, Process>();

        public static void Register(Process proc)
        {
            if (proc == null)
            {
                return;
            }
            try
            {
                int pid = proc.Id;
                lock (_lock)
                {
                    _tracked[pid] = proc;
                }
            }
            catch
            {
            }
        }

        public static void Unregister(Process proc)
        {
            if (proc == null)
            {
                return;
            }
            try
            {
                int pid = proc.Id;
                lock (_lock)
                {
                    _tracked.Remove(pid);
                }
            }
            catch
            {
            }
        }

        public static void TerminateProcessTree(Process proc, string label, bool tryGracefulClose, Action<string> log)
        {
            if (proc == null)
            {
                return;
            }

            int pid = -1;
            try
            {
                pid = proc.Id;
            }
            catch
            {
            }

            try
            {
                if (!proc.HasExited)
                {
                    if (tryGracefulClose)
                    {
                        SafeLog(log, "Closing " + label + " window gracefully...");
                        try
                        {
                            proc.CloseMainWindow();
                        }
                        catch
                        {
                        }
                        try
                        {
                            if (proc.WaitForExit(1500))
                            {
                                UnregisterByPid(pid);
                                return;
                            }
                        }
                        catch
                        {
                        }
                    }

                    // Run taskkill /T /F first while the parent PID is still alive so child/grandchild trees are terminated together.
                    if (pid > 0)
                    {
                        SafeLog(log, "Terminating " + label + " process tree (PID=" + pid + ")...");
                        RunTaskKillTree(pid);
                    }

                    try
                    {
                        if (!proc.HasExited)
                        {
                            proc.Kill();
                        }
                        proc.WaitForExit(2000);
                    }
                    catch
                    {
                    }
                }
            }
            catch
            {
            }
            finally
            {
                UnregisterByPid(pid);
            }
        }

        public static void TerminateAllTracked(Action<string> log)
        {
            List<KeyValuePair<int, Process>> snapshot;
            lock (_lock)
            {
                snapshot = new List<KeyValuePair<int, Process>>(_tracked);
                _tracked.Clear();
            }

            for (int i = 0; i < snapshot.Count; i++)
            {
                int pid = snapshot[i].Key;
                Process proc = snapshot[i].Value;
                try
                {
                    if (proc != null && !proc.HasExited)
                    {
                        RunTaskKillTree(pid);
                        if (!proc.HasExited)
                        {
                            proc.Kill();
                            proc.WaitForExit(1500);
                        }
                    }
                }
                catch
                {
                    if (pid > 0)
                    {
                        RunTaskKillTree(pid);
                    }
                }
            }
            SafeLog(log, "Managed process-tree cleanup complete.");
        }

        private static void UnregisterByPid(int pid)
        {
            if (pid <= 0)
            {
                return;
            }
            lock (_lock)
            {
                _tracked.Remove(pid);
            }
        }

        private static void RunTaskKillTree(int pid)
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "taskkill.exe";
                psi.Arguments = string.Format(CultureInfo.InvariantCulture, "/PID {0} /T /F", pid);
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = false;
                psi.RedirectStandardError = false;

                using (Process tk = Process.Start(psi))
                {
                    if (tk != null && !tk.WaitForExit(3000))
                    {
                        try { tk.Kill(); } catch { }
                    }
                }
            }
            catch
            {
            }
        }

        private static void SafeLog(Action<string> log, string msg)
        {
            if (log == null)
            {
                return;
            }
            try
            {
                log(msg);
            }
            catch
            {
            }
        }
    }

    internal static class NativeWindowHelper
    {
        private const int SW_RESTORE = 9;

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool AllowSetForegroundWindow(uint dwProcessId);

        public static bool FocusProcessWindow(Process proc, int timeoutMs, Func<bool> shouldCancel)
        {
            if (proc == null)
            {
                return false;
            }

            Stopwatch sw = Stopwatch.StartNew();
            while (sw.ElapsedMilliseconds < timeoutMs)
            {
                if (shouldCancel != null && shouldCancel())
                {
                    return false;
                }
                try
                {
                    if (proc.HasExited)
                    {
                        return false;
                    }
                    proc.Refresh();
                    IntPtr hwnd = proc.MainWindowHandle;
                    if (hwnd != IntPtr.Zero)
                    {
                        AllowSetForegroundWindow((uint)proc.Id);
                        ShowWindow(hwnd, SW_RESTORE);
                        SetForegroundWindow(hwnd);
                        return true;
                    }
                }
                catch
                {
                    return false;
                }
                Thread.Sleep(150);
            }
            return false;
        }
    }

    internal static class EnvironmentDiscovery
    {
        private static readonly Regex ComPortRegex = new Regex(@"\((COM\d+)\)", RegexOptions.IgnoreCase | RegexOptions.Compiled);

        public static string FindProjectRoot()
        {
            string[] startDirs = new string[]
            {
                AppDomain.CurrentDomain.BaseDirectory,
                Environment.CurrentDirectory
            };

            for (int i = 0; i < startDirs.Length; i++)
            {
                string dir = startDirs[i];
                if (string.IsNullOrEmpty(dir))
                {
                    continue;
                }

                try
                {
                    DirectoryInfo current = new DirectoryInfo(dir);
                    while (current != null)
                    {
                        string bridgeMain = Path.Combine(current.FullName, "bridge", "main.py");
                        string godotProj = Path.Combine(current.FullName, "godot_hud", "project.godot");
                        if (File.Exists(bridgeMain) && File.Exists(godotProj))
                        {
                            return current.FullName;
                        }
                        current = current.Parent;
                    }
                }
                catch
                {
                }
            }

            return null;
        }

        public static string FindPythonExecutable(string overridePath)
        {
            if (!string.IsNullOrEmpty(overridePath) && File.Exists(overridePath))
            {
                return Path.GetFullPath(overridePath);
            }

            string envPy = Environment.GetEnvironmentVariable("TARGET_LOCK_PYTHON");
            if (!string.IsNullOrEmpty(envPy) && File.Exists(envPy))
            {
                return Path.GetFullPath(envPy);
            }

            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string[] candidates = new string[]
            {
                Path.Combine(userProfile, "miniconda3", "envs", "torch_env", "python.exe"),
                Path.Combine(userProfile, "anaconda3", "envs", "torch_env", "python.exe"),
                @"C:\ProgramData\miniconda3\envs\torch_env\python.exe",
                @"C:\ProgramData\anaconda3\envs\torch_env\python.exe",
                Path.Combine(userProfile, ".conda", "envs", "torch_env", "python.exe")
            };

            for (int i = 0; i < candidates.Length; i++)
            {
                if (File.Exists(candidates[i]))
                {
                    return candidates[i];
                }
            }

            string fromPath = FindOnPath(new string[] { "python.exe" }, true);
            if (!string.IsNullOrEmpty(fromPath))
            {
                return fromPath;
            }

            return null;
        }

        public static string FindGodotExecutable(string overridePath)
        {
            if (!string.IsNullOrEmpty(overridePath) && File.Exists(overridePath))
            {
                return Path.GetFullPath(overridePath);
            }

            string envGodot = Environment.GetEnvironmentVariable("GODOT_EXE");
            if (!string.IsNullOrEmpty(envGodot) && File.Exists(envGodot))
            {
                return PreferGuiSibling(Path.GetFullPath(envGodot));
            }

            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            string programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string programFilesX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);

            // Fast check for known local GUI Godot 4 install first (avoid _console.exe wrapper for interactive launch).
            string[] directFallbacks = new string[]
            {
                Path.Combine(userProfile, "Documents", "Godot-Games", "GmaeEngine", "Godot_v4.7.2-stable_win64.exe"),
                Path.Combine(userProfile, "Documents", "Godot-Games", "GmaeEngine", "Godot_v4.7.2-stable_win64_console.exe"),
                Path.Combine(appData, "Godot_v4.7.2-stable_win64.exe")
            };
            for (int i = 0; i < directFallbacks.Length; i++)
            {
                if (File.Exists(directFallbacks[i]))
                {
                    return PreferGuiSibling(directFallbacks[i]);
                }
            }

            string onPath = FindOnPath(new string[] { "godot4.exe", "godot.exe" }, false);
            if (!string.IsNullOrEmpty(onPath))
            {
                return PreferGuiSibling(onPath);
            }

            string[] searchRoots = new string[]
            {
                Path.Combine(userProfile, "Documents", "Godot-Games"),
                Path.Combine(userProfile, "Downloads"),
                Path.Combine(userProfile, "Desktop"),
                Path.Combine(userProfile, "scoop", "shims"),
                Path.Combine(localAppData, "Microsoft", "WinGet", "Links"),
                Path.Combine(localAppData, "Microsoft", "WinGet", "Packages"),
                programFiles,
                programFilesX86,
                appData
            };

            List<string> matches = new List<string>();
            for (int i = 0; i < searchRoots.Length; i++)
            {
                string root = searchRoots[i];
                if (string.IsNullOrEmpty(root) || !Directory.Exists(root))
                {
                    continue;
                }

                int maxDepth = (string.Equals(root, programFiles, StringComparison.OrdinalIgnoreCase) ||
                                string.Equals(root, programFilesX86, StringComparison.OrdinalIgnoreCase) ||
                                string.Equals(root, appData, StringComparison.OrdinalIgnoreCase))
                    ? 2
                    : 3;

                SearchGodotRecursive(root, maxDepth, matches);
                if (matches.Count > 0)
                {
                    break;
                }
            }

            if (matches.Count == 0)
            {
                return null;
            }

            // Prefer Godot v4 GUI build (direct window handle & single-process lifecycle, no console wrapper indirection).
            string best = null;
            int bestScore = int.MinValue;
            for (int i = 0; i < matches.Count; i++)
            {
                string file = matches[i];
                string name = Path.GetFileName(file);
                int score = 0;
                if (name.IndexOf("v4", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    name.IndexOf("godot4", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    score += 50;
                }
                if (name.IndexOf("console", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    score += 20;
                }
                if (name.IndexOf("stable", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    score += 10;
                }
                if (score > bestScore)
                {
                    bestScore = score;
                    best = file;
                }
            }

            return PreferGuiSibling(best);
        }

        private static string PreferGuiSibling(string exePath)
        {
            if (string.IsNullOrEmpty(exePath))
            {
                return exePath;
            }
            if (exePath.EndsWith("_console.exe", StringComparison.OrdinalIgnoreCase))
            {
                string guiSibling = exePath.Substring(0, exePath.Length - "_console.exe".Length) + ".exe";
                if (File.Exists(guiSibling))
                {
                    return guiSibling;
                }
            }
            return exePath;
        }

        private static void SearchGodotRecursive(string dir, int remainingDepth, List<string> results)
        {
            try
            {
                string[] files = Directory.GetFiles(dir, "*Godot*.exe");
                for (int i = 0; i < files.Length; i++)
                {
                    string name = Path.GetFileName(files[i]);
                    if (name.IndexOf("v4", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        string.Equals(name, "godot.exe", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(name, "godot4.exe", StringComparison.OrdinalIgnoreCase))
                    {
                        results.Add(files[i]);
                    }
                }
            }
            catch
            {
                return;
            }

            if (remainingDepth <= 0)
            {
                return;
            }

            try
            {
                string[] subdirs = Directory.GetDirectories(dir);
                for (int i = 0; i < subdirs.Length; i++)
                {
                    string sub = subdirs[i];
                    string folderName = Path.GetFileName(sub);
                    if (remainingDepth == 2 &&
                        (dir.EndsWith("Program Files", StringComparison.OrdinalIgnoreCase) ||
                         dir.EndsWith("Program Files (x86)", StringComparison.OrdinalIgnoreCase) ||
                         dir.EndsWith("Roaming", StringComparison.OrdinalIgnoreCase)))
                    {
                        if (folderName.IndexOf("godot", StringComparison.OrdinalIgnoreCase) < 0)
                        {
                            continue;
                        }
                    }
                    SearchGodotRecursive(sub, remainingDepth - 1, results);
                }
            }
            catch
            {
            }
        }

        private static string FindOnPath(string[] names, bool skipWindowsAppsStub)
        {
            string pathEnv = Environment.GetEnvironmentVariable("PATH");
            if (string.IsNullOrEmpty(pathEnv))
            {
                return null;
            }

            string[] dirs = pathEnv.Split(Path.PathSeparator);
            for (int i = 0; i < dirs.Length; i++)
            {
                string rawDir = dirs[i].Trim().Trim('"');
                if (string.IsNullOrEmpty(rawDir))
                {
                    continue;
                }
                if (skipWindowsAppsStub && rawDir.IndexOf("WindowsApps", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    continue;
                }
                for (int j = 0; j < names.Length; j++)
                {
                    try
                    {
                        string candidate = Path.Combine(rawDir, names[j]);
                        if (File.Exists(candidate))
                        {
                            return candidate;
                        }
                    }
                    catch
                    {
                    }
                }
            }
            return null;
        }

        public static SerialCandidate DetectEsp32SerialPort()
        {
            List<SerialCandidate> candidates = new List<SerialCandidate>();

            try
            {
                using (ManagementObjectSearcher searcher = new ManagementObjectSearcher(
                    "SELECT Name, DeviceID, PNPDeviceID FROM Win32_PnPEntity WHERE Name LIKE '%(COM%'"))
                {
                    foreach (ManagementObject obj in searcher.Get())
                    {
                        string name = obj["Name"] != null ? obj["Name"].ToString() : string.Empty;
                        string devId = obj["DeviceID"] != null ? obj["DeviceID"].ToString() : string.Empty;
                        Match match = ComPortRegex.Match(name);
                        if (!match.Success)
                        {
                            continue;
                        }

                        string port = match.Groups[1].Value.ToUpperInvariant();
                        int score = ScoreSerialCandidate(port, name, devId);
                        if (score > 0)
                        {
                            SerialCandidate item = new SerialCandidate();
                            item.PortName = port;
                            item.Description = name;
                            item.Score = score;
                            candidates.Add(item);
                        }
                    }
                }
            }
            catch
            {
            }

            if (candidates.Count == 0)
            {
                try
                {
                    using (ManagementObjectSearcher searcher = new ManagementObjectSearcher(
                        "SELECT DeviceID, Name, Description, PNPDeviceID FROM Win32_SerialPort"))
                    {
                        foreach (ManagementObject obj in searcher.Get())
                        {
                            string port = obj["DeviceID"] != null ? obj["DeviceID"].ToString().ToUpperInvariant() : string.Empty;
                            string name = obj["Name"] != null ? obj["Name"].ToString() : string.Empty;
                            string pnp = obj["PNPDeviceID"] != null ? obj["PNPDeviceID"].ToString() : string.Empty;
                            if (!port.StartsWith("COM", StringComparison.OrdinalIgnoreCase))
                            {
                                continue;
                            }
                            int score = ScoreSerialCandidate(port, name, pnp);
                            if (score > 0)
                            {
                                SerialCandidate item = new SerialCandidate();
                                item.PortName = port;
                                item.Description = string.IsNullOrEmpty(name) ? port : name;
                                item.Score = score;
                                candidates.Add(item);
                            }
                        }
                    }
                }
                catch
                {
                }
            }

            if (candidates.Count == 0)
            {
                try
                {
                    string[] ports = SerialPort.GetPortNames();
                    for (int i = 0; i < ports.Length; i++)
                    {
                        string p = ports[i].ToUpperInvariant();
                        if (string.Equals(p, "COM6", StringComparison.OrdinalIgnoreCase))
                        {
                            SerialCandidate item = new SerialCandidate();
                            item.PortName = p;
                            item.Description = "COM6";
                            item.Score = 30;
                            candidates.Add(item);
                        }
                    }
                }
                catch
                {
                }
            }

            SerialCandidate best = null;
            for (int i = 0; i < candidates.Count; i++)
            {
                if (best == null || candidates[i].Score > best.Score)
                {
                    best = candidates[i];
                }
            }

            return best;
        }

        private static int ScoreSerialCandidate(string port, string name, string deviceId)
        {
            string combined = ((name ?? string.Empty) + " " + (deviceId ?? string.Empty)).ToUpperInvariant();

            if (combined.Contains("BLUETOOTH") || combined.Contains("BTHENUM"))
            {
                return 0;
            }

            int score = 0;
            if (combined.Contains("CH340") || combined.Contains("CH341") || combined.Contains("VID_1A86"))
            {
                score += 120;
            }
            if (combined.Contains("CP210") || combined.Contains("SILICON LABS") || combined.Contains("VID_10C4"))
            {
                score += 120;
            }
            if (combined.Contains("ESP32") || combined.Contains("VID_303A") || combined.Contains("FTDI") || combined.Contains("VID_0403"))
            {
                score += 110;
            }
            if (combined.Contains("USB-SERIAL") || combined.Contains("USB SERIAL") || combined.Contains("UART"))
            {
                score += 80;
            }
            if (string.Equals(port, "COM6", StringComparison.OrdinalIgnoreCase))
            {
                score += 25;
            }
            return score;
        }

        public static SerialProbeStatus ProbeSerialPort(string portName, int baud, out string errorMessage)
        {
            errorMessage = null;
            if (string.IsNullOrEmpty(portName))
            {
                errorMessage = "Port name is empty.";
                return SerialProbeStatus.Unavailable;
            }

            try
            {
                using (SerialPort sp = new SerialPort(portName, baud))
                {
                    sp.DtrEnable = false;
                    sp.RtsEnable = false;
                    sp.ReadTimeout = 200;
                    sp.WriteTimeout = 200;
                    sp.Open();
                    sp.Close();
                }
                Thread.Sleep(150);
                return SerialProbeStatus.Available;
            }
            catch (UnauthorizedAccessException ex)
            {
                errorMessage = ex.Message;
                return SerialProbeStatus.Locked;
            }
            catch (Exception ex)
            {
                errorMessage = ex.Message;
                return SerialProbeStatus.Unavailable;
            }
        }

        public static bool IsTcpPortListening(int port)
        {
            try
            {
                IPEndPoint[] endpoints = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners();
                for (int i = 0; i < endpoints.Length; i++)
                {
                    if (endpoints[i].Port == port)
                    {
                        return true;
                    }
                }
            }
            catch
            {
            }
            return false;
        }

        public static bool IsUdpPortListening(int port)
        {
            try
            {
                IPEndPoint[] endpoints = IPGlobalProperties.GetIPGlobalProperties().GetActiveUdpListeners();
                for (int i = 0; i < endpoints.Length; i++)
                {
                    if (endpoints[i].Port == port)
                    {
                        return true;
                    }
                }
            }
            catch
            {
            }
            return false;
        }
    }

    internal enum SerialLockChoice
    {
        Retry,
        ContinueWithoutEsp32,
        Cancel
    }

    internal sealed class SerialLockDialog : Form
    {
        public SerialLockChoice Choice { get; private set; }

        public SerialLockDialog(string portName, string description)
        {
            Choice = SerialLockChoice.Cancel;

            Text = "ESP32 Port Locked / พอร์ต ESP32 ถูกใช้งานอยู่";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterParent;
            ClientSize = new Size(470, 200);
            BackColor = Color.FromArgb(18, 24, 34);
            ForeColor = Color.FromArgb(230, 240, 248);
            Font = new Font("Segoe UI", 9.5f);

            Label title = new Label();
            title.Text = string.Format("Serial port {0} is currently busy / locked.", portName);
            title.Font = new Font("Segoe UI", 11f, FontStyle.Bold);
            title.ForeColor = Color.FromArgb(255, 196, 54);
            title.Location = new Point(20, 18);
            title.Size = new Size(430, 24);
            Controls.Add(title);

            Label body = new Label();
            body.Text = string.Format(
                "Detected: {0}\r\n\r\n" +
                "พอร์ต {1} กำลังถูกโปรแกรมอื่นเปิดใช้งานอยู่ (เช่น Arduino IDE Serial Monitor)\r\n" +
                "กรุณาปิด Arduino Serial Monitor แล้วกด Retry หรือเลือกเปิดโหมดไม่ใช้บอร์ด ESP32",
                string.IsNullOrEmpty(description) ? portName : description,
                portName);
            body.ForeColor = Color.FromArgb(205, 222, 236);
            body.Location = new Point(20, 50);
            body.Size = new Size(430, 82);
            Controls.Add(body);

            Button btnRetry = CreateDialogButton("Retry (ลองใหม่)", Color.FromArgb(32, 138, 196), new Point(20, 146), 132);
            btnRetry.Click += delegate
            {
                Choice = SerialLockChoice.Retry;
                DialogResult = DialogResult.Retry;
                Close();
            };
            Controls.Add(btnRetry);

            Button btnNoSerial = CreateDialogButton("Launch without ESP32", Color.FromArgb(186, 128, 28), new Point(162, 146), 178);
            btnNoSerial.Click += delegate
            {
                Choice = SerialLockChoice.ContinueWithoutEsp32;
                DialogResult = DialogResult.Ignore;
                Close();
            };
            Controls.Add(btnNoSerial);

            Button btnCancel = CreateDialogButton("Cancel", Color.FromArgb(72, 82, 96), new Point(350, 146), 100);
            btnCancel.Click += delegate
            {
                Choice = SerialLockChoice.Cancel;
                DialogResult = DialogResult.Cancel;
                Close();
            };
            Controls.Add(btnCancel);

            AcceptButton = btnRetry;
            CancelButton = btnCancel;
        }

        private static Button CreateDialogButton(string text, Color bg, Point loc, int width)
        {
            Button btn = new Button();
            btn.Text = text;
            btn.Location = loc;
            btn.Size = new Size(width, 34);
            btn.FlatStyle = FlatStyle.Flat;
            btn.FlatAppearance.BorderSize = 0;
            btn.BackColor = bg;
            btn.ForeColor = Color.White;
            btn.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            btn.Cursor = Cursors.Hand;
            return btn;
        }
    }

    internal sealed class LauncherForm : Form
    {
        private const int MaxLogLines = 200;

        private static readonly Color ColorBg = Color.FromArgb(13, 17, 23);
        private static readonly Color ColorPanel = Color.FromArgb(22, 27, 34);
        private static readonly Color ColorBorder = Color.FromArgb(48, 54, 61);
        private static readonly Color ColorLogBg = Color.FromArgb(9, 13, 18);
        private static readonly Color ColorText = Color.FromArgb(230, 240, 248);
        private static readonly Color ColorMuted = Color.FromArgb(139, 158, 176);
        private static readonly Color ColorCyan = Color.FromArgb(38, 230, 255);
        private static readonly Color ColorGreen = Color.FromArgb(46, 213, 115);
        private static readonly Color ColorAmber = Color.FromArgb(255, 196, 54);
        private static readonly Color ColorRed = Color.FromArgb(248, 81, 73);

        private readonly LauncherOptions _options;
        private readonly object _logLock = new object();
        private readonly Queue<string> _logLines = new Queue<string>(MaxLogLines + 8);
        private readonly List<string> _fullSelfTestLog = new List<string>();
        private int _logDirty;

        private Label _badgeLabel;
        private Button _stopButton;
        private Label _hintLabel;
        private TextBox _logBox;
        private System.Windows.Forms.Timer _logFlushTimer;

        private Panel _dotPython;
        private Label _valPython;
        private Panel _dotWeights;
        private Label _valWeights;
        private Panel _dotGodot;
        private Label _valGodot;
        private Panel _dotSerial;
        private Label _valSerial;

        private Process _bridgeProc;
        private Process _godotProc;
        private Process _cudaProbeProc;
        private string _projectRoot;
        private int _shutdownRequested;
        private int _bridgeYoloReady;
        private int _bridgeTcpListeningLogged;
        private int _godotTcpConnectedLogged;
        private bool _demoReachedRunning;
        private string _selfTestFailureReason;
        private bool _allowDirectClose;

        public int ExitCode { get; private set; }

        public LauncherForm(LauncherOptions options)
        {
            _options = options ?? new LauncherOptions();
            ExitCode = 0;

            BuildUi();

            _logFlushTimer = new System.Windows.Forms.Timer();
            _logFlushTimer.Interval = 100;
            _logFlushTimer.Tick += OnLogFlushTick;
            _logFlushTimer.Start();

            Shown += OnFormShown;
            FormClosing += OnFormClosing;
        }

        private void BuildUi()
        {
            Text = "Target-Lock Demo Launcher";
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(700, 540);
            MinimumSize = new Size(640, 480);
            BackColor = ColorBg;
            ForeColor = ColorText;
            Font = new Font("Segoe UI", 9.5f);

            // Header bar
            Panel header = new Panel();
            header.Size = new Size(700, 58);
            header.Dock = DockStyle.Top;
            header.BackColor = ColorPanel;
            header.Padding = new Padding(16, 10, 16, 10);
            Controls.Add(header);

            Label titleLabel = new Label();
            titleLabel.Text = "TARGET-LOCK LIVE DEMO";
            titleLabel.Font = new Font("Segoe UI", 13f, FontStyle.Bold);
            titleLabel.ForeColor = ColorCyan;
            titleLabel.AutoSize = true;
            titleLabel.Location = new Point(16, 10);
            header.Controls.Add(titleLabel);

            Label subtitleLabel = new Label();
            subtitleLabel.Text = "YOLO26 (Python) -> UDP :5005 -> Godot 4 HUD -> UDP :5006 -> ESP32";
            subtitleLabel.Font = new Font("Segoe UI", 8.2f);
            subtitleLabel.ForeColor = ColorMuted;
            subtitleLabel.AutoSize = true;
            subtitleLabel.Location = new Point(17, 34);
            header.Controls.Add(subtitleLabel);

            _badgeLabel = new Label();
            _badgeLabel.Text = "Checking Environment...";
            _badgeLabel.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            _badgeLabel.ForeColor = Color.FromArgb(13, 17, 23);
            _badgeLabel.BackColor = ColorAmber;
            _badgeLabel.TextAlign = ContentAlignment.MiddleCenter;
            _badgeLabel.Size = new Size(195, 28);
            _badgeLabel.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _badgeLabel.Location = new Point(header.Width - 211, 15);
            header.Controls.Add(_badgeLabel);

            // Status card
            Panel statusCard = new Panel();
            statusCard.Location = new Point(16, 72);
            statusCard.Size = new Size(668, 128);
            statusCard.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            statusCard.BackColor = ColorPanel;
            statusCard.Paint += DrawCardBorder;
            Controls.Add(statusCard);

            AddStatusRow(statusCard, 0, "Python & CUDA", out _dotPython, out _valPython);
            AddStatusRow(statusCard, 1, "YOLO26 Weights", out _dotWeights, out _valWeights);
            AddStatusRow(statusCard, 2, "Godot 4 Engine", out _dotGodot, out _valGodot);
            AddStatusRow(statusCard, 3, "ESP32 Serial", out _dotSerial, out _valSerial);

            // Controls bar
            Panel actionBar = new Panel();
            actionBar.Location = new Point(16, 210);
            actionBar.Size = new Size(668, 38);
            actionBar.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            actionBar.BackColor = ColorBg;
            Controls.Add(actionBar);

            _hintLabel = new Label();
            _hintLabel.Text = "Close the Godot 4 window or click Stop All to terminate bridge & release COM port.";
            _hintLabel.ForeColor = ColorMuted;
            _hintLabel.Font = new Font("Segoe UI", 8.5f);
            _hintLabel.Location = new Point(2, 10);
            _hintLabel.Size = new Size(510, 20);
            _hintLabel.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            actionBar.Controls.Add(_hintLabel);

            _stopButton = new Button();
            _stopButton.Text = "Stop All";
            _stopButton.Size = new Size(130, 34);
            _stopButton.Location = new Point(actionBar.Width - 130, 2);
            _stopButton.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _stopButton.FlatStyle = FlatStyle.Flat;
            _stopButton.FlatAppearance.BorderSize = 0;
            _stopButton.BackColor = Color.FromArgb(201, 46, 62);
            _stopButton.ForeColor = Color.White;
            _stopButton.Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
            _stopButton.Cursor = Cursors.Hand;
            _stopButton.Click += delegate
            {
                AppendLog("LAUNCHER", "Stop All clicked by user.");
                TriggerShutdownAsync(true);
            };
            actionBar.Controls.Add(_stopButton);

            // Live Log header
            Label logTitle = new Label();
            logTitle.Text = "LIVE LOG (bridge.main + Godot 4, last 200 lines)";
            logTitle.Font = new Font("Segoe UI", 8.5f, FontStyle.Bold);
            logTitle.ForeColor = ColorMuted;
            logTitle.Location = new Point(18, 256);
            logTitle.AutoSize = true;
            Controls.Add(logTitle);

            // Standard Win32 EDIT control (avoids riched20.dll / EDITSTREAM64 x64 AccessViolationException).
            _logBox = new TextBox();
            _logBox.Multiline = true;
            _logBox.ReadOnly = true;
            _logBox.WordWrap = false;
            _logBox.ScrollBars = ScrollBars.Both;
            _logBox.Location = new Point(16, 276);
            _logBox.Size = new Size(668, 248);
            _logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
            _logBox.BackColor = ColorLogBg;
            _logBox.ForeColor = Color.FromArgb(204, 224, 238);
            _logBox.BorderStyle = BorderStyle.FixedSingle;
            _logBox.Font = new Font("Consolas", 8.8f);
            Controls.Add(_logBox);
        }

        private void AddStatusRow(Panel parent, int index, string title, out Panel dot, out Label valueLabel)
        {
            int y = 12 + index * 28;

            dot = new Panel();
            dot.Size = new Size(12, 12);
            dot.Location = new Point(16, y + 4);
            dot.BackColor = ColorAmber;
            parent.Controls.Add(dot);

            Label nameLabel = new Label();
            nameLabel.Text = title;
            nameLabel.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            nameLabel.ForeColor = ColorText;
            nameLabel.Location = new Point(38, y);
            nameLabel.Size = new Size(125, 20);
            parent.Controls.Add(nameLabel);

            valueLabel = new Label();
            valueLabel.Text = "Checking...";
            valueLabel.Font = new Font("Segoe UI", 9f);
            valueLabel.ForeColor = ColorMuted;
            valueLabel.Location = new Point(170, y);
            valueLabel.Size = new Size(484, 20);
            valueLabel.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            valueLabel.AutoEllipsis = true;
            parent.Controls.Add(valueLabel);
        }

        private static void DrawCardBorder(object sender, PaintEventArgs e)
        {
            Panel p = sender as Panel;
            if (p == null)
            {
                return;
            }
            using (Pen pen = new Pen(ColorBorder))
            {
                e.Graphics.DrawRectangle(pen, 0, 0, p.Width - 1, p.Height - 1);
            }
        }

        private void OnLogFlushTick(object sender, EventArgs e)
        {
            if (IsDisposed || _logBox == null || _logBox.IsDisposed)
            {
                return;
            }
            if (Interlocked.Exchange(ref _logDirty, 0) == 0)
            {
                return;
            }

            string snapshot;
            lock (_logLock)
            {
                snapshot = string.Join(Environment.NewLine, _logLines.ToArray());
            }

            try
            {
                _logBox.Text = snapshot;
                _logBox.SelectionStart = _logBox.TextLength;
                _logBox.ScrollToCaret();
            }
            catch
            {
            }
        }

        private void OnFormShown(object sender, EventArgs e)
        {
            Thread worker = new Thread(RunStartupPipeline);
            worker.IsBackground = true;
            worker.Start();
        }

        private void OnFormClosing(object sender, FormClosingEventArgs e)
        {
            if (_allowDirectClose)
            {
                StopLogTimer();
                ProcessTreeManager.TerminateAllTracked(null);
                return;
            }

            if (HasActiveChildren())
            {
                e.Cancel = true;
                AppendLog("LAUNCHER", "Window closing; shutting down child processes cleanly...");
                TriggerShutdownAsync(true);
            }
            else
            {
                StopLogTimer();
                ProcessTreeManager.TerminateAllTracked(null);
            }
        }

        private void StopLogTimer()
        {
            try
            {
                if (_logFlushTimer != null)
                {
                    _logFlushTimer.Stop();
                    _logFlushTimer.Dispose();
                    _logFlushTimer = null;
                }
            }
            catch
            {
            }
        }

        private bool HasActiveChildren()
        {
            try
            {
                if (_bridgeProc != null && !_bridgeProc.HasExited)
                {
                    return true;
                }
            }
            catch
            {
            }
            try
            {
                if (_godotProc != null && !_godotProc.HasExited)
                {
                    return true;
                }
            }
            catch
            {
            }
            try
            {
                if (_cudaProbeProc != null && !_cudaProbeProc.HasExited)
                {
                    return true;
                }
            }
            catch
            {
            }
            return false;
        }

        private void RunStartupPipeline()
        {
            try
            {
                AppendLog("LAUNCHER", "Starting Target-Lock auto-discovery (x64 managed process-tree teardown)...");

                // 1. Project Root
                _projectRoot = EnvironmentDiscovery.FindProjectRoot();
                if (string.IsNullOrEmpty(_projectRoot))
                {
                    FailStartup("Could not locate project root (missing bridge/main.py or godot_hud/project.godot).",
                        "ไม่พบโฟลเดอร์โปรเจกต์ (bridge/main.py และ godot_hud/project.godot)\r\n" +
                        "กรุณาวาง TargetLockDemo.exe ไว้ที่ root ของโปรเจกต์ target-lock");
                    return;
                }
                AppendLog("LAUNCHER", "Project root: " + _projectRoot);

                // 2. Python (torch_env)
                string pythonExe = EnvironmentDiscovery.FindPythonExecutable(_options.PythonOverride);
                if (string.IsNullOrEmpty(pythonExe))
                {
                    SetIndicator(_dotPython, _valPython, IndicatorState.Error, "Not found (expected torch_env python.exe)");
                    FailStartup("Python (torch_env) not found.",
                        "ไม่พบ Python environment (torch_env)\r\n" +
                        "กรุณาตรวจสอบ Conda env 'torch_env' หรือกำหนดตัวแปร TARGET_LOCK_PYTHON");
                    return;
                }
                SetIndicator(_dotPython, _valPython, IndicatorState.Warn, "Found: " + pythonExe + " (probing CUDA...)");
                AppendLog("LAUNCHER", "Python: " + pythonExe);

                // Async CUDA probe (non-blocking streams + strict timeout + tracked cleanup)
                StartCudaProbeAsync(pythonExe);

                // 3. YOLO26 Weights
                string weightsPath = !string.IsNullOrEmpty(_options.WeightsOverride)
                    ? _options.WeightsOverride
                    : Path.Combine(_projectRoot, "training", "runs", "yolo26n_custom", "weights", "best.pt");

                if (!File.Exists(weightsPath))
                {
                    SetIndicator(_dotWeights, _valWeights, IndicatorState.Error, "Missing: " + weightsPath);
                    FailStartup("Missing YOLO26 weights: " + weightsPath,
                        "ไม่พบไฟล์โมเดล YOLO26 (best.pt) / Missing YOLO26 model weights:\r\n" + weightsPath +
                        "\r\n\r\nกรุณาตรวจสอบว่าเทรนโมเดลเสร็จแล้วหรือระบุ --weights <path>");
                    return;
                }
                SetIndicator(_dotWeights, _valWeights, IndicatorState.Ok, "Ready: " + weightsPath);
                AppendLog("LAUNCHER", "Weights: " + weightsPath);

                // 4. Godot 4 Engine (GUI executable for direct window lifecycle)
                string godotExe = EnvironmentDiscovery.FindGodotExecutable(_options.GodotOverride);
                if (string.IsNullOrEmpty(godotExe))
                {
                    SetIndicator(_dotGodot, _valGodot, IndicatorState.Error, "Not found (install Godot 4 or set GODOT_EXE)");
                    FailStartup("Godot 4 executable not found.",
                        "ไม่พบโปรแกรม Godot 4 (.exe)\r\n" +
                        "กรุณาติดตั้ง Godot 4 หรือกำหนด Environment Variable GODOT_EXE ชี้ไปยังไฟล์ Godot_v4*.exe");
                    return;
                }
                SetIndicator(_dotGodot, _valGodot, IndicatorState.Ok, "Found: " + Path.GetFileName(godotExe) + " (" + Path.GetDirectoryName(godotExe) + ")");
                AppendLog("LAUNCHER", "Godot 4: " + godotExe);

                // 5. ESP32 Serial Port Auto-Detect + Lock Probe
                bool useMockSerial = _options.NoSerial;
                string selectedPort = null;

                if (useMockSerial)
                {
                    SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn, "ESP32: Disabled via --no-serial (simulation/no-serial mode)");
                    AppendLog("LAUNCHER", "Serial mode: --mock-serial (explicit --no-serial flag).");
                }
                else
                {
                    SerialCandidate candidate = null;
                    if (!string.IsNullOrEmpty(_options.ForcedPort))
                    {
                        candidate = new SerialCandidate();
                        candidate.PortName = _options.ForcedPort;
                        candidate.Description = "User-specified " + _options.ForcedPort;
                        candidate.Score = 999;
                    }
                    else
                    {
                        candidate = EnvironmentDiscovery.DetectEsp32SerialPort();
                    }

                    if (candidate == null)
                    {
                        useMockSerial = true;
                        SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn, "ESP32: Not connected (running in simulation/no-serial mode)");
                        AppendLog("LAUNCHER", "ESP32: Not connected -> falling back to --mock-serial.");
                    }
                    else
                    {
                        AppendLog("LAUNCHER", string.Format("Detected serial candidate: {0} ({1})", candidate.PortName, candidate.Description));
                        bool portResolved = false;
                        while (!portResolved)
                        {
                            string probeErr;
                            SerialProbeStatus probeStatus = EnvironmentDiscovery.ProbeSerialPort(candidate.PortName, _options.Baud, out probeErr);
                            if (probeStatus == SerialProbeStatus.Available)
                            {
                                selectedPort = candidate.PortName;
                                useMockSerial = false;
                                SetIndicator(_dotSerial, _valSerial, IndicatorState.Ok,
                                    string.Format("ESP32: {0} ready @ {1} baud ({2})", selectedPort, _options.Baud, candidate.Description));
                                AppendLog("LAUNCHER", string.Format("ESP32 serial port {0} verified available.", selectedPort));
                                portResolved = true;
                            }
                            else if (probeStatus == SerialProbeStatus.Locked)
                            {
                                AppendLog("LAUNCHER", string.Format("WARNING: Port {0} is locked ({1}).", candidate.PortName, probeErr));
                                SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn,
                                    string.Format("ESP32: {0} locked (close Arduino Serial Monitor)", candidate.PortName));

                                if (_options.SelfTest)
                                {
                                    AppendLog("LAUNCHER", "Self-test mode: falling back to --mock-serial because port is locked.");
                                    useMockSerial = true;
                                    SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn, "ESP32: Port locked (self-test fallback to simulation mode)");
                                    portResolved = true;
                                }
                                else
                                {
                                    SerialLockChoice choice = ShowSerialLockDialog(candidate.PortName, candidate.Description);
                                    if (choice == SerialLockChoice.Retry)
                                    {
                                        AppendLog("LAUNCHER", "Retrying COM port probe for " + candidate.PortName + "...");
                                        continue;
                                    }
                                    if (choice == SerialLockChoice.ContinueWithoutEsp32)
                                    {
                                        useMockSerial = true;
                                        SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn, "ESP32: Not connected / skipped (simulation/no-serial mode)");
                                        AppendLog("LAUNCHER", "User chose to launch without ESP32 (--mock-serial).");
                                        portResolved = true;
                                    }
                                    else
                                    {
                                        AppendLog("LAUNCHER", "Launch cancelled by user at COM port dialog.");
                                        ExitCode = 0;
                                        CloseFormSafe();
                                        return;
                                    }
                                }
                            }
                            else
                            {
                                AppendLog("LAUNCHER", string.Format("Port {0} unavailable ({1}); falling back to --mock-serial.", candidate.PortName, probeErr));
                                useMockSerial = true;
                                SetIndicator(_dotSerial, _valSerial, IndicatorState.Warn, "ESP32: Not connected (running in simulation/no-serial mode)");
                                portResolved = true;
                            }
                        }
                    }
                }

                if (IsShutdownRequested())
                {
                    return;
                }

                // 6. Start bridge.main
                SetBadge("Starting YOLO26...", ColorAmber, ColorBg);
                if (!StartBridgeProcess(_projectRoot, pythonExe, weightsPath, useMockSerial, selectedPort))
                {
                    return;
                }

                // 7. Wait until best.pt is loaded & sockets (TCP 5007 / UDP 5006) are listening (bounded 15s)
                bool bridgeReady = WaitForBridgeReady(15000);
                if (IsShutdownRequested())
                {
                    return;
                }
                if (!bridgeReady)
                {
                    if (_bridgeProc == null || _bridgeProc.HasExited)
                    {
                        int code = -1;
                        try { if (_bridgeProc != null) code = _bridgeProc.ExitCode; } catch { }
                        FailStartup("bridge.main exited prematurely with exit code " + code, null);
                        return;
                    }
                    AppendLog("LAUNCHER", "WARNING: Readiness wait timed out (15s); launching Godot anyway.");
                }
                else
                {
                    AppendLog("LAUNCHER", "Bridge ready: YOLO26 loaded, TCP :5007 & UDP :5006 bound (Godot will bind UDP :5005).");
                }

                // 8. Launch Godot 4 HUD
                SetBadge("Launching Godot 4...", ColorCyan, ColorBg);
                if (!StartGodotProcess(_projectRoot, godotExe))
                {
                    TriggerShutdownAsync(false);
                    return;
                }

                _demoReachedRunning = true;
                SetBadge("Running Live Demo", ColorGreen, ColorBg);
                AppendLog("LAUNCHER", "Live Demo active! Focusing Godot 4 HUD window...");

                // Focus Godot window cleanly (shorter wait in self-test so total time stays well under 25s)
                int focusTimeout = _options.SelfTest ? 3000 : 6000;
                bool focused = NativeWindowHelper.FocusProcessWindow(_godotProc, focusTimeout, IsShutdownRequested);
                if (focused)
                {
                    AppendLog("LAUNCHER", "Godot 4 HUD window focused.");
                }

                // 9. If self-test mode, verify stability for N seconds and then run clean teardown
                if (_options.SelfTest)
                {
                    RunSelfTestVerification();
                }
            }
            catch (Exception ex)
            {
                FailStartup("Unexpected launcher error: " + ex.Message,
                    "เกิดข้อผิดพลาดที่ไม่คาดคิดขณะเปิดระบบ:\r\n" + ex.Message);
            }
        }

        private void StartCudaProbeAsync(string pythonExe)
        {
            Thread t = new Thread((ThreadStart)delegate
            {
                Process p = null;
                try
                {
                    if (IsShutdownRequested())
                    {
                        return;
                    }

                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = pythonExe;
                    psi.Arguments = "-c \"import torch; print('CUDA=' + str(torch.cuda.is_available()) + '|' + (torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'CPU'))\"";
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = true;

                    StringBuilder outBuf = new StringBuilder();
                    object outLock = new object();

                    ManualResetEvent outDone = new ManualResetEvent(false);
                    ManualResetEvent errDone = new ManualResetEvent(false);

                    p = new Process();
                    p.StartInfo = psi;
                    p.OutputDataReceived += delegate(object s, DataReceivedEventArgs ev)
                    {
                        if (ev.Data == null)
                        {
                            try { outDone.Set(); } catch { }
                        }
                        else
                        {
                            lock (outLock)
                            {
                                outBuf.AppendLine(ev.Data);
                            }
                        }
                    };
                    p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs ev)
                    {
                        if (ev.Data == null)
                        {
                            try { errDone.Set(); } catch { }
                        }
                    };

                    if (!p.Start())
                    {
                        outDone.Close();
                        errDone.Close();
                        return;
                    }

                    _cudaProbeProc = p;
                    ProcessTreeManager.Register(p);
                    p.BeginOutputReadLine();
                    p.BeginErrorReadLine();

                    if (!p.WaitForExit(10000))
                    {
                        ProcessTreeManager.TerminateProcessTree(p, "CUDA probe", false, null);
                        outDone.Close();
                        errDone.Close();
                        return;
                    }
                    // Bounded wait for async output stream flush (never unbounded WaitForExit()).
                    outDone.WaitOne(1000);
                    errDone.WaitOne(500);
                    outDone.Close();
                    errDone.Close();
                    ProcessTreeManager.Unregister(p);

                    if (IsShutdownRequested())
                    {
                        return;
                    }

                    string output;
                    lock (outLock)
                    {
                        output = outBuf.ToString().Trim();
                    }

                    if (output.StartsWith("CUDA=True|", StringComparison.OrdinalIgnoreCase))
                    {
                        string gpu = output.Substring("CUDA=True|".Length).Trim();
                        SetIndicator(_dotPython, _valPython, IndicatorState.Ok, "torch_env | CUDA Ready (" + gpu + ")");
                        AppendLog("LAUNCHER", "CUDA verified: " + gpu);
                    }
                    else if (output.StartsWith("CUDA=False|", StringComparison.OrdinalIgnoreCase))
                    {
                        SetIndicator(_dotPython, _valPython, IndicatorState.Warn, "torch_env | CPU mode (CUDA unavailable)");
                        AppendLog("LAUNCHER", "Python ready (CPU mode; CUDA unavailable).");
                    }
                    else
                    {
                        SetIndicator(_dotPython, _valPython, IndicatorState.Ok, "Python ready: " + Path.GetFileName(pythonExe));
                    }
                }
                catch
                {
                    if (!IsShutdownRequested())
                    {
                        SetIndicator(_dotPython, _valPython, IndicatorState.Ok, "Python ready: " + Path.GetFileName(pythonExe));
                    }
                }
                finally
                {
                    if (p != null)
                    {
                        ProcessTreeManager.Unregister(p);
                        try { p.Dispose(); } catch { }
                    }
                    _cudaProbeProc = null;
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private bool StartBridgeProcess(
            string projectRoot,
            string pythonExe,
            string weightsPath,
            bool useMockSerial,
            string selectedPort)
        {
            StringBuilder args = new StringBuilder();
            args.Append("-u -m bridge.main --source godot");
            args.Append(" --weights ").Append(QuoteArg(weightsPath));
            args.Append(" --conf ").Append(_options.Conf.ToString("0.##", CultureInfo.InvariantCulture));
            args.Append(" --fps ").Append(_options.Fps.ToString("0.##", CultureInfo.InvariantCulture));
            if (useMockSerial || string.IsNullOrEmpty(selectedPort))
            {
                args.Append(" --mock-serial");
            }
            else
            {
                args.Append(" --serial-port ").Append(selectedPort);
                args.Append(" --baud ").Append(_options.Baud.ToString(CultureInfo.InvariantCulture));
            }

            AppendLog("LAUNCHER", "Starting bridge: " + Path.GetFileName(pythonExe) + " " + args.ToString());

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = pythonExe;
            psi.Arguments = args.ToString();
            psi.WorkingDirectory = projectRoot;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.EnvironmentVariables["PYTHONUNBUFFERED"] = "1";
            psi.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8";

            try
            {
                Process proc = new Process();
                proc.StartInfo = psi;
                proc.EnableRaisingEvents = true;
                proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs ev)
                {
                    HandleBridgeLogLine(ev.Data);
                };
                proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs ev)
                {
                    HandleBridgeLogLine(ev.Data);
                };
                proc.Exited += OnBridgeExited;

                if (!proc.Start())
                {
                    FailStartup("Failed to start bridge.main process.", null);
                    return false;
                }

                _bridgeProc = proc;
                ProcessTreeManager.Register(proc);
                proc.BeginOutputReadLine();
                proc.BeginErrorReadLine();
                AppendLog("LAUNCHER", "bridge.main started (PID=" + proc.Id + "). Waiting for YOLO26 weights & sockets...");
                return true;
            }
            catch (Exception ex)
            {
                FailStartup("Failed to launch bridge.main: " + ex.Message,
                    "ไม่สามารถเปิด bridge.main ได้:\r\n" + ex.Message);
                return false;
            }
        }

        private void HandleBridgeLogLine(string line)
        {
            if (line == null)
            {
                return;
            }
            AppendLog("BRIDGE", line);

            if (line.IndexOf("YOLO model ready:", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                Interlocked.Exchange(ref _bridgeYoloReady, 1);
            }
            if (line.IndexOf("Listening for Godot clean viewport frames", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                Interlocked.Exchange(ref _bridgeTcpListeningLogged, 1);
            }
            if (line.IndexOf("Godot clean viewport connected", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                Interlocked.Exchange(ref _godotTcpConnectedLogged, 1);
            }
        }

        private bool WaitForBridgeReady(int timeoutMs)
        {
            Stopwatch totalSw = Stopwatch.StartNew();
            Stopwatch socketUpSw = null;

            while (totalSw.ElapsedMilliseconds < timeoutMs)
            {
                if (IsShutdownRequested())
                {
                    return false;
                }
                if (_bridgeProc == null || _bridgeProc.HasExited)
                {
                    return false;
                }

                bool tcp5007 = EnvironmentDiscovery.IsTcpPortListening(5007);
                bool udp5006 = EnvironmentDiscovery.IsUdpPortListening(5006);
                bool yoloReady = Interlocked.CompareExchange(ref _bridgeYoloReady, 0, 0) == 1;

                if (tcp5007 && udp5006)
                {
                    if (yoloReady)
                    {
                        return true;
                    }
                    if (socketUpSw == null)
                    {
                        socketUpSw = Stopwatch.StartNew();
                    }
                    else if (socketUpSw.ElapsedMilliseconds >= 8000)
                    {
                        return true;
                    }
                }

                Thread.Sleep(150);
            }

            return EnvironmentDiscovery.IsTcpPortListening(5007) && EnvironmentDiscovery.IsUdpPortListening(5006);
        }

        private bool StartGodotProcess(string projectRoot, string godotExe)
        {
            string hudDir = Path.Combine(projectRoot, "godot_hud");
            string args = "--path " + QuoteArg(hudDir);
            if (_options.SelfTest)
            {
                args += " -- --auto-play";
            }
            AppendLog("LAUNCHER", "Starting Godot 4: " + Path.GetFileName(godotExe) + " " + args);

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = godotExe;
            psi.Arguments = args;
            psi.WorkingDirectory = projectRoot;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;

            try
            {
                Process proc = new Process();
                proc.StartInfo = psi;
                proc.EnableRaisingEvents = true;
                proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs ev)
                {
                    if (ev.Data != null)
                    {
                        AppendLog("GODOT", ev.Data);
                    }
                };
                proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs ev)
                {
                    if (ev.Data != null)
                    {
                        AppendLog("GODOT", ev.Data);
                    }
                };
                proc.Exited += OnGodotExited;

                if (!proc.Start())
                {
                    FailStartup("Failed to launch Godot 4 process.", null);
                    return false;
                }

                _godotProc = proc;
                ProcessTreeManager.Register(proc);
                proc.BeginOutputReadLine();
                proc.BeginErrorReadLine();
                AppendLog("LAUNCHER", "Godot 4 HUD started (PID=" + proc.Id + ").");
                return true;
            }
            catch (Exception ex)
            {
                FailStartup("Failed to launch Godot 4: " + ex.Message,
                    "ไม่สามารถเปิด Godot 4 ได้:\r\n" + ex.Message);
                return false;
            }
        }

        private void OnBridgeExited(object sender, EventArgs e)
        {
            if (IsShutdownRequested())
            {
                return;
            }
            int code = -1;
            try { code = _bridgeProc.ExitCode; } catch { }
            AppendLog("LAUNCHER", "bridge.main exited unexpectedly (exit code " + code + ").");
            if (_demoReachedRunning && !_options.SelfTest)
            {
                SetBadge("Bridge Stopped", ColorRed, Color.White);
            }
        }

        private void OnGodotExited(object sender, EventArgs e)
        {
            int code = 0;
            try { code = _godotProc.ExitCode; } catch { }
            AppendLog("LAUNCHER", "Godot 4 window closed (exit code " + code + ").");

            if (!_options.SelfTest)
            {
                TriggerShutdownAsync(true);
            }
        }

        private void RunSelfTestVerification()
        {
            int waitMs = _options.SelfTestSeconds * 1000;
            AppendLog("SELF-TEST", string.Format("Monitoring live bridge + Godot 4 for {0}s...", _options.SelfTestSeconds));

            Stopwatch sw = Stopwatch.StartNew();
            bool udp5005Seen = false;
            while (sw.ElapsedMilliseconds < waitMs)
            {
                if (_bridgeProc == null || _bridgeProc.HasExited)
                {
                    _selfTestFailureReason = "bridge.main crashed during self-test.";
                    break;
                }
                if (_godotProc == null || _godotProc.HasExited)
                {
                    int gCode = -1;
                    try { gCode = _godotProc.ExitCode; } catch { }
                    _selfTestFailureReason = "Godot 4 exited prematurely during self-test (exit code " + gCode + ").";
                    break;
                }
                if (!udp5005Seen && EnvironmentDiscovery.IsUdpPortListening(5005))
                {
                    udp5005Seen = true;
                    AppendLog("SELF-TEST", "Verified Godot 4 bound UDP :5005.");
                }
                Thread.Sleep(200);
            }

            bool bridgeAlive = (_bridgeProc != null && !_bridgeProc.HasExited);
            bool godotAlive = (_godotProc != null && !_godotProc.HasExited);
            bool yoloReady = Interlocked.CompareExchange(ref _bridgeYoloReady, 0, 0) == 1;
            bool tcpConnected = Interlocked.CompareExchange(ref _godotTcpConnectedLogged, 0, 0) == 1;
            int bridgePid = -1;
            int godotPid = -1;
            try { if (_bridgeProc != null) bridgePid = _bridgeProc.Id; } catch { }
            try { if (_godotProc != null) godotPid = _godotProc.Id; } catch { }

            AppendLog("SELF-TEST", string.Format(
                "Pre-teardown check: bridgeAlive={0} (PID={1}), godotAlive={2} (PID={3}), yoloReady={4}, udp5005={5}, godotTcpConnected={6}",
                bridgeAlive, bridgePid, godotAlive, godotPid, yoloReady, udp5005Seen, tcpConnected));

            if (string.IsNullOrEmpty(_selfTestFailureReason))
            {
                if (!bridgeAlive || !godotAlive)
                {
                    _selfTestFailureReason = "Process not alive at end of self-test window.";
                }
                else if (!yoloReady)
                {
                    _selfTestFailureReason = "bridge.main did not report YOLO model ready.";
                }
                else if (!udp5005Seen)
                {
                    _selfTestFailureReason = "Godot 4 did not bind UDP :5005 during self-test.";
                }
            }

            // Full managed teardown and verification that both child processes exit cleanly.
            PerformShutdownSync();

            bool bridgeExited = (_bridgeProc == null || _bridgeProc.HasExited);
            bool godotExited = (_godotProc == null || _godotProc.HasExited);
            AppendLog("SELF-TEST", string.Format("Post-teardown check: bridgeExited={0}, godotExited={1}", bridgeExited, godotExited));

            if (string.IsNullOrEmpty(_selfTestFailureReason) && bridgeExited && godotExited)
            {
                ExitCode = 0;
                AppendLog("SELF-TEST", "RESULT: PASS");
            }
            else
            {
                if (string.IsNullOrEmpty(_selfTestFailureReason))
                {
                    _selfTestFailureReason = "Child process failed to terminate cleanly.";
                }
                ExitCode = 1;
                AppendLog("SELF-TEST", "RESULT: FAIL (" + _selfTestFailureReason + ")");
            }

            WriteSelfTestReport();
            CloseFormSafe();
        }

        private void WriteSelfTestReport()
        {
            string logPath = !string.IsNullOrEmpty(_options.SelfTestLogPath)
                ? _options.SelfTestLogPath
                : Path.Combine(
                    !string.IsNullOrEmpty(_projectRoot) ? _projectRoot : Program.ResolveLogDirectory(),
                    "launcher_selftest.log");
            try
            {
                string dir = Path.GetDirectoryName(logPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }
                lock (_logLock)
                {
                    File.WriteAllLines(logPath, _fullSelfTestLog.ToArray(), Encoding.UTF8);
                }
            }
            catch
            {
            }
        }

        private bool IsShutdownRequested()
        {
            return Interlocked.CompareExchange(ref _shutdownRequested, 0, 0) == 1;
        }

        private void TriggerShutdownAsync(bool closeFormWhenDone)
        {
            if (Interlocked.Exchange(ref _shutdownRequested, 1) == 1)
            {
                return;
            }

            SetBadge("Stopping...", ColorAmber, ColorBg);
            SetStopButtonEnabled(false);

            Thread t = new Thread((ThreadStart)delegate
            {
                PerformShutdownSync();
                SetBadge("Stopped", ColorMuted, ColorBg);
                if (closeFormWhenDone)
                {
                    CloseFormSafe();
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void PerformShutdownSync()
        {
            Interlocked.Exchange(ref _shutdownRequested, 1);
            SetBadge("Stopping...", ColorAmber, ColorBg);
            SetStopButtonEnabled(false);

            Action<string> logger = delegate(string msg) { AppendLog("LAUNCHER", msg); };

            // 1. Gracefully close Godot 4 GUI window first, then fallback to process-tree kill.
            ProcessTreeManager.TerminateProcessTree(_godotProc, "Godot 4", true, logger);

            // 2. Terminate bridge.main process tree so COM port & UDP/TCP sockets are released immediately.
            ProcessTreeManager.TerminateProcessTree(_bridgeProc, "bridge.main", false, logger);

            // 3. Terminate any remaining tracked helper process (e.g., CUDA probe).
            ProcessTreeManager.TerminateProcessTree(_cudaProbeProc, "CUDA probe", false, null);
            ProcessTreeManager.TerminateAllTracked(logger);

            AppendLog("LAUNCHER", "All child processes stopped cleanly.");
        }

        private void FailStartup(string logMessage, string userDialogMessage)
        {
            ExitCode = 1;
            _selfTestFailureReason = logMessage;
            SetBadge("Startup Error", ColorRed, Color.White);
            AppendLog("ERROR", logMessage);

            if (_options.SelfTest)
            {
                PerformShutdownSync();
                AppendLog("SELF-TEST", "RESULT: FAIL (" + logMessage + ")");
                WriteSelfTestReport();
                CloseFormSafe();
                return;
            }

            if (!string.IsNullOrEmpty(userDialogMessage))
            {
                RunOnUiThreadBlocking(delegate
                {
                    MessageBox.Show(
                        this,
                        userDialogMessage,
                        "Target-Lock Demo Launcher — Error",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error);
                });
            }
        }

        private SerialLockChoice ShowSerialLockDialog(string portName, string description)
        {
            SerialLockChoice result = SerialLockChoice.Cancel;
            RunOnUiThreadBlocking(delegate
            {
                using (SerialLockDialog dlg = new SerialLockDialog(portName, description))
                {
                    dlg.ShowDialog(this);
                    result = dlg.Choice;
                }
            });
            return result;
        }

        private void SetBadge(string text, Color bg, Color fg)
        {
            PostToUiThread(delegate
            {
                _badgeLabel.Text = text;
                _badgeLabel.BackColor = bg;
                _badgeLabel.ForeColor = fg;
            });
        }

        private void SetStopButtonEnabled(bool enabled)
        {
            PostToUiThread(delegate
            {
                _stopButton.Enabled = enabled;
                _stopButton.BackColor = enabled ? Color.FromArgb(201, 46, 62) : Color.FromArgb(72, 82, 96);
            });
        }

        private void SetIndicator(Panel dot, Label label, IndicatorState state, string text)
        {
            Color color = ColorAmber;
            if (state == IndicatorState.Ok) color = ColorGreen;
            else if (state == IndicatorState.Error) color = ColorRed;

            PostToUiThread(delegate
            {
                dot.BackColor = color;
                label.Text = text;
                label.ForeColor = (state == IndicatorState.Error) ? ColorRed :
                                  (state == IndicatorState.Warn) ? ColorAmber : ColorText;
            });
        }

        private void AppendLog(string tag, string message)
        {
            if (message == null)
            {
                return;
            }
            string stamp = DateTime.Now.ToString("HH:mm:ss", CultureInfo.InvariantCulture);
            string formatted = string.Format("[{0}] [{1}] {2}", stamp, tag, message);

            lock (_logLock)
            {
                if (_options.SelfTest)
                {
                    _fullSelfTestLog.Add(formatted);
                }
                _logLines.Enqueue(formatted);
                while (_logLines.Count > MaxLogLines)
                {
                    _logLines.Dequeue();
                }
            }
            Interlocked.Exchange(ref _logDirty, 1);
        }

        private void CloseFormSafe()
        {
            _allowDirectClose = true;
            PostToUiThread(delegate
            {
                if (!IsDisposed)
                {
                    StopLogTimer();
                    Close();
                }
            });
        }

        private void PostToUiThread(Action action)
        {
            if (action == null || IsDisposed || !IsHandleCreated)
            {
                return;
            }
            try
            {
                if (InvokeRequired)
                {
                    BeginInvoke((MethodInvoker)delegate
                    {
                        if (!IsDisposed)
                        {
                            action();
                        }
                    });
                }
                else
                {
                    action();
                }
            }
            catch
            {
            }
        }

        private void RunOnUiThreadBlocking(Action action)
        {
            if (action == null || IsDisposed || !IsHandleCreated)
            {
                return;
            }
            try
            {
                if (InvokeRequired)
                {
                    Invoke((MethodInvoker)delegate
                    {
                        if (!IsDisposed)
                        {
                            action();
                        }
                    });
                }
                else
                {
                    action();
                }
            }
            catch
            {
            }
        }

        private static string QuoteArg(string value)
        {
            if (string.IsNullOrEmpty(value))
            {
                return "\"\"";
            }
            if (value.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0)
            {
                return value;
            }
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }
    }
}
